import SwiftData
import SwiftUI

/// Opretter en ny opskrift (`recipe == nil`) eller redigerer en eksisterende.
/// Ændringer gemmes først, når man trykker "Gem".
struct RecipeEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let recipe: Recipe?

    @State private var title: String
    @State private var servings: Int
    @State private var totalMinutes: Int
    @State private var ingredients: String
    @State private var steps: String
    @State private var tagsText: String
    @State private var notes: String

    init(recipe: Recipe?) {
        self.recipe = recipe
        _title = State(initialValue: recipe?.title ?? "")
        _servings = State(initialValue: recipe?.servings ?? 4)
        _totalMinutes = State(initialValue: recipe?.totalMinutes ?? 30)
        _ingredients = State(initialValue: recipe?.ingredients ?? "")
        _steps = State(initialValue: recipe?.steps ?? "")
        _tagsText = State(initialValue: recipe?.tags.joined(separator: ", ") ?? "")
        _notes = State(initialValue: recipe?.notes ?? "")
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Form {
            Section {
                TextField("Titel", text: $title)
                    .font(.headline)
            }

            Section {
                Stepper("Personer: \(servings)", value: $servings, in: 1...20)
                Stepper("Tid: \(totalMinutes) min", value: $totalMinutes, in: 5...600, step: 5)
            }

            Section {
                TextEditor(text: $ingredients)
                    .frame(minHeight: 140)
            } header: {
                Text("Ingredienser")
            } footer: {
                Text("Én ingrediens pr. linje, fx \"400 g hakket oksekød\".")
            }

            Section {
                TextEditor(text: $steps)
                    .frame(minHeight: 180)
            } header: {
                Text("Fremgangsmåde")
            } footer: {
                Text("Ét trin pr. linje.")
            }

            Section {
                TextField("fx Pasta, Hverdag", text: $tagsText)
                    .textInputAutocapitalization(.words)
            } header: {
                Text("Tags")
            } footer: {
                Text("Adskil med komma.")
            }

            Section("Noter") {
                TextEditor(text: $notes)
                    .frame(minHeight: 80)
            }
        }
        .navigationTitle(recipe == nil ? "Ny opskrift" : "Rediger")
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
                .disabled(trimmedTitle.isEmpty)
            }
        }
    }

    private func save() {
        let target: Recipe
        if let recipe {
            target = recipe
        } else {
            target = Recipe()
            context.insert(target)
        }
        target.title = trimmedTitle
        target.servings = servings
        target.totalMinutes = totalMinutes
        target.ingredients = ingredients
        target.steps = steps
        target.tags = Recipe.parseTags(tagsText)
        target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        target.modifiedAt = .now
        SyncService.shared.didSave(recipe: target)
    }
}
