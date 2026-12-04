import XCTest
@testable import WoxenRecipes

final class IngredientScalerTests: XCTestCase {
    private func scale(_ line: String, _ factor: Double) -> String {
        IngredientScaler.scale(line, by: factor)
    }

    // MARK: - Uændrede linjer

    func testFactorOneReturnsLineUnchanged() {
        XCTAssertEqual(scale("400 g hakket oksekød", 1), "400 g hakket oksekød")
        XCTAssertEqual(scale("1,50 kg kartofler", 1), "1,50 kg kartofler")
        XCTAssertEqual(scale("1/2 tsk salt", 1), "1/2 tsk salt")
    }

    func testLinesWithoutLeadingNumberAreUnchanged() {
        XCTAssertEqual(scale("Salt og peber", 2), "Salt og peber")
        XCTAssertEqual(scale("Ris", 3), "Ris")
        XCTAssertEqual(scale("Grovt salt, ca. 2 spsk", 2), "Grovt salt, ca. 2 spsk")
        XCTAssertEqual(scale("", 2), "")
    }

    func testInvalidFactorReturnsLineUnchanged() {
        XCTAssertEqual(scale("400 g mel", 0), "400 g mel")
        XCTAssertEqual(scale("400 g mel", -1), "400 g mel")
        XCTAssertEqual(scale("400 g mel", .nan), "400 g mel")
        XCTAssertEqual(scale("400 g mel", .infinity), "400 g mel")
    }

    // MARK: - Heltal

    func testScalesIntegers() {
        XCTAssertEqual(scale("400 g hakket oksekød", 2), "800 g hakket oksekød")
        XCTAssertEqual(scale("400 g hakket oksekød", 1.5), "600 g hakket oksekød")
        XCTAssertEqual(scale("400 g hakket oksekød", 0.5), "200 g hakket oksekød")
        XCTAssertEqual(scale("1 løg", 3), "3 løg")
    }

    func testIntegerScaledToDecimalUsesDanishComma() {
        XCTAssertEqual(scale("1 løg", 1.5), "1,5 løg")
        XCTAssertEqual(scale("3 æg", 0.5), "1,5 æg")
    }

    func testRoundingDependsOnSize() {
        // Fra 10 og op: hele tal.
        XCTAssertEqual(scale("400 g mel", 1.0 / 3.0), "133 g mel")
        XCTAssertEqual(scale("7 dl mælk", 1.5), "11 dl mælk")
        XCTAssertEqual(scale("25 g smør", 0.5), "13 g smør")
        // Fra 1 til under 10: højst 1 decimal.
        XCTAssertEqual(scale("5 dl fløde", 1.0 / 3.0), "1,7 dl fløde")
        XCTAssertEqual(scale("2 dl ris", 1.25), "2,5 dl ris")
        // Under 1: højst 2 decimaler.
        XCTAssertEqual(scale("1 dl fløde", 2.0 / 3.0), "0,67 dl fløde")
        XCTAssertEqual(scale("1 dl fløde", 1.0 / 3.0), "0,33 dl fløde")
    }

    func testValueJustBelowTenRoundsUpToTen() {
        XCTAssertEqual(scale("3 dl vand", 3.32), "10 dl vand")
    }

    func testOnlyLeadingQuantityIsScaled() {
        XCTAssertEqual(scale("1 dåse (400 g) hakkede tomater", 2), "2 dåse (400 g) hakkede tomater")
        XCTAssertEqual(scale("2 spsk karry, gerne 3", 2), "4 spsk karry, gerne 3")
    }

    func testNumberDirectlyFollowedByUnit() {
        XCTAssertEqual(scale("400g spaghetti", 2), "800g spaghetti")
    }

    func testPreservesLeadingWhitespace() {
        XCTAssertEqual(scale("  2 æg", 2), "  4 æg")
    }

    func testQuantityOnly() {
        XCTAssertEqual(scale("4", 1.5), "6")
    }

    // MARK: - Decimaltal

    func testScalesDanishDecimals() {
        XCTAssertEqual(scale("1,5 kg svinekam", 2), "3 kg svinekam")
        XCTAssertEqual(scale("1,5 kg svinekam", 0.5), "0,75 kg svinekam")
        XCTAssertEqual(scale("2,5 dl mælk", 3), "7,5 dl mælk")
        XCTAssertEqual(scale("0,25 l vand", 2), "0,5 l vand")
    }

    func testScalesDotDecimals() {
        XCTAssertEqual(scale("1.5 kg kartofler", 2), "3 kg kartofler")
    }

    func testDotWithThreeDigitsIsThousandsSeparator() {
        XCTAssertEqual(scale("1.000 g mel", 0.5), "500 g mel")
    }

    func testDropsTrailingZeros() {
        XCTAssertEqual(scale("1,50 kg kartofler", 2), "3 kg kartofler")
        XCTAssertEqual(scale("1,2 kg kartofler", 1.5), "1,8 kg kartofler")
        XCTAssertEqual(scale("1,05 kg kartofler", 2), "2,1 kg kartofler")
    }

    func testCommaNotFollowedByDigitIsNotADecimal() {
        XCTAssertEqual(scale("2, store løg", 2), "4, store løg")
    }

    func testTinyPositiveAmountIsNeverZero() {
        XCTAssertEqual(scale("0,01 g safran", 0.25), "0,01 g safran")
    }

    // MARK: - Brøker

    func testScalesSimpleFractions() {
        XCTAssertEqual(scale("1/2 tsk salt", 2), "1 tsk salt")
        XCTAssertEqual(scale("1/2 tsk salt", 3), "1½ tsk salt")
        XCTAssertEqual(scale("1/2 tsk salt", 0.5), "¼ tsk salt")
        XCTAssertEqual(scale("3/4 dl sukker", 2), "1½ dl sukker")
        XCTAssertEqual(scale("1/3 dl olie", 2), "⅔ dl olie")
    }

    func testScalesUnicodeFractions() {
        XCTAssertEqual(scale("½ tsk salt", 2), "1 tsk salt")
        XCTAssertEqual(scale("½ tsk salt", 3), "1½ tsk salt")
        XCTAssertEqual(scale("¼ l fløde", 2), "½ l fløde")
        XCTAssertEqual(scale("¾ dl vand", 2), "1½ dl vand")
        XCTAssertEqual(scale("¾ dl vand", 4), "3 dl vand")
    }

    func testScalesMixedNumbers() {
        XCTAssertEqual(scale("1½ dl mælk", 2), "3 dl mælk")
        XCTAssertEqual(scale("1 ½ dl mælk", 2), "3 dl mælk")
        XCTAssertEqual(scale("1 1/2 dl mælk", 2), "3 dl mælk")
        XCTAssertEqual(scale("1 1/2 dl mælk", 1.5), "2¼ dl mælk")
    }

    func testFractionThatDoesNotMatchAGlyphFallsBackToDecimals() {
        // 1/2 × 1,2 = 0,6
        XCTAssertEqual(scale("1/2 tsk salt", 1.2), "0,6 tsk salt")
    }

    func testDecimalInputIsNotRenderedAsFraction() {
        XCTAssertEqual(scale("1 løg", 0.5), "0,5 løg")
        XCTAssertEqual(scale("1 løg", 0.25), "0,25 løg")
    }

    // MARK: - Intervaller

    func testScalesRanges() {
        XCTAssertEqual(scale("2-3 fed hvidløg", 2), "4-6 fed hvidløg")
        XCTAssertEqual(scale("2-3 fed hvidløg", 1.5), "3-4,5 fed hvidløg")
        XCTAssertEqual(scale("200-250 g ost", 0.5), "100-125 g ost")
    }

    func testRangePreservesSeparatorAndSpacing() {
        XCTAssertEqual(scale("2 - 3 fed hvidløg", 2), "4 - 6 fed hvidløg")
        XCTAssertEqual(scale("2–3 fed hvidløg", 2), "4–6 fed hvidløg")
    }

    func testRangeWithDecimalsAndFractions() {
        XCTAssertEqual(scale("1,5-2 kg kartofler", 2), "3-4 kg kartofler")
        XCTAssertEqual(scale("½-1 tsk chili", 3), "1½-3 tsk chili")
    }

    func testDashWithoutSecondNumberIsNotARange() {
        XCTAssertEqual(scale("2 - store løg", 2), "4 - store løg")
    }

    // MARK: - "ca." og punkttegn

    func testSkipsApproximationWordAndPreservesIt() {
        XCTAssertEqual(scale("ca. 2 spsk olie", 2), "ca. 4 spsk olie")
        XCTAssertEqual(scale("Ca. 200 g ost", 0.5), "Ca. 100 g ost")
        XCTAssertEqual(scale("ca 3 dl vand", 2), "ca 6 dl vand")
        XCTAssertEqual(scale("CA 3 dl vand", 2), "CA 6 dl vand")
        XCTAssertEqual(scale("cirka 1/2 tsk salt", 3), "cirka 1½ tsk salt")
        XCTAssertEqual(scale("Cirka 2-3 fed hvidløg", 2), "Cirka 4-6 fed hvidløg")
    }

    func testApproximationWordMustBeFollowedBySpace() {
        XCTAssertEqual(scale("cayennepeber", 2), "cayennepeber")
        XCTAssertEqual(scale("ca.2 spsk olie", 2), "ca.2 spsk olie")
        XCTAssertEqual(scale("ca", 2), "ca")
        XCTAssertEqual(scale("ca. lidt salt", 2), "ca. lidt salt")
    }

    func testSkipsBulletsAndPreservesThem() {
        XCTAssertEqual(scale("- 2 æg", 2), "- 4 æg")
        XCTAssertEqual(scale("• 400 g mel", 1.5), "• 600 g mel")
        XCTAssertEqual(scale("* ½ tsk salt", 2), "* 1 tsk salt")
        XCTAssertEqual(scale("·3 løg", 2), "·6 løg")
        XCTAssertEqual(scale("  - ca. 2 spsk karry", 2), "  - ca. 4 spsk karry")
        XCTAssertEqual(scale("- salt og peber", 2), "- salt og peber")
    }

    // MARK: - Hårdt mellemrum

    func testNoBreakSpaceIsTreatedLikeASpace() {
        XCTAssertEqual(scale("\u{00A0}2 æg", 2), "\u{00A0}4 æg")
        XCTAssertEqual(scale("400\u{00A0}g mel", 2), "800\u{00A0}g mel")
        XCTAssertEqual(scale("2\u{00A0}-\u{00A0}3 fed hvidløg", 2), "4\u{00A0}-\u{00A0}6 fed hvidløg")
        XCTAssertEqual(scale("1\u{00A0}½ dl mælk", 2), "3 dl mælk")
        XCTAssertEqual(scale("1\u{00A0}1/2 dl mælk", 2), "3 dl mælk")
        XCTAssertEqual(scale("ca.\u{00A0}2 spsk olie", 2), "ca.\u{00A0}4 spsk olie")
    }

    // MARK: - Formatering

    func testFormat() {
        XCTAssertEqual(IngredientScaler.format(3), "3")
        XCTAssertEqual(IngredientScaler.format(2.5), "2,5")
        XCTAssertEqual(IngredientScaler.format(2.25), "2,3")
        XCTAssertEqual(IngredientScaler.format(2.999), "3")
        XCTAssertEqual(IngredientScaler.format(1.234), "1,2")
        XCTAssertEqual(IngredientScaler.format(12.4), "12")
        XCTAssertEqual(IngredientScaler.format(133.33), "133")
        XCTAssertEqual(IngredientScaler.format(0.125), "0,13")
        XCTAssertEqual(IngredientScaler.format(0.05), "0,05")
        XCTAssertEqual(IngredientScaler.format(0.999), "1")
        XCTAssertEqual(IngredientScaler.format(0.5, preferFractions: true), "½")
        XCTAssertEqual(IngredientScaler.format(2.75, preferFractions: true), "2¾")
        XCTAssertEqual(IngredientScaler.format(1.99, preferFractions: true), "2")
        XCTAssertEqual(IngredientScaler.format(1.1, preferFractions: true), "1,1")
    }
}
