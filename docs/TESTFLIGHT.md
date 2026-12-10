# TestFlight – sådan virker buildet

Opsætningen trin for trin står i **`docs/GUIDE-FASE7.md`**. Her er baggrunden.

## Automatisk signering
Workflowet `.github/workflows/testflight.yml` bruger kun en App Store Connect API-nøgle (rolle **Admin**). Ved hver kørsel gør `ci/asc_signing.py`:

1. Sikrer at App ID'et `dk.woxen.recipes` findes med **iCloud (CloudKit)** og **Push Notifications** (opretter dem, hvis de mangler).
2. Laver en ny privat nøgle på runneren og et **Apple Distribution**-certifikat via API'et.
3. Laver en **App Store**-provisioning profile til certifikatet.
4. Bygger, signerer og uploader appen til App Store Connect (TestFlight).
5. Sletter profilen og tilbagekalder certifikatet igen – også hvis buildet fejler.

Derfor er der ingen certifikater, `.p12`-filer eller profiler at holde styr på eller forny. At tilbagekalde et distributionscertifikat påvirker ikke builds, der allerede er uploadet.

Apples API kan ikke oprette iCloud-containere eller knytte dem til et App ID. Det gøres én gang i hånden (guiden, trin 1). Workflowet stopper med en tydelig fejl, hvis containeren mangler i profilen.

## Secrets
| Navn | Indhold |
|---|---|
| `ASC_KEY_ID` | API-nøglens Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_PRIVATE_KEY` | teksten fra `AuthKey_XXXX.p8` (base64 af filen virker også) |

`APPLE_TEAM_ID` og `CLOUDKIT_MANAGEMENT_TOKEN` bruges kun af CloudKit-skemaworkflowet (`docs/ICLOUD.md`). Team ID'et står også i TestFlight-kørslens opsummering.

## Versionsnumre
- Build-nummer: `<kørselsnummer>.<forsøg>` – tælles automatisk op.
- Versionsnummer: `MARKETING_VERSION` i `project.yml`. Et tag `v*` starter også workflowet, men ændrer ikke versionsnummeret.
- Workflowet starter også automatisk ved hvert push til udviklingsgrenen, der ændrer app-koden (`WoxenRecipes/`, `project.yml`, `ci/`). Ændringer i dokumentation giver ikke et nyt build.

## Fejlfinding
| Fejl | Løsning |
|---|---|
| *Missing repository secret* | En af de tre secrets mangler eller er stavet forkert. |
| *App Store Connect afviste API-nøglen* | Nøglen skal have rollen **Admin**, og `ASC_PRIVATE_KEY` skal være hele `.p8`-teksten. |
| *Apple tillader ikke flere distributionscertifikater* | Tilbagekald et ubrugt *Apple Distribution*-certifikat under Certificates på developer.apple.com. |
| *iCloud-containeren ... er ikke knyttet til App ID'et* | Guidens trin 1.3. |
| Upload-fejl om SDK/Xcode-version | Angiv en nyere version i feltet *Xcode version*, eller skift `runs-on` til et nyere macOS-image. |
| Appen findes ikke i App Store Connect | Opret den (guidens trin 2.1) – upload kræver, at appen findes. |

## Sikkerhed
- API-nøglen ligger kun som GitHub Secret. Bliver den lækket: tilbagekald den under **Users and Access → Integrations** og lav en ny.
- Byggeloggene uploades kun ved fejl og er offentlige (repoet er offentligt). De indeholder Team ID og profilnavn, men ingen nøgler.
