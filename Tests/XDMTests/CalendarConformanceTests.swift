import XCTest
import Foundation
@testable import XDM

/// The calendar kernel, checked two ways.
///
/// **The discipline this file exists to state.** XSD's calendar is not
/// the host's. It is proleptic Gregorian for *every* year, has no year
/// zero, allows years far outside any system date type, treats an
/// absent timezone as a third state, carries exact decimal seconds,
/// and has neither daylight saving nor leap seconds.
///
/// So `Foundation.Calendar` cannot BE the implementation. The
/// divergence is not hypothetical and is pinned below: Foundation's
/// `.gregorian` identifier is the *historical* calendar, which
/// switches to Julian before the 1582 reform and is therefore **10
/// days** away from XSD's answer for early dates. Delegating would
/// have produced Julian dates for pre-1582 xs:date values, silently.
///
/// What CAN be delegated is the part every calendar agrees on: the
/// proleptic Gregorian civil ↔ serial-day conversion, which is a
/// published exact algorithm (Hinnant's `days_from_civil`) held in one
/// function with everything else built on it.
///
/// Verification splits the same way:
///
/// 1. **Oracle**, over the range where the host is competent (post
///    reform). Foundation knows nothing about our algorithm, which is
///    exactly what makes it worth asking.
/// 2. **Laws**, where no oracle reaches — round-trip, step-by-one,
///    boundaries. These hold at year 25252734927766555 as well as at
///    2026, and they are what pins the extremes.
///
/// The CL engine carried three hand-rolled variants of this
/// calculation and was wrong by exactly one day for any span crossing
/// a common year after February. This kernel had the algorithm right
/// from the start but nothing systematic proving it, which is a
/// different way to be one refactor away from the same bug.
final class CalendarConformanceTests: XCTestCase {

    private var utcGregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func hostDays(_ year: Int, _ month: Int, _ day: Int) -> Int? {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        guard let date = utcGregorian.date(from: components) else { return nil }
        return Int((date.timeIntervalSince1970 / 86400).rounded(.down))
    }

    // MARK: - 1. Oracle, where the host is competent

    func testAgreesWithFoundationAfterTheGregorianReform() {
        for year in stride(from: 1600, through: 2400, by: 7) {
            for month in 1...12 {
                for day in [1, 15, 28] {
                    guard let host = hostDays(year, month, day) else {
                        return XCTFail("Foundation could not express \(year)-\(month)-\(day)")
                    }
                    XCTAssertEqual(
                        XSDCalendar.daysFromCivil(year: year, month: month, day: day), host,
                        "kernel and Foundation disagree at \(year)-\(month)-\(day)")
                }
            }
        }
    }

    func testLeapYearsAgreeWithFoundation() {
        // Asked of both sides as a DAY COUNT rather than as "will you
        // accept 29 February". Acceptance is not validity — the CL
        // version of this test asked its host that question, and
        // `encode-universal-time` answered yes for every year by
        // silently normalising 1900-02-29 to 1 March. An oracle is
        // only an oracle for the question it actually answers.
        for year in 1600...2400 {
            guard let feb28 = hostDays(year, 2, 28), let mar1 = hostDays(year, 3, 1) else {
                return XCTFail("Foundation could not express \(year)")
            }
            XCTAssertEqual(
                mar1 - feb28,
                XSDCalendar.daysFromCivil(year: year, month: 3, day: 1)
                    - XSDCalendar.daysFromCivil(year: year, month: 2, day: 28),
                "leap disagreement at \(year)")
        }
    }

    /// The reason the oracle's range is bounded, pinned as a fact.
    ///
    /// If this ever fails, Foundation has changed to a proleptic
    /// calendar — good news, and the range above can widen. It is NOT
    /// a reason to change the kernel: XSD is proleptic, and the kernel
    /// is right.
    func testFoundationIsNotProlepticAndThatIsWhyItIsNotTheImplementation() {
        guard let host = hostDays(1500, 3, 1) else { return XCTFail("no host date") }
        let ours = XSDCalendar.daysFromCivil(year: 1500, month: 3, day: 1)
        XCTAssertEqual(host - ours, 10,
                       "Foundation's .gregorian is the historical calendar and is "
                       + "10 days off XSD's proleptic one before the 1582 reform")
    }

    // MARK: - 2. Laws, where no oracle reaches

    /// Note the bound. This kernel is Int-based, so its domain is the
    /// DECLARED `XSDCalendar.maximumYearMagnitude` — a billion years,
    /// chosen to leave headroom under Int64 once days become seconds,
    /// with `timelineSeconds` raising FODT0001 beyond it. The CL
    /// engine has no such limit because CL integers are unbounded, and
    /// its version of this test round-trips year 25252734927766555
    /// happily. Asserting that here does not fail — it TRAPS, taking
    /// the process down, which is exactly the failure mode the
    /// declared limit exists to convert into an error.
    func testRoundTripIncludingYearsNoHostCanExpress() {
        let dates = [(2026, 8, 11), (1970, 1, 1), (1900, 1, 1), (2000, 2, 29),
                     (1999, 12, 31), (1, 1, 1), (0, 1, 1), (-4713, 1, 1),
                     (XSDCalendar.maximumYearMagnitude, 6, 7),
                     (-XSDCalendar.maximumYearMagnitude, 6, 7)]
        for (year, month, day) in dates {
            let days = XSDCalendar.daysFromCivil(year: year, month: month, day: day)
            let back = XSDDateTime.civilFromDays(days)
            XCTAssertEqual(back.year, year, "round-trip year for \(year)-\(month)-\(day)")
            XCTAssertEqual(back.month, month, "round-trip month for \(year)-\(month)-\(day)")
            XCTAssertEqual(back.day, day, "round-trip day for \(year)-\(month)-\(day)")
        }
    }

    func testOneDayIsOneDayAcrossEveryBoundary() {
        let pairs = [((2026, 8, 11), (2026, 8, 12)),
                     ((2026, 2, 28), (2026, 3, 1)),    // common year
                     ((2024, 2, 28), (2024, 2, 29)),   // leap year
                     ((1999, 12, 31), (2000, 1, 1)),
                     ((1900, 2, 28), (1900, 3, 1)),    // century, NOT leap
                     ((2000, 2, 28), (2000, 2, 29)),   // 400-year, IS leap
                     ((-1, 12, 31), (0, 1, 1))]        // astronomical era boundary
        for (before, after) in pairs {
            XCTAssertEqual(
                XSDCalendar.daysFromCivil(year: after.0, month: after.1, day: after.2)
                    - XSDCalendar.daysFromCivil(year: before.0, month: before.1, day: before.2),
                1, "\(before) -> \(after) should be one day")
        }
    }

    func testMonotoneAndGaplessAcrossACentury() {
        var previous: Int?
        let start = XSDCalendar.daysFromCivil(year: 1898, month: 6, day: 1)
        let end = XSDCalendar.daysFromCivil(year: 1902, month: 6, day: 1)
        for days in start...end {
            let civil = XSDDateTime.civilFromDays(days)
            XCTAssertEqual(
                XSDCalendar.daysFromCivil(year: civil.year, month: civil.month,
                                          day: civil.day),
                days, "civil-from-days is not the inverse at \(days)")
            if let last = previous { XCTAssertEqual(days - last, 1) }
            previous = days
        }
    }

    /// The one rule no host calendar shares.
    func testXSDHasNoYearZero() {
        // The day before 0001-01-01 is -0001-12-31, not 0000-12-31.
        let first = XSDCalendar.daysFromCivil(
            year: DateTimeArithmetic.astronomicalYear(1), month: 1, day: 1)
        let previous = XSDCalendar.daysFromCivil(
            year: DateTimeArithmetic.astronomicalYear(-1), month: 12, day: 31)
        XCTAssertEqual(first - previous, 1)
        XCTAssertEqual(DateTimeArithmetic.astronomicalYear(-1), 0,
                       "XSD year -1 IS astronomical year 0 (1 BCE)")
    }

    func testTheDeclaredYearLimitIsAnErrorNotATrap() throws {
        let beyond = XSDDateTime(year: 25_252_734_927_766_555, month: 6, day: 7,
                                 hour: 0, minute: 0, second: 0, timezone: 0)
        XCTAssertThrowsError(try beyond.timelineSeconds(implicitTimezone: 0)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODT0001,
                           "beyond the declared range must be FODT0001, not a trap")
        }
        let within = XSDDateTime(year: XSDCalendar.maximumYearMagnitude, month: 6, day: 7,
                                 hour: 0, minute: 0, second: 0, timezone: 0)
        XCTAssertNoThrow(try within.timelineSeconds(implicitTimezone: 0))
    }

    // MARK: - Anchors, independent of any algorithm

    func testKnownAnchors() {
        XCTAssertEqual(XSDCalendar.daysFromCivil(year: 1970, month: 1, day: 1), 0)
        XCTAssertEqual(XSDCalendar.daysFromCivil(year: 2000, month: 3, day: 1), 11017)
    }

    /// The two spans the CL engine got wrong, kept here so the port
    /// cannot acquire the same defect later.
    func testTheSpansTheOtherEngineGotWrong() {
        let a = XSDCalendar.daysFromCivil(year: DateTimeArithmetic.astronomicalYear(1),
                                          month: 1, day: 1)
        let b = XSDCalendar.daysFromCivil(year: 2005, month: 7, day: 6)
        XCTAssertEqual(b - a, 732_132, "0001-01-01 to 2005-07-06")

        XCTAssertEqual(
            XSDCalendar.daysFromCivil(year: 2000, month: 2, day: 3)
                - XSDCalendar.daysFromCivil(year: 1998, month: 2, day: 3),
            730, "1998-02-03 to 2000-02-03")
    }
}
