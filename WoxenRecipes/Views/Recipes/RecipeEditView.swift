import SwiftData
import SwiftUI

/// Opretter en ny opskrift (`recipe == nil`) eller redigerer en eksisterende.
/// Ændringer gemmes først, når man trykker "Gem".
struct RecipeEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// Alle opskrifter – bruges til at genbruge eksisterende stavemåde af tags.
    @Query(sort: \Recipe.title) private var allRecipes: [Recipe]

    let recipe: Recipe?

    /// Værdierne, da formularen blev åbnet. Bruges til at se, om noget er ændret.
    private let initial: Draft
    @State private var draft: Draft
    @State private var confirmingDiscard = false

    init(recipe: Recipe?) {
        self.recipe = recipe
        // En opskrift, der er slettet imens (fx fra den anden telefon), må ikke læses.
        let start: Draft
        if let recipe, !recipe.isDeletedOrDetached {
            start = Draft(recipe: recipe)
        } else {
            start = Draft()
        }
        initial = start
        _draft = State(initialValue: start)
    }

    private var trimmedTitle: String {
        draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasChanges: Bool {
        draft != initial
    }

    var body: some View {
        Form {
            Section {
                TextField("Titel", text: $draft.title)
                    .font(.headline)
            } header: {
                Text("Titel")
            }

            Section {
                Stepper("Personer: \(draft.servings)", value: $draft.servings, in: 1...50)
                Stepper("Tid: \(draft.totalMinutes) min", value: $draft.totalMinutes, in: 5...600, step: 5)
            } header: {
                Text("Portioner og tid")
            }

            Section {
                TextEditor(text: $draft.ingredients)
                    .frame(minHeight: 140)
            } header: {
                Text("Ingredienser")
            } footer: {
                Text("Én ingrediens pr. linje, fx \"400 g hakket oksekød\".")
            }

            Section {
                TextEditor(text: $draft.steps)
                    .frame(minHeight: 180)
            } header: {
                Text("Fremgangsmåde")
            } footer: {
                Text("Ét trin pr. linje.")
            }

            Section {
                TextField("fx Pasta, Hverdag", text: $draft.tagsText)
                    .textInputAutocapitalization(.words)
            } header: {
                Text("Tags")
            } footer: {
                Text("Adskil med komma.")
            }

            Section("Noter") {
                TextEditor(text: $draft.notes)
                    .frame(minHeight: 80)
            }
        }
        .navigationTitle(recipe == nil ? "Ny opskrift" : "Rediger")
        .navigationBarTitleDisplayMode(.inline)
        // Med ændringer kan sheetet ikke trækkes ned; "Annuller" spørger i stedet.
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annuller") {
                    if hasChanges {
                        confirmingDiscard = true
                    } else {
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") {
                    save()
                    dismiss()
                }
                .disabled(trimmedTitle.isEmpty)
            }
        }
        .confirmationDialog("Kassér ændringer?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Kassér", role: .destructive) {
                dismiss()
            }
            Button("Fortsæt redigering", role: .cancel) {}
        }
    }

    // MARK: - Gem

    private func save() {
        if let recipe {
            // Uændret (eller slettet imens): rør ikke ved opskriften, så en nyere ændring
            // fra den anden telefon ikke overskrives ("nyeste vinder").
            guard !recipe.isDeletedOrDetached, hasChanges else { return }
            if apply(to: recipe) {
                recipe.modifiedAt = .now
                SyncService.shared.didSave(recipe: recipe)
            }
        } else {
            let newRecipe = Recipe()
            context.insert(newRecipe)
            _ = apply(to: newRecipe)
            SyncService.shared.didSave(recipe: newRecipe)
        }
    }

    /// Sætter kun de felter, der faktisk er ændret. Returnerer sand, hvis noget blev ændret.
    private func apply(to target: Recipe) -> Bool {
        var changed = false
        func assign<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Recipe, Value>, _ value: Value) {
            guard target[keyPath: keyPath] != value else { return }
            target[keyPath: keyPath] = value
            changed = true
        }
        assign(\.title, trimmedTitle)
        assign(\.servings, draft.servings)
        assign(\.totalMinutes, draft.totalMinutes)
        assign(\.ingredients, draft.ingredients)
        assign(\.steps, draft.steps)
        assign(\.tags, enteredTags(excluding: target))
        assign(\.notes, draft.notes.trimmingCharacters(in: .whitespacesAndNewlines))
        return changed
    }

    /// De indtastede tags, hvor hvert tag får samme stavemåde som et eksisterende tag
    /// på en anden opskrift, hvis de kun adskiller sig i store/små bogstaver.
    private func enteredTags(excluding target: Recipe) -> [String] {
        let ownID = target.id
        let existing = allRecipes
            .filter { !$0.isDeletedOrDetached && $0.id != ownID }
            .flatMap(\.tags)
        return Recipe.canonicalTags(Recipe.parseTags(draft.tagsText), existing: existing)
    }
}

/// Formularens værdier. `Equatable`, så vi kan se, om noget er ændret.
private struct Draft: Equatable {
    var title = ""
    var servings = 4
    var totalMinutes = 30
    var ingredients = ""
    var steps = ""
    var tagsText = ""
    var notes = ""

    init() {}

    init(recipe: Recipe) {
        title = recipe.title
        servings = recipe.servings
        totalMinutes = recipe.totalMinutes
        ingredients = recipe.ingredients
        steps = recipe.steps
        tagsText = recipe.tags.joined(separator: ", ")
        notes = recipe.notes
    }
}
