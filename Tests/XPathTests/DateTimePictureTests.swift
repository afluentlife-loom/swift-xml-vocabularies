import XCTest
@testable import XPath
@testable import XDM

/// fn:format-integer (F&O 3.1 §4.6.1, `IntegerPicture`) and the date
/// formatting functions (§9.8.4, `DateTimePicture`) over it: the picture
/// grammar, presentation and width modifiers, English names and numbers,
/// timezones, the ISO week, and the language and calendar fallbacks.
final class DateTimePictureTests: XCTestCase {

    private func query(_ expression: String) throws -> String {
        try XPathDocument(string: "<doc/>").query(expression).map(\.string).joined(separator: " ")
    }

    private func code(_ expression: String) -> String? {
        do { _ = try query(expression); return nil } catch {
            return (error as? XDMError)?.code.value ?? "\(error)"
        }
    }

    private func date(_ picture: String, _ value: String = "2003-09-07",
                      _ rest: String = "") throws -> String {
        try query("format-date(xs:date('\(value)'), '\(picture)'\(rest))")
    }

    private func time(_ picture: String, _ value: String = "09:15:06.456") throws -> String {
        try query("format-time(xs:time('\(value)'), '\(picture)')")
    }

    // MARK: fn:format-integer (§4.6.1)

    func testDecimalDigitPatterns() throws {
        XCTAssertEqual(try query("format-integer(1234567, '#,##0')"), "1,234,567")
        XCTAssertEqual(try query("format-integer(1234567, '#,##,##0')"), "12,34,567")
        XCTAssertEqual(try query("format-integer(7, '001')"), "007")
        XCTAssertEqual(try query("format-integer(-12, '1')"), "-12")
        XCTAssertEqual(try query("format-integer(12, '\u{661}')"), "\u{661}\u{662}")
        for invalid in ["#1#", "1,,1", "1\u{661}", ",1"] {
            XCTAssertEqual(code("format-integer(1, '\(invalid)')"), "FODF1310", invalid)
        }
    }

    func testSequencesWordsAndOrdinals() throws {
        XCTAssertEqual(try query("format-integer(28, 'a'), format-integer(1999, 'I')"), "ab MCMXCIX")
        XCTAssertEqual(try query("format-integer(22, '1;o'), format-integer(13, '1;o')"), "22nd 13th")
        XCTAssertEqual(try query("format-integer(2001, 'w')"), "two thousand and one")
        XCTAssertEqual(try query("format-integer(1990, 'W')"), "ONE THOUSAND NINE HUNDRED AND NINETY")
        XCTAssertEqual(try query("format-integer(21, 'Ww;o')"), "Twenty-First")
        XCTAssertEqual(try query("format-integer(12, 'w;o'), format-integer(90, 'w;o')"), "twelfth ninetieth")
        // outside a sequence's range, the token 1
        XCTAssertEqual(try query("format-integer(0, 'I'), format-integer(0, 'a')"), "0 0")
        XCTAssertEqual(code("format-integer(1, '1;x')"), "FODF1310")
    }

    // MARK: the picture (§9.8.4.1, §9.8.4.2)

    func testThePictureGrammar() throws {
        XCTAssertEqual(try date("[[[Y0001]-[M01]-[D01]]]"), "[2003-09-07]")
        XCTAssertEqual(try date("[ Y , 4 - 4 ]"), "2003")
        for picture in ["[Y", "Y]", "[bla]", "[Y,0]", "[Y,3-2]", "[Y,a]"] {
            XCTAssertEqual(code("format-date(xs:date('2003-09-07'), '\(picture)')"), "FOFD1340", picture)
        }
        XCTAssertEqual(code("format-date(xs:date('2003-09-07'), '[H]')"), "FOFD1350")
        XCTAssertEqual(code("format-time(xs:time('09:00:00'), '[Y]')"), "FOFD1350")
        // a timezone is never unavailable
        XCTAssertEqual(try date("[D][Z]"), "7")
    }

    func testTheYearIsTruncatedByItsWidth() throws {
        XCTAssertEqual(try date("[Y01]"), "03")
        XCTAssertEqual(try date("[Y,2-2]", "0985-03-01"), "85")
        XCTAssertEqual(try date("[Y,2-*]", "0985-03-01"), "985")
        XCTAssertEqual(try date("[Y,4-4]", "0985-03-01"), "0985")
        XCTAssertEqual(try date("[Yi,4-4]", "1004-03-01"), "miv ")
        XCTAssertEqual(try date("[Y][EN]", "-0055-12-01"), "55BC")
    }

    func testNamesAndTheirWidths() throws {
        XCTAssertEqual(try date("[MNn] [FNn] [D1o]"), "September Sunday 7th")
        XCTAssertEqual(try date("[MN,3-3] [Mn,4-4] [FNn,3-4]", "2003-09-09"), "SEP sept Tues")
        XCTAssertEqual(try date("[FNn,3-5]", "2003-09-11"), "Thur")
        XCTAssertEqual(try date("[MNn,8]|", "2003-05-01"), "May     |")
        // a name modifier on a component with no names: its default
        XCTAssertEqual(try date("[Dn]"), "7")
        XCTAssertEqual(try date("[F01]"), "07")
    }

    // MARK: times and fractions (§9.8.4.5)

    func testHoursAndTheMeridiem() throws {
        XCTAssertEqual(try time("[h]:[m01] [PN] [Pn]", "00:10:00"), "12:10 AM am")
        XCTAssertEqual(try time("[H01]:[m]:[s] [H]:[m1]:[s1]", "03:05:09"), "03:05:09 3:5:9")
    }

    func testFractionalSeconds() throws {
        XCTAssertEqual(try time("[f001] [f01] [f1] [f1,1-1]"), "456 45 456 4")
        XCTAssertEqual(try time("[f,4-4] [f,*-2] [f,1-*] [f,3]"), "4560 45 456 456")
        XCTAssertEqual(try time("[f]", "09:15:06"), "0")
    }

    // MARK: timezones (§9.8.4.6)

    func testTimezones() throws {
        func zone(_ picture: String, _ offset: String) throws -> String {
            try query("format-time(xs:time('12:00:00\(offset)'), '\(picture)')")
        }
        // the spec's own table, one column at a time
        XCTAssertEqual(try ["-10:00", "-05:00", "+00:00", "+05:30", "+13:00"].map { try zone("[Z]", $0) },
                       ["-10:00", "-05:00", "+00:00", "+05:30", "+13:00"])
        XCTAssertEqual(try ["-10:00", "-05:00", "+00:00", "+05:30", "+13:00"].map { try zone("[Z0]", $0) },
                       ["-10", "-5", "+0", "+5:30", "+13"])
        XCTAssertEqual(try ["-10:00", "-05:00", "+00:00", "+05:30"].map { try zone("[Z0:00]", $0) },
                       ["-10:00", "-5:00", "+0:00", "+5:30"])
        XCTAssertEqual(try ["-10:00", "+05:30"].map { try zone("[Z0000]", $0) }, ["-1000", "+0530"])
        XCTAssertEqual(try ["+00:00", "-05:00"].map { try zone("[Z00:00t]", $0) }, ["Z", "-05:00"])
        XCTAssertEqual(try ["-10:00", "-05:00", "+00:00", "+05:30"].map { try zone("[ZZ]", $0) },
                       ["W", "R", "Z", "+05:30"])
        XCTAssertEqual(try zone("[z]", "-05:00"), "GMT-05:00")
        XCTAssertEqual(try zone("[z,2-2]", "-04:30") + " " + zone("[z,2-2]", "-14:00"), "GMT-04:30 GMT-14")
        XCTAssertEqual(try zone("[Z]|[ZZ]", ""), "|J")
    }

    // MARK: weeks (§9.8.4.8, the ISO calendar)

    func testWeeksAndDaysOfTheWeek() throws {
        XCTAssertEqual(try date("[W]", "2004-03-01"), "10")
        XCTAssertEqual(try date("[W]", "2005-01-01"), "53")
        XCTAssertEqual(try date("[F]-[F1]", "2004-03-01"), "monday-1")
        // the week of 29 January 2013 has its Thursday on the 31st: week 5,
        // and 1 February with it (the spec's example)
        XCTAssertEqual(try date("[w]", "2013-01-29") + " " + date("[w]", "2013-02-01"), "5 5")
        XCTAssertEqual(try date("[w]", "2005-12-07"), "2")
        XCTAssertEqual(try date("[d]", "2004-12-31"), "366")
    }

    // MARK: the fallbacks (§9.8.4.8) and the value's type

    func testLanguageAndCalendarFallbacks() throws {
        XCTAssertEqual(try date("[D]", "2003-09-07", ", 'en-GB', (), ()"), "7")
        XCTAssertEqual(try date("[D] [MNn]", "2003-09-07", ", 'fr', (), ()"), "[Language: en]7 September")
        XCTAssertEqual(try date("[D]", "2003-09-07", ", 'en', 'OS', ()"), "[Calendar: AD]7")
        XCTAssertEqual(try date("[D]", "2003-09-07", ", 'en', 'ISO', ()"), "7")
        XCTAssertEqual(try date("[D]", "2003-09-07", ", 'en', 'Q{urn:c}x', ()"), "[Calendar: AD]7")
        XCTAssertEqual(code("format-date(xs:date('2003-09-07'), '[D]', 'en', 'XX', ())"), "FOFD1340")
        XCTAssertEqual(code("format-date(xs:date('2003-09-07'), '[D]', 'en', 'u:x', ())"), "FOFD1340")
    }

    func testTheValueIsConverted() throws {
        XCTAssertEqual(try query("format-date(xs:untypedAtomic('2010-01-01'), '[D1] [MN] [Y]')"),
                       "1 JANUARY 2010")
        XCTAssertEqual(code("format-date(xs:untypedAtomic('x'), '[D]')"), "FORG0001")
        XCTAssertEqual(code("format-date(xs:dateTime('2010-01-01T00:00:00'), '[D]')"), "XPTY0004")
        XCTAssertEqual(try query("count(format-date((), '[D]'))"), "0")
    }
}
