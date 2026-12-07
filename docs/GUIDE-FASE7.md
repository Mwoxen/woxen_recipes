# Fase 7 – få appen på jeres telefoner

Én samlet guide i den rigtige rækkefølge. Detaljer og fejlfinding står i `docs/TESTFLIGHT.md` og `docs/ICLOUD.md`.
Regn med 1–2 timer første gang. Alt gøres i en browser – du skal ikke installere noget, og du skal ikke bruge en Mac.

Bundle-id: `dk.woxen.recipes` · iCloud-container: `iCloud.dk.woxen.recipes`

## Trin 0 – Forberedelse (5 min)
Hav en password-manager eller et sted klar til at notere et par ID'er (Team ID, Key ID, Issuer ID). Alle filer du downloader fra Apple havner i din Downloads-mappe.

## Trin 1 – developer.apple.com: container og App ID (10 min)
Log ind på developer.apple.com/account → **Certificates, IDs & Profiles** → **Identifiers**.
1. **+** → **iCloud Containers** → Description `Opskrifter`, Identifier `iCloud.dk.woxen.recipes` → Register.
2. **+** → **App IDs** → **App** → Description `Opskrifter`, Bundle ID **Explicit** `dk.woxen.recipes`.
   Flueben ved **iCloud** (*Include CloudKit support*) og **Push Notifications** → Register.
3. Åbn App ID'et → **Configure** ud for iCloud → vælg `iCloud.dk.woxen.recipes` → Save.
4. Notér dit **Team ID** (Membership details, 10 tegn).

## Trin 2 – Åbn et Codespace og lav CSR (10 min)
Et Codespace er en terminal i browseren, som GitHub kører for dig.
1. Gå til repoet på github.com → grøn knap **Code** → fanen **Codespaces** → **Create codespace on claude/gallant-newton-oqrdqz**.
   Vent til der åbner en editor i browseren (1–2 min). Terminalen er nederst.
2. Skriv i terminalen:
   ```bash
   bash ci/setup-signing.sh csr
   ```
   Indtast din e-mail (som på Apple-kontoen) og dit navn.
3. I filoversigten til venstre: åbn mappen **signing** → højreklik på `distribution.csr` → **Download**.

## Trin 3 – Certifikat (5 min)
developer.apple.com → **Certificates** → **+** → **Apple Distribution** → **Continue** → upload `distribution.csr` → **Download**. Du får `distribution.cer`.

## Trin 4 – Provisioning profile (5 min)
**Profiles** → **+** → **App Store Connect** → App ID `dk.woxen.recipes` → vælg certifikatet → navn `Opskrifter App Store` → **Generate** → **Download**.

## Trin 5 – App Store Connect (10 min)
appstoreconnect.apple.com:
1. **Apps** → **+** → **New App**: iOS, navn `Opskrifter` (eller `Opskrifter Woxen` hvis taget), sprog Danish, Bundle ID `dk.woxen.recipes`, SKU `woxen-recipes`, Full Access → Create.
2. **Users and Access** → **Integrations** → **App Store Connect API** → **Team Keys** → **+**: navn `GitHub Actions`, adgang **App Manager** → Generate.
   Notér **Issuer ID** (over tabellen). **Download .p8-filen med det samme** – det kan kun gøres én gang.

## Trin 6 – CloudKit-token (5 min)
icloud.developer.apple.com → kontomenuen øverst til højre → **Manage Tokens** → **Management Tokens** → **+** → navn `GitHub schema` → kopiér tokenet med det samme.

## Trin 7 – Læg alle secrets i GitHub (5 min)
1. Gå tilbage til Codespacet. Træk de tre filer fra din Downloads-mappe ind i mappen **signing** i filoversigten:
   `distribution.cer`, `Opskrifter_App_Store.mobileprovision` (eller hvad profilen hedder) og `AuthKey_XXXX.p8`.
2. Skriv i terminalen:
   ```bash
   bash ci/setup-signing.sh secrets
   ```
   - Key ID foreslås ud fra filnavnet – tryk Enter.
   - Indtast Issuer ID, Team ID og CloudKit-tokenet (tokenet vises ikke, mens du skriver).
   - Første gang beder den dig logge ind på GitHub: den viser en kode og et link. Åbn linket, indtast koden og godkend.
   Til sidst vises en liste med de 8 secrets.
3. Ryd op:
   ```bash
   bash ci/setup-signing.sh cleanup
   ```
4. Slet Codespacet: github.com/codespaces → ••• ved Codespacet → **Delete**. Slet også de downloadede filer i din Downloads-mappe.

## Trin 8 – CloudKit-skema (10 min)
1. GitHub → **Actions** → **CloudKit schema** → **Run workflow** med flueben i **Kun validér** → skal blive grøn.
2. Kør igen **uden** flueben → importerer til Development.
3. CloudKit Console → **CloudKit Database** → `iCloud.dk.woxen.recipes` → tjek at `Recipe` og `CookEvent` findes under Record Types → **Deploy Schema Changes…** → Production.

## Trin 9 – Byg til TestFlight (15 min)
GitHub → **Actions** → **TestFlight** → **Run workflow** (lad Xcode-feltet stå tomt). Grøn = sendt til Apple. Buildet dukker op i App Store Connect → TestFlight efter 5–30 min.
Bliver den rød: send fejlen fra loggen til Claude.

## Trin 10 – TestFlight på begge telefoner (15 min)
1. App Store Connect → **Users and Access** → **+** → din hustrus navn og Apple ID-e-mail, rolle **Developer** → Invite. Hun accepterer fra mailen.
2. **TestFlight** → **Internal Testing** → **+** → gruppe `Familien`, **Enable automatic distribution** → tilføj jer begge.
3. Installér **TestFlight** fra App Store på begge telefoner → åbn invitationen → **Install**.

## Trin 11 – Del opskrifterne (5 min)
1. Du: åbn Opskrifter → fanen **Deling** → tjek *iCloud: Forbundet* → **Inviter til husstanden** → send via Beskeder til din hustru.
2. Hun: tryk på linket → **Åbn** i Opskrifter → under **Deling** står *Rolle: Deltager*.

## Trin 12 – Test (10 min)
- [ ] Opret en opskrift på din telefon → den dukker op hos hende (evt. tryk **Synkroniser nu**).
- [ ] Hun retter den → rettelsen dukker op hos dig.
- [ ] "Lavet i dag" på den ene → vises i Historik på den anden.
- [ ] Slet en opskrift → forsvinder på begge.
- [ ] Flytilstand: opret en opskrift, slå net til igen → den synkroniseres.
- [ ] **Deling** viser ikke "Ikke sendt: N poster".

## Husk
TestFlight-builds udløber efter 90 dage (kør trin 9 igen). Certifikat og profil udløber efter 1 år – gentag så trin 2–4 og 7.
