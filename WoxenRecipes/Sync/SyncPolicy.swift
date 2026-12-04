import CloudKit
import Foundation

// Rene beslutningsregler for synkroniseringen (ingen CloudKit-I/O), så de kan unit-testes.

/// Hvad der skal ske med en modtaget (remote) post i forhold til den lokale kopi.
enum RemoteApplyDecision: Equatable {
    /// Posten er slettet lokalt og sletningen venter på at blive sendt – genopret den ikke.
    case skipPendingDelete
    /// Den modtagne version er nyest (eller findes ikke lokalt) – brug den.
    case applyRemote
    /// Den lokale version er nyest – behold den og send den igen, så begge telefoner ender ens.
    case keepLocalAndResend
    /// Samme version (inden for tolerancen) – intet at gøre.
    case noChange
}

/// Hvad der skal ske med en post, som CloudKit afviste at gemme eller slette.
enum SyncFailureAction: Equatable {
    /// `serverRecordChanged`: flet efter nyeste `modifiedAt`.
    case resolveConflict
    /// Midlertidig fejl: CKSyncEngine beholder ændringen og prøver selv igen.
    case engineRetries
    /// Fejlede kun fordi en anden post i samme batch fejlede – læg i kø igen med det samme.
    case retryNow
    /// Ejerens zone mangler: opret zonen og send igen.
    case recreateZoneAndRetry
    /// Deltageren har mistet adgang til den delte zone.
    case shareEnded
    /// Gem fejlede med `unknownItem`: posten er slettet på serveren – slet den lokalt.
    case deletedRemotely
    /// Sletning af noget, der allerede er væk – færdig.
    case done
    /// Varig fejl (fx skema ikke udrullet, kvote, rettigheder): gem ændringen, så den
    /// prøves igen ved næste start, "Synkroniser nu" eller når appen bliver aktiv.
    case park
}

enum SyncPolicy {
    static func remoteApplyDecision(
        localModifiedAt: Date?,
        remoteModifiedAt: Date,
        hasPendingDelete: Bool
    ) -> RemoteApplyDecision {
        if hasPendingDelete { return .skipPendingDelete }
        guard let localModifiedAt else { return .applyRemote }
        if SyncConflictResolver.remoteWins(localModifiedAt: localModifiedAt, remoteModifiedAt: remoteModifiedAt) {
            return .applyRemote
        }
        if SyncConflictResolver.remoteWins(localModifiedAt: remoteModifiedAt, remoteModifiedAt: localModifiedAt) {
            return .keepLocalAndResend
        }
        return .noChange
    }

    static func failureAction(for code: CKError.Code, isDelete: Bool, role: SyncRole) -> SyncFailureAction {
        switch code {
        case .serverRecordChanged:
            return isDelete ? .retryNow : .resolveConflict
        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
             .requestRateLimited, .operationCancelled:
            return .engineRetries
        case .batchRequestFailed:
            return .retryNow
        case .zoneNotFound, .userDeletedZone:
            if role == .participant { return .shareEnded }
            return isDelete ? .done : .recreateZoneAndRetry
        case .unknownItem:
            return isDelete ? .done : .deletedRemotely
        default:
            return .park
        }
    }

    /// Navne på poster med en ventende sletning – i motoren eller i køen på disk.
    static func pendingDeleteNames(
        pending: [CKSyncEngine.PendingRecordZoneChange],
        queued: [QueuedChange]
    ) -> Set<String> {
        var names = Set(queued.filter { $0.kind == .delete }.map(\.recordName))
        for change in pending {
            if case .deleteRecord(let recordID) = change {
                names.insert(recordID.recordName)
            }
        }
        return names
    }

    /// Ventende sletninger i motoren som kø-elementer (så de kan overleve en nulstilling af motoren).
    static func pendingDeletes(in pending: [CKSyncEngine.PendingRecordZoneChange]) -> [QueuedChange] {
        pending.compactMap { change in
            if case .deleteRecord(let recordID) = change {
                return QueuedChange(kind: .delete, recordName: recordID.recordName)
            }
            return nil
        }
    }

    /// Lægger ændringer i en kø; den nyeste ændring pr. post vinder.
    static func merge(_ existing: [QueuedChange], adding changes: [QueuedChange]) -> [QueuedChange] {
        var result = existing
        for change in changes {
            result.removeAll { $0.recordName == change.recordName }
            result.append(change)
        }
        return result
    }
}
