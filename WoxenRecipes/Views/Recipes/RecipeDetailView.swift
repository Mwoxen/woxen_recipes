import SwiftData
import SwiftUI
import UIKit

struct RecipeDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var recipe: Recipe
    @State private var showingEdit = false
    @State private var justCooked = false

    var body: some View {
        List {
            Section {
                LabeledContent("Personer", value: "\(recipe.servings)")
                LabeledContent("Tid", value: "\(recipe.totalMinutes) min")
                if !recipe.tags.isEmpty {
                    LabeledContent("Tags", value: recipe.tags.joined(separator: ", "))
                }
                LabeledContent("Sidst lavet", value: lastCookedText)
            }

            if !recipe.ingredientLines.isEmpty {
                Section("Ingredienser") {
                    ForEach(Array(recipe.ingredientLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                    }
                }
            }

            if !recipe.stepLines.isEmpty {
                Section("Fremgangsmåde") {
                    ForEach(Array(recipe.stepLines.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1).")
                                .bold()
                                .monospacedDigit()
                            Text(step)
                        }
                    }
                }
            }

            if !recipe.notes.isEmpty {
                Section("Noter") {
                    Text(recipe.notes)
                }
            }

            Section {
                Button {
                    markCookedToday()
                } label: {
                    Label(justCooked ? "Registreret" : "Lavet i dag", systemImage: justCooked ? "checkmark.circle.fill" : "frying.pan")
                }
                .disabled(justCooked)
            } footer: {
                Text("Bruges til historik og forslag.")
            }
        }
        .navigationTitle(recipe.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    recipe.isFavorite.toggle()
                    recipe.modifiedAt = .now
                    SyncService.shared.didSave(recipe: recipe)
                } label: {
                    Label("Favorit", systemImage: recipe.isFavorite ? "star.fill" : "star")
                }
                Button("Rediger") { showingEdit = true }
            }
        }
        .sheet(isPresented: $showingEdit) {
            NavigationStack {
                RecipeEditView(recipe: recipe)
            }
        }
        // Skærmen slukker ikke, mens man laver mad.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var lastCookedText: String {
        guard let date = recipe.lastCooked else { return "Aldrig" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func markCookedToday() {
        let event = CookEvent(date: .now)
        context.insert(event)
        event.recipe = recipe
        SyncService.shared.didSave(cookEvent: event)
        justCooked = true
    }
}
