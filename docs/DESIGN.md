# Designregler – Woxen Opskrifter

Bygger på Apples designprincipper (apple-design) og ui-ux-pro-max' prioriterede regelsæt, oversat til native SwiftUI. Alle skærme skal følge dem.

## 1. Formål og enkelhed
- Kernen er: **find en opskrift → lav den**. Alt andet er sekundært og ligger ét niveau dybere.
- Hver skærm svarer på: Hvor er jeg? Hvor kan jeg gå hen? Hvordan kommer jeg tilbage?
- Brug systemkomponenter (`NavigationStack`, `List`, `Form`, `TabView`, `ContentUnavailableView`, sheets). Ingen egne kopier af noget, iOS allerede har.
- Max 4 faner med konkrete navne: Opskrifter, Forslag, Historik, Deling.

## 2. Tilgængelighed (kritisk)
- Kun Dynamic Type-tekststile (`.largeTitle`, `.title2`, `.headline`, `.body`, `.subheadline`, `.footnote`, `.caption`) – aldrig faste punktstørrelser. Brødtekst er `.body`.
- Ingen faste højder på tekstbeholdere; layout skal tåle de største tilgængelighedsstørrelser (lad tekst ombryde, brug `ViewThatFits` hvor en række kan blive for bred).
- Alle ikon-knapper har en `Label` med tekst (vises som accessibility-label). Rækker samles med `.accessibilityElement(children: .combine)`, når de læses som én ting.
- Kontrast mindst 4.5:1 for tekst. Information må aldrig kun bære i farve (fx favorit = stjerne-ikon + label, ikke bare farve).
- Respektér Reduce Motion (`@Environment(\.accessibilityReduceMotion)`): erstat bevægelse med en blød cross-fade.

## 3. Berøring og feedback
- Trykflader mindst 44×44 pt og mindst 8 pt imellem.
- Systemknapper giver selv øjeblikkelig feedback ved tryk – brug dem frem for `onTapGesture`.
- Haptik kun ved meningsfulde øjeblikke, samtidig med den visuelle ændring (`.sensoryFeedback`):
  - `.success` når en ret registreres som lavet ("Lavet i dag", "Det laver vi")
  - `.selection` ved favorit og tag-filter
  - Intet andet.
- Fire slags feedback: status (sync-status), fuldført (knap skifter til "Registreret"), advarsel, fejl – fejl vises ved feltet/handlingen, ikke i en generel alert.

## 4. Bevægelse
- Brug SwiftUI's springs: `.smooth` (kritisk dæmpet, ingen overshoot) som standard; `.snappy` for små tilstandsskift (filter, favorit). Ingen bounce på ting, der ikke er kastet med en gestus.
- Aldrig faste varigheder eller `easeInOut` til UI-tilstande; aldrig blokér input under en animation.
- Rumlig konsistens: detaljer skubbes ind (push) og går tilbage samme vej; oprettelse/redigering er et sheet nedefra og lukkes nedad.
- SF Symbol-skift animeres med `.contentTransition(.symbolEffect(.replace))`.

## 5. Typografi og farve
- Systemfonten (SF Pro). Overskrifter må bruge `.fontDesign(.rounded)` for et varmt, hjemligt udtryk; brødtekst forbliver standard.
- Hierarki med vægt + størrelse: titel `.headline`/`.semibold`, metadata `.subheadline` i `.secondary`.
- Kun semantiske farver: `.primary`, `.secondary`, `.tint`, `Color(.systemBackground)`, `Color(.secondarySystemGroupedBackground)`. Ingen rå hex i views.
- Én accentfarve: varm terrakotta (`AccentColor` i asset-kataloget, med lysere variant i mørk tilstand).
- Rød bruges **kun** til destruktive handlinger og fejl – aldrig til fremhævning.
- Alt skal se rigtigt ud i både lys og mørk tilstand.

## 6. Formularer
- Synlige etiketter (sektionsoverskrifter) – placeholder er aldrig eneste etiket.
- Hjælpetekst i sektionsfoden (fx "Én ingrediens pr. linje").
- Validering inline: "Gem" er deaktiveret, indtil titlen er udfyldt.
- Tilgivelse: har et sheet ændringer, kan det ikke swipes væk, og "Annuller" spørger "Kassér ændringer?". Sletning af en opskrift (påvirker begge telefoner) bekræftes med `confirmationDialog`; andre handlinger kræver ingen bekræftelse.

## 7. Materialer og dybde
- Brug systemets gennemsigtige navigations- og fanebjælker (standard) – indhold scroller under dem.
- Ingen egne skygger eller kanter; gruppering sker med `List`-sektioner (`.insetGrouped`).

## 8. Madlavningsvisning
- Skærmen holdes tændt.
- Ingredienser og trin i `.body` med god linjeafstand; trinnumre i `.headline` med `.monospacedDigit()` i accentfarve.
- De vigtigste handlinger ("Lavet i dag") er nemme at ramme med én hånd.

## Tjekliste før levering
- [ ] Største Dynamic Type-størrelse: intet klippes eller overlapper
- [ ] Mørk tilstand: alt læsbart
- [ ] VoiceOver: alle knapper har meningsfuld tekst
- [ ] Reduce Motion: ingen glidende bevægelser
- [ ] Ingen faste fontstørrelser, ingen rå farver, rød kun til destruktivt
- [ ] Tomme tilstande har en forklaring og en handling
