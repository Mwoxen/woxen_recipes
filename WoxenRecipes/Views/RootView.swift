import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            RecipeListView()
                .tabItem { Label("Opskrifter", systemImage: "book") }
            SuggestionsView()
                .tabItem { Label("Forslag", systemImage: "lightbulb") }
            HistoryView()
                .tabItem { Label("Historik", systemImage: "calendar") }
        }
    }
}
