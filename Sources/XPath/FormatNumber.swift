import Foundation
import XDM

/// `xsl:decimal-format` — the characters a picture string is written
/// in (F&O 3.1 §4.7.1).
///
/// A VALUE on the environment rather than a host callback: unlike
/// `fn:key`, nothing needs evaluating to answer it. The XSLT compiler
/// fills the table from the stylesheet's declarations; outside XSLT
/// the default is the only one, which is what the spec says too.
public struct DecimalFormat: Sendable {
    public var decimalSeparator: Character = "."
    public var groupingSeparator: Character = ","
    public var exponentSeparator: Character = "e"
    public var infinity = "Infinity"
    public var minusSign: Character = "-"
    public var notANumber = "NaN"
    public var percent: Character = "%"
    public var perMille: Character = "\u{2030}"
    public var zeroDigit: Character = "0"
    public var digit: Character = "#"
    public var patternSeparator: Character = ";"

    public init() {}

    /// The ten digits this format counts in. `zero-digit` may be any
    /// Unicode digit-zero, and the other nine follow it — that is how
    /// the spec defines it, not by a table of scripts.
    var digits: [Character] {
        let base = zeroDigit.unicodeScalars.first!.value
        return (0..<10).map { Character(UnicodeScalar(base + $0)!) }
    }

    func isDigit(_ character: Character) -> Bool {
        digits.contains(character)
    }
}

/// One side of a picture string — the part before or after the
/// pattern separator — as F&O 3.1 §4.7.4 analyses it.
struct SubPicture {
    var prefix = ""
    var suffix = ""
    var minimumIntegerDigits = 0
    var minimumFractionDigits = 0
    var maximumFractionDigits = 0
    /// Digits between each integer-part grouping separator and the
    /// decimal point (every multiple of the size when the grouping is
    /// regular, `regularGrouping`).
    var groupingPositions: [Int] = []
    var regularGrouping: Int?
    var fractionGroupingPositions: [Int] = []
    var hasDecimalSeparator = false
    /// The exponent: the number of mandatory integer digits the mantissa
    /// is scaled to, and the minimum exponent digits (0: no exponent).
    var scalingFactor = 0
    var minimumExponentDigits = 0
    /// 100 for `%`, 1000 for per-mille, 1 otherwise.
    var scale = 1
}

public enum FormatNumber {

    /// F&O §4.7.4 / XSLT §18.2.
    public static func format(_ value: Double, picture: String,
                              _ format: DecimalFormat) throws -> String {
        try Self.format(XSDNumber.double(value), picture: picture, format)
    }

    /// F&O 3.1 §4.7.5. The number is formatted from its DECIMAL digits —
    /// a double through its canonical lexical form, the shortest decimal
    /// that round-trips (§4.7.5's "smallest possible number of digits"),
    /// so `format-number(0.2275e0, '0.000')` is "0.228" here as in Saxon
    /// and the CL engine — and rounded half-to-even at the picture's
    /// fraction digits.
    public static func format(_ number: XSDNumber, picture: String,
                              _ format: DecimalFormat) throws -> String {
        let parts = try analyse(picture, format)
        let value = number.asDoublePublic
        // NaN is the NaN property alone, with no prefix or suffix.
        if value.isNaN { return format.notANumber }
        // Negative zero is negative for a double or float, and zero is
        // positive for a decimal or integer.
        let negative: Bool
        switch number {
        case .double, .float: negative = value < 0 || (value == 0 && value.sign == .minus)
        default: negative = value < 0
        }
        var chosen = negative ? (parts.count > 1 ? parts[1] : parts[0]) : parts[0]
        if negative && parts.count == 1 {
            chosen.prefix = String(format.minusSign) + chosen.prefix
        }
        // The adjusted number; an overflow on scaling is infinity.
        let adjusted = value * Double(chosen.scale)
        if value.isInfinite || adjusted.isInfinite {
            return chosen.prefix + format.infinity + chosen.suffix
        }

        // Scaled in the number's own type: a double times 1000 is the
        // double product, then its shortest decimal.
        var source = number
        var scaleExactly = false
        if chosen.scale != 1 {
            switch number {
            case .double: source = .double(adjusted)
            case .float(let f): source = .float(f * Float(chosen.scale))
            case .decimal, .integer: scaleExactly = true
            }
        }
        // An xs:integer with no exponent is formatted from its own digits:
        // through Decimal it kept 38 of them (numberformat64's 54-digit
        // integer read 12 34 … 00 00 00; plan-0026 S5).
        var exponent: Int?
        let plain: String
        if case .integer(let integer) = number, chosen.minimumExponentDigits == 0 {
            plain = (integer.magnitude * BigInt(Int64(chosen.scale))).description
        } else {
            guard var magnitude = Decimal(string: source.lexicalForm) else {
                throw XDMError(.FODF1310, "format-number: \(number.lexicalForm) is not a number")
            }
            if magnitude < 0 { magnitude = -magnitude }
            if scaleExactly { magnitude = magnitude * Decimal(chosen.scale) }

            // The exponent (F&O 3.1 §4.7.5): the mantissa at least 10^(N-1) and less
            // than 10^N, N the scaling factor.
            if chosen.minimumExponentDigits > 0 {
                var e = 0
                if magnitude != 0 {
                    let k = decimalExponent(magnitude)      // 10^k <= m < 10^(k+1)
                    e = chosen.scalingFactor == 0 ? k + 1 : k - (chosen.scalingFactor - 1)
                    magnitude = magnitude * pow(Decimal(10), -e)
                }
                exponent = e
            }

            var rounded = Decimal()
            NSDecimalRound(&rounded, &magnitude, chosen.maximumFractionDigits, .bankers)
            plain = NSDecimalNumber(decimal: rounded).stringValue
        }
        // The absolute value in decimal notation, with no leading or
        // trailing zeros: zero is the decimal separator alone.
        var integerText = ""
        var fractionText = ""
        if let point = plain.firstIndex(of: ".") {
            integerText = String(plain[..<point])
            fractionText = String(plain[plain.index(after: point)...])
        } else {
            integerText = plain
        }
        integerText = String(integerText.drop { $0 == "0" })
        while fractionText.last == "0" { fractionText.removeLast() }
        while integerText.count < chosen.minimumIntegerDigits { integerText = "0" + integerText }
        while fractionText.count < chosen.minimumFractionDigits { fractionText += "0" }

        var integerOut: [Character] = []
        for (index, digit) in integerText.reversed().enumerated() {
            if index > 0, let size = chosen.regularGrouping, index % size == 0 {
                integerOut.append(format.groupingSeparator)
            } else if index > 0, chosen.regularGrouping == nil, chosen.groupingPositions.contains(index) {
                integerOut.append(format.groupingSeparator)
            }
            integerOut.append(digit)
        }
        var out = String(integerOut.reversed())
        var fractionOut = ""
        for (index, digit) in fractionText.enumerated() {
            if index > 0, chosen.fractionGroupingPositions.contains(index) {
                fractionOut.append(format.groupingSeparator)
            }
            fractionOut.append(digit)
        }
        if chosen.hasDecimalSeparator && !fractionText.isEmpty {
            out += String(format.decimalSeparator) + fractionOut
        }
        out = translate(out, into: format)
        if let exponent {
            var digits = String(abs(exponent))
            while digits.count < chosen.minimumExponentDigits { digits = "0" + digits }
            out += String(format.exponentSeparator) + (exponent < 0 ? String(format.minusSign) : "")
                + translate(digits, into: format)
        }
        return chosen.prefix + out + chosen.suffix
    }

    /// k with 10^k <= value < 10^(k+1), for a positive decimal.
    private static func decimalExponent(_ value: Decimal) -> Int {
        let text = NSDecimalNumber(decimal: value).stringValue
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = parts[0].drop { $0 == "0" }
        if !whole.isEmpty { return whole.count - 1 }
        let fraction = parts.count > 1 ? parts[1] : ""
        return -((fraction.prefix { $0 == "0" }.count) + 1)
    }

    /// Rewrite ASCII digits into the format's own digit family.
    private static func translate(_ text: String, into format: DecimalFormat) -> String {
        guard format.zeroDigit != "0" else { return text }
        let digits = format.digits
        return String(text.map { character in
            guard let value = character.wholeNumberValue,
                  character.isASCII, character.isNumber else { return character }
            return digits[value]
        })
    }

    // MARK: - Picture analysis (F&O 3.1 §4.7.3, §4.7.4)

    static func analyse(_ picture: String, _ format: DecimalFormat) throws -> [SubPicture] {
        let sides = picture.split(separator: format.patternSeparator,
                                  omittingEmptySubsequences: false)
        guard sides.count <= 2 else {
            throw XDMError(.FODF1310, "picture has more than one pattern separator")
        }
        return try sides.map { try analyseOne(Array($0), format) }
    }

    private static func analyseOne(_ characters: [Character],
                                   _ format: DecimalFormat) throws -> SubPicture {
        func fail(_ why: String) -> XDMError {
            XDMError(.FODF1310, "picture \"\(String(characters))\": \(why)")
        }
        let isDigit = format.isDigit
        let isOptional: (Character) -> Bool = { $0 == format.digit }
        let isSign: (Character) -> Bool = { isDigit($0) || isOptional($0) }
        // Active, before the exponent separator is classified.
        let baseActive: (Character) -> Bool = { c in
            isSign(c) || c == format.decimalSeparator || c == format.groupingSeparator
                || c == format.patternSeparator
        }
        // An exponent separator is a sign only between active characters
        // (anywhere before and after); otherwise it is passive.
        var exponentIndices: [Int] = []
        for (i, c) in characters.enumerated() where c == format.exponentSeparator {
            if characters[..<i].contains(where: baseActive) && characters[(i + 1)...].contains(where: baseActive) {
                exponentIndices.append(i)
            }
        }
        guard exponentIndices.count <= 1 else { throw fail("more than one exponent separator") }
        let exponentIndex = exponentIndices.first
        let active: (Int) -> Bool = { i in baseActive(characters[i]) || i == exponentIndex }

        let activeIndices = characters.indices.filter(active)
        guard let first = activeIndices.first, let last = activeIndices.last else {
            throw fail("no digit sign")
        }
        // No passive character between two active ones.
        for i in first...last where !active(i) {
            throw fail("a passive character between active ones")
        }
        var result = SubPicture()
        result.prefix = String(characters[..<first])
        result.suffix = String(characters[(last + 1)...])

        let percents = characters.filter { $0 == format.percent }.count
        let perMilles = characters.filter { $0 == format.perMille }.count
        guard percents + perMilles <= 1 else { throw fail("more than one percent or per-mille sign") }
        if percents == 1 { result.scale = 100 }
        if perMilles == 1 { result.scale = 1000 }

        let mantissaEnd = exponentIndex ?? (last + 1)
        let mantissa = Array(characters[first..<mantissaEnd])
        if let exponentIndex {
            guard percents + perMilles == 0 else { throw fail("an exponent with a percent or per-mille sign") }
            let exponentPart = characters[(exponentIndex + 1)...last]
            guard exponentPart.allSatisfy(isDigit) else {
                throw fail("the exponent is not all decimal digits")
            }
            result.minimumExponentDigits = exponentPart.count
        }
        let decimals = mantissa.indices.filter { mantissa[$0] == format.decimalSeparator }
        guard decimals.count <= 1 else { throw fail("more than one decimal separator") }
        guard mantissa.contains(where: isSign) else { throw fail("no digit in the mantissa") }
        result.hasDecimalSeparator = !decimals.isEmpty
        let integerPart = decimals.first.map { Array(mantissa[..<$0]) } ?? mantissa
        let fractionPart = decimals.first.map { Array(mantissa[($0 + 1)...]) } ?? []

        // Grouping separators: none adjacent to the decimal separator or
        // (with none) at the end of the integer part, none adjacent.
        for (i, c) in mantissa.enumerated() where c == format.groupingSeparator {
            if i + 1 < mantissa.count, mantissa[i + 1] == format.groupingSeparator { throw fail("two adjacent grouping separators") }
            if i + 1 < mantissa.count, mantissa[i + 1] == format.decimalSeparator { throw fail("a grouping separator beside the decimal separator") }
            if i > 0, mantissa[i - 1] == format.decimalSeparator { throw fail("a grouping separator beside the decimal separator") }
        }
        if decimals.isEmpty, integerPart.last == format.groupingSeparator {
            throw fail("a grouping separator at the end of the integer part")
        }
        // No mandatory digit before an optional one in the integer part,
        // no optional digit before a mandatory one in the fraction.
        if let firstDigit = integerPart.firstIndex(where: isDigit),
           integerPart[firstDigit...].contains(where: isOptional) {
            throw fail("an optional digit after a mandatory one in the integer part")
        }
        if let firstOptional = fractionPart.firstIndex(where: isOptional),
           fractionPart[firstOptional...].contains(where: isDigit) {
            throw fail("a mandatory digit after an optional one in the fractional part")
        }

        // Integer-part grouping positions, from the right; regular when
        // they are exactly the multiples of one size.
        var signsToTheRight = 0
        for c in integerPart.reversed() {
            if c == format.groupingSeparator { result.groupingPositions.append(signsToTheRight) }
            else if isSign(c) { signsToTheRight += 1 }
        }
        let integerSigns = signsToTheRight
        // Every multiple of G inside the integer part must be occupied; a
        // separator at its very start (',##0', position = the number of
        // signs) may be there or not.
        if let size = result.groupingPositions.min(), size > 0,
           result.groupingPositions.allSatisfy({ $0 % size == 0 && $0 <= integerSigns }),
           Set(stride(from: size, to: integerSigns, by: size)).isSubset(of: Set(result.groupingPositions)) {
            result.regularGrouping = size
        }
        var signsToTheLeft = 0
        for c in fractionPart {
            if c == format.groupingSeparator { result.fractionGroupingPositions.append(signsToTheLeft) }
            else if isSign(c) { signsToTheLeft += 1 }
        }

        result.minimumIntegerDigits = integerPart.filter(isDigit).count
        result.scalingFactor = result.minimumIntegerDigits
        result.minimumFractionDigits = fractionPart.filter(isDigit).count
        result.maximumFractionDigits = fractionPart.filter(isSign).count
        if result.minimumIntegerDigits == 0 && result.maximumFractionDigits == 0 {
            if exponentIndex != nil {
                // '#e0' formats 0.2 as 0.2e0: the fraction digit this
                // adds is written with its separator.
                result.minimumFractionDigits = 1
                result.maximumFractionDigits = 1
                result.hasDecimalSeparator = true
            } else {
                result.minimumIntegerDigits = 1
            }
        }
        if exponentIndex != nil, result.minimumIntegerDigits == 0, integerPart.contains(where: isOptional) {
            result.minimumIntegerDigits = 1
        }
        if result.minimumIntegerDigits == 0 && result.minimumFractionDigits == 0 {
            result.minimumFractionDigits = 1
        }
        return result
    }
}
