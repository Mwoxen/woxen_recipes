import SwiftData
import SwiftUI

@main
struct WoxenRecipesApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [Recipe.self, CookEvent.self])
    }
}
