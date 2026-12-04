import SwiftData
import SwiftUI

struct RecipeListView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @State private var searchText = ""
    @State private var selectedTag: String?
    @State private var showingNewRecipe = false
    @State private var recipesPendingDeletion: [Recipe] = []
    @AppStorage("recipeSort") private var sort: RecipeSort = .name

    /// Opskrifter, der stadig findes (en slettet opskrift kan nå at stå i listen et øjeblik).
    private var liveRecipes: [Recipe] {
        recipes.filter { !$0.isDeletedOrDetached }
    }

    /// Tags på tværs af opskrifter uden dubletter (uanset store/små bogstaver).
    private var allTags: [String] {
        Recipe.uniqueTags(liveRecipes.flatMap(\.tags))
    }

    private var filteredRecipes: [Recipe] {
        liveRecipes.filter { recipe in
            let tagMatches = selectedTag.map { recipe.hasTag($0) } ?? true
            return tagMatches && recipe.matches(searchText)
        }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var sortedRecipes: [Recipe] {
        sort.sorted(filteredRecipes)
    }

    var body: some View {
        NavigationStack {
            Group {
                if recipes.isEmpty {
                    emptyState
                } else {
                    recipeList
                }
            }
            .navigationTitle("Opskrifter")
            .onChange(of: allTags) { _, tags in
                updateSelectedTag(for: tags)
            }
            .navigationDestination(for: Recipe.self) { recipe in
                RecipeDetailView(recipe: recipe)
            }
            .searchable(text: $searchText, prompt: "Søg i titel, ingredienser og tags")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    sortMenu
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingNewRecipe = true
                    } label: {
                        Label("Ny opskrift", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingNewRecipe) {
                NavigationStack {
                    RecipeEditView(recipe: nil)
                }
            }
            .confirmationDialog(
                deletionTitle,
                isPresented: isConfirmingDeletion,
                titleVisibility: .visible
            ) {
                Button("Slet", role: .destructive) {
                    confirmDeletion()
                }
                Button("Annuller", role: .cancel) {
                    recipesPendingDeletion = []
                }
            } message: {
                Text("Opskriften slettes på begge telefoner.")
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortér efter", selection: $sort) {
                ForEach(RecipeSort.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Label("Sortér", systemImage: "arrow.up.arrow.down")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Ingen opskrifter endnu", systemImage: "fork.knife")
        } description: {
            Text("Tryk på + for at tilføje jeres første opskrift.")
        } actions: {
            Button("Ny opskrift") { showingNewRecipe = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var recipeList: some View {
        List {
            if !allTags.isEmpty {
                tagFilter
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            ForEach(sortedRecipes) { recipe in
                NavigationLink(value: recipe) {
                    RecipeRowView(recipe: recipe)
                }
            }
            .onDelete(perform: deleteRecipes)
        }
        .animation(reduceMotion ? nil : .smooth, value: sort)
        .overlay {
            if filteredRecipes.isEmpty {
                if !isSearching, let selectedTag {
                    tagFilterEmptyState(tag: selectedTag)
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
    }

    /// Listen er tom alene på grund af tag-filteret.
    private func tagFilterEmptyState(tag: String) -> some View {
        ContentUnavailableView {
            Label("Ingen opskrifter med \"\(tag)\"", systemImage: "tag")
        } description: {
            Text("Ingen opskrifter har dette tag lige nu.")
        } actions: {
            Button("Ryd filter") {
                withAnimation(reduceMotion ? nil : .snappy) {
                    selectedTag = nil
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    /// Når tags ændres (opskrift slettet/redigeret, eller ændring fra den anden telefon):
    /// nulstil filteret, hvis det valgte tag ikke længere findes, eller følg en ny stavemåde.
    private func updateSelectedTag(for tags: [String]) {
        guard let current = selectedTag else { return }
        let key = Recipe.tagKey(current)
        if let match = tags.first(where: { Recipe.tagKey($0) == key }) {
            if match != current {
                selectedTag = match
            }
        } else {
            withAnimation(reduceMotion ? nil : .snappy) {
                selectedTag = nil
            }
        }
    }

    private var tagFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(allTags, id: \.self) { tag in
                    let isSelected = selectedTag == tag
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) {
                            selectedTag = isSelected ? nil : tag
                        }
                    } label: {
                        // Med knappens egen polstring giver det en trykflade på mindst 44 pt.
                        Text(tag)
                            .frame(minHeight: 30)
                    }
                    .buttonStyle(.bordered)
                    .tint(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: selectedTag)
    }

    /// Sletning påvirker begge telefoner, så den bekræftes først.
    private func deleteRecipes(at offsets: IndexSet) {
        let visible = sortedRecipes
        recipesPendingDeletion = offsets.map { visible[$0] }
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(
            get: { !recipesPendingDeletion.isEmpty },
            set: { if !$0 { recipesPendingDeletion = [] } }
        )
    }

    private var deletionTitle: String {
        if recipesPendingDeletion.count == 1, let recipe = recipesPendingDeletion.first {
            return "Slet \"\(recipe.title)\"?"
        }
        return "Slet \(recipesPendingDeletion.count) opskrifter?"
    }

    private func confirmDeletion() {
        withAnimation(reduceMotion ? nil : .smooth) {
            for recipe in recipesPendingDeletion {
                SyncService.shared.didDelete(recipe: recipe)  // også dens CookEvents i iCloud
                context.delete(recipe)
            }
        }
        recipesPendingDeletion = []
    }
}

/// Sortering af opskriftslisten. Sker i hukommelsen oven på søgning og tag-filter.
enum RecipeSort: String, CaseIterable, Identifiable {
    case name
    case lastCooked
    case mostCooked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Navn"
        case .lastCooked: return "Senest lavet"
        case .mostCooked: return "Oftest lavet"
        }
    }

    /// Opskrifter, der aldrig er lavet, kommer sidst ved "Senest lavet" og "Oftest lavet".
    /// Lige stillinger afgøres af navn.
    func sorted(_ recipes: [Recipe]) -> [Recipe] {
        struct Entry {
            let recipe: Recipe
            let lastCooked: Date?
            let count: Int
        }
        let entries = recipes.map { recipe in
            Entry(recipe: recipe, lastCooked: recipe.lastCooked, count: recipe.cookEvents.count)
        }

        func nameOrder(_ a: Entry, _ b: Entry) -> Bool {
            a.recipe.title.localizedStandardCompare(b.recipe.title) == .orderedAscending
        }

        func lastCookedOrder(_ a: Entry, _ b: Entry) -> Bool? {
            switch (a.lastCooked, b.lastCooked) {
            case let (x?, y?):
                return x == y ? nil : x > y
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return nil
            }
        }

        let sortedEntries: [Entry]
        switch self {
        case .name:
            sortedEntries = entries.sorted(by: nameOrder)
        case .lastCooked:
            sortedEntries = entries.sorted { a, b in
                lastCookedOrder(a, b) ?? nameOrder(a, b)
            }
        case .mostCooked:
            sortedEntries = entries.sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return lastCookedOrder(a, b) ?? nameOrder(a, b)
            }
        }
        return sortedEntries.map { $0.recipe }
    }
}

#if DEBUG
#Preview {
    RecipeListView()
        .modelContainer(SampleData.container)
}
#endif
