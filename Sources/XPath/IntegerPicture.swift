import Foundation
import XDM

/// fn:format-integer's picture (F&O 3.1 §4.6.1) — THE ONE OWNER of a
/// primary format token and its format modifier. The date formatting
/// functions' first and second presentation modifiers are defined as these
/// (§9.8.4.1: "any format token permitted as a primary format token in the
/// second argument of the fn:format-integer function"), so they parse and
/// render here too.
public struct IntegerPicture {

    /// The primary format token, classified (§4.6.1).
    public enum Token: Equatable {
        /// A decimal-digit-pattern.
        case decimal(DigitPattern)
        /// `A` / `a`: A B C … Z AA AB.
        case alphabetic(uppercase: Bool)
        /// `I` / `i`: roman numerals.
        case roman(uppercase: Bool)
        /// `W` / `w` / `Ww`: words, in the language's own form.
        case words(WordCase)
        /// One of the further numbering sequences this implementation
        /// supports ("It is implementation-defined which numbering
        /// sequences, additional to those listed above, are supported"):
        /// the token is its first member (`sequences`).
        case sequence(Unicode.Scalar)
    }

    public enum WordCase: Equatable { case lower, upper, title }

    /// "A decimal-digit-pattern made up of optional-digit-signs,
    /// mandatory-digit-signs, and grouping-separator-signs."
    public struct DigitPattern: Equatable, Sendable {
        /// The count of mandatory-digit-signs (Unicode Nd).
        public var mandatory: Int
        /// The count of optional-digit-signs (`#`), all before the mandatory ones.
        public var optional: Int
        /// The digit family: the codepoint of its zero.
        public var zero: UInt32
        /// The grouping separators, by position (the count of digit signs
        /// to their right), left to right as written.
        public var separators: [Separator]

        public struct Separator: Equatable, Sendable {
            public var position: Int
            public var character: Character
        }

        /// "1": one ASCII mandatory digit, no grouping.
        public static let one = DigitPattern(mandatory: 1, optional: 0, zero: 0x30, separators: [])

        /// The digit signs, mandatory and optional.
        public var width: Int { mandatory + optional }

        /// The grouping separator template: "regular" separators repeat at
        /// every multiple of the grouping size; otherwise each applies once,
        /// where it was written.
        func template(_ digits: Int) -> [Separator] {
            guard let first = separators.first,
                  separators.allSatisfy({ $0.character == first.character }) else { return separators }
            let positions = separators.map(\.position)
            let size = positions.min()!
            let regular = size > 0 && positions.allSatisfy { $0 % size == 0 }
                && stride(from: size, to: width, by: size).allSatisfy(positions.contains)
            guard regular else { return separators }
            return stride(from: size, to: digits, by: size).map {
                Separator(position: $0, character: first.character)
            }
        }

        /// DIGITS (ASCII) padded to the mandatory count, in this family,
        /// grouped (§4.6.1's S2 to S4).
        func render(_ digits: String) -> String {
            var ascii = Array(digits)
            while ascii.count < mandatory { ascii.insert("0", at: 0) }
            var out: [Character] = ascii.map {
                Character(Unicode.Scalar(zero + UInt32($0.wholeNumberValue ?? 0))!)
            }
            for separator in template(ascii.count).sorted(by: { $0.position > $1.position })
            where separator.position < out.count {
                out.insert(separator.character, at: out.count - separator.position)
            }
            return String(out)
        }
    }

    public var token: Token
    /// The `o` modifier: ordinal rather than cardinal numbering.
    public var ordinal: Bool
    /// The modifier's parenthesised string, `o(-er)` or `c(%name)`: "used
    /// to select between other possible variations" (F&O 3.1 §4.6.1),
    /// read by the CLDR words (CLDRRBNF.ruleSet; plan-0026 S4).
    public var detail: String?

    public init(token: Token, ordinal: Bool = false) {
        self.token = token
        self.ordinal = ordinal
    }

    // MARK: - Parsing

    /// Is SCALAR a mandatory-digit-sign (Unicode Nd)? Its value, if so.
    static func digitValue(_ scalar: Unicode.Scalar) -> Int? {
        guard scalar.properties.numericType == .decimal,
              let value = scalar.properties.numericValue else { return nil }
        return Int(value)
    }

    /// A grouping-separator-sign: "a character whose Unicode category is
    /// other than Nd, Nl, No, Lu, Ll, Lt, Lm or Lo".
    static func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber, .uppercaseLetter, .lowercaseLetter,
             .titlecaseLetter, .modifierLetter, .otherLetter:
            return false
        default:
            return scalar != "#"
        }
    }

    /// The primary format TOKEN, classified. A token holding a digit is a
    /// decimal-digit-pattern and must be a valid one (CODE: FODF1310 for
    /// format-integer); one of A a I i W w Ww names its sequence; "Any other
    /// format token ... If an implementation does not support a numbering
    /// sequence represented by the given token, it must use a format token
    /// of 1" — nil here, so the caller can apply its own default.
    public static func token(_ token: String, invalid code: ErrorCode = .FODF1310) throws -> Token? {
        let scalars = Array(token.unicodeScalars)
        guard !scalars.isEmpty else { throw XDMError(code, "a zero-length format token") }
        if scalars.contains(where: { digitValue($0) != nil }) {
            return .decimal(try digitPattern(scalars, token, code))
        }
        switch token {
        case "A": return .alphabetic(uppercase: true)
        case "a": return .alphabetic(uppercase: false)
        case "I": return .roman(uppercase: true)
        case "i": return .roman(uppercase: false)
        case "W": return .words(.upper)
        case "w": return .words(.lower)
        case "Ww": return .words(.title)
        default:
            if scalars.count == 1, sequences[scalars[0]] != nil { return .sequence(scalars[0]) }
            return nil
        }
    }

    /// The numbering sequences beyond the five §4.6.1 lists, the CL
    /// engine's table (+NUMBERING-SEQUENCES+, src/fn/format-integer.lisp):
    /// circled digits ⓪ to ㊿, parenthesised ⑴ and full-stop ⒈ digits to
    /// 20, the Greek alphabets without the final sigma, and Japanese
    /// numerals 一 (1-9999). Out of its range a number takes the token 1.
    enum Sequence {
        /// Runs of consecutive codepoints: (first number, first scalar, count).
        case ranges([(Int, UInt32, Int)], zero: UInt32?)
        case alphabet([Unicode.Scalar])
        case kanji
    }

    static let sequences: [Unicode.Scalar: Sequence] = {
        func letters(_ from: UInt32, _ to: UInt32, skipping: UInt32) -> [Unicode.Scalar] {
            (from...to).filter { $0 != skipping }.compactMap(Unicode.Scalar.init)
        }
        return [
            "\u{2460}": .ranges([(1, 0x2460, 20), (21, 0x3251, 15), (36, 0x32B1, 15)], zero: 0x24EA),
            "\u{2474}": .ranges([(1, 0x2474, 20)], zero: nil),
            "\u{2488}": .ranges([(1, 0x2488, 20)], zero: nil),
            "\u{0391}": .alphabet(letters(0x0391, 0x03A9, skipping: 0x03A2)),
            "\u{03B1}": .alphabet(letters(0x03B1, 0x03C9, skipping: 0x03C2)),
            "\u{4E00}": .kanji,
        ]
    }()

    /// NUMBER in the sequence FIRST starts, or nil outside its range.
    static func sequence(_ number: Int, _ first: Unicode.Scalar) -> String? {
        switch sequences[first] {
        case .ranges(let runs, let zero)?:
            if number == 0, let zero { return String(Unicode.Scalar(zero)!) }
            for (start, scalar, count) in runs where number >= start && number < start + count {
                return String(Unicode.Scalar(scalar + UInt32(number - start))!)
            }
            return nil
        case .alphabet(let letters)?:
            guard number >= 1 else { return nil }
            var value = number, out: [Unicode.Scalar] = []
            while value > 0 {
                out.insert(letters[(value - 1) % letters.count], at: 0)
                value = (value - 1) / letters.count
            }
            return String(String.UnicodeScalarView(out))
        case .kanji?:
            // 二千二十五 for 2025: a one before 十, 百 and 千 is not written.
            guard (1...9999).contains(number) else { return nil }
            let digits = Array("〇一二三四五六七八九")
            var value = number, out = ""
            for (unit, mark) in [(1000, "千"), (100, "百"), (10, "十")] {
                let count = value / unit
                if count > 0 {
                    if count > 1 { out.append(digits[count]) }
                    out += mark
                }
                value %= unit
            }
            if value > 0 { out.append(digits[value]) }
            return out
        case nil:
            return nil
        }
    }

    /// §4.6.1: "There must be at least one mandatory-digit-sign. There may be
    /// zero or more optional-digit-signs, and (if present) these must precede
    /// all mandatory-digit-signs. ... A grouping-separator-sign must not
    /// appear at the start or end of the decimal-digit-pattern, nor adjacent
    /// to another grouping-separator-sign." And "All mandatory-digit-signs
    /// within the format token must be from the same digit family".
    static func digitPattern(_ scalars: [Unicode.Scalar], _ token: String,
                             _ code: ErrorCode) throws -> DigitPattern {
        func invalid(_ why: String) -> XDMError {
            XDMError(code, "the format token \"\(token)\" is not a valid decimal digit pattern: \(why)")
        }
        var mandatory = 0, optional = 0
        var zero: UInt32?
        var marks: [(index: Int, character: Character)] = []
        var digitSigns = 0
        var previousWasSeparator = false
        for (index, scalar) in scalars.enumerated() {
            if let value = digitValue(scalar) {
                let family = scalar.value - UInt32(value)
                if let zero, zero != family { throw invalid("digits from two families") }
                zero = family
                mandatory += 1; digitSigns += 1; previousWasSeparator = false
            } else if scalar == "#" {
                guard mandatory == 0 else { throw invalid("# after a mandatory digit") }
                optional += 1; digitSigns += 1; previousWasSeparator = false
            } else if isSeparator(scalar) {
                guard index > 0, !previousWasSeparator else { throw invalid("a misplaced separator") }
                marks.append((digitSigns, Character(scalar)))
                previousWasSeparator = true
            } else {
                throw invalid("a letter in a digit pattern")
            }
        }
        guard !previousWasSeparator else { throw invalid("a separator at the end") }
        let separators = marks.map {
            DigitPattern.Separator(position: digitSigns - $0.index, character: $0.character)
        }
        return DigitPattern(mandatory: mandatory, optional: optional, zero: zero ?? 0x30,
                            separators: separators)
    }

    /// fn:format-integer's whole picture: "If the string contains one or more
    /// semicolons then everything that precedes the last semicolon is taken
    /// as the primary format token and everything that follows is taken as
    /// the format modifier", which "must be a string that matches the regular
    /// expression ^([co](\(.+\))?)?[at]?$".
    public static func parse(_ picture: String) throws -> IntegerPicture {
        var primary = picture
        var modifier = ""
        if let semicolon = picture.lastIndex(of: ";") {
            primary = String(picture[..<semicolon])
            modifier = String(picture[picture.index(after: semicolon)...])
        }
        let token = try Self.token(primary) ?? .decimal(.one)
        var picture = IntegerPicture(token: token, ordinal: try isOrdinal(modifier))
        if let open = modifier.firstIndex(of: "("), let close = modifier.lastIndex(of: ")"), open < close {
            picture.detail = String(modifier[modifier.index(after: open)..<close])
        }
        return picture
    }

    /// The format modifier, checked: whether it asks for ordinal numbering.
    static func isOrdinal(_ modifier: String, invalid code: ErrorCode = .FODF1310) throws -> Bool {
        var rest = Substring(modifier)
        var ordinal = false
        if let first = rest.first, first == "c" || first == "o" {
            ordinal = first == "o"
            rest = rest.dropFirst()
            if rest.first == "(" {
                guard let close = rest.firstIndex(of: ")"), close > rest.index(after: rest.startIndex) else {
                    throw XDMError(code, "an unclosed ( in the format modifier \"\(modifier)\"")
                }
                rest = rest[rest.index(after: close)...]
            }
        }
        if let first = rest.first, first == "a" || first == "t" { rest = rest.dropFirst() }
        guard rest.isEmpty else { throw XDMError(code, "the format modifier \"\(modifier)\" is not valid") }
        return ordinal
    }

    // MARK: - Rendering

    /// VALUE under this picture, in LANGUAGE's forms. "If the value of $value
    /// is negative, the rules below are applied to the absolute value of
    /// $value, and a minus sign is prepended to the result." Out of a
    /// sequence's range (alphabetic and words below one, roman outside
    /// 1…3999), "Numbers that fall outside this range must be formatted
    /// using the format token 1".
    public func render(_ value: BigInt, language: NumberingLanguage = English()) -> String {
        if value.isNegative { return "-" + render(value.magnitude, language: language) }
        let text = value.description
        let small = Int(text)
        switch token {
        case .decimal(let pattern):
            let digits = pattern.render(text)
            return ordinal ? digits + language.ordinalSuffix(small ?? Int(text.suffix(2))!) : digits
        case .alphabetic(let uppercase):
            guard let small, small >= 1 else { break }
            return Self.alphabetic(small, uppercase: uppercase)
        case .roman(let uppercase):
            guard let small, (1...3999).contains(small) else { break }
            let roman = Self.roman(small)
            return uppercase ? roman : roman.lowercased()
        case .words(let wordCase):
            guard let small else { break }
            return language.words(small, ordinal: ordinal, case: wordCase)
        case .sequence(let first):
            guard let small, let text = Self.sequence(small, first) else { break }
            return text
        }
        return IntegerPicture(token: .decimal(.one), ordinal: ordinal).render(value, language: language)
    }

    /// a, b, … z, aa, ab — bijective base 26.
    static func alphabetic(_ number: Int, uppercase: Bool) -> String {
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

/// A language's numbering and naming forms — the `$language` argument of
/// fn:format-integer and of the date formatting functions (F&O 3.1 §9.8.4.8:
/// "names (for example, of months); numbers expressed as words or as
/// ordinals"). THE SEAM a second language joins at; English is the one there
/// is, and `NumberingLanguages.named` decides which is in use.
public protocol NumberingLanguage {
    /// The language's tag, as the [Language: …] fallback prefix names it.
    var tag: String { get }
    func words(_ number: Int, ordinal: Bool, case: IntegerPicture.WordCase) -> String
    /// The suffix that makes digits ordinal ("1st").
    func ordinalSuffix(_ number: Int) -> String
    /// Full names, index 0 for the first.
    var monthNames: [String] { get }
    /// Monday first (ISO 8601 numbering).
    var dayNames: [String] { get }
    /// A conventional abbreviation of NAME no longer than WIDTH, if the
    /// language has one.
    func abbreviation(of name: String, within width: Int) -> String?
    /// The am/pm marker for HOUR (0…23).
    func meridiem(_ hour: Int) -> String
    /// The era of a (Gregorian) YEAR.
    func era(_ year: Int) -> String
}

public enum NumberingLanguages {
    /// The language for a requested TAG, and whether it is the one asked
    /// for: "If the $language argument is omitted or is set to an empty
    /// sequence, or if it is set to an invalid value or a value that the
    /// implementation does not recognize, then the processor uses the
    /// default language defined in the dynamic context" — English here.
    public static func named(_ tag: String?) -> (language: NumberingLanguage, isRequested: Bool) {
        guard let tag, !tag.isEmpty else { return (English(), true) }
        let lowered = tag.lowercased()
        if lowered == "de" || lowered.hasPrefix("de-") { return (German(), true) }
        return (English(), lowered == "en" || lowered.hasPrefix("en-"))
    }
}

/// English (British usage for "and": "one thousand nine hundred and ninety",
/// "two thousand and one", which the W3C catalogue's format-date-en-020
/// files both use).
public struct English: NumberingLanguage {
    public init() {}

    public var tag: String { "en" }

    static let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
                        "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
                        "sixteen", "seventeen", "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
                       "eighty", "ninety"]
    static let scales: [(Int, String)] = [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"),
                                          (1_000_000, "million"), (1_000, "thousand")]

    static func belowHundred(_ n: Int) -> String {
        n < 20 ? units[n] : tens[n / 10] + (n % 10 > 0 ? "-" + units[n % 10] : "")
    }

    static func belowThousand(_ n: Int) -> String {
        guard n >= 100 else { return belowHundred(n) }
        return units[n / 100] + " hundred" + (n % 100 > 0 ? " and " + belowHundred(n % 100) : "")
    }

    static func cardinal(_ number: Int) -> String {
        guard number > 0 else { return units[0] }
        var rest = number
        var parts: [String] = []
        for (scale, name) in scales where rest >= scale {
            parts.append(cardinal(rest / scale) + " " + name)
            rest %= scale
        }
        if rest > 0 {
            parts.append(!parts.isEmpty && rest < 100 ? "and " + belowHundred(rest) : belowThousand(rest))
        }
        return parts.joined(separator: " ")
    }

    /// The last word of CARDINAL made ordinal: "first", "twelfth",
    /// "twentieth", "hundredth".
    static func ordinal(_ cardinal: String) -> String {
        let cut = cardinal.lastIndex(where: { $0 == " " || $0 == "-" }).map(cardinal.index(after:))
            ?? cardinal.startIndex
        let head = cardinal[..<cut], last = String(cardinal[cut...])
        let irregular = ["one": "first", "two": "second", "three": "third", "five": "fifth",
                         "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]
        if let word = irregular[last] { return head + word }
        if last.hasSuffix("y") { return head + last.dropLast() + "ieth" }
        return head + last + "th"
    }

    public func words(_ number: Int, ordinal: Bool, case wordCase: IntegerPicture.WordCase) -> String {
        let text = ordinal ? Self.ordinal(Self.cardinal(number)) : Self.cardinal(number)
        switch wordCase {
        case .lower: return text
        case .upper: return text.uppercased()
        case .title:
            var out = ""
            var start = true
            for character in text {
                out.append(start ? Character(character.uppercased()) : character)
                start = character == " " || character == "-"
            }
            return out
        }
    }

    public func ordinalSuffix(_ number: Int) -> String {
        let n = abs(number)
        if (11...13).contains(n % 100) { return "th" }
        switch n % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    public let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                             "August", "September", "October", "November", "December"]
    public let dayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
                           "Sunday"]

    /// The conventional shortenings, longest first: "Tues", "Weds" and
    /// "Thur" as the W3C catalogue's format-date-en-013 lists them, then the
    /// three-letter forms.
    static let abbreviations: [String: [String]] = [
        "Monday": ["Mon"], "Tuesday": ["Tues", "Tue"], "Wednesday": ["Weds", "Wed"],
        "Thursday": ["Thur", "Thu"], "Friday": ["Fri"], "Saturday": ["Sat"], "Sunday": ["Sun"],
        "January": ["Jan"], "February": ["Feb"], "March": ["Mar"], "April": ["Apr"],
        "August": ["Aug"], "September": ["Sept", "Sep"], "October": ["Oct"],
        "November": ["Nov"], "December": ["Dec"], "June": ["Jun"], "July": ["Jul"],
    ]

    public func abbreviation(of name: String, within width: Int) -> String? {
        Self.abbreviations[name]?.first { $0.count <= width }
    }

    public func meridiem(_ hour: Int) -> String { hour < 12 ? "am" : "pm" }

    public func era(_ year: Int) -> String { year > 0 ? "AD" : "BC" }
}

/// German (plan-0019 S4): month and day names, numbers in words, cardinal
/// and ordinal ("einundzwanzig", "zwanzigste"). The QT3 catalogue's
/// format-date-de1xx cells and format-integer-065 ask for it; a
/// requested language this engine does not have still falls back to
/// English with the [Language: en] marker.
public struct German: NumberingLanguage {
    public init() {}

    public var tag: String { "de" }

    static let units = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht",
                        "neun", "zehn", "elf", "zwölf", "dreizehn", "vierzehn", "fünfzehn",
                        "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
    static let tens = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig",
                       "achtzig", "neunzig"]

    /// N below a hundred as written inside a compound ("ein", not "eins").
    static func belowHundred(_ n: Int, final: Bool) -> String {
        if n < 20 { return n == 1 && !final ? "ein" : units[n] }
        let unit = n % 10
        return (unit > 0 ? (unit == 1 ? "ein" : units[unit]) + "und" : "") + tens[n / 10]
    }

    static func belowThousand(_ n: Int, final: Bool) -> String {
        guard n >= 100 else { return belowHundred(n, final: final) }
        let hundreds = n / 100
        return (hundreds == 1 ? "ein" : units[hundreds]) + "hundert"
            + (n % 100 > 0 ? belowHundred(n % 100, final: final) : "")
    }

    static func cardinal(_ number: Int) -> String {
        guard number > 0 else { return units[0] }
        var rest = number
        var out = ""
        for (scale, one, many) in [(1_000_000_000, "eine Milliarde", "Milliarden"),
                                   (1_000_000, "eine Million", "Millionen")] where rest >= scale {
            let count = rest / scale
            out += (count == 1 ? one : cardinal(count) + " " + many) + " "
            rest %= scale
        }
        if rest >= 1000 {
            let thousands = rest / 1000
            out += (thousands == 1 ? "ein" : belowThousand(thousands, final: false)) + "tausend"
            rest %= 1000
        }
        if rest > 0 { out += belowThousand(rest, final: true) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Ordinal: 1-19 add "te" (erste, dritte, siebte, achte), from 20 "ste".
    static func ordinal(_ number: Int) -> String {
        let irregular = [1: "erste", 3: "dritte", 7: "siebte", 8: "achte"]
        let lastTwo = number % 100
        if number < 100 || lastTwo != 0 {
            if lastTwo > 0 && lastTwo < 20 {
                let head = number - lastTwo == 0 ? "" : cardinal(number - lastTwo)
                return head + (irregular[lastTwo] ?? units[lastTwo] + "te")
            }
        }
        return cardinal(number) + "ste"
    }

    public func words(_ number: Int, ordinal: Bool, case wordCase: IntegerPicture.WordCase) -> String {
        let text = ordinal ? Self.ordinal(number) : Self.cardinal(number)
        switch wordCase {
        case .lower: return text
        case .upper: return text.uppercased()
        case .title: return text.prefix(1).uppercased() + text.dropFirst()
        }
    }

    public func ordinalSuffix(_ number: Int) -> String { "." }

    public let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli",
                             "August", "September", "Oktober", "November", "Dezember"]
    public let dayNames = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag",
                           "Sonntag"]

    /// German shortens by cutting the name: "Mär", "Mo".
    public func abbreviation(of name: String, within width: Int) -> String? { nil }

    public func meridiem(_ hour: Int) -> String { hour < 12 ? "vorm." : "nachm." }

    public func era(_ year: Int) -> String { year > 0 ? "n. Chr." : "v. Chr." }
}
