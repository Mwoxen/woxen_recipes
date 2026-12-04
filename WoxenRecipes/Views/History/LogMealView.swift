import SwiftData
import SwiftUI

/// Registrér et måltid bagefter, fx hvis vi glemte at trykke "Lavet i dag" i går.
struct LogMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Recipe.title) private var recipes: [Recipe]

    /// Kaldes efter et måltid er gemt (bruges til haptisk feedback i historikken).
    var onSave: () -> Void = {}

    @State private var selectedRecipeID: UUID?
    @State private var date = Date.now

    private var sortedRecipes: [Recipe] {
        recipes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var selectedRecipe: Recipe? {
        guard let selectedRecipeID else { return nil }
        return recipes.first { $0.id == selectedRecipeID }
    }

    var body: some View {
        Group {
            if recipes.isEmpty {
                ContentUnavailableView {
                    Label("Ingen opskrifter", systemImage: "fork.knife")
                } description: {
                    Text("Opret en opskrift under Opskrifter først.")
                } actions: {
                    Button("Luk") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                form
            }
        }
        .navigationTitle("Registrér måltid")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annuller") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") {
                    save()
                    dismiss()
                }
                .disabled(selectedRecipe == nil)
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                Picker("Ret", selection: $selectedRecipeID) {
                    Text("Vælg").tag(UUID?.none)
                    ForEach(sortedRecipes) { recipe in
                        Text(recipe.title).tag(UUID?.some(recipe.id))
                    }
                }
                .pickerStyle(.navigationLink)
            } header: {
                Text("Hvad lavede I?")
            }

            Section {
                DatePicker("Dato", selection: $date, in: ...Date.now, displayedComponents: .date)
            } header: {
                Text("Hvornår?")
            }
        }
    }

    private func save() {
        guard let recipe = selectedRecipe else { return }
        let event = CookEvent(date: date)
        context.insert(event)  // SYNC: create CookEvent
        event.recipe = recipe  // SYNC: link CookEvent to Recipe
        onSave()
    }
}
