import Foundation

/// Afgør om appen overhovedet må røre CloudKit.
/// `CKContainer(identifier:)` crasher uden iCloud-entitlement, og CI-test kører usigneret.
enum SyncEnvironment {
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static var isRunningPreviews: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// `nil` hvis synkronisering må køre; ellers en dansk forklaring til Deling-skærmen.
    static var disabledReason: String? {
        if isRunningTests { return "Slået fra under test." }
        if isRunningPreviews { return "Slået fra i forhåndsvisning." }
        if isSimulator { return "iCloud-synkronisering er slået fra i simulatoren." }
        return nil
    }

    static var isSyncAllowed: Bool { disabledReason == nil }

    /// iCloud-miljøet appen er bygget til ("Production" eller "Development"), fra Info.plist.
    static var cloudKitEnvironment: String {
        Bundle.main.object(forInfoDictionaryKey: "CloudKitEnvironment") as? String ?? "Production"
    }

    /// Fra Info.plist-nøglen `CloudKitContainerIdentifier`, ellers "iCloud." + bundle-id.
    static var containerIdentifier: String {
        if let value = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String,
           value.hasPrefix("iCloud."), !value.contains("$") {
            return value
        }
        return "iCloud." + (Bundle.main.bundleIdentifier ?? "dk.woxen.recipes")
    }
}
