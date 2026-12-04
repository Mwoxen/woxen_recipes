import CloudKit
import UIKit

/// Tilsluttes via `@UIApplicationDelegateAdaptor` i `WoxenRecipesApp`.
/// - registrerer for push, så CKSyncEngine får besked om ændringer fra den anden telefon
/// - installerer `SyncSceneDelegate`, som modtager accepterede iCloud-invitationer
final class SyncAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if SyncEnvironment.isSyncAllowed {
            application.registerForRemoteNotifications()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SyncSceneDelegate.self
        return configuration
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            await SyncService.shared.fetchChangesFromPush()
            completionHandler(.newData)
        }
    }
}

final class SyncSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Appen blev startet ved at trykke på en invitation.
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            accept(metadata)
        }
    }

    /// Appen kørte allerede, da brugeren trykkede på en invitation.
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        accept(cloudKitShareMetadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task { @MainActor in
            await SyncService.shared.acceptShare(metadata)
        }
    }
}
