import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            RecipeListView()
                .tabItem { Label("Opskrifter", systemImage: "book") }
            SuggestionsView()
                .tabItem { Label("Forslag", systemImage: "lightbulb") }
            HistoryView()
                .tabItem { Label("Historik", systemImage: "calendar") }
            DelingView()
                .tabItem { Label("Deling", systemImage: "person.2") }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                SyncService.shared.appDidBecomeActive()
            }
        }
    }
}
