import SwiftData
import SwiftUI

/// Fanen "Forslag": 3–5 forslag til, hvad vi skal lave, med begrundelse.
///
/// Forslagene beregnes som et øjebliksbillede (første gang fanen vises, ved "Nye forslag",
/// når opskrifter tilføjes/slettes, og når appen åbnes på en ny dag), så en ret, man lige
/// har valgt med "Det laver vi", bliver stående med "Registreret" – også når man har
/// været inde i en opskrift og går tilbage.
struct SuggestionsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Query private var recipes: [Recipe]

    @State private var seed = UInt64.random(in: 0...UInt64.max)
    @State private var suggestions: [Suggestion] = []
    @State private var hasLoaded = false
    /// Dagen, forslagene sidst blev beregnet (ugedag og "dage siden" afhænger af den).
    @State private var computedDay: Date?
    @State private var cookedIDs: Set<UUID> = []
    @State private var cookedCount = 0
    @State private var showingNewRecipe = false

    private static let limit = 5

    /// Forslag, hvis opskrift stadig findes, parret med opskriften.
    private var visibleRows: [SuggestionRow] {
        let live = recipes.filter { !$0.isDeletedOrDetached }
        let byID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return suggestions.compactMap { suggestion in
            guard let recipe = byID[suggestion.recipeID] else { return nil }
            return SuggestionRow(suggestion: suggestion, recipe: recipe)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if recipes.isEmpty {
                    noRecipesState
                } else if !hasLoaded {
                    Color.clear
                } else if visibleRows.isEmpty {
                    nothingEligibleState
                } else {
                    suggestionList
                }
            }
            .navigationTitle("Forslag")
            .navigationDestination(for: Recipe.self) { recipe in
                RecipeDetailView(recipe: recipe)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newSuggestions()
                    } label: {
                        Label("Nye forslag", systemImage: "arrow.clockwise")
                    }
                    .disabled(recipes.isEmpty)
                }
            }
            .sheet(isPresented: $showingNewRecipe) {
                NavigationStack {
                    RecipeEditView(recipe: nil)
                }
            }
            .onAppear {
                // Kun første gang – ellers nulstilles "Registreret", når man går tilbage fra en opskrift.
                if !hasLoaded {
                    refresh()
                }
            }
            .onChange(of: Set(recipes.map(\.id))) {
                refresh()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, hasLoaded else { return }
                if let computedDay, Calendar.current.isDate(computedDay, inSameDayAs: .now) {
                    return
                }
                refresh()
            }
            .sensoryFeedback(.success, trigger: cookedCount)
        }
    }

    // MARK: - Indhold

    private var suggestionList: some View {
        List {
            ForEach(visibleRows) { row in
                Section {
                    NavigationLink(value: row.recipe) {
                        SuggestionRowView(recipe: row.recipe, reasons: row.suggestion.reasons)
                    }
                    cookButton(for: row.recipe)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .listStyle(.insetGrouped)
    }

    private func cookButton(for recipe: Recipe) -> some View {
        let isCooked = cookedIDs.contains(recipe.id)
        return Button {
            cook(recipe)
        } label: {
            Label(
                isCooked ? "Registreret" : "Det laver vi",
                systemImage: isCooked ? "checkmark.circle.fill" : "frying.pan"
            )
            .contentTransition(.symbolEffect(.replace))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(isCooked)
        .accessibilityHint(isCooked ? "" : "Registrerer \(recipe.title) som lavet i dag")
    }

    private var noRecipesState: some View {
        ContentUnavailableView {
            Label("Ingen forslag endnu", systemImage: "lightbulb")
        } description: {
            Text("Tilføj opskrifter for at få forslag.")
        } actions: {
            Button("Ny opskrift") { showingNewRecipe = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var nothingEligibleState: some View {
        ContentUnavailableView {
            Label("Ingen forslag lige nu", systemImage: "checkmark.circle")
        } description: {
            Text("I har lavet alle opskrifterne inden for den sidste uge. Tilføj en ny opskrift, eller kig forbi igen om et par dage.")
        } actions: {
            Button("Ny opskrift") { showingNewRecipe = true }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Handlinger

    private func newSuggestions() {
        seed = UInt64.random(in: 0...UInt64.max)
        withAnimation(reduceMotion ? nil : .smooth) {
            refresh()
        }
    }

    private func refresh() {
        let inputs = recipes.filter { !$0.isDeletedOrDetached }.map { recipe in
            SuggestionInput(
                id: recipe.id,
                title: recipe.title,
                tags: recipe.tags,
                totalMinutes: recipe.totalMinutes,
                isFavorite: recipe.isFavorite,
                createdAt: recipe.createdAt,
                cookDates: recipe.cookEvents.map(\.date)
            )
        }
        suggestions = SuggestionEngine.suggestions(
            for: inputs,
            now: .now,
            calendar: .current,
            limit: Self.limit,
            seed: seed
        )
        cookedIDs = []
        hasLoaded = true
        computedDay = Calendar.current.startOfDay(for: .now)
    }

    /// Samme som "Lavet i dag" i RecipeDetailView.
    private func cook(_ recipe: Recipe) {
        let event = CookEvent(date: .now)
        context.insert(event)
        event.recipe = recipe
        SyncService.shared.didSave(cookEvent: event)
        withAnimation(reduceMotion ? nil : .snappy) {
            _ = cookedIDs.insert(recipe.id)
        }
        cookedCount += 1
    }
}

/// Et forslag parret med sin opskrift.
private struct SuggestionRow: Identifiable {
    let suggestion: Suggestion
    let recipe: Recipe
    var id: UUID { suggestion.recipeID }
}

#if DEBUG
#Preview {
    SuggestionsView()
        .modelContainer(SampleData.container)
}
#endif
