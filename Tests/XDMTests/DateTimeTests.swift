import XCTest
import Foundation
@testable import XDM

/// The date/time value family: lexical forms, validity, and the
/// comparison rules that need the implicit timezone.
final class DateTimeTests: XCTestCase {

    // MARK: - Round trips

    func testDateTimeRoundTrip() throws {
        for text in ["2026-08-10T12:30:45Z",
                     "2026-08-10T12:30:45",
                     "2026-08-10T12:30:45+10:00",
                     "2026-08-10T12:30:45-05:30",
                     "-0044-03-15T12:00:00Z"] {
            guard let value = DateTimeLexer.parseDateTime(text) else {
                return XCTFail("failed to parse \(text)")
            }
            XCTAssertEqual(value.lexicalForm, text, "round trip of \(text)")
        }
    }

    func testFractionalSecondsAreExact() throws {
        // The reason this family does not use Foundation's Date: a
        // Double cannot hold this exactly, and the canonical form
        // must reproduce the digits it was given.
        guard let value = DateTimeLexer.parseDateTime("2026-08-10T00:00:00.123456789Z") else {
            return XCTFail("parse failed")
        }
        XCTAssertEqual(value.second, Decimal(string: "0.123456789"))
        XCTAssertEqual(value.lexicalForm, "2026-08-10T00:00:00.123456789Z")
    }

    func testTrailingZerosAreDroppedFromTheCanonicalForm() throws {
        let value = DateTimeLexer.parseDateTime("2026-08-10T00:00:01.500Z")
        XCTAssertEqual(value?.lexicalForm, "2026-08-10T00:00:01.5Z")
    }

    func testAbsentTimezoneIsNotUTC() throws {
        let naive = DateTimeLexer.parseDateTime("2026-08-10T12:00:00")
        let utc = DateTimeLexer.parseDateTime("2026-08-10T12:00:00Z")
        XCTAssertNil(naive?.timezone)
        XCTAssertEqual(utc?.timezone, 0)
        XCTAssertNotEqual(naive, utc, "absent and Z must be different values")
    }

    // MARK: - The 24:00 rule

    func testTwentyFourHundredRollsToTheNextDayForDateTime() throws {
        let value = DateTimeLexer.parseDateTime("2026-08-10T24:00:00Z")
        XCTAssertEqual(value?.lexicalForm, "2026-08-11T00:00:00Z")
    }

    func testTwentyFourHundredNormalisesForTime() throws {
        let value = DateTimeLexer.parseTime("24:00:00")
        XCTAssertEqual(value?.lexicalForm, "00:00:00")
    }

    func testTwentyFourIsOnlyLegalAsExactlyMidnight() {
        XCTAssertNil(DateTimeLexer.parseDateTime("2026-08-10T24:00:01Z"))
        XCTAssertNil(DateTimeLexer.parseTime("24:30:00"))
    }

    func testMonthEndRollover() throws {
        XCTAssertEqual(DateTimeLexer.parseDateTime("2026-08-31T24:00:00Z")?.lexicalForm,
                       "2026-09-01T00:00:00Z")
        XCTAssertEqual(DateTimeLexer.parseDateTime("2026-12-31T24:00:00Z")?.lexicalForm,
                       "2027-01-01T00:00:00Z")
    }

    // MARK: - Validity

    func testInvalidDatesAreRejected() {
        XCTAssertNil(DateTimeLexer.parseDate("2026-02-30"))
        XCTAssertNil(DateTimeLexer.parseDate("2026-13-01"))
        XCTAssertNil(DateTimeLexer.parseDate("2026-00-10"))
        // No year zero in XSD 1.0.
        XCTAssertNil(DateTimeLexer.parseDate("0000-01-01"))
    }

    func testAYearPastIntMaxIsRejectedNotTrapped() {
        // 2^64 as a year (QT3 cbcl-cast-date-003): the year scanner
        // multiplied without an overflow check and trapped the process.
        XCTAssertNil(DateTimeLexer.parseDate("18446744073709551616-05-15"))
        XCTAssertNil(DateTimeLexer.parseDateTime("-18446744073709551616-05-15T00:00:00"))
        // Inside Int but past the declared limit (2^31 - 1, the CL
        // engine's; plan-0019 S2): refused, which the constructor
        // reports as FODT0001.
        XCTAssertNil(DateTimeLexer.parseDate("9223372036854775807-05-15"))
        XCTAssertNotNil(DateTimeLexer.parseDate("2147483647-05-15"))
        XCTAssertNil(DateTimeLexer.parseDate("2147483648-05-15"))
    }

    func testLeapYears() {
        XCTAssertNotNil(DateTimeLexer.parseDate("2024-02-29"))   // divisible by 4
        XCTAssertNil(DateTimeLexer.parseDate("2023-02-29"))
        XCTAssertNil(DateTimeLexer.parseDate("1900-02-29"))      // century, not leap
        XCTAssertNotNil(DateTimeLexer.parseDate("2000-02-29"))   // 400, leap
    }

    func testTimezoneRangeIsBounded() {
        XCTAssertNotNil(DateTimeLexer.parseDate("2026-08-10+14:00"))
        XCTAssertNil(DateTimeLexer.parseDate("2026-08-10+14:01"))
        XCTAssertNil(DateTimeLexer.parseDate("2026-08-10+15:00"))
    }

    // MARK: - Gregorian and duration forms

    func testGregorianRoundTrips() {
        let cases: [(String, XSDGregorian.Kind)] = [
            ("2026", .gYear), ("2026-08", .gYearMonth), ("--08", .gMonth),
            ("--08-10", .gMonthDay), ("---10", .gDay), ("--02-29", .gMonthDay),
        ]
        for (text, kind) in cases {
            XCTAssertEqual(DateTimeLexer.parseGregorian(text, kind: kind)?.lexicalForm,
                           text, text)
        }
        // 02-30 is impossible in every year.
        XCTAssertNil(DateTimeLexer.parseGregorian("--02-30", kind: .gMonthDay))
    }

    func testDurationRoundTrips() {
        XCTAssertEqual(DateTimeLexer.parseDuration("P1Y2M", kind: .duration)?.lexicalForm,
                       "P1Y2M")
        XCTAssertEqual(DateTimeLexer.parseDuration("PT1H30M", kind: .duration)?.lexicalForm,
                       "PT1H30M")
        XCTAssertEqual(DateTimeLexer.parseDuration("-P1D", kind: .duration)?.lexicalForm,
                       "-P1D")
        XCTAssertEqual(DateTimeLexer.parseDuration("PT0S", kind: .dayTimeDuration)?.lexicalForm,
                       "PT0S")
        XCTAssertEqual(DateTimeLexer.parseDuration("PT1.5S", kind: .dayTimeDuration)?.seconds,
                       Decimal(string: "1.5"))
    }

    // MARK: - Comparison

    func testComparisonUsesTheTimezone() throws {
        // Noon in +10:00 is earlier than noon UTC.
        let east = DateTimeLexer.parseDateTime("2026-08-10T12:00:00+10:00")!
        let utc = DateTimeLexer.parseDateTime("2026-08-10T12:00:00Z")!
        XCTAssertEqual(try DateTimeComparison.compare(.dateTime(east), .dateTime(utc),
                                                  implicitTimezone: 0),
                       .orderedAscending)
    }

    func testAbsentTimezoneResolvesAgainstTheImplicitOne() throws {
        let naive = DateTimeLexer.parseDateTime("2026-08-10T12:00:00")!
        let utc = DateTimeLexer.parseDateTime("2026-08-10T12:00:00Z")!

        // With an implicit timezone of UTC, the two are the same instant.
        XCTAssertEqual(try DateTimeComparison.compare(.dateTime(naive), .dateTime(utc),
                                                  implicitTimezone: 0),
                       .orderedSame)
        // Shift the implicit timezone and the same pair reorders —
        // which is precisely why comparison cannot be a property of
        // the values alone.
        XCTAssertEqual(try DateTimeComparison.compare(.dateTime(naive), .dateTime(utc),
                                                  implicitTimezone: 600),
                       .orderedAscending)
    }

    func testDurationsAreOnlyPartiallyOrdered() throws {
        let months = XSDDuration(kind: .duration, months: 1)
        let days = XSDDuration(kind: .duration, seconds: Decimal(30 * 86_400))
        // P1M vs P30D has no answer: a month is not a fixed number of
        // seconds. Nil means "no ordering", not "equal".
        XCTAssertNil(try DateTimeComparison.compare(.duration(months), .duration(days),
                                                implicitTimezone: 0))
        // Same-component durations do compare.
        XCTAssertEqual(
            try DateTimeComparison.compare(.duration(XSDDuration(kind: .dayTimeDuration, seconds: 10)),
                                       .duration(XSDDuration(kind: .dayTimeDuration, seconds: 20)),
                                       implicitTimezone: 0),
            .orderedAscending)
    }

    func testCrossTypeComparisonHasNoAnswer() throws {
        let date = XSDDate(year: 2026, month: 8, day: 10)
        let time = XSDTime(hour: 12, minute: 0, second: 0)
        XCTAssertNil(try DateTimeComparison.compare(.date(date), .time(time),
                                                implicitTimezone: 0))
    }

    // MARK: - Calendar

    func testDaysFromCivilMatchesKnownEpochs() {
        XCTAssertEqual(XSDCalendar.daysFromCivil(year: 1970, month: 1, day: 1), 0)
        XCTAssertEqual(XSDCalendar.daysFromCivil(year: 1969, month: 12, day: 31), -1)
        XCTAssertEqual(XSDCalendar.daysFromCivil(year: 2000, month: 3, day: 1), 11017)
    }

    func testCivilFromDaysIsTheInverse() {
        for day in stride(from: -400_000, through: 400_000, by: 7919) {
            let civil = XSDDateTime.civilFromDays(day)
            XCTAssertEqual(
                XSDCalendar.daysFromCivil(year: civil.year, month: civil.month, day: civil.day),
                day)
        }
    }
}
