import Foundation
import XDM
import XPath

/// `xsl:number`'s format string (§12.3).
///
/// A format is an ALTERNATION of separators and tokens — "1.1.1" is
/// three decimal tokens with "." between them, and "(a)" is one
/// alphabetic token wrapped in literals. Parsing it into that shape
/// once is what lets a three-level number reuse a two-token format by
/// repeating the last separator, which is the rule that makes
/// `format="1."` produce "1.2.3." rather than running out.
struct NumberFormat {
    var leading = ""
    var tokens: [String] = []
    /// Separator BEFORE each token after the first.
    var separators: [String] = []
    var trailing = ""

    static func parse(_ source: String) -> NumberFormat {
        var format = NumberFormat()
        let characters = Array(source.isEmpty ? "1" : source)
        var index = 0
        func isTokenCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }

        var pending = ""
        while index < characters.count {
            if isTokenCharacter(characters[index]) {
                var token = ""
                while index < characters.count, isTokenCharacter(characters[index]) {
                    token.append(characters[index]); index += 1
                }
                if format.tokens.isEmpty { format.leading = pending }
                else { format.separators.append(pending.isEmpty ? "." : pending) }
                pending = ""
                format.tokens.append(token)
            } else {
                pending.append(characters[index]); index += 1
            }
        }
        format.trailing = pending
        if format.tokens.isEmpty { format.tokens = ["1"] }
        return format
    }

    /// Render NUMBERS, reusing the last token and separator when there
    /// are more numbers than tokens (§12.3).
    func render(_ numbers: [Int], groupingSeparator: Character?,
                groupingSize: Int, language: NumberingLanguage = English(),
                ordinal: Bool = false) -> String {
        var out = leading
        for (index, number) in numbers.enumerated() {
            if index > 0 {
                out += separators.indices.contains(index - 1)
                    ? separators[index - 1]
                    : (separators.last ?? ".")
            }
            let token = tokens.indices.contains(index) ? tokens[index] : tokens[tokens.count - 1]
            out += Self.render(number, token: token,
                               groupingSeparator: groupingSeparator,
                               groupingSize: groupingSize,
                               language: language, ordinal: ordinal)
        }
        return out + trailing
    }

    /// One number under one token. ASCII digits, a, A, i and I as before;
    /// every other token — words (w, W, Ww) in LANGUAGE, ordinals, the
    /// other Unicode digit families — through fn:format-integer's picture
    /// (`IntegerPicture`, F&O 3.1 §4.6.1), which XSLT 3.0 §12.4 shares: one
    /// numbering engine, as the CL engine has one (number-0105, -0802).
    static func render(_ number: Int, token: String,
                       groupingSeparator: Character?, groupingSize: Int,
                       language: NumberingLanguage = English(), ordinal: Bool = false) -> String {
        let plain = ["a", "A", "i", "I"].contains(token)
            || token.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
        if !plain || ordinal, let picture = try? IntegerPicture.parse(token + (ordinal ? ";o" : "")) {
            return picture.render(BigInt(number), language: language)
        }
        switch token {
        case "a": return alphabetic(number, uppercase: false)
        case "A": return alphabetic(number, uppercase: true)
        case "i": return roman(number).lowercased()
        case "I": return roman(number)
        default:
            // A token of digits: its LENGTH is the minimum width, so
            // "001" pads to three. Anything else is treated as "1",
            // which is what the spec says to do with a token this
            // implementation does not know.
            let width = token.allSatisfy(\.isNumber) ? token.count : 1
            var text = String(number)
            while text.count < width { text = "0" + text }
            guard let separator = groupingSeparator, groupingSize > 0 else { return text }
            var grouped: [Character] = []
            for (index, digit) in Array(text.reversed()).enumerated() {
                if index > 0 && index % groupingSize == 0 { grouped.append(separator) }
                grouped.append(digit)
            }
            return String(grouped.reversed())
        }
    }

    /// a, b, … z, aa, ab — bijective base 26, which is why 26 is "z"
    /// and 27 is "aa" rather than "ba".
    static func alphabetic(_ number: Int, uppercase: Bool) -> String {
        guard number > 0 else { return String(number) }
        var value = number
        var out = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            out = String(UnicodeScalar((uppercase ? 65 : 97) + remainder)!) + out
            value = (value - 1) / 26
        }
        return out
    }

    static func roman(_ number: Int) -> String {
        guard number > 0, number < 5000 else { return String(number) }
        let table: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
            (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
        ]
        var value = number
        var out = ""
        for (magnitude, numeral) in table {
            while value >= magnitude { out += numeral; value -= magnitude }
        }
        return out
    }
}
