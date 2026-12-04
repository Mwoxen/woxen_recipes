import CloudKit
import UIKit

/// Viser Apples `UICloudSharingController` for zone-delingen.
///
/// Præsenteres direkte fra øverste UIKit-viewcontroller i stedet for som SwiftUI-sheet:
/// pakket ind i en `UIViewControllerRepresentable` i et `.sheet` viser den sig ofte tom
/// eller som et sheet i et sheet.
@MainActor
enum CloudSharingPresenter {
    /// `UICloudSharingController.delegate` er svag, så vi holder den her.
    private static var delegate: CloudSharingDelegate?

    @discardableResult
    static func present(share: CKShare, container: CKContainer) -> Bool {
        guard let presenter = topViewController() else { return false }
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        let delegate = CloudSharingDelegate()
        self.delegate = delegate
        controller.delegate = delegate
        presenter.present(controller, animated: true)
        return true
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: \.isKeyWindow) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

final class CloudSharingDelegate: NSObject, UICloudSharingControllerDelegate {
    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        let message = "Invitationen kunne ikke gemmes: \(error.localizedDescription)"
        Task { @MainActor in
            SyncService.shared.reportShareError(message)
        }
    }

    func itemTitle(for csc: UICloudSharingController) -> String? {
        SyncSchema.shareTitle
    }
}
