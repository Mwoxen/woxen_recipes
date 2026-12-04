import CloudKit
import SwiftData
import XCTest
@testable import WoxenRecipes

/// Tester de rene sync-dele. Bygger CKRecord lokalt – kræver hverken iCloud-konto eller entitlements.
final class SyncMappingTests: XCTestCase {
    private let zoneID = CKRecordZone.ID(zoneName: SyncSchema.zoneName, ownerName: CKCurrentUserDefaultName)

    private func makeRecipeSnapshot() -> RecipeSnapshot {
        RecipeSnapshot(
            id: UUID(),
            title: "Kylling i karry",
            servings: 4,
            totalMinutes: 35,
            ingredients: "600 g kyllingebryst\n2 dl fløde",
            steps: "Steg kyllingen.\nTilsæt fløde.",
            tags: ["Kylling", "Hverdag"],
            notes: "Godt med nan-brød",
            isFavorite: true,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
    }

    // MARK: Recipe

    func testRecipeRoundTrip() {
        let snapshot = makeRecipeSnapshot()
        let record = SyncRecordMapper.makeRecord(from: snapshot, zoneID: zoneID)

        XCTAssertEqual(record.recordType, "Recipe")
        XCTAssertEqual(record.recordID.recordName, snapshot.id.uuidString)
        XCTAssertEqual(record.recordID.zoneID, zoneID)
        XCTAssertEqual(SyncRecordMapper.recipeSnapshot(from: record), snapshot)
    }

    func testRecipeRecordWritesExactlyTheSchemaFields() {
        var snapshot = makeRecipeSnapshot()
        snapshot.isFavorite = false
        let record = SyncRecordMapper.makeRecord(from: snapshot, zoneID: zoneID)

        // Skal svare præcist til RECORD TYPE Recipe i CloudKit/schema.ckdb.
        XCTAssertEqual(
            Set(record.allKeys()),
            ["title", "servings", "totalMinutes", "ingredients", "steps", "tags", "notes", "isFavorite", "createdAt", "modifiedAt"]
        )
        XCTAssertEqual(Set(record.allKeys()), Set(SyncSchema.RecipeField.all))
        XCTAssertEqual((record["isFavorite"] as? NSNumber)?.intValue, 0)
        XCTAssertEqual((record["servings"] as? NSNumber)?.intValue, 4)
        XCTAssertEqual(record["tags"] as? [String], ["Kylling", "Hverdag"])
    }

    func testRecipeWithEmptyTagsRoundTrips() {
        var snapshot = makeRecipeSnapshot()
        snapshot.tags = []
        snapshot.notes = ""
        let record = SyncRecordMapper.makeRecord(from: snapshot, zoneID: zoneID)
        XCTAssertEqual(SyncRecordMapper.recipeSnapshot(from: record), snapshot)
    }

    func testRecipeSnapshotRejectsWrongTypeAndInvalidName() {
        let wrongType = CKRecord(recordType: "CookEvent", recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zoneID))
        XCTAssertNil(SyncRecordMapper.recipeSnapshot(from: wrongType))

        let badName = CKRecord(recordType: "Recipe", recordID: CKRecord.ID(recordName: "ikke-et-uuid", zoneID: zoneID))
        XCTAssertNil(SyncRecordMapper.recipeSnapshot(from: badName))
    }

    func testRecipeSnapshotUsesDefaultsForMissingFields() {
        let id = UUID()
        let record = CKRecord(recordType: "Recipe", recordID: CKRecord.ID(recordName: id.uuidString, zoneID: zoneID))
        record["title"] = "Kun titel"
        let snapshot = SyncRecordMapper.recipeSnapshot(from: record)
        XCTAssertEqual(snapshot?.id, id)
        XCTAssertEqual(snapshot?.title, "Kun titel")
        XCTAssertEqual(snapshot?.servings, 4)
        XCTAssertEqual(snapshot?.tags, [])
        XCTAssertEqual(snapshot?.isFavorite, false)
    }

    // MARK: CookEvent

    func testCookEventRoundTripWithRecipe() {
        let snapshot = CookEventSnapshot(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_700_100_000),
            recipeID: UUID(),
            modifiedAt: Date(timeIntervalSince1970: 1_700_100_001)
        )
        let record = SyncRecordMapper.makeRecord(from: snapshot, zoneID: zoneID)

        XCTAssertEqual(record.recordType, "CookEvent")
        XCTAssertEqual(Set(record.allKeys()), ["date", "recipeID", "modifiedAt"])
        XCTAssertEqual(Set(record.allKeys()), Set(SyncSchema.CookEventField.all))
        XCTAssertEqual(record["recipeID"] as? String, snapshot.recipeID?.uuidString)
        XCTAssertEqual(SyncRecordMapper.cookEventSnapshot(from: record), snapshot)
    }

    func testCookEventRoundTripWithoutRecipe() {
        let snapshot = CookEventSnapshot(id: UUID(), date: .now, recipeID: nil, modifiedAt: .now)
        let record = SyncRecordMapper.makeRecord(from: snapshot, zoneID: zoneID)
        XCTAssertNil(record["recipeID"])
        XCTAssertEqual(SyncRecordMapper.cookEventSnapshot(from: record), snapshot)
    }

    func testPopulateExistingRecordClearsRecipeID() {
        let id = UUID()
        let record = SyncRecordMapper.makeRecord(
            from: CookEventSnapshot(id: id, date: .now, recipeID: UUID(), modifiedAt: .now), zoneID: zoneID
        )
        SyncRecordMapper.populate(record, from: CookEventSnapshot(id: id, date: .now, recipeID: nil, modifiedAt: .now))
        XCTAssertNil(record["recipeID"])
    }

    // MARK: Konflikt

    func testRemoteWinsOnlyWhenNewer() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(SyncConflictResolver.remoteWins(localModifiedAt: nil, remoteModifiedAt: base))
        XCTAssertTrue(SyncConflictResolver.remoteWins(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(1)))
        XCTAssertFalse(SyncConflictResolver.remoteWins(localModifiedAt: base, remoteModifiedAt: base))
        XCTAssertFalse(SyncConflictResolver.remoteWins(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(-1)))
    }

    func testRemoteWithinMillisecondDoesNotWin() {
        // CloudKit afrunder til millisekunder; samme ændring må ikke tælle som nyere.
        let base = Date(timeIntervalSince1970: 1_700_000_000.123456)
        XCTAssertFalse(SyncConflictResolver.remoteWins(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(0.0005)))
    }

    // MARK: Systemfelter og kø

    func testSystemFieldsRoundTrip() throws {
        let record = SyncRecordMapper.makeRecord(from: makeRecipeSnapshot(), zoneID: zoneID)
        let data = SyncRecordMapper.encodeSystemFields(of: record)
        let decoded = try XCTUnwrap(SyncRecordMapper.recordFromSystemFields(data))
        XCTAssertEqual(decoded.recordID, record.recordID)
        XCTAssertEqual(decoded.recordType, record.recordType)
        // Systemfelter indeholder ikke værdierne.
        XCTAssertNil(decoded["title"])
    }

    func testRecordFromGarbageSystemFieldsIsNil() {
        XCTAssertNil(SyncRecordMapper.recordFromSystemFields(Data("ikke et arkiv".utf8)))
    }

    func testQueuedChangeBecomesPendingChange() {
        let name = UUID().uuidString
        let save = QueuedChange(kind: .save, recordName: name).pendingChange(in: zoneID)
        let delete = QueuedChange(kind: .delete, recordName: name).pendingChange(in: zoneID)
        let recordID = CKRecord.ID(recordName: name, zoneID: zoneID)
        if case .saveRecord(let id) = save {
            XCTAssertEqual(id, recordID)
        } else {
            XCTFail("Forventede saveRecord")
        }
        if case .deleteRecord(let id) = delete {
            XCTAssertEqual(id, recordID)
        } else {
            XCTFail("Forventede deleteRecord")
        }
    }

    func testSettingsAreCodable() throws {
        var settings = SyncSettings()
        settings.role = .participant
        settings.sharedZoneName = "Opskrifter"
        settings.sharedZoneOwnerName = "_abc"
        settings.queuedChanges = [QueuedChange(kind: .delete, recordName: "x")]
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(SyncSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(decoded.sharedZoneID, CKRecordZone.ID(zoneName: "Opskrifter", ownerName: "_abc"))
    }

    func testStateStorePersistsSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SyncStateStore(directory: directory)
        XCTAssertEqual(store.loadSettings(), SyncSettings())
        XCTAssertNil(store.loadEngineState())

        var settings = SyncSettings()
        settings.lastSync = Date(timeIntervalSince1970: 1_700_000_000)
        store.saveSettings(settings)
        XCTAssertEqual(SyncStateStore(directory: directory).loadSettings(), settings)
    }

    // MARK: Beslutningsregler (SyncPolicy)

    func testRemoteApplyDecision() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(
            SyncPolicy.remoteApplyDecision(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(10), hasPendingDelete: true),
            .skipPendingDelete
        )
        XCTAssertEqual(
            SyncPolicy.remoteApplyDecision(localModifiedAt: nil, remoteModifiedAt: base, hasPendingDelete: false),
            .applyRemote
        )
        XCTAssertEqual(
            SyncPolicy.remoteApplyDecision(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(1), hasPendingDelete: false),
            .applyRemote
        )
        XCTAssertEqual(
            SyncPolicy.remoteApplyDecision(localModifiedAt: base.addingTimeInterval(1), remoteModifiedAt: base, hasPendingDelete: false),
            .keepLocalAndResend
        )
        XCTAssertEqual(
            SyncPolicy.remoteApplyDecision(localModifiedAt: base, remoteModifiedAt: base.addingTimeInterval(0.0004), hasPendingDelete: false),
            .noChange
        )
    }

    func testFailureActionForSaves() {
        XCTAssertEqual(SyncPolicy.failureAction(for: .serverRecordChanged, isDelete: false, role: .owner), .resolveConflict)
        XCTAssertEqual(SyncPolicy.failureAction(for: .networkUnavailable, isDelete: false, role: .owner), .engineRetries)
        XCTAssertEqual(SyncPolicy.failureAction(for: .zoneNotFound, isDelete: false, role: .owner), .recreateZoneAndRetry)
        XCTAssertEqual(SyncPolicy.failureAction(for: .zoneNotFound, isDelete: false, role: .participant), .shareEnded)
        XCTAssertEqual(SyncPolicy.failureAction(for: .unknownItem, isDelete: false, role: .owner), .deletedRemotely)
        XCTAssertEqual(SyncPolicy.failureAction(for: .batchRequestFailed, isDelete: false, role: .owner), .retryNow)
        // Varige fejl må ikke tabes: de parkeres og prøves igen senere.
        XCTAssertEqual(SyncPolicy.failureAction(for: .quotaExceeded, isDelete: false, role: .owner), .park)
        XCTAssertEqual(SyncPolicy.failureAction(for: .permissionFailure, isDelete: false, role: .participant), .park)
        XCTAssertEqual(SyncPolicy.failureAction(for: .invalidArguments, isDelete: false, role: .owner), .park)
        XCTAssertEqual(SyncPolicy.failureAction(for: .serverRejectedRequest, isDelete: false, role: .owner), .park)
    }

    func testFailureActionForDeletes() {
        XCTAssertEqual(SyncPolicy.failureAction(for: .unknownItem, isDelete: true, role: .owner), .done)
        XCTAssertEqual(SyncPolicy.failureAction(for: .zoneNotFound, isDelete: true, role: .owner), .done)
        XCTAssertEqual(SyncPolicy.failureAction(for: .zoneNotFound, isDelete: true, role: .participant), .shareEnded)
        XCTAssertEqual(SyncPolicy.failureAction(for: .networkFailure, isDelete: true, role: .owner), .engineRetries)
        XCTAssertEqual(SyncPolicy.failureAction(for: .permissionFailure, isDelete: true, role: .participant), .park)
    }

    func testPendingDeleteNamesCombinesEngineAndQueue() {
        let deletedInEngine = UUID().uuidString
        let savedInEngine = UUID().uuidString
        let deletedInQueue = UUID().uuidString
        let savedInQueue = UUID().uuidString
        let pending: [CKSyncEngine.PendingRecordZoneChange] = [
            .deleteRecord(CKRecord.ID(recordName: deletedInEngine, zoneID: zoneID)),
            .saveRecord(CKRecord.ID(recordName: savedInEngine, zoneID: zoneID)),
        ]
        let queued = [
            QueuedChange(kind: .delete, recordName: deletedInQueue),
            QueuedChange(kind: .save, recordName: savedInQueue),
        ]
        XCTAssertEqual(
            SyncPolicy.pendingDeleteNames(pending: pending, queued: queued),
            [deletedInEngine, deletedInQueue]
        )
    }

    func testPendingDeletesAreCarriedOverAsQueuedChanges() {
        let deleted = UUID().uuidString
        let pending: [CKSyncEngine.PendingRecordZoneChange] = [
            .saveRecord(CKRecord.ID(recordName: UUID().uuidString, zoneID: zoneID)),
            .deleteRecord(CKRecord.ID(recordName: deleted, zoneID: zoneID)),
        ]
        XCTAssertEqual(SyncPolicy.pendingDeletes(in: pending), [QueuedChange(kind: .delete, recordName: deleted)])
    }

    func testMergeKeepsNewestChangePerRecord() {
        let merged = SyncPolicy.merge(
            [QueuedChange(kind: .save, recordName: "a"), QueuedChange(kind: .save, recordName: "b")],
            adding: [QueuedChange(kind: .delete, recordName: "a"), QueuedChange(kind: .save, recordName: "c")]
        )
        XCTAssertEqual(merged, [
            QueuedChange(kind: .save, recordName: "b"),
            QueuedChange(kind: .delete, recordName: "a"),
            QueuedChange(kind: .save, recordName: "c"),
        ])
    }

    func testOldSettingsFileWithoutNewKeysStillDecodes() throws {
        let json = #"{"role":"participant","sharedZoneName":"Opskrifter","sharedZoneOwnerName":"_abc","queuedChanges":[]}"#
        let decoded = try JSONDecoder().decode(SyncSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.role, .participant)
        XCTAssertEqual(decoded.failedChanges, [])
        XCTAssertFalse(decoded.accountSwitched)
        XCTAssertNil(decoded.userRecordName)
    }

    func testSettingsWithFailuresRoundTrip() throws {
        var settings = SyncSettings()
        settings.failedChanges = [QueuedChange(kind: .save, recordName: "x")]
        settings.lastFailureMessage = "Quota"
        settings.userRecordName = "_user"
        settings.accountSwitched = true
        let decoded = try JSONDecoder().decode(SyncSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    // MARK: SwiftData <-> værdier

    func testSnapshotFromAndToRecipeModel() throws {
        let container = try ModelContainer(
            for: Recipe.self, CookEvent.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let snapshot = makeRecipeSnapshot()

        let recipe = snapshot.makeRecipe()
        context.insert(recipe)
        XCTAssertEqual(RecipeSnapshot(recipe), snapshot)

        var changed = snapshot
        changed.title = "Ny titel"
        changed.modifiedAt = snapshot.modifiedAt.addingTimeInterval(60)
        changed.apply(to: recipe)
        XCTAssertEqual(recipe.title, "Ny titel")
        XCTAssertEqual(recipe.modifiedAt, changed.modifiedAt)

        let event = CookEvent(date: .now)
        context.insert(event)
        event.recipe = recipe
        XCTAssertEqual(CookEventSnapshot(event).recipeID, recipe.id)

        let orphan = CookEvent(date: .now)
        context.insert(orphan)
        let fallback = UUID()
        XCTAssertEqual(CookEventSnapshot(orphan, fallbackRecipeID: fallback).recipeID, fallback)
    }

    func testSyncIsDisabledUnderTests() {
        XCTAssertTrue(SyncEnvironment.isRunningTests)
        XCTAssertFalse(SyncEnvironment.isSyncAllowed)
    }

    func testContainerIdentifier() {
        XCTAssertTrue(SyncEnvironment.containerIdentifier.hasPrefix("iCloud."))
    }
}
