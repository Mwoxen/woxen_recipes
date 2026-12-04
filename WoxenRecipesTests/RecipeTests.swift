import SwiftData
import XCTest
@testable import WoxenRecipes

final class RecipeTests: XCTestCase {
    func testParseTagsTrimsAndDeduplicates() {
        XCTAssertEqual(Recipe.parseTags(" Pasta, hverdag ,pasta,, "), ["Pasta", "hverdag"])
    }

    func testLinesSkipsBlankLines() {
        XCTAssertEqual(Recipe.lines(in: "1 løg\n\n  2 fed hvidløg  \n"), ["1 løg", "2 fed hvidløg"])
    }

    func testSearchMatchesTitleIngredientsAndTagsIgnoringCase() throws {
        let container = try ModelContainer(
            for: Recipe.self, CookEvent.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let recipe = Recipe(title: "Kylling i karry", ingredients: "600 g kyllingebryst\n2 dl fløde", tags: ["Hverdag"])
        context.insert(recipe)

        XCTAssertTrue(recipe.matches(""))
        XCTAssertTrue(recipe.matches("KARRY"))
        XCTAssertTrue(recipe.matches("flode"))  // uden accent
        XCTAssertTrue(recipe.matches("kylling hverdag"))
        XCTAssertFalse(recipe.matches("pasta"))
    }
}
