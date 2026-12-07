# Fase 7 – få appen på jeres telefoner

Alt foregår i en browser. Du skal ikke installere noget, ikke bruge en Mac og ikke lave certifikater:
GitHub-workflowet laver selv certifikat og profil ved hvert build via din App Store Connect API-nøgle og fjerner dem igen bagefter.
Regn med ca. 45 minutter første gang.

Bundle-id: `dk.woxen.recipes` · iCloud-container: `iCloud.dk.woxen.recipes`

## Trin 1 – developer.apple.com: iCloud-container og App ID (5 min, kun én gang)
Det eneste, Apples API ikke kan: oprette iCloud-containeren og knytte den til appen.
Log ind på developer.apple.com/account → **Certificates, IDs & Profiles** → **Identifiers**.
1. **+** → **iCloud Containers** → **Continue** → Description `Opskrifter`, Identifier `iCloud.dk.woxen.recipes` → **Continue** → **Register**.
2. **+** → **App IDs** → **Continue** → **App** → **Continue**:
   - Description `Opskrifter`, Bundle ID **Explicit** `dk.woxen.recipes`
   - Flueben ved **iCloud** (vælg *Include CloudKit support*) og **Push Notifications**
   - **Continue** → **Register**
3. Klik på `dk.woxen.recipes` i listen → **Configure** (eller **Edit**) ud for iCloud → flueben ved `iCloud.dk.woxen.recipes` → **Continue** → **Save**.
4. Gå til forsiden af developer.apple.com/account → **Membership details** → notér **Team ID** (10 tegn).

## Trin 2 – App Store Connect: app og API-nøgle (10 min)
appstoreconnect.apple.com:
1. **Apps** → **+** → **New App**: iOS, navn `Opskrifter` (eller `Opskrifter Woxen` hvis navnet er taget), Primary Language **Danish**, Bundle ID `dk.woxen.recipes`, SKU `woxen-recipes`, User Access **Full Access** → **Create**.
2. **Users and Access** → fanen **Integrations** → **App Store Connect API** → **Team Keys** → **+**:
   - Name `GitHub Actions`, Access **Admin** (kræves for at workflowet må lave certifikater) → **Generate**.
   - Notér **Issuer ID** (står over tabellen) og nøglens **Key ID**.
   - Klik **Download API Key** → du får `AuthKey_XXXXXXXXXX.p8`. **Kan kun downloades én gang.**

## Trin 3 – CloudKit-token (5 min)
icloud.developer.apple.com → log ind → klik på pilen ved dit navn øverst til højre (eller menu-ikonet ≡) → **Settings** → **Tokens** → **Management Tokens** → **+** → navn `GitHub schema` → opret → kopiér tokenet med det samme (vises kun én gang, gælder et år).

## Trin 4 – GitHub Secrets (5 min)
GitHub → repoet → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**. Opret 5:

| Navn | Værdi |
|---|---|
| `ASC_KEY_ID` | Key ID fra trin 2 |
| `ASC_ISSUER_ID` | Issuer ID fra trin 2 |
| `ASC_PRIVATE_KEY` | Åbn `AuthKey_XXXX.p8` i Notesblok, markér alt (Ctrl+A), kopiér og indsæt – inkl. linjerne `-----BEGIN PRIVATE KEY-----` og `-----END PRIVATE KEY-----` |
| `APPLE_TEAM_ID` | Team ID fra trin 1 |
| `CLOUDKIT_MANAGEMENT_TOKEN` | tokenet fra trin 3 |

Slet derefter `.p8`-filen fra din Downloads-mappe (eller gem den i en password-manager).

## Trin 5 – CloudKit-skema (10 min)
1. GitHub → **Actions** → **CloudKit schema** → **Run workflow** → flueben i **Kun validér** → **Run workflow**. Skal blive grøn.
2. Kør igen **uden** flueben → importerer skemaet til Development.
3. icloud.developer.apple.com → **CloudKit Database** → vælg `iCloud.dk.woxen.recipes` → tjek under **Record Types** at `Recipe` og `CookEvent` findes → **Deploy Schema Changes…** → bekræft til **Production**.

## Trin 6 – Byg til TestFlight (15 min)
GitHub → **Actions** → **TestFlight** → **Run workflow** (lad Xcode-feltet stå tomt) → **Run workflow**.
Grøn = sendt til Apple. Buildet dukker op i App Store Connect → **TestFlight** efter 5–30 min.
Bliver den rød: send fejlen fra loggen til Claude.

## Trin 7 – TestFlight på begge telefoner (15 min)
1. App Store Connect → **Users and Access** → **+** → din hustrus navn og Apple ID-e-mail, rolle **Developer** → **Invite**. Hun accepterer fra mailen.
2. **Apps** → **Opskrifter** → **TestFlight** → **Internal Testing** → **+** → gruppe `Familien`, flueben ved **Enable automatic distribution** → **Create** → tilføj jer begge.
3. Installér appen **TestFlight** fra App Store på begge telefoner → åbn invitationen → **Install**.

## Trin 8 – Del opskrifterne (5 min)
1. Du: åbn Opskrifter → fanen **Deling** → tjek *iCloud: Forbundet* → **Inviter til husstanden** → send via Beskeder til din hustru.
2. Hun: tryk på linket → **Åbn** i Opskrifter → under **Deling** står *Rolle: Deltager*.

## Trin 9 – Test (10 min)
- [ ] Opret en opskrift på din telefon → den dukker op hos hende (evt. tryk **Synkroniser nu** under Deling).
- [ ] Hun retter den → rettelsen dukker op hos dig.
- [ ] "Lavet i dag" på den ene → vises i Historik på den anden.
- [ ] Slet en opskrift → forsvinder på begge.
- [ ] Flytilstand: opret en opskrift, slå net til igen → den synkroniseres.
- [ ] **Deling** viser ikke "Ikke sendt: N poster".

## Godt at vide
- **Nye versioner:** kør trin 6 igen. TestFlight-builds udløber efter 90 dage.
- **Mails fra Apple:** ved hvert build laves og tilbagekaldes et certifikat, så du kan få en mail om det. Det er forventet. Allerede installerede builds påvirkes ikke.
- **"Apple tillader ikke flere distributionscertifikater":** Apple tillader kun få ad gangen. Har dine andre apps brugt nogle, så tilbagekald et ubrugt under **Certificates** på developer.apple.com – eller et efterladt certifikat fra et afbrudt build.
- **"iCloud-containeren er ikke knyttet til App ID'et":** trin 1.3 mangler.
- Fejlfinding for iCloud-delingen: `docs/ICLOUD.md`.
