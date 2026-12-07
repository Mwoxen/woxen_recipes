# TestFlight uden Mac – trin for trin

Denne vejledning sætter alt op, så GitHub Actions kan bygge, signere og uploade
appen **Opskrifter** (`dk.woxen.recipes`) til TestFlight. Du skal kun bruge en
browser og **Git Bash** på Windows (følger med *Git for Windows* og indeholder
`openssl` og `base64`). Det hele gøres én gang; derefter er en ny version på
telefonerne ét klik i GitHub.

Workflowet ligger i `.github/workflows/testflight.yml`.

> **Uden Git Bash:** Trin 2, 4 og 7 kan i stedet klares i browseren med GitHub Codespaces og scriptet
> `ci/setup-signing.sh` – se `docs/GUIDE-FASE7.md`. Det er den anbefalede vej.

> **Repoet er offentligt.** Certifikater, nøgler og adgangskoder må aldrig
> committes. De gemmes kun som GitHub Secrets (trin 7) og i en sikker mappe
> uden for repoet.

## Overblik

| Trin | Hvor | Resultat |
|---|---|---|
| 1 | developer.apple.com | iCloud-container + App ID med iCloud og Push |
| 2 | Git Bash | Privat nøgle + CSR |
| 3 | developer.apple.com | Apple Distribution-certifikat (.cer) |
| 4 | Git Bash | .p12-fil (certifikat + nøgle) |
| 5 | developer.apple.com | App Store-provisioning profile (.mobileprovision) |
| 6 | App Store Connect | Appen oprettet + API-nøgle (.p8) |
| 7 | GitHub | 6 secrets |
| 8 | GitHub Actions | Build uploadet |
| 9 | App Store Connect + iPhones | TestFlight på begge telefoner |

Lav først en arbejdsmappe **uden for** repo-mappen, fx:

```bash
mkdir -p ~/apple-signing && cd ~/apple-signing
```

Alle kommandoer nedenfor køres i den mappe i Git Bash.

---

## 1. iCloud-container og App ID

Log ind på <https://developer.apple.com/account> → **Certificates, IDs & Profiles**.

**1a. Opret iCloud-containeren**

1. Vælg **Identifiers** i venstre side, klik **+**.
2. Vælg **iCloud Containers** → **Continue**.
3. Description: `Opskrifter`. Identifier: `iCloud.dk.woxen.recipes` → **Continue** → **Register**.

**1b. Opret App ID'et**

1. **Identifiers** → **+** → **App IDs** → **Continue** → type **App** → **Continue**.
2. Description: `Opskrifter`.
3. Bundle ID: vælg **Explicit** og skriv `dk.woxen.recipes` (præcis sådan).
4. Under **Capabilities**, sæt flueben ved:
   - **iCloud** (vælg *Include CloudKit support*, hvis du bliver spurgt)
   - **Push Notifications** (CloudKit bruger stille push til at sige "der er nye data")
5. **Continue** → **Register**.

**1c. Knyt containeren til App ID'et**

1. Klik på App ID'et `dk.woxen.recipes` i listen.
2. Ud for **iCloud**, klik **Configure** (eller **Edit**).
3. Sæt flueben ved `iCloud.dk.woxen.recipes` → **Continue** → **Save** (bekræft).

> Ændrer du senere capabilities på App ID'et, bliver provisioning profilen
> ugyldig. Lav så en ny profil (trin 5) og opdatér secret'en.

**Team ID:** Står under **Membership details** på <https://developer.apple.com/account>
(10 tegn, fx `A1B2C3D4E5`). Du skal ikke gemme det som secret – workflowet læser
det fra provisioning profilen – men det er rart at kende, når du tjekker loggen.

---

## 2. Privat nøgle og CSR (certificate signing request)

```bash
cd ~/apple-signing

# Privat nøgle (2048-bit RSA). Denne fil er hemmelig!
openssl genrsa -out distribution.key 2048

# CSR. MSYS_NO_PATHCONV=1 forhindrer Git Bash i at lave "/emailAddress=..."
# om til en Windows-sti.
MSYS_NO_PATHCONV=1 openssl req -new -key distribution.key -out distribution.csr \
  -subj "/emailAddress=DIN-EMAIL@example.com/CN=DIT NAVN/C=DK"
```

Erstat `DIN-EMAIL@example.com` og `DIT NAVN` med dine egne oplysninger
(e-mail som på din Apple-konto).

Tjek at CSR'en ser rigtig ud:

```bash
openssl req -in distribution.csr -noout -subject
```

---

## 3. Apple Distribution-certifikat

1. **Certificates, IDs & Profiles** → **Certificates** → **+**.
2. Vælg **Apple Distribution** → **Continue**.
3. Upload `distribution.csr` → **Continue**.
4. Klik **Download**. Du får en fil `distribution.cer` – læg den i `~/apple-signing`.

---

## 4. Lav .p12-filen

En `.p12` er certifikatet og den private nøgle pakket sammen og beskyttet med
en adgangskode. Det er den, runneren importerer i sin nøglering.

```bash
cd ~/apple-signing

# .cer fra Apple er i binært DER-format; lav den om til PEM.
openssl x509 -inform DER -in distribution.cer -out distribution.pem

# Lav en tilfældig adgangskode og vis den, så du kan gemme den
# i din password-manager (du skal bruge den i trin 7).
export P12_PASSWORD="$(openssl rand -base64 24)"
echo "$P12_PASSWORD"

# Pak certifikat + nøgle i en .p12 i det "gamle" format.
openssl pkcs12 -export -legacy \
  -inkey distribution.key -in distribution.pem \
  -name "Apple Distribution" \
  -out distribution.p12 -passout env:P12_PASSWORD

# Tjek at den kan åbnes igen med adgangskoden
openssl pkcs12 -in distribution.p12 -legacy -noout -info -passin env:P12_PASSWORD
```

**Hvorfor `-legacy`?** OpenSSL 3 (som følger med nyere Git Bash) krypterer som
standard .p12-filer med AES-256 og PBKDF2. macOS' `security import`, som
workflowet bruger, kan ikke altid læse det format og fejler med fx *"MAC
verification failed"* eller *"Unknown format in import"*. Med `-legacy` bruges
det ældre format (3DES/RC2 + SHA-1), som macOS-nøgleringen altid kan importere.

Tjek versionen med `openssl version`. Siger den `OpenSSL 1.1.x`, så fjern
`-legacy` fra begge kommandoer – 1.1 kender ikke flaget og bruger i forvejen det
gamle format.

Hvis `-legacy` giver en fejl om *"legacy provider"* / *"unsupported"*, så brug
i stedet disse flag, som giver det samme kompatible format uden legacy-modulet:

```bash
openssl pkcs12 -export \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -inkey distribution.key -in distribution.pem \
  -name "Apple Distribution" \
  -out distribution.p12 -passout env:P12_PASSWORD
```

---

## 5. App Store-provisioning profile

> Lav profilen **efter** trin 1 – den skal indeholde iCloud og Push.
> Har du lavet en profil, før iCloud og Push blev slået til, så lav en ny
> (eller tryk **Edit** → **Save** på den gamle), download den igen og opdatér
> secret'en `APPSTORE_PROVISIONING_PROFILE_BASE64` – ellers fejler arkiveringen.

1. **Certificates, IDs & Profiles** → **Profiles** → **+**.
2. Under **Distribution** vælg **App Store Connect** → **Continue**.
3. App ID: `dk.woxen.recipes` → **Continue**.
4. Vælg Apple Distribution-certifikatet fra trin 3 → **Continue**.
5. Provisioning Profile Name: `Opskrifter App Store` → **Generate**.
6. **Download** → læg `.mobileprovision`-filen i `~/apple-signing`
   (omdøb den gerne til `Opskrifter_App_Store.mobileprovision`).

---

## 6. App Store Connect: app og API-nøgle

Log ind på <https://appstoreconnect.apple.com>.

**6a. Opret appen**

1. **Apps** → **+** → **New App**.
2. Udfyld:
   - **Platforms:** iOS
   - **Name:** `Opskrifter` (navnet skal være unikt i hele App Store; er det
     taget, så brug fx `Opskrifter Woxen` – navnet under ikonet på telefonen
     styres af appen selv og bliver stadig "Opskrifter")
   - **Primary Language:** Danish
   - **Bundle ID:** `dk.woxen.recipes` (vælg i listen)
   - **SKU:** `woxen-recipes` (et internt ID, vises ikke for nogen)
   - **User Access:** Full Access
3. **Create**.

**6b. Opret en API-nøgle (til upload fra GitHub)**

1. **Users and Access** → fanen **Integrations** → **App Store Connect API**
   → **Team Keys**. (Første gang skal kontoindehaveren klikke **Request Access**
   og acceptere vilkårene.)
2. Klik **+** (Generate API Key).
3. Name: `GitHub Actions`. Access: **App Manager** (Admin virker også, men giv
   ikke mere end nødvendigt) → **Generate**.
4. Notér **Issuer ID** (står over tabellen) og nøglens **Key ID**.
5. Klik **Download** ved nøglen. Du får `AuthKey_<KEYID>.p8`.
   **Den kan kun downloades én gang** – læg den i `~/apple-signing` med det samme.

---

## 7. GitHub Secrets

Åbn repoet på GitHub → **Settings** → **Secrets and variables** → **Actions**
→ **New repository secret**. Opret disse seks:

| Secret-navn | Værdi | Hvor kommer den fra |
|---|---|---|
| `APPLE_DISTRIBUTION_CERTIFICATE_BASE64` | base64 af `distribution.p12` | trin 4 |
| `APPLE_DISTRIBUTION_CERTIFICATE_PASSWORD` | adgangskoden til .p12 | trin 4 (`$P12_PASSWORD`) |
| `APPSTORE_PROVISIONING_PROFILE_BASE64` | base64 af `.mobileprovision` | trin 5 |
| `ASC_KEY_ID` | Key ID, fx `ABC123DEF4` | trin 6b |
| `ASC_ISSUER_ID` | Issuer ID (et UUID) | trin 6b |
| `ASC_PRIVATE_KEY_BASE64` | base64 af `AuthKey_<KEYID>.p8` | trin 6b |

Base64-kod filerne direkte til udklipsholderen (så der ikke ligger kopier på
disken) og indsæt i GitHub én ad gangen:

```bash
cd ~/apple-signing
base64 -w0 distribution.p12 | clip                          # -> APPLE_DISTRIBUTION_CERTIFICATE_BASE64
base64 -w0 Opskrifter_App_Store.mobileprovision | clip      # -> APPSTORE_PROVISIONING_PROFILE_BASE64
base64 -w0 AuthKey_*.p8 | clip                              # -> ASC_PRIVATE_KEY_BASE64
```

(`clip` er Windows' udklipsholder-kommando. Kør én linje, indsæt i GitHub,
kør næste linje.) Har du i stedet skrevet base64 til filer (`> fil.txt`), så
slet dem bagefter: `rm -f *.txt`.

---

## 8. Kør workflowet

1. GitHub → fanen **Actions** → **TestFlight** i venstre side.
2. **Run workflow** → vælg branchen med koden → **Run workflow**.
   Knappen vises kun, når `testflight.yml` ligger på repoets standard-branch
   (Settings → General → Default branch).
   (Feltet *Xcode version* kan stå tomt – så bruges den nyeste Xcode på runneren.)
3. Det tager ca. 10–15 minutter. Bliver det grønt, er buildet sendt til Apple.
   Du kan også starte workflowet ved at pushe et tag, fx `git tag v0.1.0 && git push origin v0.1.0`.
   Tagget ændrer ikke versionsnummeret – det står som `MARKETING_VERSION` i `project.yml`.
   Build-nummeret tælles automatisk op.

Hver kørsel får automatisk et nyt build-nummer (`<kørselsnummer>.<forsøg>`), så
du bare kan køre det igen. Loggene kan hentes under kørslen
(*Artifacts*) i 7 dage. `.ipa`-filen gemmes bevidst ikke, fordi repoet er offentligt.

**Hvis noget fejler** – kig i loggen for det trin, der er rødt:

| Fejl | Løsning |
|---|---|
| *Missing repository secret* | En secret mangler eller er stavet forkert (trin 7). |
| *MAC verification failed* / *Unknown format* ved import | .p12 er ikke lavet med `-legacy`, eller adgangskoden er forkert (trin 4). |
| *No valid 'Apple Distribution' identity* | .p12 indeholder ikke den nøgle, der hører til certifikatet. Lav trin 2–5 igen. |
| *development or ad hoc profile* | Profilen skal være af typen **App Store Connect** (trin 5). |
| *Provisioning profile ... doesn't include the iCloud/aps-environment entitlement* | Profilen er lavet før iCloud/Push blev slået til. Lav en ny profil (trin 5) og opdatér secret'en. |
| Upload-fejl om SDK / Xcode-version | Apple kræver en nyere Xcode end runneren valgte. Angiv en nyere version i feltet *Xcode version*, eller skift `runs-on` til et nyere macOS-image. |
| *The bundle version must be higher* | Sjældent; kør workflowet igen (nyt build-nummer). |

---

## 9. TestFlight på begge telefoner

**9a. Vent på behandling**

1. App Store Connect → **Apps** → **Opskrifter** → fanen **TestFlight**.
2. Buildet vises efter 5–30 minutter (du får også en mail).
3. Eksport-spørgsmålet (*Missing Compliance*) er allerede besvaret, fordi
   `ITSAppUsesNonExemptEncryption = NO` står i `project.yml`. Dukker det
   alligevel op, så vælg *"None of the algorithms mentioned above"*.

**9b. Inviter din kone som bruger i App Store Connect**

Interne testere skal være brugere på teamet i App Store Connect.

1. **Users and Access** → **+**.
2. Fornavn, efternavn og hendes Apple ID-e-mail.
3. Rolle: **Developer** (eller **Marketing**). *Customer Support* kan ikke være intern tester.
   Under **Apps** kan du begrænse adgangen til kun Opskrifter.
4. **Invite**. Hun skal acceptere invitationen fra mailen.

**9c. Opret en intern testgruppe**

1. **TestFlight** → **Internal Testing** i venstre side → **+**.
2. Navn: `Familien`. Sæt flueben ved **Enable automatic distribution**, så nye
   builds automatisk sendes ud.
3. **Create** → **Add Testers** (+) → vælg jer begge → **Add**.
4. Har gruppen ikke fået buildet automatisk, så åbn buildet og tilføj gruppen
   under **Group**.

**9d. Installér på iPhonerne**

1. Installér appen **TestFlight** fra App Store på begge telefoner.
2. Åbn invitationsmailen på telefonen og tryk **View in TestFlight**
   (eller log ind i TestFlight med det Apple ID, invitationen blev sendt til).
3. Tryk **Install**. Nye builds dukker op i TestFlight-appen, når workflowet
   har kørt.

> **iCloud-data:** TestFlight-builds bruger CloudKit-**produktionsmiljøet**.
> Skemaet skal derfor være udrullet til produktion i CloudKit Console, før
> synkronisering virker (se fase 4 i PLAN.md).

---

## Fornyelse

| Hvad | Udløber | Hvad gør du |
|---|---|---|
| TestFlight-build | 90 dage efter upload | Kør workflowet igen (trin 8). |
| Apple Distribution-certifikat | 1 år | Lav trin 2–5 igen og opdatér de tre secrets for .p12, adgangskode og profil. Allerede installerede builds påvirkes ikke. |
| Provisioning profile | 1 år (samme dato som certifikatet) | Ny profil (trin 5) og opdatér `APPSTORE_PROVISIONING_PROFILE_BASE64`. |
| Apple Developer-medlemskab | 1 år | Forny på developer.apple.com, ellers holder TestFlight op med at virke. |
| API-nøgle | Udløber ikke | Tilbagekald den kun, hvis den er lækket. |

Udløbsdatoen for profilen står i loggen under trinnet *Install provisioning profile*.

## Sikkerhed

- Gem `distribution.key`, `distribution.p12`, adgangskoden og `AuthKey_*.p8`
  **offline og sikkert** – fx i din password-manager eller på en krypteret
  USB-nøgle – og slet dem derefter fra `~/apple-signing`.
- Læg aldrig filerne i repo-mappen, og slet alle base64-filer (`*.txt`), hvis
  du har lavet nogen.
- Workflowet laver en midlertidig nøglering og sletter den, profilen og
  API-nøglen igen i trinnet *Clean up*, også hvis buildet fejler.
- Er en fil lækket: tilbagekald certifikatet under **Certificates** på
  developer.apple.com og/eller API-nøglen under **Users and Access →
  Integrations** i App Store Connect, og lav nye.
- Byggeloggene (artifacts) er offentlige, fordi repoet er offentligt. De
  indeholder Key ID, profilnavn og Team ID, men ingen nøgler eller adgangskoder.
