import SwiftData
import SwiftUI

struct RecipeListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @State private var searchText = ""
    @State private var selectedTag: String?
    @State private var showingNewRecipe = false

    private var allTags: [String] {
        Array(Set(recipes.flatMap(\.tags))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var filteredRecipes: [Recipe] {
        recipes.filter { recipe in
            let tagMatches = selectedTag.map { recipe.tags.contains($0) } ?? true
            return tagMatches && recipe.matches(searchText)
        }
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
            .navigationDestination(for: Recipe.self) { recipe in
                RecipeDetailView(recipe: recipe)
            }
            .searchable(text: $searchText, prompt: "Søg i titel, ingredienser og tags")
            .toolbar {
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
            ForEach(filteredRecipes) { recipe in
                NavigationLink(value: recipe) {
                    RecipeRowView(recipe: recipe)
                }
            }
            .onDelete(perform: deleteRecipes)
        }
        .overlay {
            if filteredRecipes.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    private var tagFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(allTags, id: \.self) { tag in
                    let isSelected = selectedTag == tag
                    Button(tag) {
                        selectedTag = isSelected ? nil : tag
                    }
                    .buttonStyle(.bordered)
                    .tint(isSelected ? Color.accentColor : Color.secondary)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func deleteRecipes(at offsets: IndexSet) {
        let visible = filteredRecipes
        for index in offsets {
            SyncService.shared.didDelete(recipe: visible[index])
            context.delete(visible[index])
        }
    }
}

#if DEBUG
#Preview {
    RecipeListView()
        .modelContainer(SampleData.container)
}
#endif
