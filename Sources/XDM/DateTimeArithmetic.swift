import Foundation

/// Arithmetic on dates, times and durations (F&O 3.1 §9.7, and XSD
/// Part 2 Appendix E for the addition algorithm).
///
/// The table is small but the rules are not obvious:
///
///  - **date − date is a dayTimeDuration**, never a yearMonthDuration,
///    because the number of months between two dates is not
///    determined by the dates alone.
///  - **Adding a yearMonthDuration CLAMPS to the end of the month.**
///    2026-01-31 + P1M is 2026-02-28, not 2026-03-03. This is the
///    rule people reimplement wrongly most often, and it makes
///    addition non-associative: (d + P1M) + P1M ≠ d + P2M in general.
///  - **Durations of different kinds do not add.** A month is not a
///    fixed number of seconds, so xs:duration arithmetic is only
///    defined component-wise.
public enum DateTimeArithmetic {

    // MARK: - Year/astronomical conversion

    /// XSD 1.0 has no year zero: -0001 is followed by 0001. The
    /// calendar algorithms use astronomical numbering, where year 0
    /// exists and IS 1 BCE. Converting at this boundary rather than
    /// inside the calendar keeps `daysFromCivil` a pure, testable
    /// civil-calendar function — and skipping the conversion is a
    /// silent off-by-one for every BCE date, which arithmetic would
    /// have surfaced eventually as a one-day error nobody could place.
    static func astronomicalYear(_ xsdYear: Int) -> Int {
        xsdYear < 0 ? xsdYear + 1 : xsdYear
    }

    static func xsdYear(_ astronomical: Int) -> Int {
        astronomical <= 0 ? astronomical - 1 : astronomical
    }

    // MARK: - Adding a yearMonthDuration

    /// Months added with end-of-month clamping.
    static func addMonths(year: Int, month: Int, day: Int, months: Int)
        -> (year: Int, month: Int, day: Int) {
        let astronomical = astronomicalYear(year)
        let total = astronomical * 12 + (month - 1) + months
        var newYear = Int((Double(total) / 12).rounded(.down))
        var newMonth = total - newYear * 12 + 1
        if newMonth > 12 { newMonth -= 12; newYear += 1 }

        let xsd = xsdYear(newYear)
        // The clamp: 31 January + one month is the LAST day of
        // February, not the 3rd of March.
        let day = Swift.min(day, XSDCalendar.daysInMonth(year: newYear, month: newMonth))
        return (xsd, newMonth, day)
    }

    public static func adding(_ duration: XSDDuration,
                              to value: XSDDateTime,
                              implicitTimezone: TimezoneOffset) throws -> XSDDateTime {
        // Months first, then seconds — the order the spec specifies,
        // and it matters: clamping before adding days gives a
        // different answer than after.
        var result = value
        if duration.months != 0 {
            let shifted = addMonths(year: value.year, month: value.month,
                                    day: value.day, months: duration.months)
            result = XSDDateTime(year: shifted.year, month: shifted.month, day: shifted.day,
                                 hour: value.hour, minute: value.minute,
                                 second: value.second, timezone: value.timezone)
        }
        if duration.seconds != 0 {
            result = try addingSeconds(duration.seconds, to: result)
        }
        return result
    }

    /// Add seconds by going out to the timeline and back, preserving
    /// the original timezone (an absent one stays absent — adding a
    /// duration does not give a value a timezone it did not have).
    public static func addingSeconds(_ seconds: Decimal,
                              to value: XSDDateTime) throws -> XSDDateTime {
        guard XSDCalendar.yearIsInRange(value.year) else {
            throw XDMError(.FODT0001, "year \(value.year) is out of range for arithmetic")
        }
        let dayLength = Decimal(86_400)
        let baseDays = XSDCalendar.daysFromCivil(
            year: astronomicalYear(value.year), month: value.month, day: value.day)
        let secondsOfDay = Decimal(value.hour * 3600 + value.minute * 60) + value.second
        let total = Decimal(baseDays) * dayLength + secondsOfDay + seconds

        let rounded = ((total / dayLength) as Decimal).wholePart
        let remainder = total - rounded * dayLength

        // Through `wholePartAsInt`, not `intValue`: the seconds here
        // routinely carry 19+ significant digits (anything derived
        // from a Double does), and intValue answers 0 — or a negative
        // number — for those. That produced `T-1:-37:-18…` from
        // `13:45:00 + 1.324133872985839s`.
        guard let dayInt = rounded.wholePartAsInt,
              let wholeRemainder = remainder.wholePartAsInt else {
            throw XDMError(.FODT0001, "date/time arithmetic overflowed")
        }
        let civil = XSDDateTime.civilFromDays(dayInt)
        return XSDDateTime(year: xsdYear(civil.year), month: civil.month, day: civil.day,
                           hour: wholeRemainder / 3600,
                           minute: (wholeRemainder % 3600) / 60,
                           second: remainder - Decimal((wholeRemainder / 60) * 60),
                           timezone: value.timezone)
    }

    // MARK: - Differences

    /// dateTime − dateTime, as a dayTimeDuration.
    public static func subtract(_ a: XSDDateTime, _ b: XSDDateTime,
                                implicitTimezone: TimezoneOffset) throws -> XSDDuration {
        let difference = try a.timelineSeconds(implicitTimezone: implicitTimezone)
            - b.timelineSeconds(implicitTimezone: implicitTimezone)
        return XSDDuration(kind: .dayTimeDuration, seconds: difference)
    }

    // MARK: - Duration arithmetic

    public static func add(_ a: XSDDuration, _ b: XSDDuration) throws -> XSDDuration {
        try requireCompatible(a, b)
        return XSDDuration(kind: resultKind(a, b),
                           months: try checkedMonths(a.months.addingReportingOverflow(b.months)),
                           seconds: a.seconds + b.seconds)
    }

    public static func subtract(_ a: XSDDuration, _ b: XSDDuration) throws -> XSDDuration {
        try requireCompatible(a, b)
        return XSDDuration(kind: resultKind(a, b),
                           months: try checkedMonths(a.months.subtractingReportingOverflow(b.months)),
                           seconds: a.seconds - b.seconds)
    }

    /// A month total past Int64 is FODT0002 (F&O 3.1 §9.7.1, the
    /// declared duration limit the CL engine's DURATION-OVER-LIMIT-P
    /// states), not a trap: `+` on the Int ended the process once
    /// xs:yearMonthDuration('P768614336404564650Y') constructed
    /// (plan-0019 S2).
    static func checkedMonths(_ result: (partialValue: Int, overflow: Bool)) throws -> Int {
        guard !result.overflow else {
            throw XDMError(.FODT0002, "duration months out of range")
        }
        return result.partialValue
    }

    /// The validated scale factor for duration × number and
    /// duration ÷ number (F&O 3.1 §8.4), ported from the CL engine's
    /// `duration-scale-factor`.
    ///
    /// `.zero` means "the result is a zero-length duration" — the
    /// answer for dividing by ±INF — and it is a separate case
    /// because it is NOT the same as scaling by 0.0.
    private enum ScaleFactor { case value(Double), zero }

    private static func scaleFactor(_ factor: XSDNumber,
                                    dividing: Bool) throws -> ScaleFactor {
        let scale = factor.asDoublePublic
        if scale.isNaN {
            throw XDMError(.FOCA0005, "duration scaled by NaN")
        }
        if scale.isInfinite {
            // Dividing by an infinity shrinks a duration to nothing;
            // MULTIPLYING by one leaves the value space entirely.
            if dividing { return .zero }
            throw XDMError(.FODT0002, "duration multiplied by an infinite factor")
        }
        if dividing && scale == 0 {
            throw XDMError(.FODT0002, "duration divided by zero")
        }
        return .value(scale)
    }

    /// Scale a duration, keeping its KIND.
    ///
    /// Two things the obvious version gets wrong, both found by the
    /// corpus. `Decimal(scale)` for a factor near ±1.8e308 is beyond
    /// Decimal's range and yields a NaN that then serialises as the
    /// malformed "-P"; and a zero-length duration scaled by anything
    /// finite is still zero, so it must never reach that arithmetic
    /// at all. The magnitude is therefore checked in DOUBLE space
    /// first, and only a representable result is rebuilt as a Decimal.
    private static func scale(_ duration: XSDDuration,
                              by factor: XSDNumber,
                              dividing: Bool) throws -> XSDDuration {
        // A bare xs:duration has a months part and a seconds part that
        // cannot be combined — which is why the two subtypes exist.
        // Scaling one is a type error, not an arithmetic question.
        guard duration.kind != .duration else {
            throw XDMError(.XPTY0004,
                           "only xs:yearMonthDuration and xs:dayTimeDuration can be scaled")
        }
        guard case .value(let scale) = try scaleFactor(factor, dividing: dividing) else {
            return XSDDuration(kind: duration.kind)
        }

        // Months round HALF TOWARD +INF — the fn:round rule, not
        // half-to-even and not half-away-from-zero. Two corpus cases
        // pin it between them:
        //
        //   P2Y11M * 2.3  =  80.5 months -> 81  (P6Y9M)
        //   P10Y1M div -2 = -60.5 months -> -60 (-P5Y)
        //
        // Half-away-from-zero gets the first and misses the second;
        // half-to-even gets the second and misses the first. Only
        // floor(x + 0.5) satisfies both.
        let monthsExact = dividing
            ? Double(duration.months) / scale
            : Double(duration.months) * scale
        guard monthsExact.isFinite, monthsExact.magnitude < 9.2e18 else {
            throw XDMError(.FODT0002, "duration months out of range")
        }
        let months = Int((monthsExact + 0.5).rounded(.down))

        let secondsAsDouble = NSDecimalNumber(decimal: duration.seconds).doubleValue
        let secondsExact = dividing ? secondsAsDouble / scale : secondsAsDouble * scale
        guard secondsExact.isFinite else {
            throw XDMError(.FODT0002, "duration seconds out of range")
        }
        // Exact where it can be: going back through Decimal keeps the
        // fractional seconds the type exists to preserve, and the
        // double above is only used to decide representability.
        let seconds: Decimal
        if abs(secondsExact) < 1e-100 {
            // Zero at any precision a duration carries — and the exact
            // route would build Decimal(1.8e308), past Decimal's range,
            // and answer NaN seconds (P15DT11H59M59S div -1.79E308:
            // op-divide-dayTimeDuration2args-2; plan-0026 S4).
            seconds = 0
        } else if abs(secondsExact) < 1e28 {
            seconds = dividing
                ? duration.seconds / Decimal(scale)
                : duration.seconds * Decimal(scale)
        } else {
            throw XDMError(.FODT0002, "duration seconds out of range")
        }

        return XSDDuration(kind: duration.kind, months: months, seconds: seconds)
    }

    public static func multiply(_ duration: XSDDuration, by factor: XSDNumber) throws
        -> XSDDuration {
        try scale(duration, by: factor, dividing: false)
    }

    public static func divide(_ duration: XSDDuration, by divisor: XSDNumber) throws
        -> XSDDuration {
        try scale(duration, by: divisor, dividing: true)
    }

    /// duration ÷ duration is a plain xs:decimal — the ratio.
    public static func divide(_ a: XSDDuration, by b: XSDDuration) throws -> XSDNumber {
        // The magnitude has to match the KIND. Deciding by "does
        // either operand have months" measured a year-month pair in
        // months and everything else in seconds, which happens to be
        // right — but says nothing when BOTH parts are zero, and a
        // yearMonthDuration of P0Y then fell through to the seconds
        // branch. Asking the kind states the rule instead of
        // approximating it.
        switch (a.kind, b.kind) {
        case (.yearMonthDuration, .yearMonthDuration):
            guard b.months != 0 else {
                // FOAR0001, not FODT0002: the RESULT here is a number,
                // so this follows numeric division's rule for an exact
                // zero rather than the duration operators'.
                throw XDMError(.FOAR0001, "duration divided by a zero-length duration")
            }
            return .decimal(Decimal(a.months) / Decimal(b.months))
        case (.dayTimeDuration, .dayTimeDuration):
            guard b.seconds != 0 else {
                throw XDMError(.FOAR0001, "duration divided by a zero-length duration")
            }
            return .decimal(a.seconds / b.seconds)
        default:
            throw XDMError(.XPTY0004,
                           "duration div duration requires two durations of the same kind")
        }
    }

    private static func requireCompatible(_ a: XSDDuration, _ b: XSDDuration) throws {
        // Mixing the two halves is what the separate types exist to
        // prevent: P1M + P1D has no representation as either.
        let aHasBoth = a.months != 0 && a.seconds != 0
        let bHasBoth = b.months != 0 && b.seconds != 0
        if aHasBoth || bHasBoth { return }   // xs:duration proper
        if (a.months != 0 && b.seconds != 0) || (a.seconds != 0 && b.months != 0) {
            throw XDMError(.XPTY0004,
                           "cannot combine a yearMonth duration with a dayTime duration")
        }
    }

    private static func resultKind(_ a: XSDDuration, _ b: XSDDuration) -> XSDDuration.Kind {
        a.kind == b.kind ? a.kind : .duration
    }

    private static func finiteDouble(_ number: XSDNumber) throws -> Double {
        switch number {
        case .integer(let i): return i.doubleValue
        case .decimal(let d): return NSDecimalNumber(decimal: d).doubleValue
        case .double(let d):
            guard d.isFinite else { throw XDMError(.FODT0002, "duration scaled by INF") }
            return d
        case .float(let f):
            guard f.isFinite else { throw XDMError(.FODT0002, "duration scaled by INF") }
            return Double(f)
        }
    }
}
