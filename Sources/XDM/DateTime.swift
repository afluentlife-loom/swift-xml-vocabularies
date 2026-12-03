import Foundation

/// The XSD date/time value family.
///
/// Deliberately NOT built on Foundation's `Date`, for three reasons
/// that are all data-model requirements rather than preferences:
///
///  1. **Seconds are `xs:decimal`.** `Date` is a `Double` of seconds
///     since an epoch and loses exact fractional seconds. The CL
///     engine needed a dedicated fix for precisely this.
///  2. **Timezone is OPTIONAL.** `2026-08-10T12:00:00` and
///     `…T12:00:00Z` are different values. `Date` is an absolute
///     instant and cannot represent the first at all.
///  3. **XSD uses the proleptic Gregorian calendar**, with no
///     locale, no calendar substitution, and no DST. `Calendar`
///     brings all three.
///
/// So these are plain component structs, mirroring the CL engine's
/// (`src/datetime/types.lisp`): integer fields, `Decimal` seconds,
/// and timezone as an optional offset in minutes where nil means
/// absent rather than UTC.

// MARK: - Timezone

/// Minutes east of UTC. Absent is a distinct state, not zero.
public typealias TimezoneOffset = Int

// MARK: - The value types

public struct XSDDateTime: Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    public var hour: Int
    public var minute: Int
    public var second: Decimal
    public var timezone: TimezoneOffset?

    public init(year: Int, month: Int, day: Int,
                hour: Int = 0, minute: Int = 0, second: Decimal = 0,
                timezone: TimezoneOffset? = nil) {
        self.year = year; self.month = month; self.day = day
        self.hour = hour; self.minute = minute; self.second = second
        self.timezone = timezone
    }
}

public struct XSDDate: Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    public var timezone: TimezoneOffset?

    public init(year: Int, month: Int, day: Int, timezone: TimezoneOffset? = nil) {
        self.year = year; self.month = month; self.day = day; self.timezone = timezone
    }
}

public struct XSDTime: Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public var second: Decimal
    public var timezone: TimezoneOffset?

    public init(hour: Int, minute: Int, second: Decimal, timezone: TimezoneOffset? = nil) {
        self.hour = hour; self.minute = minute; self.second = second; self.timezone = timezone
    }
}

/// The five recurring ("gregorian") types, kept as one struct with
/// optional components rather than five near-identical ones. Which
/// components are present is decided by `kind`, and the lexical form
/// follows from that.
public struct XSDGregorian: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case gYear, gYearMonth, gMonth, gMonthDay, gDay
    }
    public var kind: Kind
    public var year: Int?
    public var month: Int?
    public var day: Int?
    public var timezone: TimezoneOffset?

    public init(kind: Kind, year: Int? = nil, month: Int? = nil,
                day: Int? = nil, timezone: TimezoneOffset? = nil) {
        self.kind = kind; self.year = year; self.month = month
        self.day = day; self.timezone = timezone
    }
}

/// A duration, held as the two components the spec keeps separate:
/// months (the year-month part) and seconds (the day-time part).
///
/// They are separate because they are NOT interconvertible — a month
/// is not a fixed number of seconds — which is the whole reason
/// xs:yearMonthDuration and xs:dayTimeDuration exist as distinct
/// types and why comparing xs:duration values is only partially
/// ordered.
public struct XSDDuration: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case duration, yearMonthDuration, dayTimeDuration
    }
    public var kind: Kind
    public var months: Int
    public var seconds: Decimal

    public init(kind: Kind, months: Int = 0, seconds: Decimal = 0) {
        self.kind = kind; self.months = months; self.seconds = seconds
    }

    public var isNegative: Bool { months < 0 || seconds < 0 }
}

// MARK: - Calendar arithmetic

public enum XSDCalendar {

    /// DECLARED LIMIT on the year magnitude for arithmetic and
    /// comparison.
    ///
    /// XSD puts no bound on the lexical year, but the timeline is
    /// computed in Int days, and `daysFromCivil` overflows Int64 well
    /// before the lexical space runs out. QT3 tests this on purpose
    /// (cbcl-subtract-dates-001 subtracts dates ±25 quadrillion years
    /// apart and expects FODT0001) — and without a bound Swift TRAPS
    /// on the overflow instead of raising, which takes the process
    /// down rather than failing the expression.
    ///
    /// A billion years is absurdly generous for any real use and
    /// leaves three orders of magnitude of headroom under Int64 once
    /// days become seconds.
    public static let maximumYearMagnitude = 1_000_000_000

    public static func yearIsInRange(_ year: Int) -> Bool {
        abs(year) <= maximumYearMagnitude
    }

    /// Days since 1970-01-01 in the proleptic Gregorian calendar.
    /// Howard Hinnant's civil-from-days inverse — exact for all
    /// integer years, including negative ones, with no epoch or
    /// platform limits involved.
    public static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        var y = year
        y -= month <= 2 ? 1 : 0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400                                   // [0, 399]
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy           // [0, 146096]
        return era * 146097 + doe - 719468
    }

    public static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }
}

// MARK: - Comparison

extension XSDDateTime {
    /// Position on the timeline in seconds, with an absent timezone
    /// resolved against the implicit timezone from the dynamic
    /// context (F&O 3.1 §9.4). That resolution is why comparison needs the
    /// environment and cannot be a pure property of the value.
    public func timelineSeconds(implicitTimezone: TimezoneOffset) throws -> Decimal {
        guard XSDCalendar.yearIsInRange(year) else {
            throw XDMError(.FODT0001,
                           "year \(year) is outside the range this implementation "
                           + "can place on the timeline")
        }
        let offset = timezone ?? implicitTimezone
        // XSD years go through the astronomical conversion here (there
        // is no year zero in XSD 1.0, but the calendar algorithms
        // assume one). Doing it at this single boundary is why
        // `daysFromCivil` can stay a pure civil-calendar function.
        let days = XSDCalendar.daysFromCivil(
            year: DateTimeArithmetic.astronomicalYear(year), month: month, day: day)
        let wholeSeconds = Decimal(days * 86_400 + hour * 3600 + minute * 60 - offset * 60)
        return wholeSeconds + second
    }

    public var asDate: XSDDate { XSDDate(year: year, month: month, day: day, timezone: timezone) }
    public var asTime: XSDTime {
        XSDTime(hour: hour, minute: minute, second: second, timezone: timezone)
    }
}

extension XSDDate {
    /// A date compares as its start instant (00:00:00 on that day).
    public func timelineSeconds(implicitTimezone: TimezoneOffset) throws -> Decimal {
        try XSDDateTime(year: year, month: month, day: day, timezone: timezone)
            .timelineSeconds(implicitTimezone: implicitTimezone)
    }
}

extension XSDTime {
    /// Times compare as if on a single reference date (1972-12-31,
    /// per F&O 3.1 §9.4.7) — so the comparison is of time-of-day only.
    public func timelineSeconds(implicitTimezone: TimezoneOffset) throws -> Decimal {
        try XSDDateTime(year: 1972, month: 12, day: 31,
                        hour: hour, minute: minute, second: second, timezone: timezone)
            .timelineSeconds(implicitTimezone: implicitTimezone)
    }
}


// MARK: - The clock

extension XSDDateTime {
    /// The current instant, as components.
    ///
    /// The ONE place Foundation's clock is read. It is converted to
    /// components immediately and never stored as a `Date`, so the
    /// precision and timezone-optionality decisions above are not
    /// quietly undone at the boundary.
    public static func now(timezone: TimezoneOffset = 0) -> XSDDateTime {
        let interval = Date().timeIntervalSince1970 + Double(timezone * 60)
        let totalSeconds = interval.rounded(.down)
        let fraction = Decimal(interval - totalSeconds)
        var days = Int(totalSeconds) / 86_400
        var remainder = Int(totalSeconds) % 86_400
        if remainder < 0 { remainder += 86_400; days -= 1 }

        let civil = civilFromDays(days)
        return XSDDateTime(year: civil.year, month: civil.month, day: civil.day,
                           hour: remainder / 3600,
                           minute: (remainder % 3600) / 60,
                           second: Decimal(remainder % 60) + fraction,
                           timezone: timezone)
    }

    /// Hinnant's civil-from-days — the inverse of daysFromCivil.
    static func civilFromDays(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (y + (m <= 2 ? 1 : 0), m, d)
    }
}

// MARK: - Ordering

public enum DateTimeComparison {
    /// op:gYear-equal and its four siblings (F&O 3.1 §9.4.10–14):
    /// two values of one kind are equal when their STARTING INSTANTS
    /// are — each placed on a reference date (gMonthDay and gDay in
    /// 1972-12, gMonth in 1972), a missing timezone read as the
    /// implicit one. So `---01Z` and `---01-01:00` differ: they are
    /// judged as instants, not as fields. Nil for two kinds, which no
    /// operator compares. Until 2026-10-26 two
    /// unequal values were INCOMPARABLE, and `ne` raised XPTY0004 (QT3
    /// op/g*-equal, 139 cases; plan-0014).
    public static func gregorianEqual(_ x: XSDGregorian, _ y: XSDGregorian,
                                      implicitTimezone: TimezoneOffset) throws -> Bool? {
        guard x.kind == y.kind else { return nil }
        func instant(_ g: XSDGregorian) throws -> Decimal {
            try XSDDateTime(year: g.year ?? 1972, month: g.month ?? (g.kind == .gDay ? 12 : 1),
                            day: g.day ?? 1, timezone: g.timezone)
                .timelineSeconds(implicitTimezone: implicitTimezone)
        }
        return try instant(x) == instant(y)
    }

    /// Compare two atomic values of the date/time family.
    ///
    /// Returns nil when the pair is not comparable — durations of
    /// different kinds, or gregorian values, which the spec orders
    /// only partially. Nil means "no answer", NOT "equal".
    public static func compare(_ a: AtomicValue,
                               _ b: AtomicValue,
                               implicitTimezone: TimezoneOffset) throws -> ComparisonResult? {
        func order(_ x: Decimal, _ y: Decimal) -> ComparisonResult {
            x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        }
        switch (a, b) {
        case (.dateTime(let x), .dateTime(let y)):
            return order(try x.timelineSeconds(implicitTimezone: implicitTimezone),
                         try y.timelineSeconds(implicitTimezone: implicitTimezone))
        case (.date(let x), .date(let y)):
            return order(try x.timelineSeconds(implicitTimezone: implicitTimezone),
                         try y.timelineSeconds(implicitTimezone: implicitTimezone))
        case (.time(let x), .time(let y)):
            return order(try x.timelineSeconds(implicitTimezone: implicitTimezone),
                         try y.timelineSeconds(implicitTimezone: implicitTimezone))
        case (.duration(let x), .duration(let y)):
            // ORDERING only. Equality is a separate question with a
            // separate answer — see `durationsEqual` — because the
            // spec defines op:duration-equal for every pair while
            // defining NO ordering relation on xs:duration at all.
            // Collapsing the two into one nil-means-incomparable
            // result made `eq` raise where it should return false.
            return durationOrdering(x, y)
        case (.gregorian(let x), .gregorian(let y)):
            // Equality only, and only within a kind (gregorianEqual).
            return try gregorianEqual(x, y, implicitTimezone: implicitTimezone) == true
                ? .orderedSame : nil
        default:
            return nil
        }
    }

    /// Equality for durations (op:duration-equal): equal iff BOTH
    /// components match.
    ///
    /// Defined for every pair, including across the subtypes — so a
    /// yearMonthDuration is never equal to a dayTimeDuration except
    /// when both are zero-length, which is exactly what falls out of
    /// comparing (months, seconds) pairs. `P0Y eq P0D` is true.
    public static func durationsEqual(_ x: XSDDuration, _ y: XSDDuration) -> Bool {
        x.months == y.months && x.seconds == y.seconds
    }

    /// Ordering for durations, or nil when none is defined.
    ///
    /// xs:duration has no ordering relation: a month is not a fixed
    /// number of seconds, so P1M and P30D cannot be ordered and the
    /// spec declines to try. Only the two SUBTYPES are ordered, each
    /// on its own single component.
    public static func durationOrdering(_ x: XSDDuration,
                                        _ y: XSDDuration) -> ComparisonResult? {
        func order(_ a: Decimal, _ b: Decimal) -> ComparisonResult {
            a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
        switch (x.kind, y.kind) {
        case (.yearMonthDuration, .yearMonthDuration):
            return order(Decimal(x.months), Decimal(y.months))
        case (.dayTimeDuration, .dayTimeDuration):
            return order(x.seconds, y.seconds)
        default:
            return nil
        }
    }

    /// True when a value belongs to the date/time family.
    public static func isTemporal(_ value: AtomicValue) -> Bool {
        switch value {
        case .dateTime, .date, .time, .gregorian, .duration: return true
        default: return false
        }
    }
}
