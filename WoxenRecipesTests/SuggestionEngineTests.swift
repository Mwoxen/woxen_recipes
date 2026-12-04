import XCTest
@testable import WoxenRecipes

final class SuggestionEngineTests: XCTestCase {
    typealias W = SuggestionEngine.Weights

    // MARK: - Fixtures

    /// Fast kalender: gregoriansk, dansk, Europe/Copenhagen.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        calendar.locale = Locale(identifier: "da_DK")
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Dato i marts 2026 kl. 18:00 dansk tid. 2. marts 2026 er en mandag, 7. marts en lørdag.
    private func march(_ day: Int, hour: Int = 18, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 3
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private var monday: Date { march(2) }
    private var saturday: Date { march(7) }

    private func daysBefore(_ days: Int, _ date: Date) -> Date {
        calendar.date(byAdding: .day, value: -days, to: date)!
    }

    private func recipe(
        _ title: String,
        tags: [String] = [],
        minutes: Int = 60,
        favorite: Bool = false,
        createdDaysAgo: Int = 365,
        cookedDaysAgo: [Int] = [],
        relativeTo now: Date
    ) -> SuggestionInput {
        SuggestionInput(
            title: title,
            tags: tags,
            totalMinutes: minutes,
            isFavorite: favorite,
            createdAt: daysBefore(createdDaysAgo, now),
            cookDates: cookedDaysAgo.map { daysBefore($0, now) }
        )
    }

    /// Kører motoren uden tilfældighed.
    private func run(_ recipes: [SuggestionInput], now: Date, limit: Int = 50) -> [Suggestion] {
        var generator = SeededGenerator(seed: 1)
        return SuggestionEngine.suggestions(
            for: recipes, now: now, calendar: calendar, limit: limit, jitter: 0, using: &generator
        )
    }

    private func suggestion(for input: SuggestionInput, in result: [Suggestion]) -> Suggestion? {
        result.first { $0.recipeID == input.id }
    }

    // MARK: - Exclusion

    func testRecipesCookedWithinLastSevenDaysAreExcluded() {
        let today = recipe("I dag", cookedDaysAgo: [0], relativeTo: monday)
        let sixDays = recipe("Seks dage", cookedDaysAgo: [6, 40], relativeTo: monday)
        let sevenDays = recipe("Syv dage", cookedDaysAgo: [7], relativeTo: monday)
        let never = recipe("Aldrig", relativeTo: monday)

        let ids = run([today, sixDays, sevenDays, never], now: monday).map(\.recipeID)

        XCTAssertFalse(ids.contains(today.id))
        XCTAssertFalse(ids.contains(sixDays.id), "Udelukkes, selvom den også er lavet for længe siden")
        XCTAssertTrue(ids.contains(sevenDays.id))
        XCTAssertTrue(ids.contains(never.id))
    }

    func testCookedLateYesterdayCountsAsOneDayAgoAndIsExcluded() {
        let now = march(3, hour: 0, minute: 30)
        let lateYesterday = SuggestionInput(
            title: "Sent i går",
            createdAt: march(1),
            cookDates: [march(2, hour: 23, minute: 45)]
        )
        XCTAssertTrue(run([lateYesterday], now: now).isEmpty)
    }

    func testEmptyInputGivesNoSuggestions() {
        XCTAssertTrue(run([], now: monday).isEmpty)
    }

    func testAllRecentlyCookedGivesNoSuggestions() {
        let a = recipe("A", cookedDaysAgo: [1], relativeTo: monday)
        let b = recipe("B", cookedDaysAgo: [3], relativeTo: monday)
        XCTAssertTrue(run([a, b], now: monday).isEmpty)
    }

    // MARK: - Overdue

    func testOverdueRecipeRanksAboveRecipeNotYetDue() {
        // Plejer hver uge, ikke lavet i 3 uger -> forhold 3.
        let overdue = recipe("Overdue", cookedDaysAgo: [21, 28, 35], relativeTo: monday)
        // Plejer hver 4. uge, lavet for 2 uger siden -> forhold 0,5.
        let notDue = recipe("Ikke på tide", cookedDaysAgo: [14, 42], relativeTo: monday)

        let result = run([notDue, overdue], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [overdue.id, notDue.id])
        let overdueSuggestion = suggestion(for: overdue, in: result)!
        let notDueSuggestion = suggestion(for: notDue, in: result)!
        XCTAssertEqual(overdueSuggestion.score, 3 * W.overdueWeight, accuracy: 0.0001)
        XCTAssertEqual(notDueSuggestion.score, 0.5 * W.overdueWeight, accuracy: 0.0001)
        XCTAssertEqual(overdueSuggestion.reasons, ["Ikke lavet i 3 uger – I plejer at lave den ca. hver uge"])
        XCTAssertTrue(notDueSuggestion.reasons.isEmpty, "Ikke på tide endnu giver ingen begrundelse")
    }

    func testOverdueReasonText() {
        // Lavet for 70 og 42 dage siden: interval 28 dage, 42 dage siden sidst.
        let input = recipe("Lasagne", cookedDaysAgo: [42, 70], relativeTo: monday)
        let result = run([input], now: monday)
        XCTAssertEqual(result.first?.reasons, ["Ikke lavet i 6 uger – I plejer at lave den ca. hver 4. uge"])
        XCTAssertEqual(result.first?.score ?? 0, 1.5 * W.overdueWeight, accuracy: 0.0001)
    }

    func testOverdueBoostIsCapped() {
        let veryOverdue = recipe("Meget", cookedDaysAgo: [100, 107], relativeTo: monday)  // forhold ~14
        let overdue = recipe("Lidt", cookedDaysAgo: [21, 28], relativeTo: monday)  // forhold 3
        let result = run([veryOverdue, overdue], now: monday)
        XCTAssertEqual(suggestion(for: veryOverdue, in: result)!.score, W.overdueRatioCap * W.overdueWeight, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: overdue, in: result)!.score, W.overdueRatioCap * W.overdueWeight, accuracy: 0.0001)
    }

    func testOverdueOrderingAmongSeveral() {
        let ratio1 = recipe("Forhold 1", cookedDaysAgo: [14, 28], relativeTo: monday)
        let ratio2 = recipe("Forhold 2", cookedDaysAgo: [14, 21], relativeTo: monday)
        let ratioHalf = recipe("Forhold 0,5", cookedDaysAgo: [10, 30], relativeTo: monday)
        let result = run([ratioHalf, ratio1, ratio2], now: monday)
        XCTAssertEqual(result.map(\.recipeID), [ratio2.id, ratio1.id, ratioHalf.id])
    }

    // MARK: - Cooked once

    func testCookedOnceBoostGrowsWithTimeAndIsCapped() {
        let recent = recipe("Nylig", cookedDaysAgo: [14], relativeTo: monday)
        let older = recipe("Ældre", cookedDaysAgo: [42], relativeTo: monday)
        let ancient = recipe("Gammel", cookedDaysAgo: [400], relativeTo: monday)

        let result = run([recent, older, ancient], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [ancient.id, older.id, recent.id])
        XCTAssertEqual(suggestion(for: recent, in: result)!.score, 2 * W.cookedOncePerWeek, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: older, in: result)!.score, 6 * W.cookedOncePerWeek, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: ancient, in: result)!.score, W.cookedOnceCap, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: older, in: result)!.reasons, ["Kun lavet én gang – for 6 uger siden"])
    }

    // MARK: - Same-day duplicates

    /// Samme kalenderdag som `date`, men `hours` timer tidligere.
    private func hoursBefore(_ hours: Int, _ date: Date) -> Date {
        calendar.date(byAdding: .hour, value: -hours, to: date)!
    }

    func testTwoEventsOnTheSameDayCountAsCookedOnce() {
        // Begge telefoner har trykket "Lavet i dag" samme dag for 30 dage siden.
        let day = daysBefore(30, monday)
        let input = SuggestionInput(
            title: "Dobbelt",
            totalMinutes: 60,
            createdAt: daysBefore(365, monday),
            cookDates: [day, hoursBefore(6, day)]
        )
        let result = run([input], now: monday)
        XCTAssertEqual(result.first!.score, 30.0 / 7 * W.cookedOncePerWeek, accuracy: 0.0001)
        XCTAssertEqual(result.first!.reasons, ["Kun lavet én gang – for 4 uger siden"])
    }

    func testSameDayDuplicatesDoNotShortenTheInterval() {
        // Lavet for 70 og 42 dage siden, den sidste dag registreret to gange.
        let day = daysBefore(42, monday)
        let input = SuggestionInput(
            title: "Lasagne",
            totalMinutes: 60,
            createdAt: daysBefore(365, monday),
            cookDates: [daysBefore(70, monday), day, hoursBefore(5, day)]
        )
        let result = run([input], now: monday)
        // Interval 28 dage (ikke 14), 42 dage siden -> forhold 1,5.
        XCTAssertEqual(result.first!.score, 1.5 * W.overdueWeight, accuracy: 0.0001)
        XCTAssertEqual(result.first!.reasons, ["Ikke lavet i 6 uger – I plejer at lave den ca. hver 4. uge"])
    }

    func testDuplicatesMatchSingleEventPerDay() {
        let single = recipe("Enkelt", cookedDaysAgo: [21, 28, 35], relativeTo: monday)
        var doubled = single
        doubled.id = UUID()
        doubled.cookDates = single.cookDates + single.cookDates.map { hoursBefore(1, $0) }
        let result = run([single, doubled], now: monday)
        XCTAssertEqual(
            suggestion(for: single, in: result)!.score,
            suggestion(for: doubled, in: result)!.score,
            accuracy: 0.0001
        )
        XCTAssertEqual(suggestion(for: single, in: result)!.reasons, suggestion(for: doubled, in: result)!.reasons)
    }

    // MARK: - Favorite

    func testFavoriteGetsBoostAndReason() {
        let plain = recipe("Almindelig", cookedDaysAgo: [30], relativeTo: monday)
        let favorite = recipe("Favorit", favorite: true, cookedDaysAgo: [30], relativeTo: monday)

        let result = run([plain, favorite], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [favorite.id, plain.id])
        let diff = suggestion(for: favorite, in: result)!.score - suggestion(for: plain, in: result)!.score
        XCTAssertEqual(diff, W.favorite, accuracy: 0.0001)
        XCTAssertTrue(suggestion(for: favorite, in: result)!.reasons.contains("Favorit"))
        XCTAssertFalse(suggestion(for: plain, in: result)!.reasons.contains("Favorit"))
    }

    // MARK: - Variety

    func testSharedTagWithRecentlyCookedRecipeIsPenalised() {
        let cookedYesterday = recipe("Bolognese", tags: ["Pasta"], cookedDaysAgo: [1], relativeTo: monday)
        let pasta = recipe("Carbonara", tags: ["pasta", "Hverdag"], cookedDaysAgo: [30], relativeTo: monday)
        let chicken = recipe("Kylling", tags: ["Kylling"], cookedDaysAgo: [30], relativeTo: monday)

        let result = run([cookedYesterday, pasta, chicken], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [chicken.id, pasta.id])
        let diff = suggestion(for: chicken, in: result)!.score - suggestion(for: pasta, in: result)!.score
        XCTAssertEqual(diff, W.varietyPenalty, accuracy: 0.0001)
    }

    func testVarietyPenaltyOnlyWithinThreeDays() {
        let cookedTwoDaysAgo = recipe("Bolognese", tags: ["Pasta"], cookedDaysAgo: [2], relativeTo: monday)
        let pasta = recipe("Carbonara", tags: ["Pasta"], cookedDaysAgo: [30], relativeTo: monday)
        let penalised = run([cookedTwoDaysAgo, pasta], now: monday)
        XCTAssertEqual(penalised.first!.score, 30.0 / 7 * W.cookedOncePerWeek - W.varietyPenalty, accuracy: 0.0001)

        let cookedThreeDaysAgo = recipe("Bolognese", tags: ["Pasta"], cookedDaysAgo: [3], relativeTo: monday)
        let notPenalised = run([cookedThreeDaysAgo, pasta], now: monday)
        XCTAssertEqual(notPenalised.first!.score, 30.0 / 7 * W.cookedOncePerWeek, accuracy: 0.0001)
    }

    func testRecipesWithoutTagsAreNotPenalised() {
        let cookedYesterday = recipe("Bolognese", tags: ["Pasta"], cookedDaysAgo: [1], relativeTo: monday)
        let untagged = recipe("Uden tags", relativeTo: monday)
        let result = run([cookedYesterday, untagged], now: monday)
        XCTAssertEqual(result.first!.score, W.neverCooked, accuracy: 0.0001)
    }

    // MARK: - Weekday / weekend

    func testWeekdayPrefersQuickAndPenalisesSlowDishes() {
        let quick = recipe("Hurtig", minutes: 30, createdDaysAgo: 365, relativeTo: monday)
        let medium = recipe("Mellem", minutes: 60, relativeTo: monday)
        let slow = recipe("Langsom", minutes: 120, relativeTo: monday)

        let result = run([slow, medium, quick], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [quick.id, medium.id, slow.id])
        XCTAssertEqual(suggestion(for: quick, in: result)!.score, W.neverCooked + W.weekdayQuickBonus, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: medium, in: result)!.score, W.neverCooked, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: slow, in: result)!.score, W.neverCooked - W.weekdaySlowPenalty, accuracy: 0.0001)
        XCTAssertTrue(suggestion(for: quick, in: result)!.reasons.contains("Hurtig hverdagsret"))
    }

    func testWeekdayBoundaries() {
        let exactly45 = recipe("45", minutes: 45, relativeTo: monday)
        let exactly90 = recipe("90", minutes: 90, relativeTo: monday)
        let result = run([exactly45, exactly90], now: monday)
        XCTAssertEqual(suggestion(for: exactly45, in: result)!.score, W.neverCooked + W.weekdayQuickBonus, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: exactly90, in: result)!.score, W.neverCooked - W.weekdaySlowPenalty, accuracy: 0.0001)
    }

    func testWeekendFavoursLongDishesAndWeekendTagWithoutPenalty() {
        let quick = recipe("Hurtig", minutes: 30, relativeTo: saturday)
        let slow = recipe("Flæskesteg", minutes: 180, relativeTo: saturday)
        let tagged = recipe("Burger", tags: ["weekend"], minutes: 40, relativeTo: saturday)

        let result = run([quick, slow, tagged], now: saturday)

        XCTAssertEqual(suggestion(for: quick, in: result)!.score, W.neverCooked, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: slow, in: result)!.score, W.neverCooked + W.weekendBonus, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: tagged, in: result)!.score, W.neverCooked + W.weekendBonus, accuracy: 0.0001)
        XCTAssertTrue(suggestion(for: slow, in: result)!.reasons.contains("God weekendret"))
        XCTAssertFalse(suggestion(for: quick, in: result)!.reasons.contains("Hurtig hverdagsret"))
        XCTAssertEqual(result.last?.recipeID, quick.id)
    }

    func testWeekdayClassificationForEveryDayOfTheWeek() {
        // 2.–8. marts 2026 = mandag–søndag. Tjekkes sent om aftenen dansk tid,
        // hvor UTC allerede er (næsten) næste dag om natten.
        let expectedWeekday = [2: true, 3: true, 4: true, 5: true, 6: false, 7: false, 8: false]
        for (day, isWeekday) in expectedWeekday {
            let now = march(day, hour: 23, minute: 30)
            let slow = recipe("Langsom", minutes: 120, relativeTo: now)
            let score = run([slow], now: now).first!.score
            let expected = isWeekday ? W.neverCooked - W.weekdaySlowPenalty : W.neverCooked + W.weekendBonus
            XCTAssertEqual(score, expected, accuracy: 0.0001, "Dag \(day). marts")
        }
    }

    // MARK: - Never cooked

    func testNeverCookedGetsSmallBonus() {
        let never = recipe("Aldrig", relativeTo: monday)
        let cookedOnceRecently = recipe("En gang", cookedDaysAgo: [7], relativeTo: monday)

        let result = run([cookedOnceRecently, never], now: monday)

        XCTAssertEqual(result.map(\.recipeID), [never.id, cookedOnceRecently.id])
        XCTAssertEqual(suggestion(for: never, in: result)!.score, W.neverCooked, accuracy: 0.0001)
        XCTAssertEqual(suggestion(for: never, in: result)!.reasons, ["Aldrig prøvet"])
    }

    func testNewlyCreatedNeverCookedRecipeGetsExtraBonus() {
        let new = recipe("Ny", createdDaysAgo: 2, relativeTo: monday)
        let result = run([new], now: monday)
        XCTAssertEqual(result.first!.score, W.neverCooked + W.newRecipeExtra, accuracy: 0.0001)
        XCTAssertEqual(result.first!.reasons, ["Ny opskrift – aldrig prøvet"])
    }

    // MARK: - Reasons

    func testReasonsAreOrderedByImportanceAndAtMostThree() {
        // Overdue (60) + favorit (15) + hurtig hverdagsret (10).
        let input = recipe("Alt", minutes: 20, favorite: true, cookedDaysAgo: [21, 28], relativeTo: monday)
        let reasons = run([input], now: monday).first!.reasons
        XCTAssertLessThanOrEqual(reasons.count, W.maxReasons)
        XCTAssertEqual(reasons, [
            "Ikke lavet i 3 uger – I plejer at lave den ca. hver uge",
            "Favorit",
            "Hurtig hverdagsret",
        ])
    }

    func testEverySuggestionHasAtMostMaxReasons() {
        let inputs = (0..<10).map { index in
            recipe("R\(index)", tags: ["weekend"], minutes: 20 + index * 15, favorite: index.isMultiple(of: 2),
                   cookedDaysAgo: index > 5 ? [10 + index, 30 + index] : [], relativeTo: saturday)
        }
        for suggestion in run(inputs, now: saturday) {
            XCTAssertLessThanOrEqual(suggestion.reasons.count, W.maxReasons)
        }
    }

    // MARK: - Limit and ordering

    private func manyRecipes(now: Date) -> [SuggestionInput] {
        (0..<10).map { index in
            recipe("Ret \(index)", minutes: 20 + index * 10, favorite: index % 3 == 0,
                   cookedDaysAgo: index.isMultiple(of: 2) ? [10 + index, 20 + 3 * index] : [8 + index * 5],
                   relativeTo: now)
        }
    }

    func testDefaultLimitIsFive() {
        let result = SuggestionEngine.suggestions(for: manyRecipes(now: monday), now: monday, calendar: calendar, seed: 7)
        XCTAssertEqual(result.count, 5)
    }

    func testCustomLimit() {
        let recipes = manyRecipes(now: monday)
        XCTAssertEqual(run(recipes, now: monday, limit: 3).count, 3)
        XCTAssertEqual(run(recipes, now: monday, limit: 0).count, 0)
        XCTAssertEqual(run(recipes, now: monday, limit: 100).count, recipes.count)
    }

    func testLimitKeepsTheHighestScores() {
        let recipes = manyRecipes(now: monday)
        let all = run(recipes, now: monday)
        let top3 = run(recipes, now: monday, limit: 3)
        XCTAssertEqual(top3, Array(all.prefix(3)))
    }

    func testResultsAreSortedByScoreDescending() {
        let result = SuggestionEngine.suggestions(
            for: manyRecipes(now: saturday), now: saturday, calendar: calendar, limit: 10, seed: 99
        )
        XCTAssertEqual(result.map(\.score), result.map(\.score).sorted(by: >))
    }

    // MARK: - Randomness

    func testSameSeedGivesSameResult() {
        let recipes = manyRecipes(now: monday)
        let first = SuggestionEngine.suggestions(for: recipes, now: monday, calendar: calendar, limit: 10, seed: 42)
        let second = SuggestionEngine.suggestions(for: recipes, now: monday, calendar: calendar, limit: 10, seed: 42)
        XCTAssertEqual(first, second)
    }

    func testDifferentSeedsChangeScoresWithinJitter() {
        let recipes = manyRecipes(now: monday)
        let base = run(recipes, now: monday)
        let seeded1 = SuggestionEngine.suggestions(for: recipes, now: monday, calendar: calendar, limit: 10, seed: 1)
        let seeded2 = SuggestionEngine.suggestions(for: recipes, now: monday, calendar: calendar, limit: 10, seed: 2)

        XCTAssertNotEqual(seeded1.map(\.score), seeded2.map(\.score))
        for suggestion in seeded1 {
            let baseScore = base.first { $0.recipeID == suggestion.recipeID }!.score
            XCTAssertGreaterThanOrEqual(suggestion.score, baseScore)
            XCTAssertLessThan(suggestion.score, baseScore + W.maxJitter)
        }
    }

    func testSeededGeneratorIsDeterministic() {
        var a = SeededGenerator(seed: 123)
        var b = SeededGenerator(seed: 123)
        var c = SeededGenerator(seed: 124)
        let seqA = (0..<5).map { _ in a.next() }
        let seqB = (0..<5).map { _ in b.next() }
        let seqC = (0..<5).map { _ in c.next() }
        XCTAssertEqual(seqA, seqB)
        XCTAssertNotEqual(seqA, seqC)
    }

    // MARK: - Text helpers

    func testDescribeSpan() {
        XCTAssertEqual(SuggestionEngine.describeSpan(days: 1), "1 dag")
        XCTAssertEqual(SuggestionEngine.describeSpan(days: 10), "10 dage")
        XCTAssertEqual(SuggestionEngine.describeSpan(days: 14), "2 uger")
        XCTAssertEqual(SuggestionEngine.describeSpan(days: 42), "6 uger")
        XCTAssertEqual(SuggestionEngine.describeSpan(days: 90), "3 måneder")
    }

    func testDescribeInterval() {
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 1), "hver dag")
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 3), "hver 3. dag")
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 7), "hver uge")
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 28), "hver 4. uge")
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 30), "hver 4. uge")
        XCTAssertEqual(SuggestionEngine.describeInterval(days: 90), "hver 3. måned")
    }
}
