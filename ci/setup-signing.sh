#!/bin/bash
# Engangsopsætning af signering og GitHub Secrets – køres i GitHub Codespaces (ingen Mac/Git lokalt).
#
#   bash ci/setup-signing.sh csr       -> laver privat nøgle + CSR (upload CSR til Apple)
#   bash ci/setup-signing.sh secrets   -> laver .p12 og lægger alle 8 secrets i GitHub
#   bash ci/setup-signing.sh cleanup   -> sletter alle hemmelige filer fra Codespacet
#
# Filerne ligger i mappen signing/ (ignoreres af git). Se docs/GUIDE-FASE7.md.
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)/signing"
mkdir -p "$DIR"
chmod 700 "$DIR"
cd "$DIR"

# Codespaces sætter et GITHUB_TOKEN uden ret til secrets; brug brugerens eget login i stedet.
gh_user() { env -u GITHUB_TOKEN gh "$@"; }

repo_slug() {
  git -C "$DIR/.." remote get-url origin | sed -E 's#(https://github.com/|git@github.com:)##; s#\.git$##'
}

cmd_csr() {
  if [ -f distribution.key ]; then
    echo "signing/distribution.key findes allerede – genbruger den (slet den for at starte forfra)."
  else
    openssl genrsa -out distribution.key 2048 2>/dev/null
    chmod 600 distribution.key
  fi
  read -r -p "Din e-mail (som på Apple-kontoen): " email
  read -r -p "Dit navn: " name
  openssl req -new -key distribution.key -out distribution.csr -subj "/emailAddress=${email}/CN=${name}/C=DK"
  echo
  echo "✅ Lavet: signing/distribution.csr"
  echo "Næste: højreklik på signing/distribution.csr i filoversigten til venstre → Download,"
  echo "og upload den på developer.apple.com (Certificates → + → Apple Distribution)."
}

need_file() {
  local pattern=$1 label=$2 f
  f=$(ls $pattern 2>/dev/null | head -1 || true)
  if [ -z "$f" ]; then
    echo "❌ Mangler $label i signing/ (forventet: $pattern). Træk filen ind i mappen signing/ til venstre." >&2
    exit 1
  fi
  echo "$f"
}

cmd_secrets() {
  [ -f distribution.key ] || { echo "❌ signing/distribution.key mangler – kør først: bash ci/setup-signing.sh csr" >&2; exit 1; }
  local cer profile p8
  cer=$(need_file "*.cer" "certifikatet (distribution.cer)")
  profile=$(need_file "*.mobileprovision" "provisioning profilen (.mobileprovision)")
  p8=$(need_file "AuthKey_*.p8" "API-nøglen (AuthKey_XXXX.p8)")

  # Tjek at certifikatet passer til nøglen.
  openssl x509 -inform DER -in "$cer" -out distribution.pem
  if [ "$(openssl x509 -in distribution.pem -noout -pubkey | openssl sha256)" != \
       "$(openssl rsa -in distribution.key -pubout 2>/dev/null | openssl sha256)" ]; then
    echo "❌ Certifikatet passer ikke til nøglen. Lav certifikatet ud fra den CSR, dette script lavede." >&2
    exit 1
  fi

  # .p12 i det gamle format (3DES/SHA1), som macOS-nøgleringen altid kan importere.
  local p12_password
  p12_password=$(openssl rand -base64 24)
  openssl pkcs12 -export \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -inkey distribution.key -in distribution.pem -name "Apple Distribution" \
    -out distribution.p12 -passout "pass:${p12_password}"
  chmod 600 distribution.p12

  local default_key_id
  default_key_id=$(basename "$p8" | sed -E 's/^AuthKey_(.*)\.p8$/\1/')
  read -r -p "App Store Connect Key ID [$default_key_id]: " key_id
  key_id=${key_id:-$default_key_id}
  read -r -p "App Store Connect Issuer ID (UUID): " issuer_id
  read -r -p "Team ID (10 tegn): " team_id
  read -r -s -p "CloudKit management-token (vises ikke): " ck_token; echo

  if ! gh_user auth status -h github.com >/dev/null 2>&1; then
    echo "Log ind på GitHub (følg linket og koden):"
    gh_user auth login -h github.com --web --git-protocol https --scopes repo
  fi

  local repo
  repo=$(repo_slug)
  echo "Lægger secrets i $repo ..."
  base64 -w0 distribution.p12 | gh_user secret set APPLE_DISTRIBUTION_CERTIFICATE_BASE64 -R "$repo"
  printf '%s' "$p12_password" | gh_user secret set APPLE_DISTRIBUTION_CERTIFICATE_PASSWORD -R "$repo"
  base64 -w0 "$profile"       | gh_user secret set APPSTORE_PROVISIONING_PROFILE_BASE64 -R "$repo"
  base64 -w0 "$p8"            | gh_user secret set ASC_PRIVATE_KEY_BASE64 -R "$repo"
  printf '%s' "$key_id"       | gh_user secret set ASC_KEY_ID -R "$repo"
  printf '%s' "$issuer_id"    | gh_user secret set ASC_ISSUER_ID -R "$repo"
  printf '%s' "$team_id"      | gh_user secret set APPLE_TEAM_ID -R "$repo"
  printf '%s' "$ck_token"     | gh_user secret set CLOUDKIT_MANAGEMENT_TOKEN -R "$repo"

  echo
  gh_user secret list -R "$repo"
  echo
  echo "✅ Alle 8 secrets er lagt i GitHub."
  echo "Du behøver ikke gemme filerne: de ligger nu som secrets i GitHub. Om et år laves et nyt certifikat med samme fremgangsmåde."
  echo "Slet derefter alt med: bash ci/setup-signing.sh cleanup"
}

cmd_cleanup() {
  rm -f "$DIR"/*
  echo "✅ signing/ er tømt. Du kan nu slette Codespacet på github.com/codespaces."
}

case "${1:-}" in
  csr) cmd_csr ;;
  secrets) cmd_secrets ;;
  cleanup) cmd_cleanup ;;
  *) echo "Brug: bash ci/setup-signing.sh csr | secrets | cleanup"; exit 1 ;;
esac
