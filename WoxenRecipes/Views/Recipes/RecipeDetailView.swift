import SwiftData
import SwiftUI

struct RecipeDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var recipe: Recipe
    @State private var showingEdit = false
    @State private var justCooked = false
    /// Valgt antal personer til skalering. Gemmes ikke; `nil` = opskriftens eget antal.
    @State private var chosenServings: Int?
    /// Sand mens denne visning holder skærmen tændt (så acquire/release altid parres).
    @State private var holdsIdleTimer = false

    private var displayedServings: Int {
        chosenServings ?? recipe.servings
    }

    private var isScaled: Bool {
        displayedServings != recipe.servings
    }

    private var scaleFactor: Double {
        guard recipe.servings > 0 else { return 1 }
        return Double(displayedServings) / Double(recipe.servings)
    }

    private var servingsBinding: Binding<Int> {
        Binding(
            get: { displayedServings },
            set: { newValue in
                withAnimation(reduceMotion ? nil : .snappy) {
                    chosenServings = newValue == recipe.servings ? nil : newValue
                }
            }
        )
    }

    var body: some View {
        // Opskriften kan være slettet, mens den står her (i en anden fane eller fra den
        // anden telefon). Så må dens felter ikke læses.
        if recipe.isDeletedOrDetached {
            ContentUnavailableView("Opskriften er slettet", systemImage: "trash")
        } else {
            detail
        }
    }

    private var detail: some View {
        List {
            Section {
                Stepper(value: servingsBinding, in: 1...50) {
                    HStack {
                        Text("Personer")
                        Spacer()
                        Text("\(displayedServings)")
                            .monospacedDigit()
                            .foregroundStyle(isScaled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .contentTransition(.numericText())
                    }
                }
                .accessibilityValue("\(displayedServings) personer")
                if isScaled {
                    Button("Nulstil til \(recipe.servings) personer") {
                        servingsBinding.wrappedValue = recipe.servings
                    }
                }
                LabeledContent("Tid", value: "\(recipe.totalMinutes) min")
                if !recipe.tags.isEmpty {
                    LabeledContent("Tags", value: recipe.tags.joined(separator: ", "))
                }
                LabeledContent("Sidst lavet", value: lastCookedText)
            }

            if !recipe.ingredientLines.isEmpty {
                Section {
                    ForEach(Array(recipe.ingredientLines.enumerated()), id: \.offset) { _, line in
                        Text(IngredientScaler.scale(line, by: scaleFactor))
                            .font(.body)
                    }
                } header: {
                    Text(isScaled ? "Ingredienser til \(displayedServings) personer" : "Ingredienser")
                        .fontDesign(.rounded)
                }
            }

            if !recipe.stepLines.isEmpty {
                Section {
                    ForEach(Array(recipe.stepLines.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1).")
                                .font(.headline)
                                .monospacedDigit()
                                .foregroundStyle(.tint)
                            Text(step)
                                .font(.body)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Fremgangsmåde")
                        .fontDesign(.rounded)
                } footer: {
                    if isScaled {
                        Text("Mængder i fremgangsmåden er ikke omregnet.")
                    }
                }
            }

            if !recipe.notes.isEmpty {
                Section {
                    Text(recipe.notes)
                } header: {
                    Text("Noter")
                        .fontDesign(.rounded)
                }
            }

            Section {
                Button {
                    markCookedToday()
                } label: {
                    Label(justCooked ? "Registreret" : "Lavet i dag", systemImage: justCooked ? "checkmark.circle.fill" : "frying.pan")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(justCooked)
                .sensoryFeedback(.success, trigger: justCooked)
            } footer: {
                Text("Bruges til historik og forslag.")
            }
        }
        .navigationTitle(recipe.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        recipe.isFavorite.toggle()
                        recipe.modifiedAt = .now
                    }
                    SyncService.shared.didSave(recipe: recipe)
                } label: {
                    Label(recipe.isFavorite ? "Fjern favorit" : "Gør til favorit", systemImage: recipe.isFavorite ? "star.fill" : "star")
                        .contentTransition(.symbolEffect(.replace))
                }
                .sensoryFeedback(.selection, trigger: recipe.isFavorite)
                Button("Rediger") { showingEdit = true }
            }
        }
        .sheet(isPresented: $showingEdit) {
            NavigationStack {
                RecipeEditView(recipe: recipe)
            }
        }
        .onChange(of: recipe.servings) {
            // Opskriften er redigeret: start forfra fra det nye antal personer.
            chosenServings = nil
        }
        // Skærmen slukker ikke, mens man laver mad. Slippes også, hvis opskriften slettes,
        // fordi visningen så forsvinder.
        .onAppear {
            guard !holdsIdleTimer else { return }
            holdsIdleTimer = true
            IdleTimerController.acquire()
        }
        .onDisappear {
            guard holdsIdleTimer else { return }
            holdsIdleTimer = false
            IdleTimerController.release()
        }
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
        withAnimation(reduceMotion ? nil : .smooth) {
            justCooked = true
        }
    }
}
