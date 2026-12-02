import Foundation
import XDM

/// fn:format-dateTime, fn:format-date and fn:format-time — F&O 3.1 §9.8.4,
/// "the date formatting functions". The picture's variable markers are read
/// here (§9.8.4.1, §9.8.4.2); their presentation modifiers are
/// `IntegerPicture`'s; names and numbers in words are the language's
/// (`NumberingLanguage`). FOFD1340 for an invalid picture, language or
/// calendar; FOFD1350 for a component the value does not have.
enum DateTimePicture {

    /// The value's components, nil where its type has none.
    struct Moment {
        var year: Int?, month: Int?, day: Int?
        var hour: Int?, minute: Int?, second: Decimal?
        var timezone: TimezoneOffset?
        /// The [ZN] namer $place chose (`applyPlace`): a timezone name for
        /// an offset in minutes, or nil for the numeric fallback.
        var zoneName: ((Int) -> String?)?

        /// The three functions' value types: $value as xs:dateTime?, xs:date?
        /// or xs:time?.
        enum Kind: String { case dateTime, date, time }

        /// VALUE converted to KIND by the function conversion rules — an
        /// xs:untypedAtomic is cast (FORG0001 when it does not cast), a value
        /// of the type or a type derived from it is accepted, and anything
        /// else is XPTY0004. The argument conventions convert only xs:string
        /// parameters, so this is the door.
        init(_ value: AtomicValue, as kind: Kind) throws {
            var value = value.primitive
            if case .untypedAtomic(let text) = value {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let cast: AtomicValue?
                switch kind {
                case .dateTime: cast = DateTimeLexer.parseDateTime(trimmed).map(AtomicValue.dateTime)
                case .date: cast = DateTimeLexer.parseDate(trimmed).map(AtomicValue.date)
                case .time: cast = DateTimeLexer.parseTime(trimmed).map(AtomicValue.time)
                }
                guard let cast else {
                    throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(kind.rawValue)")
                }
                value = cast
            }
            switch (kind, value) {
            case (.dateTime, .dateTime), (.date, .date), (.time, .time): break
            default:
                throw XDMError(.XPTY0004, "fn:format-\(kind.rawValue) requires an xs:\(kind.rawValue)")
            }
            switch value {
            case .dateTime(let v):
                year = v.year; month = v.month; day = v.day
                hour = v.hour; minute = v.minute; second = v.second; timezone = v.timezone
            case .date(let v):
                year = v.year; month = v.month; day = v.day; timezone = v.timezone
            case .time(let v):
                hour = v.hour; minute = v.minute; second = v.second; timezone = v.timezone
            default:
                throw XDMError(.XPTY0004, "a date formatting function needs a date, time or dateTime")
            }
        }

        var hasDate: Bool { year != nil }
        var hasTime: Bool { hour != nil }
    }

    /// One variable marker, read (§9.8.4.1): "a component specifier followed
    /// optionally by one or two presentation modifiers and/or optionally by a
    /// width modifier. Whitespace within a variable marker is ignored."
    struct Marker {
        let component: Character
        let first: String?
        let second: Character?
        let minWidth: Int?
        let maxWidth: Int?

        static let components: Set<Character> = ["Y", "M", "D", "d", "F", "W", "w", "H", "h",
                                                 "P", "m", "s", "f", "Z", "z", "C", "E"]

        init(_ text: String) throws {
            let marker = String(text.filter { !$0.isWhitespace })
            guard let component = marker.first, Self.components.contains(component) else {
                throw XDMError(.FOFD1340, "[\(text)] does not start with a component specifier")
            }
            self.component = component
            var modifiers = String(marker.dropFirst())
            var width: String?
            // "if a variable marker contains one or more commas, then the
            // last comma is treated as introducing the width modifier"
            if let comma = modifiers.lastIndex(of: ",") {
                width = String(modifiers[modifiers.index(after: comma)...])
                modifiers = String(modifiers[..<comma])
            }
            // "If it contains more than one character, the last character is
            // examined: if it is valid as a second presentation modifier then
            // it is treated as such"
            if modifiers.count > 1, let last = modifiers.last, "atco".contains(last) {
                first = String(modifiers.dropLast()); second = last
            } else {
                first = modifiers.isEmpty ? nil : modifiers; second = nil
            }
            (minWidth, maxWidth) = try Self.width(width, text)
        }

        /// §9.8.4.2: `"," min-width ("-" max-width)?`, each an unsigned
        /// integer or `*`. "A dynamic error ([err:FOFD1340]) is raised if
        /// min-width is present and less than one, or if max-width is present
        /// and less than one or less than min-width."
        static func width(_ text: String?, _ marker: String) throws -> (Int?, Int?) {
            guard let text else { return (nil, nil) }
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count <= 2 else { throw XDMError(.FOFD1340, "the width in [\(marker)]") }
            func bound(_ part: Substring) throws -> Int? {
                if part == "*" { return nil }
                guard let value = Int(part), value >= 1 else {
                    throw XDMError(.FOFD1340, "the width in [\(marker)]")
                }
                return value
            }
            let min = try bound(parts[0])
            let max = parts.count == 2 ? try bound(parts[1]) : nil
            if let min, let max, max < min { throw XDMError(.FOFD1340, "the width in [\(marker)]") }
            return (min, max)
        }
    }

    // MARK: - The picture

    /// FORMAT VALUE under PICTURE, in LANGUAGE and CALENDAR (§9.8.4).
    /// NAMESPACES resolve a prefixed calendar name.
    static func format(_ value: AtomicValue, as kind: Moment.Kind, picture: String,
                       language: String?, calendar: String?, place: String? = nil,
                       namespaces: [String: String]) throws -> String {
        let moment = applyPlace(try Moment(value, as: kind), place)
        let (numbering, languageFound) = NumberingLanguages.named(language)
        let calendarFound = try isSupportedCalendar(calendar, namespaces: namespaces)
        var out = ""
        // §9.8.4.8: "If the fallback representation uses a different calendar
        // from that requested, the output string must identify the calendar
        // actually used, for example by prefixing the string with [Calendar:
        // X] ... If the fallback representation uses a different language from
        // that requested, the output string must identify the language
        // actually used, for example by prefixing the string with [Language:
        // Y]". THE ONE PLACE the prefixes are written.
        if !calendarFound { out += "[Calendar: AD]" }
        if !languageFound { out += "[Language: \(numbering.tag)]" }
        let characters = Array(picture)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            switch character {
            case "[":
                if index + 1 < characters.count, characters[index + 1] == "[" {
                    out.append("["); index += 2; continue
                }
                guard let close = characters[(index + 1)...].firstIndex(of: "]") else {
                    throw XDMError(.FOFD1340, "an unclosed [ in the picture \"\(picture)\"")
                }
                let marker = try Marker(String(characters[(index + 1)..<close]))
                out += try render(marker, moment, numbering)
                index = close + 1
            case "]":
                guard index + 1 < characters.count, characters[index + 1] == "]" else {
                    throw XDMError(.FOFD1340, "an unescaped ] in the picture \"\(picture)\"")
                }
                out.append("]"); index += 2
            default:
                out.append(character); index += 1
            }
        }
        return out
    }

    /// The calendars this processor formats in: AD (the Gregorian calendar
    /// of XSD's lexical space), CE (the same), and ISO. Any other designator
    /// is valid and output in AD with the [Calendar: AD] prefix; a name in
    /// no namespace that is not a designator, or not an EQName, is FOFD1340.
    static let designators: Set<String> = [
        "AD", "AH", "AME", "AM", "AP", "AS", "BE", "CB", "CE", "CL", "CS", "EE", "FE", "ISO",
        "JE", "KE", "KY", "ME", "MS", "NS", "OS", "RS", "SE", "SH", "SS", "TE", "VE", "VS",
    ]
    static let supportedCalendars: Set<String> = ["AD", "CE", "ISO"]

    static func isSupportedCalendar(_ calendar: String?, namespaces: [String: String]) throws -> Bool {
        guard let raw = calendar?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return true }
        if raw.hasPrefix("Q{") {
            guard let close = raw.firstIndex(of: "}"), !raw[raw.index(after: close)...].isEmpty else {
                throw XDMError(.FOFD1340, "the calendar \"\(raw)\" is not an EQName")
            }
            return raw[raw.index(raw.startIndex, offsetBy: 2)..<close].isEmpty
                ? try isSupportedCalendar(String(raw[raw.index(after: close)...]), namespaces: [:])
                : false
        }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && Self.isNCName($0) }) else {
            throw XDMError(.FOFD1340, "the calendar \"\(raw)\" is not an EQName")
        }
        if parts.count == 2 {
            guard namespaces[String(parts[0])] != nil else {
                throw XDMError(.FOFD1340, "the calendar \"\(raw)\" has an undeclared prefix")
            }
            return false
        }
        guard designators.contains(raw) else {
            throw XDMError(.FOFD1340, "\"\(raw)\" is not a calendar designator")
        }
        return supportedCalendars.contains(raw)
    }

    static func isNCName(_ text: Substring) -> Bool {
        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || "_-.".contains($0) }
    }

    // MARK: - Components

    /// ISO 8601 day of the week, Monday 1 to Sunday 7.
    static func isoWeekday(_ days: Int) -> Int { ((days % 7 + 7) % 7 + 3) % 7 + 1 }

    static func days(_ m: Moment) -> Int {
        XSDCalendar.daysFromCivil(year: m.year!, month: m.month!, day: m.day!)
    }

    /// The civil date of a day count (Hinnant's inverse of daysFromCivil).
    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// The Thursday of the (Monday-to-Sunday) week holding DAYS — the day
    /// ISO 8601 assigns the week by.
    static func thursday(_ days: Int) -> Int { days - isoWeekday(days) + 4 }

    /// The integer value of COMPONENT; nil for those output only as names.
    static func value(_ component: Character, _ m: Moment) -> Int? {
        switch component {
        case "Y": return abs(m.year!)
        case "M": return m.month
        case "D": return m.day
        case "d": return days(m) - XSDCalendar.daysFromCivil(year: m.year!, month: 1, day: 1) + 1
        case "F": return isoWeekday(days(m))
        case "W":
            // ISO 8601 week of the year: the week holding the year's first
            // Thursday is week 1.
            let thursday = thursday(days(m))
            let year = civil(thursday).year
            return (thursday - XSDCalendar.daysFromCivil(year: year, month: 1, day: 1)) / 7 + 1
        case "w":
            return weekOfMonth(year: m.year!, month: m.month!, day: m.day!)
        case "H": return m.hour
        case "h": return m.hour! % 12 == 0 ? 12 : m.hour! % 12
        case "m": return m.minute
        case "s":
            // wholePartAsInt, never NSDecimalNumber.intValue, which answers
            // 0 or a negative past 18 digits (Decimal.wholePart's note):
            // current-dateTime()'s seconds have 22, and [s01] printed 00
            // or worse — plan-0014's "clock-dependent"
            // K-FunctionCallExpr-20 (plan-0026 S5).
            return m.second!.wholePartAsInt ?? 0
        default: return nil
        }
    }

    /// [w], the CL engine's %ISO-WEEK-OF-MONTH: weeks begin on Monday and
    /// week 1 is the one holding the month's first Thursday; days before it
    /// belong to the last week of the previous month. A week whose Thursday
    /// falls in the next month keeps counting in the date's own month
    /// (2006-01-30 is week 5 of January, not week 1 of February:
    /// format-date-011).
    static func weekOfMonth(year: Int, month: Int, day: Int) -> Int {
        let date = XSDCalendar.daysFromCivil(year: year, month: month, day: day)
        let first = XSDCalendar.daysFromCivil(year: year, month: month, day: 1)
        let firstThursday = first + ((4 - isoWeekday(first)) % 7 + 7) % 7
        if thursday(date) < firstThursday {
            let (py, pm) = month == 1 ? (year - 1, 12) : (year, month - 1)
            let lastDay = first - XSDCalendar.daysFromCivil(year: py, month: pm, day: 1)
            return weekOfMonth(year: py, month: pm, day: lastDay)
        }
        return (thursday(date) - firstThursday) / 7 + 1
    }

    /// Is COMPONENT one the value has? §9.8.4.1, FOFD1350: "if a component
    /// specifier within the picture refers to components that are not
    /// available in the given type of $value". A timezone or calendar is
    /// never an error; an era needs a date (the CL engine's
    /// %CHECK-COMPONENT: [E] of a time is FOFD1350, format-time-816err).
    static func available(_ component: Character, _ m: Moment) -> Bool {
        switch component {
        case "Y", "M", "D", "d", "F", "W", "w", "E": return m.hasDate
        case "H", "h", "P", "m", "s", "f": return m.hasTime
        default: return true
        }
    }

    /// The default presentation modifier of each component (§9.8.4.1's table).
    static func defaultModifier(_ component: Character) -> String {
        switch component {
        case "F", "P", "C", "E": return "n"
        case "m", "s": return "01"
        case "Z", "z": return "01:01"
        default: return "1"
        }
    }

    static func render(_ marker: Marker, _ m: Moment, _ language: NumberingLanguage) throws -> String {
        guard available(marker.component, m) else {
            throw XDMError(.FOFD1350, "the component [\(marker.component)] is not available in this value")
        }
        switch marker.component {
        case "Z", "z": return try timezone(marker, m.timezone, m.zoneName)
        case "f": return try fraction(marker, m.second!)
        default: break
        }
        let first = marker.first ?? defaultModifier(marker.component)
        if ["N", "n", "Nn"].contains(first), let name = name(marker.component, m, language) {
            return named(name, first, marker, language)
        }
        guard let value = value(marker.component, m) else {
            // P, C and E asked for numerically: their names, as the default
            return named(name(marker.component, m, language) ?? "", "n", marker, language)
        }
        // "If the implementation does not support the use of the requested
        // format token, it must use the default presentation modifier for
        // that component."
        let token = try IntegerPicture.token(first, invalid: .FOFD1340)
            ?? IntegerPicture.token(defaultModifier(marker.component))!
        return integer(value, token: token, marker, language)
    }

    /// The name of COMPONENT, if it is one output by name.
    static func name(_ component: Character, _ m: Moment, _ language: NumberingLanguage) -> String? {
        switch component {
        case "M": return language.monthNames[m.month! - 1]
        case "F": return language.dayNames[isoWeekday(days(m)) - 1]
        case "P": return language.meridiem(m.hour!)
        case "E": return m.year.map(language.era) ?? ""
        case "C": return "AD"
        default: return nil
        }
    }

    /// §9.8.4.3, names: "If FN is shorter than the minimum width, then it is
    /// padded by appending spaces to the end of the name. If FN is longer
    /// than the maximum width, then it is abbreviated, either by choosing a
    /// conventional abbreviation that fits within the maximum width ... or by
    /// removing characters from the end of FN until it fits".
    static func named(_ full: String, _ style: String, _ marker: Marker,
                      _ language: NumberingLanguage) -> String {
        var name = full
        if let max = marker.maxWidth, name.count > max {
            name = language.abbreviation(of: full, within: max) ?? String(name.prefix(max))
        }
        if let min = marker.minWidth, name.count < min {
            name += String(repeating: " ", count: min - name.count)
        }
        switch style {
        case "N": return name.uppercased()
        case "n": return name.lowercased()
        default: return name.prefix(1).uppercased() + name.dropFirst().lowercased()
        }
    }

    /// §9.8.4.3 and §9.8.4.4: an integer-valued component.
    static func integer(_ value: Int, token: IntegerPicture.Token, _ marker: Marker,
                        _ language: NumberingLanguage) -> String {
        var token = token
        var value = value
        // §9.8.4.4 reads the modifier as written, before any width adjusts it
        var yearDigits = marker.maxWidth
        if yearDigits == nil, case .decimal(let pattern) = token, pattern.width >= 2 {
            yearDigits = pattern.width
        }
        if case .decimal(var pattern) = token {
            // "A format token containing more than one digit ... sets the
            // minimum and maximum width to the number of digits"; a width
            // modifier takes precedence. The minimum raises the mandatory
            // digits, optional signs first, from the right.
            if let min = marker.minWidth, pattern.mandatory < min {
                let converted = Swift.min(pattern.optional, min - pattern.mandatory)
                pattern.optional -= converted
                pattern.mandatory = min
            }
            token = .decimal(pattern)
        }
        if marker.component == "Y", let digits = yearDigits, digits < 18 {
            // §9.8.4.4: the year modulo 10^N, N the finite maximum width, or
            // else the digit signs of a decimal pattern if two or more.
            var modulus = 1
            for _ in 0..<digits { modulus *= 10 }
            value %= modulus
        }
        let picture = IntegerPicture(token: token, ordinal: marker.second == "o")
        var text = picture.render(BigInt(value), language: language)
        // §9.8.4.3, other presentation modifiers: "If shorter than the minimum
        // width, the value should be padded to the minimum width, either by
        // appending spaces, or in some other way" — spaces (the catalogue's
        // format-date-006 has "miv " for [Yi,4-4]).
        if case .decimal = token {} else if let min = marker.minWidth, text.count < min {
            text += String(repeating: " ", count: min - text.count)
        }
        return text
    }

    /// §9.8.4.5, fractional seconds, by the section's own algorithm — the
    /// CL engine's %FORMAT-FRACTION: the pattern is extended (a single
    /// mandatory digit with no maximum width "is extended on the right with
    /// as many optional-digit-signs as are needed to accommodate the actual
    /// fractional seconds precision") or widened (from the left, to the
    /// minimum width; optional signs appended to the maximum), then
    /// REVERSED; the fraction's digits are reversed with insignificant
    /// zeroes removed and formatted as an integer by fn:format-integer with
    /// the reversed pattern; the result is reversed, digits beyond the
    /// pattern's are cut from the right (with a separator that precedes a
    /// removed digit), and an optional position shows no trailing zero. So
    /// [f0'0'0] of .135 is 1'3'5, [f1###,3-3] of .1 is 100, [f,*-2] of .006
    /// is 0, and [f#99] is FOFD1340 (its reverse, 99#, is no digit pattern).
    /// A token with no digit is implementation-defined: the digits as they are.
    static func fraction(_ marker: Marker, _ second: Decimal) throws -> String {
        let text = NSDecimalNumber(decimal: second).stringValue
        var digits = text.firstIndex(of: ".").map { String(text[text.index(after: $0)...]) } ?? ""
        while digits.hasSuffix("0") { digits.removeLast() }
        let isDigit = { (c: Unicode.Scalar) in IntegerPicture.digitValue(c) != nil }
        var pattern = Array((marker.first?.isEmpty ?? true ? "1" : marker.first!).unicodeScalars)
        guard let digit = pattern.first(where: isDigit) else { return digits }
        let zero = Unicode.Scalar(digit.value - UInt32(IntegerPicture.digitValue(digit)!))!
        func signs() -> Int { pattern.filter { isDigit($0) || $0 == "#" }.count }
        if marker.maxWidth == nil, pattern.count == 1 {
            pattern += Array(repeating: "#", count: Swift.max(0, digits.count - 1))
        }
        if let min = marker.minWidth {
            var mandatory = pattern.filter(isDigit).count
            for index in pattern.indices where pattern[index] == "#" && mandatory < min {
                pattern[index] = zero; mandatory += 1
            }
            if mandatory < min { pattern += Array(repeating: zero, count: min - mandatory) }
        }
        if let max = marker.maxWidth, signs() < max {
            pattern += Array(repeating: "#", count: max - signs())
        }
        let reversed = String(String.UnicodeScalarView(pattern.reversed()))
        guard case .decimal(let digitPattern)? = try IntegerPicture.token(reversed, invalid: .FOFD1340) else {
            return digits
        }
        let value = BigInt(decimal: String(String(digits.reversed()).drop(while: { $0 == "0" }))) ?? BigInt(0)
        var out = Array(String(IntegerPicture(token: .decimal(digitPattern)).render(value).reversed()))
        let isDigitCharacter = { (c: Character) in c.unicodeScalars.count == 1 && isDigit(c.unicodeScalars.first!) }
        func dropLastDigit() {
            out.removeLast()
            if let last = out.last, !isDigitCharacter(last) { out.removeLast() }
        }
        let limit = signs(), mandatory = pattern.filter(isDigit).count
        while out.filter(isDigitCharacter).count > limit { dropLastDigit() }
        while out.filter(isDigitCharacter).count > mandatory, let last = out.last,
              isDigitCharacter(last), last.wholeNumberValue == 0 {
            dropLastDigit()
        }
        return String(out)
    }

    /// §9.8.4.6, timezones.
    static func timezone(_ marker: Marker, _ offset: TimezoneOffset?,
                         _ zoneName: ((Int) -> String?)? = nil) throws -> String {
        // §9.8.4.6: "If the first presentation modifier is N, then the
        // timezone is output (where possible) as a timezone name, for example
        // EST or CET" — the name $place's namer gives, without a GMT prefix.
        if let offset, let first = marker.first, ["N", "n", "Nn"].contains(first),
           let name = zoneName?(offset) {
            return name
        }
        let prefix = marker.component == "z" ? "GMT" : ""
        // a width alone chooses the numeric form — THE ONE READING of a width
        // on a timezone with no presentation modifier: two characters or
        // fewer, hours (with minutes when they are not zero), as [Z01]; four
        // or fewer, hhmm, as [Z0001]; else hh:mm (the catalogue's
        // format-date-017, [z,2-2], is GMT-14 and GMT-04:30)
        var first = marker.first ?? "01:01"
        if marker.first == nil, let max = marker.maxWidth {
            first = max <= 2 ? "01" : max <= 4 ? "0001" : "01:01"
        }
        guard let offset else { return first == "Z" ? "J" : "" }
        let hours = abs(offset) / 60, minutes = abs(offset) % 60
        let sign = offset < 0 ? "-" : "+"
        if first == "Z" {
            // military: Z, A…M without J for +1…+12, N…Y for −1…−12
            if minutes == 0, hours <= 12 {
                if offset == 0 { return "Z" }
                let letters = offset > 0 ? Array("ABCDEFGHIKLM") : Array("NOPQRSTUVWXY")
                return String(letters[hours - 1])
            }
            first = "01:01"
        }
        // a name (N, n, Nn): none is known without a place, so "the timezone
        // offset is output using the fallback format +01:01"
        guard case .decimal(let pattern)? = try IntegerPicture.token(first, invalid: .FOFD1340) else {
            return prefix + sign + pad(hours, 2, 0x30) + ":" + pad(minutes, 2, 0x30)
        }
        if marker.second == "t", offset == 0 { return prefix + "Z" }
        let zero = pattern.zero
        if let separator = pattern.separators.first {
            let hourDigits = pattern.width - separator.position
            return prefix + sign + pad(hours, hourDigits, zero) + String(separator.character)
                + pad(minutes, 2, zero)
        }
        if pattern.width <= 2 {
            return prefix + sign + pad(hours, pattern.width, zero)
                + (minutes == 0 ? "" : ":" + pad(minutes, 2, zero))
        }
        return prefix + sign + pad(hours, pattern.width - 2, zero) + pad(minutes, 2, zero)
    }

    // MARK: - $place (§9.8.4.8)

    /// An IANA timezone this processor recognises as a $place: its standard
    /// and daylight offsets (minutes) and names, and the daylight rule. The
    /// CL engine's +PLACE-ZONES+ (src/fn/format-datetime.lisp), row for row:
    /// "The places recognized are implementation-defined".
    struct Place {
        enum Rule { case us, eu }
        let standard: Int, standardName: String
        let daylight: Int?, daylightName: String?
        let rule: Rule?
    }

    static let places: [String: Place] = {
        func zone(_ s: Int, _ sn: String, _ d: Int? = nil, _ dn: String? = nil, _ r: Place.Rule? = nil) -> Place {
            Place(standard: s, standardName: sn, daylight: d, daylightName: dn, rule: r)
        }
        let rows: [(String, Place)] = [
            ("America/New_York", zone(-300, "EST", -240, "EDT", .us)),
            ("America/Chicago", zone(-360, "CST", -300, "CDT", .us)),
            ("America/Denver", zone(-420, "MST", -360, "MDT", .us)),
            ("America/Phoenix", zone(-420, "MST")),
            ("America/Los_Angeles", zone(-480, "PST", -420, "PDT", .us)),
            ("America/Anchorage", zone(-540, "AKST", -480, "AKDT", .us)),
            ("Pacific/Honolulu", zone(-600, "HST")),
            ("Europe/London", zone(0, "GMT", 60, "BST", .eu)),
            ("Europe/Paris", zone(60, "CET", 120, "CEST", .eu)),
            ("Europe/Berlin", zone(60, "CET", 120, "CEST", .eu)),
            ("Europe/Rome", zone(60, "CET", 120, "CEST", .eu)),
            ("Europe/Madrid", zone(60, "CET", 120, "CEST", .eu)),
            ("Europe/Amsterdam", zone(60, "CET", 120, "CEST", .eu)),
            ("Europe/Helsinki", zone(120, "EET", 180, "EEST", .eu)),
            ("Asia/Kolkata", zone(330, "IST")),
            ("Asia/Tokyo", zone(540, "JST")),
            ("UTC", zone(0, "UTC")),
        ]
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.0.lowercased(), $0.1) })
    }()

    /// The timezone names conventional in North America by offset and
    /// season — the default place's — and GMT and IST anywhere (+US-ZONE-NAMES+).
    static let usStandardNames = [-600: "HST", -540: "AKST", -480: "PST", -420: "MST", -360: "CST", -300: "EST"]
    static let usDaylightNames = [-600: "HST", -480: "AKDT", -420: "PDT", -360: "MDT", -300: "CDT", -240: "EDT"]
    static let anywhereNames = [0: "GMT", 330: "IST"]

    static func utcMinutes(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ mi: Int) -> Int {
        1440 * XSDCalendar.daysFromCivil(year: y, month: m, day: d) + 60 * h + mi
    }

    /// The day of month of the Nth Sunday of Y-M, or of the last (n = nil).
    static func nthSunday(_ y: Int, _ m: Int, _ n: Int?) -> Int {
        let first = XSDCalendar.daysFromCivil(year: y, month: m, day: 1)
        let firstSunday = 1 + (7 - isoWeekday(first)) % 7
        guard let n else {
            let length = XSDCalendar.daysFromCivil(year: m == 12 ? y + 1 : y, month: m == 12 ? 1 : m + 1, day: 1) - first
            var d = firstSunday
            while d + 7 <= length { d += 7 }
            return d
        }
        return firstSunday + 7 * (n - 1)
    }

    /// Is the UTC instant (minutes) in RULE's daylight saving time in year
    /// Y? US since 2007: from 02:00 local standard time on March's second
    /// Sunday to 02:00 local daylight time on November's first. EU since
    /// 1996: from 01:00 UTC on March's last Sunday to 01:00 UTC on October's
    /// last. Before those years never — "where possible".
    static func isDaylight(_ rule: Place.Rule, _ utc: Int, _ y: Int, standard: Int, daylight: Int) -> Bool {
        switch rule {
        case .us:
            return y >= 2007
                && utcMinutes(y, 3, nthSunday(y, 3, 2), 2, 0) - standard <= utc
                && utc < utcMinutes(y, 11, nthSunday(y, 11, 1), 2, 0) - daylight
        case .eu:
            return y >= 1996
                && utcMinutes(y, 3, nthSunday(y, 3, nil), 1, 0) <= utc
                && utc < utcMinutes(y, 10, nthSunday(y, 10, nil), 1, 0)
        }
    }

    /// The value's UTC instant in minutes (no timezone taken as UTC); nil
    /// for a time with no date.
    static func instant(_ m: Moment) -> Int? {
        guard let y = m.year, let mo = m.month, let d = m.day else { return nil }
        return utcMinutes(y, mo, d, m.hour ?? 0, m.minute ?? 0) - (m.timezone ?? 0)
    }

    /// M adjusted to OFFSET as fn:adjust-*-to-timezone adjusts: with no
    /// timezone it gains this one; with one, the same instant at OFFSET.
    static func adjusted(_ m: Moment, to offset: Int) -> Moment {
        var out = m
        out.timezone = offset
        guard let from = m.timezone else { return out }
        let delta = offset - from
        if let y = m.year, let mo = m.month, let d = m.day {
            let total = utcMinutes(y, mo, d, m.hour ?? 0, m.minute ?? 0) + delta
            let days = Int((Double(total) / 1440).rounded(.down))
            let (cy, cm, cd) = civil(days)
            out.year = cy; out.month = cm; out.day = cd
            if m.hour != nil { out.hour = (total - days * 1440) / 60; out.minute = (total - days * 1440) % 60 }
        } else if let h = m.hour, let mi = m.minute {
            let total = ((h * 60 + mi + delta) % 1440 + 1440) % 1440
            out.hour = total / 60; out.minute = total % 60
        }
        return out
    }

    /// §9.8.4.8: "If the $place argument is supplied in the form of an IANA
    /// timezone name that is recognized by the implementation, then the date
    /// or time being formatted is adjusted to the timezone offset applicable
    /// in that timezone ... This adjustment takes daylight savings time into
    /// account where possible", and [ZN] names that zone's two offsets.
    /// Anything else — no place, the country code `us', a place not
    /// recognised — leaves the value, and names by the North American
    /// conventions in the value's date's season. The CL engine's %APPLY-PLACE.
    static func applyPlace(_ m: Moment, _ place: String?) -> Moment {
        if let place, !place.isEmpty, let zone = places[place.lowercased()] {
            var offset = zone.standard
            if let rule = zone.rule, let daylight = zone.daylight, let utc = instant(m), let y = m.year,
               isDaylight(rule, utc, y, standard: zone.standard, daylight: daylight) {
                offset = daylight
            }
            var out = adjusted(m, to: offset)
            out.zoneName = { minutes in
                minutes == zone.standard ? zone.standardName
                    : minutes == zone.daylight ? zone.daylightName : nil
            }
            return out
        }
        var out = m
        let daylight = instant(m).map { isDaylight(.us, $0, m.year!, standard: -300, daylight: -240) } ?? false
        out.zoneName = { minutes in
            (daylight ? usDaylightNames : usStandardNames)[minutes] ?? anywhereNames[minutes]
        }
        return out
    }

    static func pad(_ value: Int, _ width: Int, _ zero: UInt32) -> String {
        IntegerPicture.DigitPattern(mandatory: width, optional: 0, zero: zero, separators: [])
            .render(String(value))
    }
}
