import SwiftData
import SwiftUI

@main
struct WoxenRecipesApp: App {
    @UIApplicationDelegateAdaptor(SyncAppDelegate.self) private var appDelegate

    private let modelContainer: ModelContainer

    init() {
        do {
            modelContainer = try ModelContainer(for: Recipe.self, CookEvent.self, SyncRecordMetadata.self)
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
