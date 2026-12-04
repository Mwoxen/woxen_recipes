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
    /// Antal poster CloudKit har afvist, og som prøves igen senere.
    var failedRecordCount: Int { settings.failedChanges.count }
    var lastFailureMessage: String? { settings.lastFailureMessage }
    /// Sand efter skift af Apple-ID, indtil brugeren vælger at sende de lokale data op.
    var accountSwitched: Bool { settings.accountSwitched }

    private let store: SyncStateStore
    private var modelContainer: ModelContainer?
    private var container: CKContainer?
    private var engine: CKSyncEngine?
    private var engineDelegate: SyncEngineDelegateProxy?
    private var isStarting = false
    private var acceptingShareID: CKRecord.ID?
    private var accountObserver: NSObjectProtocol?
    /// Sat hvis noget fejlede under den igangværende afsendelse; så opdateres "sidst synkroniseret" ikke.
    private var sendHadFailures = false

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

        // Er det et andet Apple-ID end sidst (fx log ud og ind med en anden konto, mens appen var lukket)?
        if let current = await Self.fetchUserRecordName(in: container) {
            if let previous = settings.userRecordName, previous != current {
                forgetSyncStateForNewAccount()
            }
            if settings.userRecordName != current {
                settings.userRecordName = current
                persistSettings()
            }
        }
        guard engine == nil else { return }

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
            // Første start (eller efter nulstilling): opret zonen og send alt lokalt op –
            // dog ikke efter skift af Apple-ID; det skal brugeren selv vælge.
            if settings.role == .owner {
                newEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            if !settings.accountSwitched {
                enqueueAllLocalRecords()
            }
        }
        flushQueuedChanges()
        retryFailedChanges()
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
            retryFailedChanges()
            try? await engine?.fetchChanges()
        }
    }

    /// Push fra CloudKit (CKSyncEngine henter normalt selv; dette er et ekstra skub).
    func fetchChangesFromPush() async {
        guard let engine else { return }
        try? await engine.fetchChanges()
    }

    /// "Synkroniser nu": hent, læg alle lokale poster i kø (uændrede afgøres af konfliktreglen) og send.
    func syncNow() async {
        guard SyncEnvironment.isSyncAllowed else { return }
        syncError = nil
        if engine == nil {
            await start()
        }
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            retryFailedChanges()
            if !settings.accountSwitched {
                enqueueAllLocalRecords()
            }
            sendHadFailures = false
            try await engine.sendChanges()
            if !sendHadFailures && settings.failedChanges.isEmpty {
                markSynced()
            } else if syncError == nil {
                syncError = failureSummary()
            }
        } catch {
            syncError = error.localizedDescription
        }
    }

    /// Efter skift af Apple-ID: brugeren vælger at sende telefonens opskrifter til den nye konto.
    func uploadLocalRecordsToCurrentAccount() async {
        settings.accountSwitched = false
        persistSettings()
        if engine == nil {
            await start()
        } else {
            enqueueAllLocalRecords()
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
        // En ny lokal ændring erstatter en tidligere afvist ændring af samme post.
        let names = Set(changes.map(\.recordName))
        if settings.failedChanges.contains(where: { names.contains($0.recordName) }) {
            settings.failedChanges.removeAll { names.contains($0.recordName) }
            persistSettings()
        }
        if let engine, let zoneID {
            engine.state.add(pendingRecordZoneChanges: changes.map { $0.pendingChange(in: zoneID) })
        } else {
            // Motoren kører ikke (fx ingen iCloud-konto endnu): gem på disk til senere.
            settings.queuedChanges = SyncPolicy.merge(settings.queuedChanges, adding: changes)
            persistSettings()
        }
    }

    private func flushQueuedChanges() {
        guard let engine, let zoneID, !settings.queuedChanges.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: settings.queuedChanges.map { $0.pendingChange(in: zoneID) })
        settings.queuedChanges = []
        persistSettings()
    }

    /// Lægger afviste ændringer tilbage i motoren. Kaldes ved start, "Synkroniser nu" og når appen
    /// bliver aktiv – ikke i en løkke, så en varig fejl ikke giver uendelige forsøg.
    private func retryFailedChanges() {
        guard let engine, let zoneID, !settings.failedChanges.isEmpty else { return }
        let failed = settings.failedChanges
        settings.failedChanges = []
        persistSettings()
        engine.state.add(pendingRecordZoneChanges: failed.map { $0.pendingChange(in: zoneID) })
    }

    private func enqueueAllLocalRecords() {
        guard let context = modelContainer?.mainContext else { return }
        let recipeIDs = ((try? context.fetch(FetchDescriptor<Recipe>())) ?? []).map(\.id)
        let eventIDs = ((try? context.fetch(FetchDescriptor<CookEvent>())) ?? []).map(\.id)
        enqueue((recipeIDs + eventIDs).map { QueuedChange(kind: .save, recordName: $0.uuidString) })
    }

    /// Navne på poster, der er slettet lokalt, men hvor sletningen endnu ikke er sendt.
    private func pendingDeleteNames() -> Set<String> {
        SyncPolicy.pendingDeleteNames(
            pending: engine?.state.pendingRecordZoneChanges ?? [],
            queued: settings.queuedChanges + settings.failedChanges
        )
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
    /// Ved koldstart kan både `willConnectTo` og `userDidAcceptCloudKitShareWith` kalde den.
    func acceptShare(_ metadata: CKShare.Metadata) async {
        guard SyncEnvironment.isSyncAllowed else { return }
        // Ejeren har åbnet sit eget link – intet at gøre.
        guard metadata.participantRole != .owner else { return }
        let shareID = metadata.share.recordID
        let sharedZoneID = shareID.zoneID
        // Allerede i gang med netop denne invitation?
        if let acceptingShareID, acceptingShareID == shareID { return }
        // Allerede deltager i præcis denne zone? Så bare hent.
        if settings.role == .participant, settings.sharedZoneID == sharedZoneID {
            try? await engine?.fetchChanges()
            return
        }
        acceptingShareID = shareID
        defer { acceptingShareID = nil }

        let shareContainer = CKContainer(identifier: metadata.containerIdentifier)
        do {
            try await Self.accept(metadata, in: shareContainer)
        } catch {
            syncError = "Kunne ikke acceptere invitationen: \(error.localizedDescription)"
            return
        }
        stopEngine(clearState: true)
        settings.role = .participant
        settings.sharedZoneName = sharedZoneID.zoneName
        settings.sharedZoneOwnerName = sharedZoneID.ownerName
        settings.householdOwnerName = metadata.ownerIdentity.nameComponents.map {
            PersonNameComponentsFormatter.localizedString(from: $0, style: .default, options: [])
        }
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

    /// iCloud-brugerens record name, eller nil hvis det ikke kan hentes (fx offline).
    nonisolated private static func fetchUserRecordName(in container: CKContainer) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            container.fetchUserRecordID { recordID, _ in
                continuation.resume(returning: recordID?.recordName)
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
        case .sentDatabaseChanges(let sent):
            handleSentDatabaseChanges(sent)
        case .fetchedRecordZoneChanges(let changes):
            handleFetchedRecordZoneChanges(changes)
        case .sentRecordZoneChanges(let sent):
            handleSentRecordZoneChanges(sent, engine: syncEngine)
        case .willFetchChanges:
            isSyncing = true
        case .willSendChanges:
            isSyncing = true
            sendHadFailures = false
        case .didFetchChanges:
            isSyncing = false
            if !sendHadFailures && settings.failedChanges.isEmpty {
                markSynced()
            }
        case .didSendChanges:
            isSyncing = false
            if !sendHadFailures && settings.failedChanges.isEmpty {
                markSynced()
            }
        default:
            break
        }
    }

    private func handleAccountChange(_ change: CKSyncEngine.Event.AccountChange) {
        switch change.changeType {
        case .signIn(let currentUser):
            let previous = settings.userRecordName
            settings.userRecordName = currentUser.recordName
            if let previous, previous != currentUser.recordName {
                settings.accountSwitched = true
            }
            persistSettings()
            if settings.role == .owner, let zoneID {
                engine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            if !settings.accountSwitched {
                enqueueAllLocalRecords()
            }
        case .signOut:
            // Samme person logger typisk ind igen: behold ventende sletninger til da.
            resetAfterAccountLoss()
            status = .noAccount
        case .switchAccounts(_, let currentUser):
            // Andet Apple-ID: behold lokale data, men send dem ikke stille op i den nye konto.
            forgetSyncStateForNewAccount()
            settings.userRecordName = currentUser.recordName
            persistSettings()
            Task { await start() }
        @unknown default:
            break
        }
    }

    /// Log ud: stop og glem sync-tilstanden, men behold lokale opskrifter og ventende sletninger.
    private func resetAfterAccountLoss() {
        stopEngine(clearState: true)
        clearHousehold()
        persistSettings()
    }

    /// Andet Apple-ID: glem alt sync-relateret inkl. køer (de hører til den gamle konto).
    private func forgetSyncStateForNewAccount() {
        stopEngine(clearState: true, keepPendingDeletes: false)
        clearHousehold()
        settings.queuedChanges = []
        settings.failedChanges = []
        settings.lastFailureMessage = nil
        settings.lastSync = nil
        settings.accountSwitched = true
        persistSettings()
    }

    private func clearHousehold() {
        settings.role = .owner
        settings.sharedZoneName = nil
        settings.sharedZoneOwnerName = nil
        settings.householdOwnerName = nil
    }

    /// Stopper motoren. Med `clearState` slettes motorens tilstandsfil og metadata – ventende
    /// sletninger flyttes først over i køen på disk, så slettede poster ikke genopstår.
    private func stopEngine(clearState: Bool, keepPendingDeletes: Bool = true) {
        if clearState, keepPendingDeletes, let engine {
            let deletes = SyncPolicy.pendingDeletes(in: engine.state.pendingRecordZoneChanges)
            if !deletes.isEmpty {
                settings.queuedChanges = SyncPolicy.merge(settings.queuedChanges, adding: deletes)
                persistSettings()
            }
        }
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

    private func handleSentDatabaseChanges(_ sent: CKSyncEngine.Event.SentDatabaseChanges) {
        for failure in sent.failedZoneSaves {
            sendHadFailures = true
            let message = "Kunne ikke oprette iCloud-zonen: \(failure.error.localizedDescription)"
            syncError = message
            settings.lastFailureMessage = message
            persistSettings()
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
        let pendingDeletes = pendingDeleteNames()
        var resend: [QueuedChange] = []

        // Opskrifter før hændelser, så hændelser kan kobles på deres opskrift.
        for record in records where record.recordType == SyncSchema.recipeType {
            guard !pendingDeletes.contains(record.recordID.recordName) else { continue }
            storeSystemFields(of: record, in: context)
            if let snapshot = SyncRecordMapper.recipeSnapshot(from: record),
               applyRemote(snapshot, in: context) == .keepLocalAndResend {
                resend.append(QueuedChange(kind: .save, recordName: record.recordID.recordName))
            }
        }
        for record in records where record.recordType == SyncSchema.cookEventType {
            guard !pendingDeletes.contains(record.recordID.recordName) else { continue }
            storeSystemFields(of: record, in: context)
            if let snapshot = SyncRecordMapper.cookEventSnapshot(from: record),
               applyRemote(snapshot, in: context) == .keepLocalAndResend {
                resend.append(QueuedChange(kind: .save, recordName: record.recordID.recordName))
            }
        }
        for deletion in changes.deletions where deletion.recordID.zoneID.zoneName == SyncSchema.zoneName {
            applyRemoteDeletion(recordName: deletion.recordID.recordName, recordType: deletion.recordType, in: context)
        }
        save(context)
        // Den lokale kopi var nyere end den hentede: send den, så begge telefoner ender ens.
        enqueue(resend)
    }

    private func handleSentRecordZoneChanges(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        guard let context = modelContainer?.mainContext else { return }
        var succeeded = Set<String>()
        for record in sent.savedRecords {
            storeSystemFields(of: record, in: context)
            succeeded.insert(record.recordID.recordName)
        }
        for recordID in sent.deletedRecordIDs {
            deleteMetadata(recordName: recordID.recordName, in: context)
            succeeded.insert(recordID.recordName)
        }

        var retryNow: [CKSyncEngine.PendingRecordZoneChange] = []
        var newDatabaseChanges: [CKSyncEngine.PendingDatabaseChange] = []
        var parked: [QueuedChange] = []
        var parkedPending: [CKSyncEngine.PendingRecordZoneChange] = []
        var shareEnded = false
        var lastMessage: String?

        for failure in sent.failedRecordSaves {
            let record = failure.record
            let recordID = record.recordID
            let action = SyncPolicy.failureAction(for: failure.error.code, isDelete: false, role: settings.role)
            switch action {
            case .resolveConflict:
                guard let serverRecord = failure.error.serverRecord else {
                    retryNow.append(.saveRecord(recordID))
                    continue
                }
                storeSystemFields(of: serverRecord, in: context)
                if resolveConflict(serverRecord: serverRecord, in: context) {
                    retryNow.append(.saveRecord(recordID))
                }
            case .engineRetries:
                break
            case .retryNow:
                retryNow.append(.saveRecord(recordID))
            case .recreateZoneAndRetry:
                clearSystemFields(recordName: recordID.recordName, in: context)
                newDatabaseChanges.append(.saveZone(CKRecordZone(zoneID: recordID.zoneID)))
                retryNow.append(.saveRecord(recordID))
            case .shareEnded:
                shareEnded = true
            case .deletedRemotely:
                // Posten er slettet af den anden telefon: slet den også her i stedet for at genskabe den.
                applyRemoteDeletion(recordName: recordID.recordName, recordType: record.recordType, in: context)
            case .done:
                break
            case .park:
                sendHadFailures = true
                lastMessage = failure.error.localizedDescription
                parked.append(QueuedChange(kind: .save, recordName: recordID.recordName))
                parkedPending.append(.saveRecord(recordID))
            }
        }

        for (recordID, error) in sent.failedRecordDeletes {
            let action = SyncPolicy.failureAction(for: error.code, isDelete: true, role: settings.role)
            switch action {
            case .done, .deletedRemotely:
                deleteMetadata(recordName: recordID.recordName, in: context)
            case .engineRetries:
                break
            case .retryNow, .resolveConflict, .recreateZoneAndRetry:
                retryNow.append(.deleteRecord(recordID))
            case .shareEnded:
                shareEnded = true
            case .park:
                sendHadFailures = true
                lastMessage = error.localizedDescription
                parked.append(QueuedChange(kind: .delete, recordName: recordID.recordName))
                parkedPending.append(.deleteRecord(recordID))
            }
        }

        save(context)

        // Lykkede poster fjernes fra listen over afviste.
        if settings.failedChanges.contains(where: { succeeded.contains($0.recordName) }) {
            settings.failedChanges.removeAll { succeeded.contains($0.recordName) }
            if settings.failedChanges.isEmpty { settings.lastFailureMessage = nil }
            persistSettings()
        }

        if shareEnded {
            syncError = "Delingen er stoppet. Opskrifterne er stadig gemt på telefonen."
            becomeOwnerAfterShareEnded()
            return
        }
        if !parked.isEmpty {
            // Fjern fra motoren (ingen uendelige forsøg) og gem på disk til næste forsøg.
            engine.state.remove(pendingRecordZoneChanges: parkedPending)
            settings.failedChanges = SyncPolicy.merge(settings.failedChanges, adding: parked)
            if let lastMessage {
                settings.lastFailureMessage = lastMessage
            }
            persistSettings()
            syncError = failureSummary()
        }
        if !newDatabaseChanges.isEmpty {
            engine.state.add(pendingDatabaseChanges: newDatabaseChanges)
        }
        if !retryNow.isEmpty {
            engine.state.add(pendingRecordZoneChanges: retryNow)
        }
    }

    private func failureSummary() -> String {
        let count = settings.failedChanges.count
        let reason = settings.lastFailureMessage.map { " (\($0))" } ?? ""
        if count == 0 {
            return settings.lastFailureMessage ?? "Synkroniseringen fejlede."
        }
        return "\(count) \(count == 1 ? "post" : "poster") kunne ikke sendes\(reason). Prøver igen senere."
    }

    /// Serveren havde en nyere version end den, vi sendte. Nyeste `modifiedAt` vinder.
    /// Returnerer sand hvis den lokale version skal sendes igen.
    private func resolveConflict(serverRecord: CKRecord, in context: ModelContext) -> Bool {
        switch serverRecord.recordType {
        case SyncSchema.recipeType:
            guard let remote = SyncRecordMapper.recipeSnapshot(from: serverRecord),
                  let local = fetchRecipe(remote.id, in: context) else { return false }
            if SyncConflictResolver.remoteWins(localModifiedAt: local.modifiedAt, remoteModifiedAt: remote.modifiedAt) {
                remote.apply(to: local)
                attachWaitingEvents(to: local, in: context)
                return false
            }
            return true
        case SyncSchema.cookEventType:
            guard let remote = SyncRecordMapper.cookEventSnapshot(from: serverRecord),
                  let local = fetchCookEvent(remote.id, in: context) else { return false }
            if SyncConflictResolver.remoteWins(localModifiedAt: local.modifiedAt, remoteModifiedAt: remote.modifiedAt) {
                _ = applyRemote(remote, in: context)
                return false
            }
            return true
        default:
            return false
        }
    }

    func nextBatch(
        _ sendContext: CKSyncEngine.SendChangesContext,
        from syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine, let zoneID, let context = modelContainer?.mainContext else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { sendContext.options.scope.contains($0) }

        // Byg posterne her på main actor; recordProvider slår dem blot op.
        var records: [CKRecord.ID: CKRecord] = [:]
        var sendable: [CKSyncEngine.PendingRecordZoneChange] = []
        var stale: [CKSyncEngine.PendingRecordZoneChange] = []

        for change in pending {
            switch change {
            case .saveRecord(let recordID):
                if recordID.zoneID.zoneName == zoneID.zoneName, let record = makeRecord(for: recordID, in: context) {
                    records[recordID] = record
                    sendable.append(change)
                } else {
                    // Posten findes ikke længere lokalt (slettet) – intet at sende.
                    stale.append(change)
                }
            case .deleteRecord:
                sendable.append(change)
            @unknown default:
                stale.append(change)
            }
        }

        if !stale.isEmpty {
            syncEngine.state.remove(pendingRecordZoneChanges: stale)
        }
        guard !sendable.isEmpty else { return nil }
        let provider = records
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: sendable) { recordID in
            provider[recordID]
        }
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

    /// Anvender en hentet opskrift. Kalderen har allerede frasorteret poster med ventende sletning.
    private func applyRemote(_ snapshot: RecipeSnapshot, in context: ModelContext) -> RemoteApplyDecision {
        let existing = fetchRecipe(snapshot.id, in: context)
        let decision = SyncPolicy.remoteApplyDecision(
            localModifiedAt: existing?.modifiedAt,
            remoteModifiedAt: snapshot.modifiedAt,
            hasPendingDelete: false
        )
        let recipe: Recipe
        if let existing {
            recipe = existing
            if decision == .applyRemote {
                snapshot.apply(to: existing)
            }
        } else {
            recipe = snapshot.makeRecipe()
            context.insert(recipe)
        }
        attachWaitingEvents(to: recipe, in: context)
        return decision
    }

    /// Anvender en hentet hændelse. Kalderen har allerede frasorteret poster med ventende sletning.
    private func applyRemote(_ snapshot: CookEventSnapshot, in context: ModelContext) -> RemoteApplyDecision {
        let recipe = snapshot.recipeID.flatMap { fetchRecipe($0, in: context) }
        let existing = fetchCookEvent(snapshot.id, in: context)
        let decision = SyncPolicy.remoteApplyDecision(
            localModifiedAt: existing?.modifiedAt,
            remoteModifiedAt: snapshot.modifiedAt,
            hasPendingDelete: false
        )
        guard decision == .applyRemote else { return decision }

        if let existing {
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
        return decision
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

    /// Sletter en post lokalt, fordi den er slettet i iCloud. For en opskrift sendes også
    /// sletning af dens hændelser, så de ikke bliver liggende som forældreløse i iCloud.
    private func applyRemoteDeletion(recordName: String, recordType: CKRecord.RecordType, in context: ModelContext) {
        if let uuid = UUID(uuidString: recordName) {
            switch recordType {
            case SyncSchema.recipeType:
                if let recipe = fetchRecipe(uuid, in: context) {
                    let eventNames = recipe.cookEvents.map(\.id.uuidString)
                    context.delete(recipe)  // hændelser slettes lokalt via cascade
                    for name in eventNames {
                        deleteMetadata(recordName: name, in: context)
                    }
                    enqueue(eventNames.map { QueuedChange(kind: .delete, recordName: $0) })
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
