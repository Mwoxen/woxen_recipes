import SwiftData
import SwiftUI

@main
struct WoxenRecipesApp: App {
    var body: some Scene {
        WindowGroup {
            RecipeListView()
        }
        .modelContainer(for: [Recipe.self, CookEvent.self])
    }
}
