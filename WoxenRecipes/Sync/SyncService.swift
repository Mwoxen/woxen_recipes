import CloudKit
import Foundation
import SwiftData

/// iCloud-status som vist på Deling-skærmen.
enum SyncStatus: Equatable {
    case disabled(String)
    case notStarted
    case checking
    case available
    case noAccount
    case restricted
    case temporarilyUnavailable
    case couldNotDetermine

    init(_ accountStatus: CKAccountStatus) {
        switch accountStatus {
        case .available: self = .available
        case .noAccount: self = .noAccount
        case .restricted: self = .restricted
        case .temporarilyUnavailable: self = .temporarilyUnavailable
        case .couldNotDetermine: self = .couldNotDetermine
        @unknown default: self = .couldNotDetermine
        }
    }

    var text: String {
        switch self {
        case .disabled(let reason): return reason
        case .notStarted: return "Ikke startet"
        case .checking: return "Tjekker …"
        case .available: return "Forbundet"
        case .noAccount: return "Ikke logget ind på iCloud"
        case .restricted: return "iCloud er begrænset på denne telefon"
        case .temporarilyUnavailable: return "iCloud er midlertidigt utilgængelig"
        case .couldNotDetermine: return "Kunne ikke afgøre iCloud-status"
        }
    }
}

/// Synkronisering af opskrifter og "lavet"-registreringer via CloudKit (`CKSyncEngine`).
///
/// SwiftData er sandheden for brugerfladen. Kald disse efter hver lokal ændring:
/// ```
/// SyncService.shared.didSave(recipe: recipe)
/// SyncService.shared.didSave(cookEvent: event)
/// SyncService.shared.didDelete(recipe: recipe)      // FØR context.delete(recipe) – sletter også hændelser
/// SyncService.shared.didDelete(cookEventID: event.id)
/// ```
/// Kaldene er gratis under test/simulator (gør intet) og må kaldes uanset om sync kører.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published private(set) var status: SyncStatus
    @Published private(set) var settings: SyncSettings
    @Published private(set) var isSyncing = false
    /// Fejl fra selve synkroniseringen (vises ved "Synkroniser nu").
    @Published private(set) var syncError: String?
    /// Fejl ved invitation (vises ved "Inviter til husstanden").
    @Published private(set) var inviteError: String?
    /// Fejl ved at forlade husstanden.
    @Published private(set) var leaveError: String?
    @Published private(set) var isPreparingInvite = false
    @Published private(set) var isLeaving = false

    var role: SyncRole { settings.role }
    var lastSync: Date? { settings.lastSync }
    var householdOwnerName: String? { settings.householdOwnerName }
    var isRunning: Bool { engine != nil }

    private let store: SyncStateStore
    private var modelContainer: ModelContainer?
    private var container: CKContainer?
    private var engine: CKSyncEngine?
    private var engineDelegate: SyncEngineDelegateProxy?
    private var isStarting = false
    private var accountObserver: NSObjectProtocol?

    private static let maxBatchSize = 300

    private init() {
        let store = SyncStateStore()
        self.store = store
        if let reason = SyncEnvironment.disabledReason {
            status = .disabled(reason)
            settings = SyncSettings()
        } else {
            status = .notStarted
            settings = store.loadSettings()
        }
    }

    /// Den aktive zone: ejerens private zone eller den delte zone hos deltageren.
    private var zoneID: CKRecordZone.ID? {
        switch settings.role {
        case .owner: return SyncSchema.ownerZoneID
        case .participant: return settings.sharedZoneID
        }
    }

    // MARK: - Opstart

    /// Kaldes én gang fra app'ens init. Starter ikke noget under test, previews eller i simulatoren.
    func configure(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        guard SyncEnvironment.isSyncAllowed else { return }
        if accountObserver == nil {
            accountObserver = NotificationCenter.default.addObserver(
                forName: .CKAccountChanged, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.accountDidChange()
                }
            }
        }
        Task { await start() }
    }

    func start() async {
        guard SyncEnvironment.isSyncAllowed, modelContainer != nil, engine == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        let container = self.container ?? CKContainer(identifier: SyncEnvironment.containerIdentifier)
        self.container = container
        status = .checking
        do {
            let accountStatus = try await container.accountStatus()
            status = SyncStatus(accountStatus)
        } catch {
            status = .couldNotDetermine
            syncError = error.localizedDescription
            return
        }
        guard status == .available, engine == nil else { return }

        if settings.role == .participant && settings.sharedZoneID == nil {
            settings.role = .owner
            persistSettings()
        }
        guard let zoneID else { return }

        let database = settings.role == .owner ? container.privateCloudDatabase : container.sharedCloudDatabase
        let savedState = store.loadEngineState()
        let proxy = SyncEngineDelegateProxy(service: self)
        let configuration = CKSyncEngine.Configuration(
            database: database,
            stateSerialization: savedState,
            delegate: proxy
        )
        let newEngine = CKSyncEngine(configuration)
        engineDelegate = proxy
        engine = newEngine

        if savedState == nil {
            // Første start (eller efter nulstilling): opret zonen og send alt lokalt op.
            if settings.role == .owner {
                newEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            enqueueAllLocalRecords()
        }
        flushQueuedChanges()
    }

    private func accountDidChange() async {
        if engine == nil {
            await start()
        }
        // Kører motoren, kommer ændringen som et `.accountChange`-event.
    }

    /// Kaldes når appen bliver aktiv.
    func appDidBecomeActive() {
        guard SyncEnvironment.isSyncAllowed, modelContainer != nil else { return }
        Task {
            if engine == nil {
                await start()
            }
            try? await engine?.fetchChanges()
        }
    }

    /// Push fra CloudKit (CKSyncEngine henter normalt selv; dette er et ekstra skub).
    func fetchChangesFromPush() async {
        guard let engine else { return }
        try? await engine.fetchChanges()
    }

    /// "Synkroniser nu".
    func syncNow() async {
        guard SyncEnvironment.isSyncAllowed else { return }
        syncError = nil
        if engine == nil {
            await start()
        }
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
            markSynced()
        } catch {
            syncError = error.localizedDescription
        }
    }

    // MARK: - Lokale ændringer (offentligt API)

    func didSave(recipe: Recipe) {
        enqueue([QueuedChange(kind: .save, recordName: recipe.id.uuidString)])
    }

    func didSave(cookEvent: CookEvent) {
        enqueue([QueuedChange(kind: .save, recordName: cookEvent.id.uuidString)])
    }

    /// Kald FØR `context.delete(recipe)`, så opskriftens hændelser også slettes i iCloud.
    func didDelete(recipe: Recipe) {
        didDelete(recipeID: recipe.id, cookEventIDs: recipe.cookEvents.map(\.id))
    }

    func didDelete(recipeID: UUID, cookEventIDs: [UUID] = []) {
        guard SyncEnvironment.isSyncAllowed else { return }
        var eventIDs = cookEventIDs
        if eventIDs.isEmpty, let context = modelContainer?.mainContext, let recipe = fetchRecipe(recipeID, in: context) {
            eventIDs = recipe.cookEvents.map(\.id)
        }
        let names = [recipeID.uuidString] + eventIDs.map(\.uuidString)
        enqueue(names.map { QueuedChange(kind: .delete, recordName: $0) })
        if let context = modelContainer?.mainContext {
            for name in names {
                deleteMetadata(recordName: name, in: context)
            }
        }
    }

    func didDelete(cookEventID: UUID) {
        guard SyncEnvironment.isSyncAllowed else { return }
        enqueue([QueuedChange(kind: .delete, recordName: cookEventID.uuidString)])
        if let context = modelContainer?.mainContext {
            deleteMetadata(recordName: cookEventID.uuidString, in: context)
        }
    }

    private func enqueue(_ changes: [QueuedChange]) {
        guard SyncEnvironment.isSyncAllowed, !changes.isEmpty else { return }
        if let engine, let zoneID {
            engine.state.add(pendingRecordZoneChanges: changes.map { $0.pendingChange(in: zoneID) })
        } else {
            // Motoren kører ikke (fx ingen iCloud-konto endnu): gem på disk til senere.
            var queued = settings.queuedChanges
            for change in changes {
                queued.removeAll { $0.recordName == change.recordName }
                queued.append(change)
            }
            settings.queuedChanges = queued
            persistSettings()
        }
    }

    private func flushQueuedChanges() {
        guard let engine, let zoneID, !settings.queuedChanges.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: settings.queuedChanges.map { $0.pendingChange(in: zoneID) })
        settings.queuedChanges = []
        persistSettings()
    }

    private func enqueueAllLocalRecords() {
        guard let context = modelContainer?.mainContext else { return }
        let recipeIDs = ((try? context.fetch(FetchDescriptor<Recipe>())) ?? []).map(\.id)
        let eventIDs = ((try? context.fetch(FetchDescriptor<CookEvent>())) ?? []).map(\.id)
        enqueue((recipeIDs + eventIDs).map { QueuedChange(kind: .save, recordName: $0.uuidString) })
    }

    // MARK: - Deling

    /// Ejeren: hent eller opret zone-delingen og vis Apples invitationsskærm.
    func presentInvite() async {
        inviteError = nil
        guard settings.role == .owner else { return }
        if engine == nil {
            await start()
        }
        guard engine != nil, let container else {
            inviteError = "iCloud er ikke klar. Tjek at du er logget ind på iCloud."
            return
        }
        isPreparingInvite = true
        defer { isPreparingInvite = false }
        do {
            let share = try await fetchOrCreateZoneShare(in: container)
            if !CloudSharingPresenter.present(share: share, container: container) {
                inviteError = "Kunne ikke vise invitationen."
            }
        } catch {
            inviteError = "Kunne ikke oprette invitationen: \(error.localizedDescription)"
        }
    }

    private func fetchOrCreateZoneShare(in container: CKContainer) async throws -> CKShare {
        let database = container.privateCloudDatabase
        let zoneID = SyncSchema.ownerZoneID
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        do {
            if let existing = try await database.record(for: shareID) as? CKShare {
                return existing
            }
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // Ingen deling endnu – oprettes nedenfor.
        }
        try await Self.saveZone(CKRecordZone(zoneID: zoneID), in: database)
        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = SyncSchema.shareTitle
        share.publicPermission = .none
        let saved = try await database.save(share)
        return (saved as? CKShare) ?? share
    }

    /// Kaldes fra scene-delegaten, når brugeren trykker på en invitation.
    func acceptShare(_ metadata: CKShare.Metadata) async {
        guard SyncEnvironment.isSyncAllowed else { return }
        // Ejeren har åbnet sit eget link – intet at gøre.
        guard metadata.participantRole != .owner else { return }
        let shareContainer = CKContainer(identifier: metadata.containerIdentifier)
        do {
            try await Self.accept(metadata, in: shareContainer)
        } catch {
            syncError = "Kunne ikke acceptere invitationen: \(error.localizedDescription)"
            return
        }
        stopEngine(clearState: true)
        let sharedZoneID = metadata.share.recordID.zoneID
        settings.role = .participant
        settings.sharedZoneName = sharedZoneID.zoneName
        settings.sharedZoneOwnerName = sharedZoneID.ownerName
        settings.householdOwnerName = metadata.ownerIdentity.nameComponents.map {
            PersonNameComponentsFormatter.localizedString(from: $0, style: .default, options: [])
        }
        settings.queuedChanges = []
        persistSettings()
        container = shareContainer
        syncError = nil
        await start()
        try? await engine?.fetchChanges()
    }

    /// Deltageren: forlad delingen. Opskrifterne bliver liggende lokalt.
    func leaveHousehold() async {
        leaveError = nil
        guard settings.role == .participant, let sharedZoneID = settings.sharedZoneID else { return }
        let container = self.container ?? CKContainer(identifier: SyncEnvironment.containerIdentifier)
        self.container = container
        isLeaving = true
        defer { isLeaving = false }
        do {
            try await Self.deleteZone(sharedZoneID, in: container.sharedCloudDatabase)
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
            // Allerede væk.
        } catch {
            leaveError = "Kunne ikke forlade husstanden: \(error.localizedDescription)"
            return
        }
        becomeOwnerAfterShareEnded()
    }

    /// For en deltager fjerner sletning af zonen i den delte database én selv fra delingen.
    nonisolated private static func deleteZone(_ zoneID: CKRecordZone.ID, in database: CKDatabase) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            database.delete(withRecordZoneID: zoneID) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    nonisolated private static func accept(_ metadata: CKShare.Metadata, in container: CKContainer) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.accept(metadata) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    nonisolated private static func saveZone(_ zone: CKRecordZone, in database: CKDatabase) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            database.save(zone) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Delingen er væk (forladt eller stoppet af ejeren). Lokale data bevares, og
    /// telefonen synkroniserer derefter som ejer af sin egen zone.
    private func becomeOwnerAfterShareEnded() {
        stopEngine(clearState: true)
        settings.role = .owner
        settings.sharedZoneName = nil
        settings.sharedZoneOwnerName = nil
        settings.householdOwnerName = nil
        settings.queuedChanges = []
        persistSettings()
        Task { await start() }
    }

    func reportShareError(_ message: String) {
        inviteError = message
    }

    // MARK: - CKSyncEngine-events (kaldes via SyncEngineDelegateProxy)

    func handle(_ event: CKSyncEngine.Event, from syncEngine: CKSyncEngine) {
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let update):
            store.saveEngineState(update.stateSerialization)
        case .accountChange(let change):
            handleAccountChange(change)
        case .fetchedDatabaseChanges(let changes):
            handleFetchedDatabaseChanges(changes)
        case .fetchedRecordZoneChanges(let changes):
            handleFetchedRecordZoneChanges(changes)
        case .sentRecordZoneChanges(let sent):
            handleSentRecordZoneChanges(sent, engine: syncEngine)
        case .willFetchChanges, .willSendChanges:
            isSyncing = true
        case .didFetchChanges, .didSendChanges:
            isSyncing = false
            markSynced()
        default:
            break
        }
    }

    private func handleAccountChange(_ change: CKSyncEngine.Event.AccountChange) {
        switch change.changeType {
        case .signIn:
            if settings.role == .owner, let zoneID {
                engine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            enqueueAllLocalRecords()
        case .signOut:
            resetAfterAccountLoss()
            status = .noAccount
        case .switchAccounts:
            resetAfterAccountLoss()
            Task { await start() }
        @unknown default:
            break
        }
    }

    /// Log ud/skift konto: stop og glem sync-tilstanden, men behold lokale opskrifter.
    private func resetAfterAccountLoss() {
        stopEngine(clearState: true)
        settings.role = .owner
        settings.sharedZoneName = nil
        settings.sharedZoneOwnerName = nil
        settings.householdOwnerName = nil
        settings.queuedChanges = []
        persistSettings()
    }

    private func stopEngine(clearState: Bool) {
        engine = nil
        engineDelegate = nil
        isSyncing = false
        if clearState {
            store.deleteEngineState()
            if let context = modelContainer?.mainContext {
                try? context.delete(model: SyncRecordMetadata.self)
                save(context)
            }
        }
    }

    private func handleFetchedDatabaseChanges(_ changes: CKSyncEngine.Event.FetchedDatabaseChanges) {
        let ourZoneDeleted = changes.deletions.contains { $0.zoneID.zoneName == SyncSchema.zoneName }
        guard ourZoneDeleted else { return }
        switch settings.role {
        case .owner:
            // Zonen er slettet på serveren (fx nulstillet iCloud-data): genopret og send alt op igen.
            recreateOwnerZone()
        case .participant:
            syncError = "Delingen er stoppet. Opskrifterne er stadig gemt på telefonen."
            becomeOwnerAfterShareEnded()
        }
    }

    private func recreateOwnerZone() {
        guard let engine, let context = modelContainer?.mainContext else { return }
        try? context.delete(model: SyncRecordMetadata.self)
        save(context)
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncSchema.ownerZoneID))])
        enqueueAllLocalRecords()
    }

    private func handleFetchedRecordZoneChanges(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) {
        guard let context = modelContainer?.mainContext else { return }
        let records = changes.modifications
            .map(\.record)
            .filter { $0.recordID.zoneID.zoneName == SyncSchema.zoneName }

        // Opskrifter før hændelser, så hændelser kan kobles på deres opskrift.
        for record in records where record.recordType == SyncSchema.recipeType {
            storeSystemFields(of: record, in: context)
            if let snapshot = SyncRecordMapper.recipeSnapshot(from: record) {
                applyRemote(snapshot, in: context)
            }
        }
        for record in records where record.recordType == SyncSchema.cookEventType {
            storeSystemFields(of: record, in: context)
            if let snapshot = SyncRecordMapper.cookEventSnapshot(from: record) {
                applyRemote(snapshot, in: context)
            }
        }
        for deletion in changes.deletions where deletion.recordID.zoneID.zoneName == SyncSchema.zoneName {
            applyRemoteDeletion(recordName: deletion.recordID.recordName, recordType: deletion.recordType, in: context)
        }
        save(context)
    }

    private func handleSentRecordZoneChanges(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        guard let context = modelContainer?.mainContext else { return }
        for record in sent.savedRecords {
            storeSystemFields(of: record, in: context)
        }
        for recordID in sent.deletedRecordIDs {
            deleteMetadata(recordName: recordID.recordName, in: context)
        }

        var newRecordChanges: [CKSyncEngine.PendingRecordZoneChange] = []
        var newDatabaseChanges: [CKSyncEngine.PendingDatabaseChange] = []
        var shareEnded = false

        for failure in sent.failedRecordSaves {
            let recordID = failure.record.recordID
            switch failure.error.code {
            case .serverRecordChanged:
                guard let serverRecord = failure.error.serverRecord else { continue }
                storeSystemFields(of: serverRecord, in: context)
                if resolveConflict(serverRecord: serverRecord, in: context) {
                    newRecordChanges.append(.saveRecord(recordID))
                }
            case .zoneNotFound:
                if settings.role == .owner {
                    clearSystemFields(recordName: recordID.recordName, in: context)
                    newDatabaseChanges.append(.saveZone(CKRecordZone(zoneID: recordID.zoneID)))
                    newRecordChanges.append(.saveRecord(recordID))
                } else {
                    shareEnded = true
                }
            case .unknownItem:
                clearSystemFields(recordName: recordID.recordName, in: context)
                newRecordChanges.append(.saveRecord(recordID))
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                 .notAuthenticated, .operationCancelled, .requestRateLimited:
                break  // CKSyncEngine prøver selv igen.
            default:
                syncError = failure.error.localizedDescription
            }
        }

        save(context)
        if shareEnded {
            syncError = "Delingen er stoppet. Opskrifterne er stadig gemt på telefonen."
            becomeOwnerAfterShareEnded()
            return
        }
        if !newDatabaseChanges.isEmpty {
            engine.state.add(pendingDatabaseChanges: newDatabaseChanges)
        }
        if !newRecordChanges.isEmpty {
            engine.state.add(pendingRecordZoneChanges: newRecordChanges)
        }
    }

    /// Serveren havde en nyere version end den, vi sendte. Nyeste `modifiedAt` vinder.
    /// Returnerer sand hvis den lokale version skal sendes igen.
    private func resolveConflict(serverRecord: CKRecord, in context: ModelContext) -> Bool {
        switch serverRecord.recordType {
        case SyncSchema.recipeType:
            guard let remote = SyncRecordMapper.recipeSnapshot(from: serverRecord),
                  let local = fetchRecipe(remote.id, in: context) else { return false }
            if SyncConflictResolver.remoteWins(localModifiedAt: local.modifiedAt, remoteModifiedAt: remote.modifiedAt) {
                applyRemote(remote, in: context)
                return false
            }
            return true
        case SyncSchema.cookEventType:
            guard let remote = SyncRecordMapper.cookEventSnapshot(from: serverRecord),
                  let local = fetchCookEvent(remote.id, in: context) else { return false }
            if SyncConflictResolver.remoteWins(localModifiedAt: local.modifiedAt, remoteModifiedAt: remote.modifiedAt) {
                applyRemote(remote, in: context)
                return false
            }
            return true
        default:
            return false
        }
    }

    func nextBatch(_ sendContext: CKSyncEngine.SendChangesContext, from syncEngine: CKSyncEngine) -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine, let zoneID, let context = modelContainer?.mainContext else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { sendContext.options.scope.contains($0) }

        var recordsToSave: [CKRecord] = []
        var recordIDsToDelete: [CKRecord.ID] = []
        var stale: [CKSyncEngine.PendingRecordZoneChange] = []

        for change in pending {
            if recordsToSave.count + recordIDsToDelete.count >= Self.maxBatchSize { break }
            switch change {
            case .saveRecord(let recordID):
                if recordID.zoneID.zoneName == zoneID.zoneName, let record = makeRecord(for: recordID, in: context) {
                    recordsToSave.append(record)
                } else {
                    // Posten findes ikke længere lokalt (slettet) – intet at sende.
                    stale.append(change)
                }
            case .deleteRecord(let recordID):
                recordIDsToDelete.append(recordID)
            @unknown default:
                stale.append(change)
            }
        }

        if !stale.isEmpty {
            syncEngine.state.remove(pendingRecordZoneChanges: stale)
        }
        guard !recordsToSave.isEmpty || !recordIDsToDelete.isEmpty else { return nil }
        return CKSyncEngine.RecordZoneChangeBatch(
            recordsToSave: recordsToSave,
            recordIDsToDelete: recordIDsToDelete,
            atomicByZone: false
        )
    }

    // MARK: - SwiftData

    private func makeRecord(for recordID: CKRecord.ID, in context: ModelContext) -> CKRecord? {
        guard let uuid = UUID(uuidString: recordID.recordName) else { return nil }
        let meta = metadata(recordName: recordID.recordName, in: context)
        let lastKnown = meta?.systemFields.flatMap { SyncRecordMapper.recordFromSystemFields($0) }

        if let recipe = fetchRecipe(uuid, in: context) {
            let record = lastKnown.flatMap { $0.recordType == SyncSchema.recipeType ? $0 : nil }
                ?? CKRecord(recordType: SyncSchema.recipeType, recordID: recordID)
            SyncRecordMapper.populate(record, from: RecipeSnapshot(recipe))
            return record
        }
        if let event = fetchCookEvent(uuid, in: context) {
            let record = lastKnown.flatMap { $0.recordType == SyncSchema.cookEventType ? $0 : nil }
                ?? CKRecord(recordType: SyncSchema.cookEventType, recordID: recordID)
            let fallback = meta?.pendingRecipeID.flatMap { UUID(uuidString: $0) }
            SyncRecordMapper.populate(record, from: CookEventSnapshot(event, fallbackRecipeID: fallback))
            return record
        }
        return nil
    }

    private func applyRemote(_ snapshot: RecipeSnapshot, in context: ModelContext) {
        let recipe: Recipe
        if let existing = fetchRecipe(snapshot.id, in: context) {
            recipe = existing
            if SyncConflictResolver.remoteWins(localModifiedAt: existing.modifiedAt, remoteModifiedAt: snapshot.modifiedAt) {
                snapshot.apply(to: existing)
            }
        } else {
            recipe = snapshot.makeRecipe()
            context.insert(recipe)
        }
        attachWaitingEvents(to: recipe, in: context)
    }

    private func applyRemote(_ snapshot: CookEventSnapshot, in context: ModelContext) {
        let recipe = snapshot.recipeID.flatMap { fetchRecipe($0, in: context) }
        if let existing = fetchCookEvent(snapshot.id, in: context) {
            guard SyncConflictResolver.remoteWins(localModifiedAt: existing.modifiedAt, remoteModifiedAt: snapshot.modifiedAt) else {
                return
            }
            existing.date = snapshot.date
            existing.modifiedAt = snapshot.modifiedAt
            if let recipe {
                existing.recipe = recipe
            } else if snapshot.recipeID == nil {
                existing.recipe = nil
            }
        } else {
            let event = CookEvent(id: snapshot.id, date: snapshot.date)
            event.modifiedAt = snapshot.modifiedAt
            context.insert(event)
            event.recipe = recipe
        }
        if recipe == nil, let recipeID = snapshot.recipeID {
            // Opskriften er ikke hentet endnu – husk koblingen til den ankommer.
            let meta = metadataCreatingIfNeeded(
                recordName: snapshot.id.uuidString, recordType: SyncSchema.cookEventType, in: context
            )
            meta.pendingRecipeID = recipeID.uuidString
        }
    }

    private func attachWaitingEvents(to recipe: Recipe, in context: ModelContext) {
        let target: String? = recipe.id.uuidString
        let descriptor = FetchDescriptor<SyncRecordMetadata>(predicate: #Predicate { $0.pendingRecipeID == target })
        let waiting = (try? context.fetch(descriptor)) ?? []
        for meta in waiting {
            if let eventID = UUID(uuidString: meta.recordName), let event = fetchCookEvent(eventID, in: context) {
                event.recipe = recipe
            }
            meta.pendingRecipeID = nil
        }
    }

    private func applyRemoteDeletion(recordName: String, recordType: CKRecord.RecordType, in context: ModelContext) {
        if let uuid = UUID(uuidString: recordName) {
            switch recordType {
            case SyncSchema.recipeType:
                if let recipe = fetchRecipe(uuid, in: context) {
                    context.delete(recipe)  // hændelser slettes via cascade
                }
            case SyncSchema.cookEventType:
                if let event = fetchCookEvent(uuid, in: context) {
                    context.delete(event)
                }
            default:
                break
            }
        }
        deleteMetadata(recordName: recordName, in: context)
    }

    private func fetchRecipe(_ id: UUID, in context: ModelContext) -> Recipe? {
        var descriptor = FetchDescriptor<Recipe>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func fetchCookEvent(_ id: UUID, in context: ModelContext) -> CookEvent? {
        var descriptor = FetchDescriptor<CookEvent>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func metadata(recordName: String, in context: ModelContext) -> SyncRecordMetadata? {
        var descriptor = FetchDescriptor<SyncRecordMetadata>(predicate: #Predicate { $0.recordName == recordName })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func metadataCreatingIfNeeded(recordName: String, recordType: String, in context: ModelContext) -> SyncRecordMetadata {
        if let existing = metadata(recordName: recordName, in: context) {
            return existing
        }
        let created = SyncRecordMetadata(recordName: recordName, recordType: recordType)
        context.insert(created)
        return created
    }

    private func storeSystemFields(of record: CKRecord, in context: ModelContext) {
        let meta = metadataCreatingIfNeeded(
            recordName: record.recordID.recordName, recordType: record.recordType, in: context
        )
        meta.systemFields = SyncRecordMapper.encodeSystemFields(of: record)
    }

    private func clearSystemFields(recordName: String, in context: ModelContext) {
        metadata(recordName: recordName, in: context)?.systemFields = nil
    }

    private func deleteMetadata(recordName: String, in context: ModelContext) {
        if let existing = metadata(recordName: recordName, in: context) {
            context.delete(existing)
        }
    }

    private func save(_ context: ModelContext) {
        do {
            try context.save()
        } catch {
            print("SyncService: kunne ikke gemme: \(error)")
        }
    }

    // MARK: - Diverse

    private func markSynced() {
        settings.lastSync = .now
        persistSettings()
    }

    private func persistSettings() {
        guard SyncEnvironment.isSyncAllowed else { return }
        store.saveSettings(settings)
    }
}

/// Ikke-isoleret delegate til CKSyncEngine, der sender alt videre til `SyncService` på main actor.
/// (CKSyncEngine holder sin delegate svagt, derfor holder `SyncService` en stærk reference.)
final class SyncEngineDelegateProxy: CKSyncEngineDelegate, @unchecked Sendable {
    private weak var service: SyncService?

    init(service: SyncService) {
        self.service = service
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await service?.handle(event, from: syncEngine)
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await service?.nextBatch(context, from: syncEngine)
    }
}
