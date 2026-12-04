import SwiftData
import SwiftUI

@main
struct WoxenRecipesApp: App {
    /// Under unit tests bruges en database i hukommelsen, så tests ikke rører rigtige data.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [Recipe.self, CookEvent.self], inMemory: Self.isRunningTests)
    }
}
