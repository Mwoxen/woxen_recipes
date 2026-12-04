# Woxen Opskrifter – plan

En meget simpel iOS-app til at gemme egne opskrifter, finde dem igen og få forslag til, hvad vi skal lave, ud fra hvad vi har lavet før. Alt gemmes lokalt på iPhonen.

## 1. Mål og afgrænsning

**Med i første version**
- Opret, rediger og slet opskrifter (titel, ingredienser, fremgangsmåde, tid, antal personer, tags, foto, noter)
- Liste over opskrifter med søgning (titel, ingredienser, tags) og filter på tags
- Detaljevisning, der er nem at læse, mens man laver mad
- Knap: "Lavet i dag", som logger, hvornår en ret er lavet
- Forslag til aftensmad ud fra historikken

**Ikke med (bevidst)**
- Login, server eller cloud-backend
- Indkøbsliste, madplan og import fra websider (kan komme senere)

## 2. Teknologi

| Område | Valg | Hvorfor |
|---|---|---|
| Sprog / UI | Swift + SwiftUI | Moderne, lidt kode, standard hos Apple |
| Lagring | SwiftData (lokal SQLite-database på telefonen) | Indbygget, ingen tredjepartsbiblioteker |
| Fotos | `PhotosPicker`, gemt som komprimeret billede med `externalStorage` | Holder databasen lille |
| Søgning | Filtrering i hukommelsen på titel, ingredienser og tags | Rigeligt hurtigt til nogle hundrede opskrifter |
| Forslag | Egen pointmodel på telefonen (se afsnit 5) | Virker offline, ingen data forlader telefonen |
| Minimum iOS | iOS 17 | Krav for SwiftData |
| Tredjepartsbiblioteker | Ingen | Simpelt at vedligeholde |

## 3. Datamodel

```
Recipe
  id, title, summary
  servings, prepMinutes, cookMinutes
  ingredients: [Ingredient]     (amount, unit, name, sortOrder)
  steps: [Step]                 (text, sortOrder)
  tags: [Tag]                   (fx "Pasta", "Vegetar", "Hverdag", "Weekend")
  photo: Data?                  (externalStorage)
  notes, isFavorite, rating (1–5)
  createdAt, updatedAt
  cookEvents: [CookEvent]

CookEvent                       (én række hver gang retten er lavet)
  date, rating?, note?
  recipe: Recipe

Tag
  name
  recipes: [Recipe]
```

`CookEvent` er grundlaget for forslagene: hvor tit og hvor længe siden hver ret er lavet.

## 4. Skærme

Tre faner nederst:

1. **Opskrifter**
   - Liste med foto, titel, tid og tags
   - Søgefelt øverst og tag-filter (vandret række af chips)
   - Sortering: navn, senest lavet, oftest lavet
   - "+" opretter ny opskrift
2. **Forslag**
   - 3–5 forslag til i dag, hver med en kort begrundelse ("Ikke lavet i 6 uger – I plejer at lave den hver måned")
   - Knap "Nye forslag" og knap "Det laver vi" (logger `CookEvent`)
3. **Historik**
   - Hvad har vi lavet, dag for dag

**Opskriftsdetalje**: foto, ingredienser, trin, noter, "Lavet i dag", skærmen holdes tændt mens den vises.
**Rediger opskrift**: én formular; ingredienser og trin kan tilføjes, slettes og flyttes.

## 5. Forslagsmotoren

Hver opskrift får en score; de højeste vises. Alt beregnes på telefonen.

| Faktor | Effekt |
|---|---|
| Dage siden sidst lavet, holdt op mod hvor tit den normalt laves | Retter, der er "overmodne", stiger |
| Favorit / høj vurdering | Løfter scoren |
| Variation: samme tag som de sidste 2–3 dage | Sænker scoren (ikke pasta tre dage i træk) |
| Ugedag: hverdag vs. weekend (fra tags eller tid) | Hurtige retter på hverdage, længere i weekenden |
| Lavet inden for de sidste 7 dage | Udelukkes |
| Aldrig lavet | Lille bonus en gang imellem, så nye opskrifter bliver prøvet |
| Lidt tilfældighed | Så "Nye forslag" giver noget andet |

Hver faktor giver en tekst, så forslaget kan forklare sig selv. Logikken ligger i en ren Swift-type (`SuggestionEngine`) uden UI, så den kan enhedstestes.

Senere mulighed: "Ligner noget du kan lide" via fælles ingredienser/tags, eller Apples on-device sprogmodel (kræver iOS 26 og nyere iPhone).

## 6. Projektstruktur

```
WoxenRecipes/
  App/            WoxenRecipesApp.swift (ModelContainer)
  Models/         Recipe, Ingredient, Step, Tag, CookEvent
  Views/
    Recipes/      RecipeListView, RecipeRowView, RecipeDetailView, RecipeEditView
    Suggestions/  SuggestionsView
    History/      HistoryView
  Logic/          SuggestionEngine, RecipeSearch
  Resources/      Assets, eksempelopskrifter til preview
WoxenRecipesTests/
  SuggestionEngineTests, RecipeSearchTests
```

## 7. Faser

| Fase | Indhold | Færdig når |
|---|---|---|
| 0 | Xcode-projekt, git, mappestruktur | App starter i simulator |
| 1 | Datamodel, opret/rediger/slet, liste, detalje | Vi kan gemme og læse en opskrift |
| 2 | Søgning, tags, filter, foto, favorit | Vi kan finde en opskrift på sekunder |
| 3 | "Lavet i dag", historik | Historikken fyldes op |
| 4 | Forslagsmotor + tests + Forslag-fanen | Fornuftige forslag med begrundelse |
| 5 | Backup: eksport/import af alle opskrifter som JSON-fil (Filer/AirDrop) | Data kan flyttes til ny telefon |
| 6 | Pynt: skalering af portioner, app-ikon, mørk tilstand | Klar til daglig brug |
| 7 | Installation på begge telefoner | Appen kører hos os begge |

## 8. Byg og installation

- Kræver en Mac med Xcode (iOS-apps kan ikke bygges på Windows/Linux).
- Gratis Apple-ID: appen kan installeres via kabel, men skal geninstalleres hver 7. dag.
- Betalt Apple Developer-konto (99 USD/år): TestFlight til begge telefoner, holder i 90 dage pr. build.

## 9. Risici

| Risiko | Håndtering |
|---|---|
| Lokal lagring = ingen automatisk backup ud over iPhone-backup | JSON-eksport i fase 5 |
| To telefoner har hver sine data | Afklares (se åbne spørgsmål) |
| Forslag er dårlige i starten, fordi der ikke er historik | Favoritter og "aldrig lavet"-bonus bærer de første uger |

## 10. Åbne spørgsmål

Stilles i chatten.
