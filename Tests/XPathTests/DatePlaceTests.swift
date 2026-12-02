import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: the date formatting functions' $place (F&O 3.1 §9.8.4.8)
/// and [ZN] names, the CL engine's table and daylight rules; [w] the CL
/// engine's way; [E] needs a date.
final class DatePlaceTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    private func code(_ source: String) -> String? {
        do { _ = try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()); return nil }
        catch { return (error as? XDMError)?.code.value }
    }

    private func at(_ dateTime: String, _ picture: String, _ place: String) throws -> String {
        try string("format-dateTime(xs:dateTime('\(dateTime)'), '\(picture)', 'en', (), '\(place)')")
    }

    /// format-dateTime-019a to -019h.
    func testAnIANAPlaceAdjustsAndNamesWithDaylightSaving() throws {
        XCTAssertEqual(try at("2015-02-15T12:00:00Z", "[H01]:[m01] [Z]", "America/New_York"), "07:00 -05:00")
        XCTAssertEqual(try at("2015-08-15T12:00:00Z", "[H01]:[m01] [Z]", "America/New_York"), "08:00 -04:00")
        XCTAssertEqual(try at("2015-02-15T12:00:00Z", "[H01]:[m01] [ZN]", "America/New_York"), "07:00 EST")
        XCTAssertEqual(try at("2015-08-15T12:00:00Z", "[H01]:[m01] [ZN]", "America/New_York"), "08:00 EDT")
        XCTAssertEqual(try at("2015-02-15T12:00:00Z", "[H01]:[m01] [ZN]", "Europe/Paris"), "13:00 CET")
        XCTAssertEqual(try at("2015-08-15T12:00:00Z", "[H01]:[m01] [ZN]", "Europe/Paris"), "14:00 CEST")
    }

    /// The day rolls over with the offset; the US switch is at 02:00 local
    /// on March's second Sunday (2015-03-08 07:00Z).
    func testTheDateFollowsTheAdjustmentAndTheSwitchInstant() throws {
        XCTAssertEqual(try at("2015-01-01T02:00:00Z", "[Y]-[M01]-[D01] [H01]", "America/New_York"), "2014-12-31 21")
        XCTAssertEqual(try at("2015-03-08T06:59:00Z", "[H01]:[m01] [ZN]", "America/New_York"), "01:59 EST")
        XCTAssertEqual(try at("2015-03-08T07:00:00Z", "[H01]:[m01] [ZN]", "America/New_York"), "03:00 EDT")
    }

    /// No place: the value stays, and [ZN] names by North American convention.
    func testTheDefaultPlaceNamesWithoutAdjusting() throws {
        XCTAssertEqual(try string("format-dateTime(xs:dateTime('2015-02-15T12:00:00-05:00'), '[H01] [ZN]')"), "12 EST")
        XCTAssertEqual(try string("format-dateTime(xs:dateTime('2015-02-15T12:00:00+01:30'), '[H01] [ZN]')"), "12 +01:30")
    }

    /// format-date-011: 2006-01-30's Thursday is in February, and it is week 5
    /// of January.
    func testWeekOfMonthCountsInTheDatesOwnMonth() throws {
        XCTAssertEqual(try string("format-date(xs:date('2006-01-30'), '[w]', (), 'ISO', ())"), "5")
        XCTAssertEqual(try string("format-date(xs:date('2006-01-01'), '[w]')"), "5")
        XCTAssertEqual(try string("format-date(xs:date('2006-02-02'), '[w]')"), "1")
    }

    func testAnEraOfATimeIsFOFD1350() {
        XCTAssertEqual(code("format-time(xs:time('12:00:00'), '[E]', 'en', (), ())"), "FOFD1350")
    }
}
