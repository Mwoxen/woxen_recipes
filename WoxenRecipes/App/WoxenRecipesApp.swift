import SwiftData
import SwiftUI

@main
struct WoxenRecipesApp: App {
    /// Under unit tests bruges en database i hukommelsen, så tests ikke rører rigtige data.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    @UIApplicationDelegateAdaptor(SyncAppDelegate.self) private var appDelegate

    private let modelContainer: ModelContainer

    init() {
        do {
            let configuration = ModelConfiguration(isStoredInMemoryOnly: Self.isRunningTests)
            modelContainer = try ModelContainer(
                for: Recipe.self, CookEvent.self, SyncRecordMetadata.self,
                configurations: configuration
            )
        } catch {
            fatalError("Kunne ikke åbne databasen: \(error)")
        }
        // Starter iCloud-sync (gør intet under test, previews og i simulatoren).
        SyncService.shared.configure(modelContainer: modelContainer)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(modelContainer)
    }
}
