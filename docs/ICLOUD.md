# iCloud-deling – opsætning uden Mac

Appen deler opskrifter og "lavet"-historik mellem to Apple-ID'er via CloudKit:

- **Ejeren** (den der opsætter appen) har alle data i zonen `Opskrifter` i sin private iCloud-database.
- Ejeren **inviterer** sin partner fra fanen **Deling** i appen. Hun accepterer og ser derefter de samme opskrifter, og begge kan rette, tilføje og registrere "Lavet i dag".
- Appen virker også uden net; ændringer sendes, når der er forbindelse. Ved konflikt vinder den nyeste ændring.

Alt herunder kan gøres i en browser og på GitHub – der skal ikke bruges Xcode eller en Mac.

> **Vigtigt:** TestFlight-builds (og App Store) bruger **altid CloudKits Production-miljø**. Skemaet importeres først i Development og skal derefter udrulles til Production (trin 6). Indtil det er gjort, afviser iCloud opskrifterne.
>
> Åbner man appen for tidligt, går intet tabt: de afviste poster huskes på telefonen (fanen **Deling** viser "Ikke sendt: N poster") og sendes igen automatisk, næste gang appen åbnes, eller når man trykker **Synkroniser nu**. Det er dog nemmest at udrulle skemaet, før det nye build installeres.

---

## 1. Opret iCloud-containeren

1. Gå til [developer.apple.com/account](https://developer.apple.com/account) → **Certificates, Identifiers & Profiles** → **Identifiers**.
2. Vælg filteret øverst til højre: **iCloud Containers**, og tryk på **+**.
3. Vælg **iCloud Containers** → **Continue**.
4. Description: `Woxen Opskrifter`. Identifier: `iCloud.dk.woxen.recipes` (skal være præcis `iCloud.` + appens bundle-id).
5. **Continue** → **Register**.

## 2. Slå iCloud og Push til på App ID'et

1. Stadig under **Identifiers**: skift filteret til **App IDs** og åbn `dk.woxen.recipes`.
2. Sæt flueben ved **iCloud** og vælg **Include CloudKit support** (ikke "compatible with Xcode 5").
3. Tryk **Edit** / **Configure** ud for iCloud, vælg containeren `iCloud.dk.woxen.recipes` og gem.
4. Sæt flueben ved **Push Notifications** (bruges til at give besked, når den anden telefon har ændret noget). Der skal ikke laves push-certifikat.
5. Tryk **Save** og bekræft.

Når App ID'ets funktioner ændres, bliver eksisterende provisioning-profiler ugyldige. TestFlight-workflowet laver selv en ny profil ved hvert build, så der skal ikke gøres mere.

## 3–5. Skemaet

Nemmest: opret posttyperne i hånden i CloudKit Console som beskrevet i `docs/GUIDE-FASE7.md`, trin 3, og spring til trin 6 herunder. Alternativt (management-token + workflow):

## 3. Opret et CloudKit management-token

1. Gå til [icloud.developer.apple.com](https://icloud.developer.apple.com) (CloudKit Console) og log ind med udviklerkontoen.
2. Klik på pilen ved dit navn øverst til højre (eller menu-ikonet ≡) → **Settings** → **Tokens**.
3. Under **Management Tokens**: tryk **+** / **Create Token**, giv det navnet `GitHub schema` og opret det.
4. Kopiér tokenet med det samme – det vises kun én gang.

Tokenet kan kun ændre skemaet (ikke læse jeres data), men behandl det som et kodeord.

## 4. Tilføj GitHub-secrets

På GitHub: repoet → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**:

| Navn | Værdi |
|---|---|
| `CLOUDKIT_MANAGEMENT_TOKEN` | Tokenet fra trin 3 |
| `APPLE_TEAM_ID` | Team-ID'et (10 tegn), se [developer.apple.com/account](https://developer.apple.com/account) → **Membership details** (står også i TestFlight-kørslens opsummering) |

## 5. Importér skemaet til Development

1. GitHub → **Actions** → **CloudKit schema** → **Run workflow**.
2. Lad **CloudKit container** stå på `iCloud.dk.woxen.recipes`. Sæt evt. flueben i **Kun validér** første gang for at tjekke skemaet uden at ændre noget.
3. Kør igen uden flueben for at importere. Jobbet skal blive grønt.

Skemaet ligger i `CloudKit/schema.ckdb` og beskriver posttyperne `Recipe` og `CookEvent`. Ændres felterne i appen, skal filen ændres tilsvarende, og trin 5–6 gentages.

## 6. Udrul skemaet til Production

1. Åbn [CloudKit Console](https://icloud.developer.apple.com) → **CloudKit Database** → vælg containeren `iCloud.dk.woxen.recipes`.
2. Kontrollér under **Schema → Record Types** (miljø: **Development**), at `Recipe` og `CookEvent` findes.
3. Tryk **Deploy Schema Changes…** (nederst i venstre side) og bekræft, at ændringerne sendes til **Production**.

Udrulning kan kun tilføje typer og felter, ikke slette dem – så tænk dig om, før felter omdøbes.

## 7. Byg en ny TestFlight-version

Kør TestFlight-workflowet som normalt, så buildet får de nye rettigheder (iCloud + Push) og den nye profil. Installer via TestFlight på begge telefoner.

---

## Sådan inviterer ejeren sin partner

1. Ejeren åbner appen → fanen **Deling**. Under **Status** skal der stå *iCloud: Forbundet*.
2. Tryk **Inviter til husstanden**. Apples delingsskærm vises.
3. Vælg fx **Beskeder** og send invitationen til partnerens telefonnummer/Apple-ID. (Delingen er privat: kun inviterede personer kan åbne linket, og de kan både læse og rette.)
4. Samme skærm bruges senere til at se, hvem der har adgang, eller til at stoppe delingen.

## Det skal partneren gøre

1. Installer appen via TestFlight. Hun er **intern tester**: ejeren tilføjer hende som bruger i App Store Connect med rollen **Developer** og derefter til den interne testgruppe (se `docs/GUIDE-FASE7.md`, trin 7).
2. Sørg for at være logget ind på iCloud på telefonen (Indstillinger → dit navn).
3. Tryk på invitationslinket i Beskeder. Telefonen spørger, om linket skal åbnes i **Opskrifter** – tryk **Åbn**.
4. Appen henter alle opskrifter. Under **Deling** står nu *Rolle: Deltager* og hvem der har delt.
5. Havde hun selv oprettet opskrifter, før hun accepterede, bliver de lagt ind i den fælles samling.

Vil hun stoppe med at dele: **Deling** → **Forlad husstanden**. Opskrifterne bliver på telefonen, men synkroniseres ikke længere med ejeren.

## Fejlfinding

- **"Ikke logget ind på iCloud"**: Log ind under Indstillinger → dit navn, og åbn appen igen.
- **Intet synkroniseres efter et nyt build**: Tjek at skemaet er udrullet til Production (trin 6).
- **Invitationen åbner ikke appen**: Tjek at App ID'et har iCloud med CloudKit og den rigtige container (trin 2), og at buildet er lavet efter ændringen.
- **Log ud af iCloud**: Appen stopper synkroniseringen og glemmer delingen, men opskrifterne på telefonen bevares. Sletninger, der ikke nåede at blive sendt, huskes til man logger ind igen.
- **Partneren har logget ud af iCloud (eller skiftet Apple-ID)**: Hun skal logge ind igen og derefter **åbne invitationslinket igen** (fx i Beskeder) for at komme tilbage i husstanden. Ejeren behøver ikke sende en ny invitation, medmindre delingen er stoppet.
- **Skiftet til et andet Apple-ID**: Appen sender ikke af sig selv telefonens opskrifter til den nye konto. Under **Deling** står "Ny iCloud-konto" med knappen **Send opskrifterne til denne iCloud-konto**, hvis man ønsker det.
- **"Ikke sendt: N poster"**: iCloud har afvist nogle ændringer (fx skema ikke udrullet, fuld iCloud-lagerplads eller manglende rettighed). Fejlteksten står under **Synkroniser nu**. Ret årsagen; posterne prøves igen ved næste åbning eller med **Synkroniser nu**.
- Brug **Synkroniser nu** under **Deling** for at hente ændringer med det samme.

## Første deling: `cloudkit.share` i skemaet

Production-skemaet kan ikke få nye record types fra appen, og `cloudkit.share` kan ikke oprettes i hånden i CloudKit Console. Første gang skal det derfor ske sådan:

1. Sæt `CLOUDKIT_ENVIRONMENT: Development` i `project.yml`, og push. Det giver et nyt TestFlight-build, hvor Deling-fanen viser *iCloud-miljø: Udvikling (midlertidigt)*.
2. Installér buildet, og tryk **Inviter til husstanden** i Deling-fanen. Delingen oprettes i Development, og `cloudkit.share` oprettes automatisk. Delingsarket kan bare lukkes.
3. CloudKit Console → `iCloud.dk.woxen.recipes` → **Development** → **Deploy Schema Changes…** → **Production**.
4. Sæt `CLOUDKIT_ENVIRONMENT: Production` igen, og push. Installér det nye build, og del derefter rigtigt.

Hvert miljø har sin egen synkroniseringstilstand på telefonen (`Sync` og `Sync-Development`), så skiftet blander ikke tokens sammen. Data i Development er kun testdata.
