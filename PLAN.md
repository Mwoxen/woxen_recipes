# Woxen Opskrifter – plan

En meget simpel iOS-app til at gemme egne opskrifter, finde dem igen og få forslag til, hvad vi skal lave, ud fra hvad vi har lavet før. Data ligger lokalt på hver iPhone og synkroniseres mellem vores to telefoner via iCloud.

## 1. Beslutninger

| Spørgsmål | Beslutning |
|---|---|
| Deling | Vi ser de samme opskrifter; synkronisering via iCloud mellem to forskellige Apple-ID'er |
| Bygning | Ingen Mac: appen bygges på GitHub Actions' macOS-runners (gratis, fordi repoet er offentligt) |
| Distribution | Betalt Apple Developer-konto → TestFlight til begge telefoner |
| Fotos | Ikke i første omgang |
| Forslag | Egen pointmodel på telefonen |

## 2. Afgrænsning

**Med**
- Opret, rediger og slet opskrifter (titel, personer, tid, ingredienser, fremgangsmåde, tags, noter, favorit)
- Liste med søgning (titel, ingredienser, tags) og tag-filter
- Detaljevisning, hvor skærmen holdes tændt, mens man laver mad
- "Lavet i dag", historik og forslag
- Synkronisering mellem vores to telefoner

**Ikke med (bevidst)**
- Fotos, indkøbsliste, madplan, import fra websider

## 3. Teknologi

| Område | Valg | Hvorfor |
|---|---|---|
| Sprog / UI | Swift + SwiftUI | Standard hos Apple, lidt kode |
| Lokal lagring | SwiftData | Indbygget, ingen tredjepartsbiblioteker |
| Synkronisering | CloudKit via `CKSyncEngine` + deling af en "zone" med `CKShare` | Se afsnit 6 |
| Projektfil | XcodeGen (`project.yml`) – Xcode-projektet genereres på runneren | Ingen Mac nødvendig for at vedligeholde projektet |
| Byg | GitHub Actions `macos-15` | Bygger ved hvert push |
| Minimum iOS | iOS 17 | Krav for SwiftData og `CKSyncEngine` |

## 4. Datamodel

Gjort så enkel som muligt: ingredienser og trin er tekst med én linje pr. ingrediens/trin, og tags er en liste af tekster.

```
Recipe
  id (UUID), title, servings, totalMinutes
  ingredients   (tekst, én pr. linje)
  steps         (tekst, ét pr. linje)
  tags          ([String])
  notes, isFavorite
  createdAt, modifiedAt
  cookEvents: [CookEvent]

CookEvent       (én række hver gang retten er lavet)
  id (UUID), date, modifiedAt
  recipe: Recipe
```

`id` og `modifiedAt` er med fra start, så synkroniseringen kan tilføjes uden at ændre modellen.

## 5. Skærme

Tre faner nederst (fanerne kommer i fase 3; fase 1 har kun Opskrifter):

1. **Opskrifter** – liste, søgning, tag-filter, "+" for ny opskrift
2. **Forslag** – 3–5 forslag med begrundelse, "Nye forslag", "Det laver vi"
3. **Historik** – hvad vi har lavet, dag for dag

**Opskriftsdetalje**: info, ingredienser, nummererede trin, noter, "Lavet i dag", favorit, rediger.
**Rediger**: én formular; "Annuller" kasserer ændringer.

## 6. Synkronisering via iCloud

**Hvordan det virker**
- Alle opskrifter ligger i én CloudKit-zone ("Opskrifter") i ejerens private iCloud-database.
- Ejeren deler hele zonen med sin hustru via en invitation (iMessage/link). Hun accepterer og får adgang til samme zone i sin "delte" database.
- `CKSyncEngine` sørger for at sende lokale ændringer op og hente andres ned. Appen virker uden net; ændringer sendes, når der er forbindelse.
- Konflikt: den nyeste ændring vinder (`modifiedAt`).

**Hvorfor ikke SwiftData's indbyggede iCloud-sync**
- Den kan kun synkronisere inden for ét Apple-ID, ikke mellem to personer.

**Hvorfor ikke Core Data's iCloud-deling**
- Den kan dele, men CloudKit-skemaet skal oprettes ved at køre en udviklerversion af appen på en telefon, og det kræver i praksis en Mac.
- Med `CKSyncEngine` definerer vi selv skemaet i en fil, som importeres med `cktool` fra GitHub-runneren og derefter udrulles til produktion i CloudKit Console (web).

## 7. Faser

| Fase | Indhold | Status |
|---|---|---|
| 0 | XcodeGen-projekt, GitHub Actions-build | ✅ Bygger og tester i CI |
| 1 | Datamodel, opret/rediger/slet, liste, detalje, søgning, tags | ✅ |
| 2 | Signering og TestFlight fra GitHub Actions | ✅ Workflow klar – kræver engangsopsætning (docs/TESTFLIGHT.md) |
| 3 | Faner, "Lavet i dag", historik, sortering | ✅ |
| 4 | iCloud-sync og deling | ✅ Kode klar – kræver CloudKit-opsætning (docs/ICLOUD.md) og test på to telefoner |
| 5 | Forslagsmotor med tests | ✅ |
| 6 | Pynt: app-ikon, skalering af portioner | ✅ |
| 7 | På telefonerne: TestFlight-opsætning, CloudKit-skema, invitation, test af sync | ⏳ Kræver dig |

TestFlight (fase 2) rykkes frem, så vi kan prøve appen på telefonen tidligt.

## 8. Byg og installation uden Mac

1. Ved hvert push bygger GitHub Actions appen til simulatoren og fanger kompileringsfejl.
2. Fase 2 tilføjer et workflow, der signerer, arkiverer og uploader til TestFlight. Det kræver engangsopsætning:
   - **App ID** `dk.woxen.recipes` med iCloud (CloudKit) slået til, og iCloud-container `iCloud.dk.woxen.recipes`
   - **Apple Distribution-certifikat** (laves med `openssl` på Windows/Linux, uden Mac) og en **App Store-provisioning profile**
   - **App Store Connect API-nøgle** til upload
   - **App i App Store Connect** + TestFlight-gruppe med os begge
   - Alt gemmes som GitHub Secrets, aldrig i koden

## 9. Risici

| Risiko | Håndtering |
|---|---|
| Kan ikke køre appen før TestFlight er sat op | TestFlight rykket frem til fase 2 |
| Kompileringsfejl ses først på runneren | Små skridt, build ved hvert push |
| CloudKit-skema skal udrulles manuelt til produktion | Ét klik i CloudKit Console; beskrives trin for trin |
| Repoet er offentligt | Ingen hemmeligheder eller opskriftsdata i repoet – kun kode |
| Synkroniseringsfejl kan give tabte ændringer | Sync isoleret i én komponent; "nyeste vinder"; manuel test på begge telefoner |
