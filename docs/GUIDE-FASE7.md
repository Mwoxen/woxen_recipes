# Fase 7 – få appen på jeres telefoner

Én samlet guide i den rigtige rækkefølge. Detaljer og fejlfinding står i `docs/TESTFLIGHT.md` og `docs/ICLOUD.md`.
Regn med 1–2 timer første gang. Alt gøres i en browser og i Git Bash på Windows – ingen Mac.

Bundle-id: `dk.woxen.recipes` · iCloud-container: `iCloud.dk.woxen.recipes`

## Trin 0 – Forberedelse (5 min)
1. Installér **Git for Windows** (giver *Git Bash* med `openssl` og `base64`).
2. Hav en password-manager klar (til .p12-adgangskode, nøgler og tokens).
3. Åbn Git Bash og lav en arbejdsmappe uden for repoet:
   ```bash
   mkdir -p ~/apple-signing && cd ~/apple-signing
   ```

## Trin 1 – developer.apple.com: container og App ID (10 min)
Log ind på developer.apple.com/account → **Certificates, IDs & Profiles** → **Identifiers**.
1. **+** → **iCloud Containers** → Description `Opskrifter`, Identifier `iCloud.dk.woxen.recipes` → Register.
2. **+** → **App IDs** → **App** → Description `Opskrifter`, Bundle ID **Explicit** `dk.woxen.recipes`.
   Flueben ved **iCloud** (*Include CloudKit support*) og **Push Notifications** → Register.
3. Åbn App ID'et → **Configure** ud for iCloud → vælg `iCloud.dk.woxen.recipes` → Save.
4. Notér dit **Team ID** (Membership details, 10 tegn).

## Trin 2 – Certifikat (15 min)
1. I Git Bash (erstat e-mail og navn):
   ```bash
   cd ~/apple-signing
   openssl genrsa -out distribution.key 2048
   MSYS_NO_PATHCONV=1 openssl req -new -key distribution.key -out distribution.csr \
     -subj "/emailAddress=DIN-EMAIL/CN=DIT NAVN/C=DK"
   ```
2. developer.apple.com → **Certificates** → **+** → **Apple Distribution** → upload `distribution.csr` → **Download** → læg `distribution.cer` i `~/apple-signing`.
3. Lav .p12:
   ```bash
   openssl x509 -inform DER -in distribution.cer -out distribution.pem
   export P12_PASSWORD="$(openssl rand -base64 24)"
   echo "$P12_PASSWORD"   # gem i password-manageren
   openssl pkcs12 -export -legacy -inkey distribution.key -in distribution.pem \
     -name "Apple Distribution" -out distribution.p12 -passout env:P12_PASSWORD
   openssl pkcs12 -in distribution.p12 -legacy -noout -info -passin env:P12_PASSWORD
   ```
   Fejler `-legacy`: se alternativet i `docs/TESTFLIGHT.md` trin 4.

## Trin 3 – Provisioning profile (5 min)
**Profiles** → **+** → **App Store Connect** → App ID `dk.woxen.recipes` → vælg certifikatet → navn `Opskrifter App Store` → Generate → Download → gem som `~/apple-signing/Opskrifter_App_Store.mobileprovision`.

## Trin 4 – App Store Connect (10 min)
appstoreconnect.apple.com:
1. **Apps** → **+** → **New App**: iOS, navn `Opskrifter` (eller `Opskrifter Woxen` hvis taget), sprog Danish, Bundle ID `dk.woxen.recipes`, SKU `woxen-recipes`, Full Access → Create.
2. **Users and Access** → **Integrations** → **App Store Connect API** → **Team Keys** → **+**: navn `GitHub Actions`, adgang **App Manager** → Generate.
   Notér **Issuer ID** og **Key ID**, og **download .p8 med det samme** (kun muligt én gang).

## Trin 5 – CloudKit-token (5 min)
icloud.developer.apple.com → kontomenuen øverst til højre → **Manage Tokens** → **Management Tokens** → **+** → navn `GitHub schema` → kopiér tokenet med det samme.

## Trin 6 – GitHub Secrets (10 min)
GitHub → repoet → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**. Opret 8:

| Navn | Værdi |
|---|---|
| `APPLE_DISTRIBUTION_CERTIFICATE_BASE64` | `base64 -w0 distribution.p12 \| clip` |
| `APPLE_DISTRIBUTION_CERTIFICATE_PASSWORD` | adgangskoden fra trin 2 |
| `APPSTORE_PROVISIONING_PROFILE_BASE64` | `base64 -w0 Opskrifter_App_Store.mobileprovision \| clip` |
| `ASC_KEY_ID` | Key ID fra trin 4 |
| `ASC_ISSUER_ID` | Issuer ID fra trin 4 |
| `ASC_PRIVATE_KEY_BASE64` | `base64 -w0 AuthKey_*.p8 \| clip` |
| `CLOUDKIT_MANAGEMENT_TOKEN` | tokenet fra trin 5 |
| `APPLE_TEAM_ID` | Team ID fra trin 1 |

Kør én `base64 ... | clip`-linje ad gangen i `~/apple-signing` og indsæt i GitHub.

## Trin 7 – CloudKit-skema (10 min)
1. GitHub → **Actions** → **CloudKit schema** → **Run workflow** med flueben i **Kun validér** → skal blive grøn.
2. Kør igen **uden** flueben → importerer til Development.
3. CloudKit Console → **CloudKit Database** → `iCloud.dk.woxen.recipes` → tjek at `Recipe` og `CookEvent` findes under Record Types → **Deploy Schema Changes…** → Production.

## Trin 8 – Byg til TestFlight (15 min)
GitHub → **Actions** → **TestFlight** → **Run workflow** (lad Xcode-feltet stå tomt). Grøn = sendt til Apple. Buildet dukker op i App Store Connect → TestFlight efter 5–30 min.
Bliver den rød: send fejlen fra loggen til Claude.

## Trin 9 – TestFlight på begge telefoner (15 min)
1. App Store Connect → **Users and Access** → **+** → din hustrus navn og Apple ID-e-mail, rolle **Developer** → Invite. Hun accepterer fra mailen.
2. **TestFlight** → **Internal Testing** → **+** → gruppe `Familien`, **Enable automatic distribution** → tilføj jer begge.
3. Installér **TestFlight** fra App Store på begge telefoner → åbn invitationen → **Install**.

## Trin 10 – Del opskrifterne (5 min)
1. Du: åbn Opskrifter → fanen **Deling** → tjek *iCloud: Forbundet* → **Inviter til husstanden** → send via Beskeder til din hustru.
2. Hun: tryk på linket → **Åbn** i Opskrifter → under **Deling** står *Rolle: Deltager*.

## Trin 11 – Test (10 min)
- [ ] Opret en opskrift på din telefon → den dukker op hos hende (evt. tryk **Synkroniser nu**).
- [ ] Hun retter den → rettelsen dukker op hos dig.
- [ ] "Lavet i dag" på den ene → vises i Historik på den anden.
- [ ] Slet en opskrift → forsvinder på begge.
- [ ] Flytilstand: opret en opskrift, slå net til igen → den synkroniseres.
- [ ] **Deling** viser ikke "Ikke sendt: N poster".

## Trin 12 – Ryd op
Gem `distribution.key`, `distribution.p12`, adgangskoden og `AuthKey_*.p8` i password-manageren eller på en krypteret USB-nøgle, og slet derefter `~/apple-signing`.
Husk: TestFlight-builds udløber efter 90 dage (kør trin 8 igen); certifikat og profil efter 1 år.
