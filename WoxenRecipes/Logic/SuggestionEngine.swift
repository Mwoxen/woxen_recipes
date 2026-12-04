import Foundation

// MARK: - Input / output

/// Det forslagsmotoren skal vide om én opskrift. Ren værditype, så motoren
/// kan testes uden SwiftData.
struct SuggestionInput: Equatable {
    var id: UUID
    var title: String
    var tags: [String]
    var totalMinutes: Int
    var isFavorite: Bool
    var createdAt: Date
    /// Alle datoer, hvor retten er lavet (rækkefølgen er ligegyldig).
    /// Flere datoer på samme kalenderdag tælles som én.
    var cookDates: [Date]

    init(
        id: UUID = UUID(),
        title: String,
        tags: [String] = [],
        totalMinutes: Int = 30,
        isFavorite: Bool = false,
        createdAt: Date,
        cookDates: [Date] = []
    ) {
        self.id = id
        self.title = title
        self.tags = tags
        self.totalMinutes = totalMinutes
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.cookDates = cookDates
    }
}

/// Ét forslag med point og op til `SuggestionEngine.Weights.maxReasons` korte begrundelser på dansk.
struct Suggestion: Equatable {
    var recipeID: UUID
    var score: Double
    var reasons: [String]
}

// MARK: - Random source

/// Lille deterministisk tilfældighedsgenerator (SplitMix64). Samme seed giver
/// samme talrække, så tests er reproducerbare, og "Nye forslag" blot kan skifte seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Engine

/// Pointmodel for "Hvad skal vi lave?". Hver opskrift får en score ud fra
/// historik, favorit, ugedag og variation; de højeste vises som forslag.
///
/// Alle "dage" regnes i kalenderdage (midnat til midnat) i den givne `Calendar`,
/// så "i går kl. 23" tæller som 1 dag siden, uanset klokkeslæt.
enum SuggestionEngine {

    /// Vægte og grænser. Point er en ren relativ skala – kun forskellene betyder noget.
    enum Weights {
        /// Retter lavet for færre end så mange dage siden (0–6 dage) udelukkes helt.
        static let excludeIfCookedWithinDays = 7

        /// "Overdue": point = min(dage siden sidst / typisk interval, loft) × vægt.
        /// Typisk interval = gennemsnitligt antal dage mellem retten er lavet (kræver ≥ 2 gange).
        /// En ret, der præcis er "på tide" (forhold 1,0), får 20 point; højst 60.
        static let overdueWeight: Double = 20
        static let overdueRatioCap: Double = 3
        /// Forholdet skal mindst være dette, før "Ikke lavet i …" bliver en begrundelse.
        static let overdueReasonMinRatio: Double = 1.0

        /// Retter lavet præcis én gang: point pr. uge siden, op til et loft.
        static let cookedOncePerWeek: Double = 2.5
        static let cookedOnceCap: Double = 20

        /// Favoritter får et fast tillæg.
        static let favorite: Double = 15

        /// Aldrig lavet: lille tillæg, så nye opskrifter bliver prøvet.
        static let neverCooked: Double = 10
        /// Ekstra tillæg til aldrig lavede opskrifter oprettet for færre end `newRecipeWithinDays` dage siden.
        static let newRecipeExtra: Double = 5
        static let newRecipeWithinDays = 14

        /// Variation: straf, hvis retten deler et tag (uanset store/små bogstaver)
        /// med en ret lavet for færre end `varietyWithinDays` dage siden (i dag, i går, i forgårs).
        static let varietyPenalty: Double = 20
        static let varietyWithinDays = 3

        /// Hverdag (man–tors): hurtige retter foretrækkes, lange straffes.
        static let weekdayQuickMaxMinutes = 45
        static let weekdayQuickBonus: Double = 10
        static let weekdaySlowMinMinutes = 90
        static let weekdaySlowPenalty: Double = 25

        /// Weekend (fre–søn): ingen straf; lille bonus til lange retter eller tagget "Weekend".
        static let weekendLongMinMinutes = 90
        static let weekendBonus: Double = 8
        static let weekendTag = "weekend"

        /// Tilfældigt tillæg i [0, maxJitter), så "Nye forslag" giver variation
        /// mellem retter med næsten samme score.
        static let maxJitter: Double = 4

        /// Højst så mange begrundelser pr. forslag.
        static let maxReasons = 3
    }

    /// Beregner forslag sorteret efter score (højest først).
    /// - Parameters:
    ///   - recipes: alle opskrifter inkl. datoer for, hvornår de er lavet.
    ///   - now: tidspunktet, forslagene gælder for.
    ///   - calendar: bruges til dage og ugedage (sæt tidszone i tests).
    ///   - limit: højst så mange forslag.
    ///   - jitter: maks. tilfældigt tillæg; 0 slår tilfældigheden fra.
    ///   - generator: tilfældighedskilde (fx `SeededGenerator`).
    static func suggestions<G: RandomNumberGenerator>(
        for recipes: [SuggestionInput],
        now: Date,
        calendar: Calendar,
        limit: Int = 5,
        jitter: Double = Weights.maxJitter,
        using generator: inout G
    ) -> [Suggestion] {
        guard limit > 0 else { return [] }
        let today = calendar.startOfDay(for: now)

        func daysAgo(_ date: Date) -> Int {
            let start = calendar.startOfDay(for: date)
            return calendar.dateComponents([.day], from: start, to: today).day ?? 0
        }

        // Tags fra retter lavet inden for de seneste `varietyWithinDays` dage.
        var recentTags = Set<String>()
        for recipe in recipes {
            let cookedRecently = recipe.cookDates.contains { date in
                let days = daysAgo(date)
                return days >= 0 && days < Weights.varietyWithinDays
            }
            if cookedRecently {
                for tag in recipe.tags {
                    recentTags.insert(normalized(tag))
                }
            }
        }

        let weekday = calendar.component(.weekday, from: now)  // 1 = søndag … 7 = lørdag
        let isWeekday = (2...5).contains(weekday)  // mandag–torsdag

        var results: [(suggestion: Suggestion, title: String)] = []

        for recipe in recipes {
            // Træk altid ét tilfældigt tal pr. opskrift, så talrækken ikke
            // afhænger af, hvilke retter der bliver udelukket.
            let randomValue = Double.random(in: 0..<1, using: &generator)

            // Én gang pr. kalenderdag: to registreringer samme dag (fx hvis begge
            // telefoner trykker "Lavet i dag") tæller som én, så de ikke giver et
            // kunstigt interval på 1 dag.
            let uniqueCookDays = Set(recipe.cookDates.map { calendar.startOfDay(for: $0) })
            let cookDays = uniqueCookDays.map { daysAgo($0) }.sorted()
            // Udeluk retter lavet for nylig (eller med en dato i fremtiden).
            if cookDays.contains(where: { $0 < Weights.excludeIfCookedWithinDays }) {
                continue
            }

            var score = 0.0
            // (bidrag, tekst) – sorteres efter bidrag, så de vigtigste begrundelser vises først.
            var reasons: [(weight: Double, text: String)] = []

            // Historik
            if cookDays.isEmpty {
                var bonus = Weights.neverCooked
                let isNew = daysAgo(recipe.createdAt) < Weights.newRecipeWithinDays
                if isNew {
                    bonus += Weights.newRecipeExtra
                }
                score += bonus
                reasons.append((bonus, isNew ? "Ny opskrift – aldrig prøvet" : "Aldrig prøvet"))
            } else if cookDays.count == 1 {
                let days = cookDays[0]
                let bonus = min(Double(days) / 7 * Weights.cookedOncePerWeek, Weights.cookedOnceCap)
                score += bonus
                reasons.append((bonus, "Kun lavet én gang – for \(describeSpan(days: days)) siden"))
            } else {
                let oldest = cookDays.max() ?? 0
                let newest = cookDays.min() ?? 0
                let interval = max(Double(oldest - newest) / Double(cookDays.count - 1), 1)
                let ratio = Double(newest) / interval
                let bonus = min(ratio, Weights.overdueRatioCap) * Weights.overdueWeight
                score += bonus
                if ratio >= Weights.overdueReasonMinRatio {
                    let text = "Ikke lavet i \(describeSpan(days: newest)) – I plejer at lave den ca. \(describeInterval(days: interval))"
                    reasons.append((bonus, text))
                }
            }

            // Favorit
            if recipe.isFavorite {
                score += Weights.favorite
                reasons.append((Weights.favorite, "Favorit"))
            }

            // Variation
            if recipe.tags.contains(where: { recentTags.contains(normalized($0)) }) {
                score -= Weights.varietyPenalty
            }

            // Ugedag
            if isWeekday {
                if recipe.totalMinutes <= Weights.weekdayQuickMaxMinutes {
                    score += Weights.weekdayQuickBonus
                    reasons.append((Weights.weekdayQuickBonus, "Hurtig hverdagsret"))
                } else if recipe.totalMinutes >= Weights.weekdaySlowMinMinutes {
                    score -= Weights.weekdaySlowPenalty
                }
            } else {
                let hasWeekendTag = recipe.tags.contains { normalized($0) == Weights.weekendTag }
                if hasWeekendTag || recipe.totalMinutes >= Weights.weekendLongMinMinutes {
                    score += Weights.weekendBonus
                    reasons.append((Weights.weekendBonus, "God weekendret"))
                }
            }

            score += randomValue * max(jitter, 0)

            let topReasons = reasons
                .enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.weight != rhs.element.weight {
                        return lhs.element.weight > rhs.element.weight
                    }
                    return lhs.offset < rhs.offset
                }
                .prefix(Weights.maxReasons)
                .map { $0.element.text }

            let suggestion = Suggestion(recipeID: recipe.id, score: score, reasons: Array(topReasons))
            results.append((suggestion: suggestion, title: recipe.title))
        }

        results.sort { lhs, rhs in
            if lhs.suggestion.score != rhs.suggestion.score {
                return lhs.suggestion.score > rhs.suggestion.score
            }
            if lhs.title != rhs.title {
                return lhs.title < rhs.title
            }
            return lhs.suggestion.recipeID.uuidString < rhs.suggestion.recipeID.uuidString
        }
        return results.prefix(limit).map { $0.suggestion }
    }

    /// Bekvemmelighed: brug et seed i stedet for en generator.
    static func suggestions(
        for recipes: [SuggestionInput],
        now: Date,
        calendar: Calendar,
        limit: Int = 5,
        seed: UInt64
    ) -> [Suggestion] {
        var generator = SeededGenerator(seed: seed)
        return suggestions(for: recipes, now: now, calendar: calendar, limit: limit, using: &generator)
    }

    // MARK: - Text helpers

    private static func normalized(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 10 -> "10 dage", 42 -> "6 uger", 90 -> "3 måneder".
    static func describeSpan(days: Int) -> String {
        if days < 14 {
            return days == 1 ? "1 dag" : "\(days) dage"
        }
        if days < 60 {
            let weeks = Int((Double(days) / 7).rounded())
            return "\(weeks) uger"
        }
        let months = Int((Double(days) / 30).rounded())
        return "\(months) måneder"
    }

    /// 1 -> "hver dag", 3 -> "hver 3. dag", 7 -> "hver uge", 28 -> "hver 4. uge", 90 -> "hver 3. måned".
    static func describeInterval(days: Double) -> String {
        if days < 6.5 {
            let n = max(Int(days.rounded()), 1)
            return n == 1 ? "hver dag" : "hver \(n). dag"
        }
        if days < 60 {
            let weeks = max(Int((days / 7).rounded()), 1)
            return weeks == 1 ? "hver uge" : "hver \(weeks). uge"
        }
        let months = max(Int((days / 30).rounded()), 1)
        return months == 1 ? "hver måned" : "hver \(months). måned"
    }
}
