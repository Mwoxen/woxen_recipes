import Foundation

/// Skalerer mængden i starten af en ingredienslinje, fx "400 g hakket oksekød" × 1,5 -> "600 g hakket oksekød".
///
/// Forstår:
/// - heltal: "400 g"
/// - decimaltal med komma (eller punktum): "1,5 kg", "1.5 kg"
/// - punktum efterfulgt af præcis tre cifre som tusindtalsseparator: "1.000 g"
/// - brøker: "1/2 tsk", blandede tal: "1 1/2 dl", "1½ dl", "1 ½ dl"
/// - unicode-brøker: ½ ¼ ¾ ⅓ ⅔
/// - intervaller: "2-3 fed", "2 – 3 fed"
/// - et indledende "ca." / "ca" / "cirka" og punkttegn (- • * ·), fx "- ca. 2 spsk" -> "- ca. 4 spsk"
/// - hårdt mellemrum (U+00A0) som almindeligt mellemrum
///
/// Linjer uden et tal i starten returneres uændret, og alt før og efter mængden bevares som det er.
enum IngredientScaler {
    static func scale(_ line: String, by factor: Double) -> String {
        guard factor.isFinite, factor > 0, factor != 1 else { return line }

        let chars = Array(line)
        let start = quantityStart(chars)

        guard let first = parseQuantity(chars, from: start) else { return line }

        var quantities = [first]
        var separator = ""
        var end = first.end

        // Interval, fx "2-3" eller "2 – 3".
        let dashIndex = skipSpaces(chars, from: end)
        if dashIndex < chars.count, rangeDashes.contains(chars[dashIndex]) {
            let secondStart = skipSpaces(chars, from: dashIndex + 1)
            if let second = parseQuantity(chars, from: secondStart) {
                separator = String(chars[end..<secondStart])
                quantities.append(second)
                end = second.end
            }
        }

        let preferFractions = quantities.contains { $0.usedFraction }
        let scaled = quantities.map { format($0.value * factor, preferFractions: preferFractions) }

        let leading = String(chars[0..<start])
        let rest = String(chars[end...])
        return leading + scaled.joined(separator: separator) + rest
    }

    // MARK: - Formatering

    /// Formaterer et tal på dansk: komma som decimaltegn, uden overflødige nuller.
    /// Afrunding efter størrelse: fra 10 og op hele tal (133,33 -> "133"), fra 1 højst
    /// 1 decimal (1,67 -> "1,7"), under 1 højst 2 decimaler (0,667 -> "0,67").
    /// Med `preferFractions` vises ¼ ⅓ ½ ⅔ ¾ som brøktegn, fx 1,5 -> "1½".
    static func format(_ value: Double, preferFractions: Bool = false) -> String {
        guard value.isFinite, value > 0 else { return "0" }

        if preferFractions {
            let whole = value.rounded(.down)
            let fraction = value - whole
            let tolerance = 0.02
            if fraction < tolerance {
                return String(Int(whole))
            }
            if fraction > 1 - tolerance {
                return String(Int(whole) + 1)
            }
            for (fractionValue, glyph) in fractionGlyphs where abs(fraction - fractionValue) < tolerance {
                return whole == 0 ? glyph : "\(Int(whole))\(glyph)"
            }
        }

        let decimalCount: Int
        if value >= 10 {
            decimalCount = 0
        } else if value >= 1 {
            decimalCount = 1
        } else {
            decimalCount = 2
        }
        var unitsPerWhole = 1
        for _ in 0..<decimalCount {
            unitsPerWhole *= 10
        }

        var units = Int((value * Double(unitsPerWhole)).rounded())
        if units == 0 {
            units = 1  // Aldrig "0" for en positiv mængde.
        }
        let wholePart = units / unitsPerWhole
        let remainder = units % unitsPerWhole
        guard remainder != 0 else { return String(wholePart) }

        var decimals = String(remainder)
        while decimals.count < decimalCount {
            decimals = "0" + decimals
        }
        while decimals.hasSuffix("0") {
            decimals.removeLast()
        }
        return "\(wholePart),\(decimals)"
    }

    // MARK: - Parsing

    private struct Quantity {
        let value: Double
        /// Indeks lige efter mængden.
        let end: Int
        /// Sand hvis mængden blev skrevet som brøk (1/2, ½, 1½ ...).
        let usedFraction: Bool
    }

    private static let rangeDashes: Set<Character> = ["-", "–", "—"]

    /// Punkttegn, der kan stå foran mængden, fx "- 2 æg" eller "• 400 g mel".
    private static let bullets: Set<Character> = ["-", "•", "*", "·"]

    /// Ord for "omtrent", der kan stå foran mængden. Skal efterfølges af mellemrum.
    /// Længste først, så "ca." vælges frem for "ca".
    private static let approximationWords = ["cirka", "ca.", "ca"]

    /// Mellemrum, tabulator og hårdt mellemrum (U+00A0).
    private static func isSpace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\u{00A0}"
    }

    private static func skipSpaces(_ chars: [Character], from index: Int) -> Int {
        var i = index
        while i < chars.count, isSpace(chars[i]) {
            i += 1
        }
        return i
    }

    /// Indekset, hvor mængden begynder: efter indledende mellemrum, et evt. punkttegn
    /// og et evt. "ca." / "ca" / "cirka". Alt før indekset bevares uændret.
    private static func quantityStart(_ chars: [Character]) -> Int {
        var i = skipSpaces(chars, from: 0)
        if i < chars.count, bullets.contains(chars[i]) {
            i = skipSpaces(chars, from: i + 1)
        }
        for word in approximationWords {
            let end = i + word.count
            guard end < chars.count, isSpace(chars[end]) else { continue }
            if String(chars[i..<end]).lowercased() == word {
                i = skipSpaces(chars, from: end)
                break
            }
        }
        return i
    }

    private static let unicodeFractions: [Character: Double] = [
        "½": 0.5,
        "¼": 0.25,
        "¾": 0.75,
        "⅓": 1.0 / 3.0,
        "⅔": 2.0 / 3.0,
    ]

    private static let fractionGlyphs: [(Double, String)] = [
        (0.25, "¼"),
        (1.0 / 3.0, "⅓"),
        (0.5, "½"),
        (2.0 / 3.0, "⅔"),
        (0.75, "¾"),
    ]

    private static func isDigit(_ character: Character) -> Bool {
        // `Character.isNumber` er også sand for "½", så vi tjekker kun ASCII-cifre.
        character >= "0" && character <= "9"
    }

    private static func readDigits(_ chars: [Character], _ index: inout Int) -> String {
        var digits = ""
        while index < chars.count, isDigit(chars[index]) {
            digits.append(chars[index])
            index += 1
        }
        return digits
    }

    /// Læser "a/b" fra `index`, hvis der står en brøk dér.
    private static func parseSimpleFraction(_ chars: [Character], from index: Int) -> (value: Double, end: Int)? {
        var i = index
        let numerator = readDigits(chars, &i)
        guard !numerator.isEmpty, i + 1 < chars.count, chars[i] == "/", isDigit(chars[i + 1]) else { return nil }
        i += 1
        let denominator = readDigits(chars, &i)
        guard let n = Double(numerator), let d = Double(denominator), d > 0 else { return nil }
        return (n / d, i)
    }

    private static func parseQuantity(_ chars: [Character], from start: Int) -> Quantity? {
        guard start < chars.count else { return nil }

        if let value = unicodeFractions[chars[start]] {
            return Quantity(value: value, end: start + 1, usedFraction: true)
        }
        guard isDigit(chars[start]) else { return nil }

        // "1/2"
        if let fraction = parseSimpleFraction(chars, from: start) {
            return Quantity(value: fraction.value, end: fraction.end, usedFraction: true)
        }

        var i = start
        let integerDigits = readDigits(chars, &i)

        // "1,5" / "1.5" / "1.000"
        if i + 1 < chars.count, chars[i] == "," || chars[i] == ".", isDigit(chars[i + 1]) {
            let separator = chars[i]
            var k = i + 1
            let decimalDigits = readDigits(chars, &k)
            let isThousands = separator == "." && decimalDigits.count == 3
            let text = isThousands ? integerDigits + decimalDigits : integerDigits + "." + decimalDigits
            guard let value = Double(text) else { return nil }
            return Quantity(value: value, end: k, usedFraction: false)
        }

        guard let whole = Double(integerDigits) else { return nil }

        // "1½"
        if i < chars.count, let fraction = unicodeFractions[chars[i]] {
            return Quantity(value: whole + fraction, end: i + 1, usedFraction: true)
        }

        // "1 ½" eller "1 1/2"
        let k = skipSpaces(chars, from: i)
        if k > i, k < chars.count {
            if let fraction = unicodeFractions[chars[k]] {
                return Quantity(value: whole + fraction, end: k + 1, usedFraction: true)
            }
            if let fraction = parseSimpleFraction(chars, from: k), fraction.value < 1 {
                return Quantity(value: whole + fraction.value, end: fraction.end, usedFraction: true)
            }
        }

        return Quantity(value: whole, end: i, usedFraction: false)
    }
}
