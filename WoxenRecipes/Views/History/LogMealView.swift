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
        recipes
            .filter { !$0.isDeletedOrDetached }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var selectedRecipe: Recipe? {
        guard let selectedRecipeID else { return nil }
        return recipes.first { !$0.isDeletedOrDetached && $0.id == selectedRecipeID }
    }

    /// I dag: nu. En tidligere dag: kl. 18 lokal tid, så måltidet ligger som aftensmad
    /// på den rigtige dag (og ikke på det klokkeslæt, datovælgeren tilfældigvis har).
    private var eventDate: Date {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return .now
        }
        return calendar.date(bySettingHour: 18, minute: 0, second: 0, of: date) ?? date
    }

    var body: some View {
        Group {
            if recipes.isEmpty {
                ContentUnavailableView {
                    Label("Ingen opskrifter", systemImage: "fork.knife")
                } description: {
                    Text("Opret en opskrift under Opskrifter først.")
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
        let event = CookEvent(date: eventDate)
        context.insert(event)
        event.recipe = recipe
        SyncService.shared.didSave(cookEvent: event)
        onSave()
    }
}
