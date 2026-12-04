#if DEBUG
import Foundation
import SwiftData

/// Eksempeldata til Xcode previews.
@MainActor
enum SampleData {
    static let container: ModelContainer = {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: Recipe.self, CookEvent.self, configurations: config)
        for recipe in makeRecipes() {
            container.mainContext.insert(recipe)
        }
        return container
    }()

    static func makeRecipes() -> [Recipe] {
        [
            Recipe(
                title: "Spaghetti bolognese",
                servings: 4,
                totalMinutes: 45,
                ingredients: "400 g hakket oksekød\n1 løg\n2 fed hvidløg\n1 dåse hakkede tomater\n400 g spaghetti",
                steps: "Brun kødet.\nTilsæt løg og hvidløg.\nTilsæt tomater og lad det simre 20 min.\nKog spaghetti og server.",
                tags: ["Pasta", "Hverdag"],
                isFavorite: true
            ),
            Recipe(
                title: "Kylling i karry",
                servings: 4,
                totalMinutes: 35,
                ingredients: "600 g kyllingebryst\n1 løg\n2 spsk karry\n2 dl fløde\nRis",
                steps: "Steg kyllingen.\nTilsæt løg og karry.\nTilsæt fløde og lad det simre.\nServer med ris.",
                tags: ["Kylling", "Hverdag"]
            ),
            Recipe(
                title: "Langtidsstegt flæskesteg",
                servings: 6,
                totalMinutes: 180,
                ingredients: "1,5 kg svinekam med svær\nGrovt salt\nLaurbærblade",
                steps: "Rids sværen og gnid med salt.\nSteg ved 160° i 2,5 time.\nSkru op til 250° til sværen popper.",
                tags: ["Weekend"]
            ),
        ]
    }
}
#endif
