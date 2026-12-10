import CloudKit
import Foundation

enum SyncRole: String, Codable {
    /// Ejer zonen "Opskrifter" i sin private database og kan invitere.
    case owner
    /// Har accepteret en invitation og synkroniserer via den delte database.
    case participant
}

/// Det der skal huskes mellem app-starter (ud over CKSyncEngines egen tilstand).
struct SyncSettings: Codable, Equatable {
    var role: SyncRole = .owner
    var sharedZoneName: String?
    var sharedZoneOwnerName: String?
    var householdOwnerName: String?
    var lastSync: Date?
    /// Lokale ændringer registreret mens motoren ikke kørte (inkl. sletninger overført ved nulstilling).
    var queuedChanges: [QueuedChange] = []
    /// Ændringer CloudKit har afvist med en varig fejl; prøves igen senere.
    var failedChanges: [QueuedChange] = []
    var lastFailureMessage: String?
    /// iCloud-brugerens record name, så et skift af Apple-ID kan opdages.
    var userRecordName: String?
    /// Sand efter skift til et andet Apple-ID: lokale data sendes først op, når brugeren beder om det.
    var accountSwitched = false

    init() {}

    var sharedZoneID: CKRecordZone.ID? {
        guard let sharedZoneName, let sharedZoneOwnerName else { return nil }
        return CKRecordZone.ID(zoneName: sharedZoneName, ownerName: sharedZoneOwnerName)
    }

    private enum CodingKeys: String, CodingKey {
        case role, sharedZoneName, sharedZoneOwnerName, householdOwnerName, lastSync
        case queuedChanges, failedChanges, lastFailureMessage, userRecordName, accountSwitched
    }

    /// Tolerant afkodning: manglende nøgler (fra ældre versioner) giver standardværdier.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(SyncRole.self, forKey: .role) ?? .owner
        sharedZoneName = try c.decodeIfPresent(String.self, forKey: .sharedZoneName)
        sharedZoneOwnerName = try c.decodeIfPresent(String.self, forKey: .sharedZoneOwnerName)
        householdOwnerName = try c.decodeIfPresent(String.self, forKey: .householdOwnerName)
        lastSync = try c.decodeIfPresent(Date.self, forKey: .lastSync)
        queuedChanges = try c.decodeIfPresent([QueuedChange].self, forKey: .queuedChanges) ?? []
        failedChanges = try c.decodeIfPresent([QueuedChange].self, forKey: .failedChanges) ?? []
        lastFailureMessage = try c.decodeIfPresent(String.self, forKey: .lastFailureMessage)
        userRecordName = try c.decodeIfPresent(String.self, forKey: .userRecordName)
        accountSwitched = try c.decodeIfPresent(Bool.self, forKey: .accountSwitched) ?? false
    }
}

/// Filer i Application Support/Sync: indstillinger og CKSyncEngines serialiserede tilstand
/// (som bl.a. indeholder ventende sletninger, så de overlever genstart).
struct SyncStateStore {
    let directory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )) ?? FileManager.default.temporaryDirectory
            // Hvert iCloud-miljø har sin egen tilstand, så et midlertidigt Development-build
            // ikke blander sine ændrings-tokens med Production.
            let name = SyncEnvironment.cloudKitEnvironment == "Development" ? "Sync-Development" : "Sync"
            self.directory = base.appendingPathComponent(name, isDirectory: true)
        }
    }

    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private var engineStateURL: URL { directory.appendingPathComponent("engine-state.json") }

    func loadSettings() -> SyncSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(SyncSettings.self, from: data)
        else { return SyncSettings() }
        return settings
    }

    func saveSettings(_ settings: SyncSettings) {
        write(settings, to: settingsURL)
    }

    func loadEngineState() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: engineStateURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    func saveEngineState(_ state: CKSyncEngine.State.Serialization) {
        write(state, to: engineStateURL)
    }

    func deleteEngineState() {
        try? FileManager.default.removeItem(at: engineStateURL)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            print("SyncStateStore: kunne ikke skrive \(url.lastPathComponent): \(error)")
        }
    }
}
