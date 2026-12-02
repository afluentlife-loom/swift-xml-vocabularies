import Foundation

/// Lexical forms for the date/time family — parsing and canonical
/// serialisation.
///
/// Hand-written rather than regex-driven, because the interesting
/// parts are the validity rules (is this day in this month, in this
/// year) and the two special cases, neither of which a regex helps
/// with:
///
///  - **`24:00:00` is legal** and means midnight at the END of the
///    day. For xs:time it normalises to `00:00:00`; for xs:dateTime
///    it rolls to the following day. The CL engine has a gap fix for
///    exactly this.
///  - **Timezone `Z`, `+hh:mm`, `-hh:mm`, and ABSENT are four
///    distinct outcomes**, and absent must not become `+00:00`.
public enum DateTimeLexer {

    /// The largest |year| a date/time value holds: an implementation
    /// limit (XSD bounds no year), the CL engine's.
    public static let maximumYearMagnitude = 2_147_483_647

    // MARK: - Scanner

    struct Scanner {
        let characters: [Character]
        var index = 0

        init(_ text: String) { characters = Array(text) }

        var atEnd: Bool { index >= characters.count }
        var peek: Character? { atEnd ? nil : characters[index] }

        mutating func take(_ expected: Character) -> Bool {
            guard peek == expected else { return false }
            index += 1
            return true
        }

        mutating func digits(_ count: Int) -> Int? {
            guard index + count <= characters.count else { return nil }
            var value = 0
            for offset in 0..<count {
                guard let digit = characters[index + offset].wholeNumberValue,
                      characters[index + offset].isASCII,
                      characters[index + offset].isNumber else { return nil }
                value = value * 10 + digit
            }
            index += count
            return value
        }

        /// Four-or-more digits, as XSD years allow.
        mutating func year() -> Int? {
            let negative = take("-")
            var digitCount = 0
            var value = 0
            // Overflow-checked: a year past Int.max is not one this
            // implementation can hold, and `value * 10 + digit` trapped
            // the process on it (QT3 cbcl-cast-date-003, plan-0014).
            var overflowed = false
            while let character = peek, character.isASCII, character.isNumber {
                let (times10, o1) = value.multipliedReportingOverflow(by: 10)
                let (sum, o2) = times10.addingReportingOverflow(character.wholeNumberValue!)
                overflowed = overflowed || o1 || o2
                value = sum
                digitCount += 1
                index += 1
            }
            // More than four digits may not start with a zero (XSD 1.1
            // Part 2 §3.3.7.2, yearFrag), and the year must be inside the
            // declared limit — the CL engine's +MAX-YEAR-MAGNITUDE+,
            // 2^31 - 1. A lexically perfect year past it is FODT0001,
            // which the constructor tells apart from a malformed one
            // (Constructors.exceedsYearLimit, plan-0019 S2).
            guard digitCount >= 4, !overflowed,
                  digitCount == 4 || characters[index - digitCount] != "0",
                  value <= DateTimeLexer.maximumYearMagnitude else { return nil }
            return negative ? -value : value
        }

        /// Seconds with an optional fraction, kept as Decimal so the
        /// fraction is exact.
        mutating func seconds() -> Decimal? {
            guard let whole = digits(2) else { return nil }
            guard peek == "." else { return Decimal(whole) }
            index += 1
            var fraction = ""
            while let character = peek, character.isASCII, character.isNumber {
                fraction.append(character)
                index += 1
            }
            guard !fraction.isEmpty,
                  let fractionValue = Decimal(string: "0." + fraction) else { return nil }
            return Decimal(whole) + fractionValue
        }

        /// Returns .some(offset) for a present timezone, .some(nil)
        /// for a legitimately absent one, and nil for a malformed one.
        mutating func timezone() -> TimezoneOffset?? {
            if atEnd { return .some(nil) }
            if take("Z") { return .some(0) }
            let sign: Int
            if take("+") { sign = 1 } else if take("-") { sign = -1 } else { return nil }
            guard let hours = digits(2), take(":"), let minutes = digits(2),
                  hours <= 14, minutes <= 59,
                  !(hours == 14 && minutes > 0) else { return nil }
            return .some(sign * (hours * 60 + minutes))
        }
    }

    // MARK: - Parsing

    public static func parseDateTime(_ text: String) -> XSDDateTime? {
        var scanner = Scanner(text.xmlWhitespaceTrimmed)
        guard let year = scanner.year(), scanner.take("-"),
              let month = scanner.digits(2), scanner.take("-"),
              let day = scanner.digits(2), scanner.take("T"),
              let hour = scanner.digits(2), scanner.take(":"),
              let minute = scanner.digits(2), scanner.take(":"),
              let second = scanner.seconds(),
              let timezone = scanner.timezone(), scanner.atEnd
        else { return nil }

        guard validDate(year: year, month: month, day: day),
              validTime(hour: hour, minute: minute, second: second)
        else { return nil }

        // 24:00:00 is the end of this day, i.e. the start of the next.
        if hour == 24 {
            let rolled = addingOneDay(year: year, month: month, day: day)
            return XSDDateTime(year: rolled.year, month: rolled.month, day: rolled.day,
                               hour: 0, minute: 0, second: 0, timezone: timezone)
        }
        return XSDDateTime(year: year, month: month, day: day,
                           hour: hour, minute: minute, second: second, timezone: timezone)
    }

    public static func parseDate(_ text: String) -> XSDDate? {
        var scanner = Scanner(text.xmlWhitespaceTrimmed)
        guard let year = scanner.year(), scanner.take("-"),
              let month = scanner.digits(2), scanner.take("-"),
              let day = scanner.digits(2),
              let timezone = scanner.timezone(), scanner.atEnd,
              validDate(year: year, month: month, day: day)
        else { return nil }
        return XSDDate(year: year, month: month, day: day, timezone: timezone)
    }

    public static func parseTime(_ text: String) -> XSDTime? {
        var scanner = Scanner(text.xmlWhitespaceTrimmed)
        guard let hour = scanner.digits(2), scanner.take(":"),
              let minute = scanner.digits(2), scanner.take(":"),
              let second = scanner.seconds(),
              let timezone = scanner.timezone(), scanner.atEnd,
              validTime(hour: hour, minute: minute, second: second)
        else { return nil }
        // For a bare time, 24:00:00 is midnight — there is no day to
        // roll into, so it normalises rather than advancing.
        if hour == 24 { return XSDTime(hour: 0, minute: 0, second: 0, timezone: timezone) }
        return XSDTime(hour: hour, minute: minute, second: second, timezone: timezone)
    }

    public static func parseGregorian(_ text: String, kind: XSDGregorian.Kind) -> XSDGregorian? {
        var scanner = Scanner(text.xmlWhitespaceTrimmed)
        switch kind {
        case .gYear:
            guard let year = scanner.year(), let tz = scanner.timezone(), scanner.atEnd
            else { return nil }
            return XSDGregorian(kind: kind, year: year, timezone: tz)
        case .gYearMonth:
            guard let year = scanner.year(), scanner.take("-"),
                  let month = scanner.digits(2), (1...12).contains(month),
                  let tz = scanner.timezone(), scanner.atEnd
            else { return nil }
            return XSDGregorian(kind: kind, year: year, month: month, timezone: tz)
        case .gMonth:
            guard scanner.take("-"), scanner.take("-"),
                  let month = scanner.digits(2), (1...12).contains(month),
                  let tz = scanner.timezone(), scanner.atEnd
            else { return nil }
            return XSDGregorian(kind: kind, month: month, timezone: tz)
        case .gMonthDay:
            guard scanner.take("-"), scanner.take("-"),
                  let month = scanner.digits(2), scanner.take("-"),
                  let day = scanner.digits(2), (1...12).contains(month),
                  // A gMonthDay must be possible in SOME year, so
                  // 02-29 is legal and 02-30 is not.
                  day >= 1, day <= XSDCalendar.daysInMonth(year: 2000, month: month),
                  let tz = scanner.timezone(), scanner.atEnd
            else { return nil }
            return XSDGregorian(kind: kind, month: month, day: day, timezone: tz)
        case .gDay:
            guard scanner.take("-"), scanner.take("-"), scanner.take("-"),
                  let day = scanner.digits(2), (1...31).contains(day),
                  let tz = scanner.timezone(), scanner.atEnd
            else { return nil }
            return XSDGregorian(kind: kind, day: day, timezone: tz)
        }
    }

    public static func parseDuration(_ text: String, kind: XSDDuration.Kind) -> XSDDuration? {
        var scanner = Scanner(text.xmlWhitespaceTrimmed)
        let negative = scanner.take("-")
        guard scanner.take("P") else { return nil }

        var months = 0
        var seconds = Decimal(0)
        var sawComponent = false
        var sawYearOrMonth = false, sawDayOrTime = false

        // Accumulated in Decimal, not Int. The lexical space puts NO
        // bound on a duration's digits, and `value * 10 + digit` in
        // Int does not overflow gracefully — it TRAPS, taking the
        // process with it. `xs:dayTimeDuration("P9223372036854775807D")`
        // is a real corpus case and killed the whole run.
        func number() -> Decimal? {
            var value = Decimal(0)
            var count = 0
            while let character = scanner.peek, character.isASCII, character.isNumber {
                value = value * 10 + Decimal(character.wholeNumberValue!)
                count += 1
                scanner.index += 1
            }
            return count > 0 ? value : nil
        }

        /// Months stay an Int — a month count is a small number in
        /// every real duration — so a lexical form beyond that range is
        /// refused as unrepresentable rather than silently wrapped.
        func addMonths(_ amount: Decimal) -> Bool {
            let total = Decimal(months) + amount
            guard total >= Decimal(Int.min), total <= Decimal(Int.max),
                  let exact = Int(exactly: (total as NSDecimalNumber).doubleValue.rounded())
            else { return false }
            months = exact
            return true
        }

        // Date part
        while !scanner.atEnd, scanner.peek != "T" {
            guard let value = number(), let designator = scanner.peek else { return nil }
            scanner.index += 1
            switch designator {
            case "Y": guard addMonths(value * 12) else { return nil }; sawYearOrMonth = true
            case "M": guard addMonths(value) else { return nil }; sawYearOrMonth = true
            case "D": seconds += value * 86_400; sawDayOrTime = true
            default: return nil
            }
            sawComponent = true
        }
        // Time part
        if scanner.take("T") {
            var sawTimeComponent = false
            while !scanner.atEnd {
                // A duration's seconds may carry a fraction and are
                // NOT two-digit-padded — `PT1.5S` is legal — so this
                // cannot reuse the `ss.fff` scanner that the time
                // forms use. Reusing it was the first version's bug.
                guard let whole = number() else { return nil }
                var value = whole
                if scanner.take(".") {
                    var fraction = ""
                    while let character = scanner.peek,
                          character.isASCII, character.isNumber {
                        fraction.append(character)
                        scanner.index += 1
                    }
                    guard !fraction.isEmpty,
                          let fractionValue = Decimal(string: "0." + fraction)
                    else { return nil }
                    value += fractionValue
                }
                guard let designator = scanner.peek else { return nil }
                scanner.index += 1
                switch designator {
                case "H": seconds += value * 3600
                case "M": seconds += value * 60
                case "S": seconds += value
                default: return nil
                }
                sawTimeComponent = true
                sawComponent = true
            }
            guard sawTimeComponent else { return nil }
            sawDayOrTime = true
        }
        guard sawComponent else { return nil }
        // The two subtypes' lexical spaces (XSD 1.1 Part 2 §3.4.26–27):
        // a yearMonthDuration has no day or time part, a dayTimeDuration
        // no year or month. Parsed as the full duration, "P731D" was a
        // yearMonthDuration of zero months.
        switch kind {
        case .yearMonthDuration where sawDayOrTime: return nil
        case .dayTimeDuration where sawYearOrMonth: return nil
        default: break
        }

        // The two components must agree in sign; a duration is negated
        // as a whole, never per-part.
        return XSDDuration(kind: kind,
                           months: negative ? -months : months,
                           seconds: negative ? -seconds : seconds)
    }

    // MARK: - Validity

    static func validDate(year: Int, month: Int, day: Int) -> Bool {
        // XSD 1.0 has no year zero.
        year != 0 && (1...12).contains(month)
            && day >= 1 && day <= XSDCalendar.daysInMonth(year: year, month: month)
    }

    static func validTime(hour: Int, minute: Int, second: Decimal) -> Bool {
        guard (0...24).contains(hour), (0...59).contains(minute),
              second >= 0, second < 60 else { return false }
        // 24 is only legal as exactly 24:00:00.
        return hour != 24 || (minute == 0 && second == 0)
    }

    private static func addingOneDay(year: Int, month: Int, day: Int)
        -> (year: Int, month: Int, day: Int) {
        if day < XSDCalendar.daysInMonth(year: year, month: month) {
            return (year, month, day + 1)
        }
        if month < 12 { return (year, month + 1, 1) }
        // XSD 1.0 has no year zero, so 31 December -1 rolls to 1 January 1.
        return (year == -1 ? 1 : year + 1, 1, 1)
    }
}

// MARK: - Canonical serialisation

extension Decimal {
    /// The integer part, as a Decimal.
    ///
    /// `NSDecimalNumber.intValue` IS NOT A SUBSTITUTE. Past about 18
    /// significant digits it returns 0 — silently, with no overflow
    /// report — and past that it can return a NEGATIVE value:
    ///
    ///     23                      intValue 23
    ///     23.324133872985839      intValue 23
    ///     23.3241338729858399232  intValue  0     <-
    ///
    /// 19+ digits is not an exotic case: `Decimal(someDouble)` reaches
    /// it routinely, so `XSDDateTime.now()` produces seconds that hit
    /// it every time. That is how `current-dateTime()` came to
    /// serialise as `13:29:00.23.324…` — whole part 0, fraction
    /// printed entire — and how adding a duration to a dateTime
    /// produced `T-1:-37:-18…`.
    ///
    /// Rounds toward NEGATIVE INFINITY, matching the `.down` the
    /// duration code has always used; every caller here works with
    /// non-negative quantities, where that is truncation.
    public var wholePart: Decimal {
        var input = self, result = Decimal()
        NSDecimalRound(&result, &input, 0, .down)
        return result
    }

    /// The integer part as an Int, or nil when it does not fit.
    ///
    /// Through the decimal STRING rather than `intValue`, for the
    /// reason above: an integral Decimal's string form is exact, and
    /// `Int(_:)` reports what does not fit instead of inventing a
    /// value.
    public var wholePartAsInt: Int? {
        Int((wholePart as NSDecimalNumber).stringValue)
    }
}

extension Decimal {
    /// Seconds as `ss` or `ss.fff`, zero-padded, with no trailing
    /// zeros in the fraction — the canonical form.
    var canonicalSecondsForm: String {
        let wholeDecimal = wholePart
        let fraction = self - wholeDecimal
        let padded = String(format: "%02d", wholeDecimal.wholePartAsInt ?? 0)
        guard fraction > 0 else { return padded }
        var text = "\(fraction)"          // "0.5"
        if text.hasPrefix("0.") { text.removeFirst(2) }
        while text.hasSuffix("0") { text.removeLast() }
        return text.isEmpty ? padded : "\(padded).\(text)"
    }
}

func canonicalTimezone(_ offset: TimezoneOffset?) -> String {
    guard let offset else { return "" }
    if offset == 0 { return "Z" }
    let sign = offset < 0 ? "-" : "+"
    let magnitude = abs(offset)
    return String(format: "%@%02d:%02d", sign, magnitude / 60, magnitude % 60)
}

func canonicalYear(_ year: Int) -> String {
    // padded by hand: `%04d' reads a 32-bit int, and a year past 2^31
    // printed wrapped (QT3 cbcl-add-yearMonthDuration-to-dateTime-003)
    let digits = String(year.magnitude)
    let padded = String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    return year < 0 ? "-" + padded : padded
}

extension XSDDateTime {
    public var lexicalForm: String {
        String(format: "%@-%02d-%02dT%02d:%02d:%@%@",
               canonicalYear(year), month, day, hour, minute,
               second.canonicalSecondsForm, canonicalTimezone(timezone))
    }
}

extension XSDDate {
    public var lexicalForm: String {
        String(format: "%@-%02d-%02d%@", canonicalYear(year), month, day,
               canonicalTimezone(timezone))
    }
}

extension XSDTime {
    public var lexicalForm: String {
        String(format: "%02d:%02d:%@%@", hour, minute,
               second.canonicalSecondsForm, canonicalTimezone(timezone))
    }
}

extension XSDGregorian {
    public var lexicalForm: String {
        let tz = canonicalTimezone(timezone)
        switch kind {
        case .gYear:      return canonicalYear(year ?? 0) + tz
        case .gYearMonth: return String(format: "%@-%02d", canonicalYear(year ?? 0), month ?? 1) + tz
        case .gMonth:     return String(format: "--%02d", month ?? 1) + tz
        case .gMonthDay:  return String(format: "--%02d-%02d", month ?? 1, day ?? 1) + tz
        case .gDay:       return String(format: "---%02d", day ?? 1) + tz
        }
    }
}

extension XSDDuration {
    public var lexicalForm: String {
        // Zero has a required spelling per type, and it is not "P".
        if months == 0 && seconds == 0 {
            switch kind {
            case .yearMonthDuration: return "P0M"
            case .dayTimeDuration: return "PT0S"
            case .duration: return "PT0S"
            }
        }
        var out = isNegative ? "-P" : "P"
        let absMonths = abs(months)
        let absSeconds = abs(seconds)

        let years = absMonths / 12
        let remainingMonths = absMonths % 12
        if years > 0 { out += "\(years)Y" }
        if remainingMonths > 0 { out += "\(remainingMonths)M" }

        // Decomposed entirely in Decimal. The obvious version drops
        // through Int — `(absSeconds as NSDecimalNumber).intValue`,
        // then `days * 86_400` — and xs:dayTimeDuration is allowed a
        // day count of Int64.max, whose seconds do not fit in Int64 at
        // all. That version did not merely round: `days * 86_400`
        // TRAPPED, killing the process on
        // `xs:dayTimeDuration("P9223372036854775807D")`.
        //
        // Decimal carries 38 digits, which is enough for every
        // duration the lexical space can express, so the conversion
        // that lost the value is simply not performed.
        let totalSeconds = Self.integerPart(absSeconds)
        let days = Self.integerPart(totalSeconds / 86_400)
        let hours = Self.integerPart((totalSeconds - days * 86_400) / 3600)
        let minutes = Self.integerPart(
            (totalSeconds - days * 86_400 - hours * 3600) / 60)
        let secondsPart = absSeconds - (days * 86_400 + hours * 3600 + minutes * 60)

        if days > 0 { out += "\(days)D" }
        if hours > 0 || minutes > 0 || secondsPart > 0 {
            out += "T"
            if hours > 0 { out += "\(hours)H" }
            if minutes > 0 { out += "\(minutes)M" }
            if secondsPart > 0 { out += "\(secondsPart)S" }
        }
        return out
    }

    /// Floor, staying in Decimal.
    private static func integerPart(_ value: Decimal) -> Decimal {
        value.wholePart
    }
}

extension String {
    /// Leading and trailing XML whitespace (space, tab, CR, LF) removed,
    /// by scalar: `trimmingCharacters(in: .whitespaces)` keeps newlines
    /// and removes U+00A0, and a split on Character misses "\r\n", which
    /// Swift reads as ONE character (plan-0019 S2).
    public var xmlWhitespaceTrimmed: String {
        let scalars = unicodeScalars
        let isSpace: (Unicode.Scalar) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let first = scalars.firstIndex(where: { !isSpace($0) }),
              let last = scalars.lastIndex(where: { !isSpace($0) }) else { return "" }
        return String(scalars[first...last])
    }

    /// XSD's `collapse`: runs of XML whitespace become one space, and the
    /// ends are trimmed.
    public var xmlWhitespaceCollapsed: String {
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for c in unicodeScalars {
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                pendingSpace = !out.isEmpty
            } else {
                if pendingSpace { out.append(" "); pendingSpace = false }
                out.append(c)
            }
        }
        return String(out)
    }
}
