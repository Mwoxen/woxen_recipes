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
            // cloudKitDatabase: .none er afgørende: appen har en iCloud-entitlement, og uden dette
            // forsøger SwiftData selv at synkronisere via CloudKit. Det kræver bl.a. at ingen felter
            // er unikke, så appen crasher ved opstart. Vi synkroniserer selv via SyncService.
            let configuration = ModelConfiguration(
                isStoredInMemoryOnly: Self.isRunningTests,
                cloudKitDatabase: .none
            )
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
