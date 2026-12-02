import XCTest
import Foundation
@testable import XPath
@testable import XDM

/// Date/time arithmetic — step 2 of the family.
final class DateTimeArithmeticTests: XCTestCase {

    private func eval(_ ir: XPathIR,
                      implicitTimezone: TimezoneOffset = 0) throws -> AtomicValue? {
        try XPathEvaluator.eval(ir, XPathEnvironment(implicitTimezone: implicitTimezone))
            .atomized().first
    }

    private func compute(_ op: XPathEvaluator.ArithOp,
                         _ a: AtomicValue, _ b: AtomicValue,
                         implicitTimezone: TimezoneOffset = 0) throws -> AtomicValue {
        try XPathEvaluator.temporalArithmetic(op, a, b, implicitTimezone: implicitTimezone)
    }

    // MARK: - The end-of-month clamp

    func testAddingMonthsClampsToTheEndOfTheMonth() throws {
        // 31 January + P1M is 28 February, not 3 March. The rule
        // people reimplement wrongly most often.
        let january31 = AtomicValue.date(DateTimeLexer.parseDate("2026-01-31")!)
        let oneMonth = AtomicValue.duration(
            DateTimeLexer.parseDuration("P1M", kind: .yearMonthDuration)!)

        let result = try compute(.add, january31, oneMonth)
        XCTAssertEqual(result.lexicalForm, "2026-02-28")
    }

    func testTheClampMakesAdditionNonAssociative() throws {
        // (d + P1M) + P1M is NOT d + P2M once clamping bites. Worth
        // pinning: it looks like a bug when you first see it.
        let january31 = AtomicValue.date(DateTimeLexer.parseDate("2026-01-31")!)
        let oneMonth = AtomicValue.duration(
            DateTimeLexer.parseDuration("P1M", kind: .yearMonthDuration)!)
        let twoMonths = AtomicValue.duration(
            DateTimeLexer.parseDuration("P2M", kind: .yearMonthDuration)!)

        let stepwise = try compute(.add, try compute(.add, january31, oneMonth), oneMonth)
        let direct = try compute(.add, january31, twoMonths)

        XCTAssertEqual(stepwise.lexicalForm, "2026-03-28")
        XCTAssertEqual(direct.lexicalForm, "2026-03-31")
        XCTAssertNotEqual(stepwise.lexicalForm, direct.lexicalForm)
    }

    func testAddingMonthsIntoALeapYear() throws {
        let january31 = AtomicValue.date(DateTimeLexer.parseDate("2024-01-31")!)
        let oneMonth = AtomicValue.duration(
            DateTimeLexer.parseDuration("P1M", kind: .yearMonthDuration)!)
        XCTAssertEqual(try compute(.add, january31, oneMonth).lexicalForm, "2024-02-29")
    }

    // MARK: - Day-time shifts

    func testAddingDaysCrossesMonthAndYearBoundaries() throws {
        let value = AtomicValue.dateTime(DateTimeLexer.parseDateTime("2026-12-31T23:00:00Z")!)
        let twoHours = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT2H", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.add, value, twoHours).lexicalForm,
                       "2027-01-01T01:00:00Z")
    }

    func testSubtractingADuration() throws {
        let value = AtomicValue.dateTime(DateTimeLexer.parseDateTime("2026-01-01T00:30:00Z")!)
        let hour = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT1H", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.subtract, value, hour).lexicalForm,
                       "2025-12-31T23:30:00Z")
    }

    func testFractionalSecondsSurviveArithmetic() throws {
        let value = AtomicValue.dateTime(
            DateTimeLexer.parseDateTime("2026-01-01T00:00:00.25Z")!)
        let half = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT0.5S", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.add, value, half).lexicalForm,
                       "2026-01-01T00:00:00.75Z")
    }

    func testAddingToATimeWrapsWithinTheDay() throws {
        let late = AtomicValue.time(DateTimeLexer.parseTime("23:00:00")!)
        let twoHours = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT2H", kind: .dayTimeDuration)!)
        // There is no day to carry into, so it wraps.
        XCTAssertEqual(try compute(.add, late, twoHours).lexicalForm, "01:00:00")
    }

    // MARK: - Differences

    func testDateMinusDateIsADayTimeDuration() throws {
        let later = AtomicValue.date(DateTimeLexer.parseDate("2026-03-01")!)
        let earlier = AtomicValue.date(DateTimeLexer.parseDate("2026-02-01")!)
        // 28 days, and a dayTimeDuration — never P1M, because the
        // number of months between two dates is not determined by the
        // dates alone.
        XCTAssertEqual(try compute(.subtract, later, earlier).lexicalForm, "P28D")
    }

    func testDifferenceRespectsTimezones() throws {
        let utc = AtomicValue.dateTime(DateTimeLexer.parseDateTime("2026-01-01T12:00:00Z")!)
        let east = AtomicValue.dateTime(
            DateTimeLexer.parseDateTime("2026-01-01T12:00:00+10:00")!)
        // Noon in +10:00 is ten hours earlier than noon UTC.
        XCTAssertEqual(try compute(.subtract, utc, east).lexicalForm, "PT10H")
    }

    func testDifferenceUsesTheImplicitTimezoneForNaiveValues() throws {
        let naive = AtomicValue.dateTime(DateTimeLexer.parseDateTime("2026-01-01T12:00:00")!)
        let utc = AtomicValue.dateTime(DateTimeLexer.parseDateTime("2026-01-01T12:00:00Z")!)
        XCTAssertEqual(try compute(.subtract, naive, utc, implicitTimezone: 0).lexicalForm,
                       "PT0S")
        XCTAssertEqual(try compute(.subtract, naive, utc, implicitTimezone: 600).lexicalForm,
                       "-PT10H")
    }

    // MARK: - Duration algebra

    func testDurationsAddAndSubtract() throws {
        let a = AtomicValue.duration(DateTimeLexer.parseDuration("PT1H", kind: .dayTimeDuration)!)
        let b = AtomicValue.duration(DateTimeLexer.parseDuration("PT30M", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.add, a, b).lexicalForm, "PT1H30M")
        XCTAssertEqual(try compute(.subtract, a, b).lexicalForm, "PT30M")
    }

    func testDurationsScale() throws {
        let hour = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT1H", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.multiply, hour, .number(.integer(3))).lexicalForm, "PT3H")
        XCTAssertEqual(try compute(.divide, hour, .number(.integer(2))).lexicalForm, "PT30M")
    }

    func testDurationDividedByDurationIsANumber() throws {
        let threeHours = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT3H", kind: .dayTimeDuration)!)
        let hour = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT1H", kind: .dayTimeDuration)!)
        XCTAssertEqual(try compute(.divide, threeHours, hour).lexicalForm, "3")
    }

    func testMixingDurationHalvesIsATypeError() {
        let months = AtomicValue.duration(XSDDuration(kind: .yearMonthDuration, months: 1))
        let days = AtomicValue.duration(XSDDuration(kind: .dayTimeDuration,
                                                    seconds: Decimal(86_400)))
        XCTAssertThrowsError(try compute(.add, months, days)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testUndefinedCombinationsAreTypeErrors() {
        let date = AtomicValue.date(DateTimeLexer.parseDate("2026-01-01")!)
        for (op, a, b) in [
            (XPathEvaluator.ArithOp.add, date, date),          // date + date
            (.multiply, date, AtomicValue.number(.integer(2))), // date * 2
        ] as [(XPathEvaluator.ArithOp, AtomicValue, AtomicValue)] {
            XCTAssertThrowsError(try compute(op, a, b)) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
            }
        }
    }

    func testDividingADurationByZeroRaises() {
        let hour = AtomicValue.duration(
            DateTimeLexer.parseDuration("PT1H", kind: .dayTimeDuration)!)
        XCTAssertThrowsError(try compute(.divide, hour, .number(.integer(0)))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODT0002)
        }
    }

    // MARK: - Duration comparison (equality and ordering are separate)

    /// These go through the EVALUATOR, not through DateTimeComparison
    /// directly. The previous round's bug was that temporal comparison
    /// was never wired into `compareAtoms` at all — the component was
    /// correct and unreachable, and 149 unit tests calling the
    /// component missed it entirely. Comparison tests belong here.

    private func compare(_ op: XPathIR, _ expected: String) throws -> String {
        try XPathEvaluator.eval(op, XPathEnvironment()).map(\.stringValue).joined()
    }

    private func duration(_ text: String, _ kind: XSDDuration.Kind) -> XPathIR {
        .call(Constructors.namespaceURI, kind.rawValue, [.literal(text)])
    }

    func testDurationEqualityIsDefinedForEveryPair() throws {
        // op:duration-equal compares BOTH components and is defined
        // for every pair — so this is false, not a type error. The
        // first version raised here, which was 430 corpus failures.
        let year = duration("P1Y", .duration)
        let days = duration("P365D", .duration)
        XCTAssertEqual(try compare(.valueEqual(year, days), ""), "false")
        XCTAssertEqual(try compare(.valueNotEqual(year, days), ""), "true")
    }

    func testEqualityHoldsAcrossTheSubtypes() throws {
        let ym = duration("P1Y", .yearMonthDuration)
        let dt = duration("P365D", .dayTimeDuration)
        // Never equal across subtypes...
        XCTAssertEqual(try compare(.valueEqual(ym, dt), ""), "false")
        // ...except at zero length, which falls out of comparing
        // (months, seconds) pairs rather than being a special case.
        XCTAssertEqual(try compare(.valueEqual(duration("P0Y", .yearMonthDuration),
                                               duration("P0D", .dayTimeDuration)), ""),
                       "true")
    }

    func testComponentsBothMatter() throws {
        let a = duration("P1999Y10M3DT08H34M12.043S", .duration)
        let b = duration("P1999Y10M3DT08H34M12.143S", .duration)
        XCTAssertEqual(try compare(.valueEqual(a, b), ""), "false")
    }

    func testXSDurationHasNoOrdering() {
        // The type error is on ORDERING, not equality — the opposite
        // way round from the first implementation.
        let a = duration("P1D", .duration)
        let b = duration("P2D", .duration)
        XCTAssertThrowsError(try XPathEvaluator.eval(.valueLessThan(a, b),
                                                     XPathEnvironment())) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testTheSubtypesAreOrdered() throws {
        XCTAssertEqual(try compare(.valueLessThan(duration("P1M", .yearMonthDuration),
                                                  duration("P2M", .yearMonthDuration)), ""),
                       "true")
        XCTAssertEqual(try compare(.valueLessThan(duration("PT1H", .dayTimeDuration),
                                                  duration("PT2H", .dayTimeDuration)), ""),
                       "true")
    }

    func testDateTimeComparisonGoesThroughTheEvaluator() throws {
        // The wiring itself, pinned: a date comparison that reaches
        // compareAtoms rather than DateTimeComparison directly.
        let early = XPathIR.call(Constructors.namespaceURI, "date", [.literal("1980-05-05Z")])
        let later = XPathIR.call(Constructors.namespaceURI, "date", [.literal("1980-05-28Z")])
        XCTAssertEqual(try compare(.valueLessThan(early, later), ""), "true")
        XCTAssertEqual(try compare(.valueEqual(early, early), ""), "true")
        // And through arithmetic, which is the corpus's shape.
        let shifted = XPathIR.add(early, duration("P23D", .dayTimeDuration))
        XCTAssertEqual(try compare(.valueEqual(shifted, later), ""), "true")
    }

    // MARK: - The BCE off-by-one

    func testYearsBeforeTheCommonEraLandOnTheRightDay() throws {
        // XSD 1.0 has no year zero, so -0001 is followed by 0001 and
        // the calendar's astronomical numbering is one out. One day
        // after 31 December -0001 is 1 January 0001.
        let lastDayBCE = DateTimeLexer.parseDate("-0001-12-31")!
        let firstDayCE = DateTimeLexer.parseDate("0001-01-01")!
        let difference = try lastDayBCE.timelineSeconds(implicitTimezone: 0)
            - firstDayCE.timelineSeconds(implicitTimezone: 0)
        XCTAssertEqual(difference, Decimal(-86_400),
                       "the year-zero conversion is missing or doubled")
    }
}
