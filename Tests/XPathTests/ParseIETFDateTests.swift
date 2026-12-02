import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: fn:parse-ietf-date (F&O 3.1 §9.8.4), declared and not
/// implemented until then (116 QT3 cases).
final class ParseIETFDateTests: XCTestCase {

    private func parse(_ text: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse("string(parse-ietf-date('\(text)'))"),
                                XPathEnvironment()).map(\.stringValue).joined()
    }

    func testTheFourFamiliesOfFormat() throws {
        XCTAssertEqual(try parse("Wed, 06 Jun 1994 07:29:35 GMT"), "1994-06-06T07:29:35Z")
        XCTAssertEqual(try parse("Wed, 6 Jun 94 07:29:35 +0500"), "1994-06-06T07:29:35+05:00")
        XCTAssertEqual(try parse("Sunday, 06-Nov-94 08:49:37 GMT"), "1994-11-06T08:49:37Z")
        XCTAssertEqual(try parse("Wed Jun 06 11:54:45 EST 2013"), "2013-06-06T11:54:45-05:00")
    }

    func testTheEdgesTheGrammarAllows() throws {
        XCTAssertEqual(try parse("Aug 20 4:36:01 -500 2014"), "2014-08-20T04:36:01-05:00")
        XCTAssertEqual(try parse("Feb-02 02:02-02: 02"), "1902-02-02T02:02:00-02:00")
        XCTAssertEqual(try parse("Aug 20 24:00 2014"), "2014-08-21T00:00:00Z")
        XCTAssertEqual(try parse("Wed, 20 Aug 2014 14:36:01 -05:00  (  EST  )"), "2014-08-20T14:36:01-05:00")
        XCTAssertEqual(try parse("  wed, 20 aug 2014 19:36:01.25 gmt  "), "2014-08-20T19:36:01.25Z")
    }

    func testWhatItRefusesIsFORG0010() {
        for bad in ["2014-08-20T19:36:01Z", "Wed, 020 Aug 2014 19:36:01 GMT", "Wed, 20 August 2014 19:36:01 GMT",
                    "Sat, 29 Feb 2014 19:36:01 GMT", "Wed,20 Aug 2014 19:36:01", "Aug 20 19:36:01 -05:00 (CET) 2014",
                    "Aug 20 19:36:01 -15:00 2014", ""] {
            XCTAssertThrowsError(try parse(bad), bad) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FORG0010, bad)
            }
        }
    }
}
