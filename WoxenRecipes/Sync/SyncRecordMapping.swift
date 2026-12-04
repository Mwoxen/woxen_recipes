import CloudKit
import Foundation

// Rene (CloudKit-I/O-fri) dele af synkroniseringen: værdityper, CKRecord <-> værdier,
// konfliktregel og systemfelter. Alt her kan testes uden iCloud-konto og uden entitlements.

/// Navne der deles mellem app og CloudKit/schema.ckdb. Ændres de, skal skemaet ændres tilsvarende.
enum SyncSchema {
    static let zoneName = "Opskrifter"
    static let shareTitle = "Woxen Opskrifter"

    static let recipeType = "Recipe"
    static let cookEventType = "CookEvent"

    enum RecipeField {
        static let title = "title"
        static let servings = "servings"
        static let totalMinutes = "totalMinutes"
        static let ingredients = "ingredients"
        static let steps = "steps"
        static let tags = "tags"
        static let notes = "notes"
        static let isFavorite = "isFavorite"
        static let createdAt = "createdAt"
        static let modifiedAt = "modifiedAt"

        static let all: [String] = [
            title, servings, totalMinutes, ingredients, steps, tags, notes, isFavorite, createdAt, modifiedAt,
        ]
    }

    enum CookEventField {
        static let date = "date"
        static let recipeID = "recipeID"
        static let modifiedAt = "modifiedAt"

        static let all: [String] = [date, recipeID, modifiedAt]
    }

    /// Zonen i ejerens private database.
    static var ownerZoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    }

    static func recordID(for id: UUID, in zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
    }
}

/// Værdikopi af en `Recipe` – det der sendes til og modtages fra CloudKit.
struct RecipeSnapshot: Equatable {
    var id: UUID
    var title: String
    var servings: Int
    var totalMinutes: Int
    var ingredients: String
    var steps: String
    var tags: [String]
    var notes: String
    var isFavorite: Bool
    var createdAt: Date
    var modifiedAt: Date
}

/// Værdikopi af en `CookEvent`. Opskriften gemmes som UUID-streng i CloudKit (ingen CKReference).
struct CookEventSnapshot: Equatable {
    var id: UUID
    var date: Date
    var recipeID: UUID?
    var modifiedAt: Date
}

enum SyncRecordMapper {
    // MARK: Recipe

    static func populate(_ record: CKRecord, from s: RecipeSnapshot) {
        typealias F = SyncSchema.RecipeField
        record[F.title] = s.title
        record[F.servings] = Int64(s.servings)
        record[F.totalMinutes] = Int64(s.totalMinutes)
        record[F.ingredients] = s.ingredients
        record[F.steps] = s.steps
        record[F.tags] = s.tags
        record[F.notes] = s.notes
        record[F.isFavorite] = Int64(s.isFavorite ? 1 : 0)
        record[F.createdAt] = s.createdAt
        record[F.modifiedAt] = s.modifiedAt
    }

    static func makeRecord(from s: RecipeSnapshot, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(recordType: SyncSchema.recipeType, recordID: SyncSchema.recordID(for: s.id, in: zoneID))
        populate(record, from: s)
        return record
    }

    static func recipeSnapshot(from record: CKRecord) -> RecipeSnapshot? {
        typealias F = SyncSchema.RecipeField
        guard record.recordType == SyncSchema.recipeType,
              let id = UUID(uuidString: record.recordID.recordName)
        else { return nil }
        let createdAt = date(record, F.createdAt) ?? record.creationDate ?? Date(timeIntervalSince1970: 0)
        return RecipeSnapshot(
            id: id,
            title: string(record, F.title) ?? "",
            servings: int(record, F.servings) ?? 4,
            totalMinutes: int(record, F.totalMinutes) ?? 30,
            ingredients: string(record, F.ingredients) ?? "",
            steps: string(record, F.steps) ?? "",
            tags: record[F.tags] as? [String] ?? [],
            notes: string(record, F.notes) ?? "",
            isFavorite: (int(record, F.isFavorite) ?? 0) != 0,
            createdAt: createdAt,
            modifiedAt: date(record, F.modifiedAt) ?? record.modificationDate ?? createdAt
        )
    }

    // MARK: CookEvent

    static func populate(_ record: CKRecord, from s: CookEventSnapshot) {
        typealias F = SyncSchema.CookEventField
        record[F.date] = s.date
        if let recipeID = s.recipeID {
            record[F.recipeID] = recipeID.uuidString
        } else {
            record[F.recipeID] = nil
        }
        record[F.modifiedAt] = s.modifiedAt
    }

    static func makeRecord(from s: CookEventSnapshot, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(recordType: SyncSchema.cookEventType, recordID: SyncSchema.recordID(for: s.id, in: zoneID))
        populate(record, from: s)
        return record
    }

    static func cookEventSnapshot(from record: CKRecord) -> CookEventSnapshot? {
        typealias F = SyncSchema.CookEventField
        guard record.recordType == SyncSchema.cookEventType,
              let id = UUID(uuidString: record.recordID.recordName)
        else { return nil }
        let eventDate = date(record, F.date) ?? record.creationDate ?? Date(timeIntervalSince1970: 0)
        return CookEventSnapshot(
            id: id,
            date: eventDate,
            recipeID: string(record, F.recipeID).flatMap { UUID(uuidString: $0) },
            modifiedAt: date(record, F.modifiedAt) ?? record.modificationDate ?? eventDate
        )
    }

    // MARK: Systemfelter (change tag m.m.), så næste gem ikke giver serverRecordChanged

    static func encodeSystemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func recordFromSystemFields(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        let record = CKRecord(coder: coder)
        coder.finishDecoding()
        return record
    }

    // MARK: Hjælpere

    private static func string(_ record: CKRecord, _ key: String) -> String? {
        record[key] as? String
    }

    private static func date(_ record: CKRecord, _ key: String) -> Date? {
        record[key] as? Date
    }

    private static func int(_ record: CKRecord, _ key: String) -> Int? {
        if let number = record[key] as? NSNumber { return number.intValue }
        if let value = record[key] as? Int64 { return Int(value) }
        return nil
    }
}

/// Konfliktregel: den nyeste `modifiedAt` vinder.
enum SyncConflictResolver {
    /// CloudKit gemmer tidsstempler med millisekund-præcision, så forskelle under det ignoreres.
    static let tolerance: TimeInterval = 0.001

    /// Sand hvis den modtagne (remote) version skal overskrive den lokale.
    static func remoteWins(localModifiedAt: Date?, remoteModifiedAt: Date) -> Bool {
        guard let localModifiedAt else { return true }
        return remoteModifiedAt.timeIntervalSince(localModifiedAt) > tolerance
    }
}

/// En lokal ændring, der er registreret mens synkroniseringen ikke kørte (fx ingen iCloud-konto endnu).
/// Gemmes på disk og afleveres til CKSyncEngine, når den starter.
struct QueuedChange: Codable, Hashable {
    enum Kind: String, Codable {
        case save
        case delete
    }

    var kind: Kind
    var recordName: String

    func pendingChange(in zoneID: CKRecordZone.ID) -> CKSyncEngine.PendingRecordZoneChange {
        let recordID = CKRecord.ID(recordName: recordName, zoneID: zoneID)
        switch kind {
        case .save: return .saveRecord(recordID)
        case .delete: return .deleteRecord(recordID)
        }
    }
}

// MARK: - SwiftData <-> værdier

extension RecipeSnapshot {
    init(_ recipe: Recipe) {
        self.init(
            id: recipe.id,
            title: recipe.title,
            servings: recipe.servings,
            totalMinutes: recipe.totalMinutes,
            ingredients: recipe.ingredients,
            steps: recipe.steps,
            tags: recipe.tags,
            notes: recipe.notes,
            isFavorite: recipe.isFavorite,
            createdAt: recipe.createdAt,
            modifiedAt: recipe.modifiedAt
        )
    }

    func apply(to recipe: Recipe) {
        recipe.title = title
        recipe.servings = servings
        recipe.totalMinutes = totalMinutes
        recipe.ingredients = ingredients
        recipe.steps = steps
        recipe.tags = tags
        recipe.notes = notes
        recipe.isFavorite = isFavorite
        recipe.createdAt = createdAt
        recipe.modifiedAt = modifiedAt
    }

    func makeRecipe() -> Recipe {
        let recipe = Recipe(id: id)
        apply(to: recipe)
        return recipe
    }
}

extension CookEventSnapshot {
    /// `fallbackRecipeID` bruges for en hændelse, hvis opskrift endnu ikke er hentet.
    init(_ event: CookEvent, fallbackRecipeID: UUID? = nil) {
        self.init(id: event.id, date: event.date, recipeID: event.recipe?.id ?? fallbackRecipeID, modifiedAt: event.modifiedAt)
    }
}
