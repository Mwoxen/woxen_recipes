import Foundation
import SwiftData

/// En opskrift. Ingredienser og trin gemmes som tekst med én linje pr. ingrediens/trin,
/// så det er hurtigt at skrive ind på telefonen.
/// `id` og `modifiedAt` er med, så opskrifterne senere kan synkroniseres via iCloud.
@Model
final class Recipe {
    @Attribute(.unique) var id: UUID
    var title: String
    var servings: Int
    var totalMinutes: Int
    /// Én ingrediens pr. linje.
    var ingredients: String
    /// Ét trin pr. linje.
    var steps: String
    var tags: [String]
    var notes: String
    var isFavorite: Bool
    var createdAt: Date
    var modifiedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \CookEvent.recipe)
    var cookEvents: [CookEvent] = []

    init(
        id: UUID = UUID(),
        title: String = "",
        servings: Int = 4,
        totalMinutes: Int = 30,
        ingredients: String = "",
        steps: String = "",
        tags: [String] = [],
        notes: String = "",
        isFavorite: Bool = false,
        createdAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.servings = servings
        self.totalMinutes = totalMinutes
        self.ingredients = ingredients
        self.steps = steps
        self.tags = tags
        self.notes = notes
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.modifiedAt = createdAt
    }
}

extension Recipe {
    var ingredientLines: [String] { Self.lines(in: ingredients) }
    var stepLines: [String] { Self.lines(in: steps) }

    var lastCooked: Date? { cookEvents.map(\.date).max() }

    /// Sand hvis alle ord i søgningen findes i titel, ingredienser eller tags.
    /// Ser bort fra store/små bogstaver og accenter.
    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        return words.allSatisfy { word in
            title.localizedStandardContains(word)
                || ingredients.localizedStandardContains(word)
                || tags.contains { $0.localizedStandardContains(word) }
        }
    }

    static func lines(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// "Pasta, hverdag ,pasta" -> ["Pasta", "hverdag"]
    static func parseTags(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for part in text.split(separator: ",") {
            let tag = part.trimmingCharacters(in: .whitespaces)
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    /// Nøgle til sammenligning af tags uden hensyn til store/små bogstaver.
    static func tagKey(_ tag: String) -> String {
        tag.lowercased()
    }

    /// Alle tags på tværs af opskrifter, uden dubletter (uanset store/små bogstaver).
    /// Den første stavemåde beholdes; sorteret som i Finder.
    /// ["Pasta", "hverdag", "pasta"] -> ["hverdag", "Pasta"]
    static func uniqueTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags where seen.insert(tagKey(tag)).inserted {
            result.append(tag)
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Erstatter hvert indtastet tag med stavemåden fra et eksisterende tag,
    /// hvis de er ens uden hensyn til store/små bogstaver ("pasta" -> "Pasta").
    static func canonicalTags(_ tags: [String], existing: [String]) -> [String] {
        var spelling: [String: String] = [:]
        for tag in existing where spelling[tagKey(tag)] == nil {
            spelling[tagKey(tag)] = tag
        }
        return tags.map { spelling[tagKey($0)] ?? $0 }
    }

    /// Sand hvis opskriften har tagget (uanset store/små bogstaver).
    func hasTag(_ tag: String) -> Bool {
        let key = Self.tagKey(tag)
        return tags.contains { Self.tagKey($0) == key }
    }
}

extension PersistentModel {
    /// Sand hvis objektet er slettet (lokalt eller via sync) og ikke længere må læses.
    /// Brug den, før en visning læser felter på et objekt, der kan være slettet imens.
    var isDeletedOrDetached: Bool {
        isDeleted || modelContext == nil
    }
}
