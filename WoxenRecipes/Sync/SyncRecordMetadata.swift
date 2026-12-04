import Foundation
import SwiftData

/// Synkroniseringsdata pr. CloudKit-post, holdt adskilt fra `Recipe`/`CookEvent`.
/// - `systemFields`: CloudKits arkiverede systemfelter (change tag), så næste gem ikke konflikter.
/// - `pendingRecipeID`: en hentet `CookEvent`, hvis opskrift endnu ikke er hentet; kobles på,
///   når opskriften ankommer.
@Model
final class SyncRecordMetadata {
    @Attribute(.unique) var recordName: String
    var recordType: String
    var systemFields: Data?
    var pendingRecipeID: String?

    init(recordName: String, recordType: String, systemFields: Data? = nil, pendingRecipeID: String? = nil) {
        self.recordName = recordName
        self.recordType = recordType
        self.systemFields = systemFields
        self.pendingRecipeID = pendingRecipeID
    }
}
