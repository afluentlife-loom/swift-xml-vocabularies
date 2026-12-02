import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: the UCA collation family over CLDR root (F&O 3.1
/// §5.3.3), a port of the CL engine's comparator, and fn:collation-key.
/// Until then a UCA URI was served by the codepoint or ASCII case-blind
/// collation (QT3: 105 cases).
final class UCACollationTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        var env = XPathEnvironment()
        env.staticBaseURI = "http://www.w3.org/2005/xpath-functions/"
        return try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined(separator: " ")
    }

    private let uca = "http://www.w3.org/2013/collation/UCA"

    func testTheLevelsAndTheirParameters() throws {
        XCTAssertEqual(try string("compare('Strasse', 'Straße', '\(uca)?strength=primary')"), "0")
        XCTAssertEqual(try string("compare('database', 'DÃTABASE', '\(uca)?strength=primary')"), "0")
        XCTAssertEqual(try string("compare('database', 'Database', '\(uca)?caseFirst=lower')"), "-1")
        XCTAssertEqual(try string("compare('abc', 'ABC', '\(uca)?caseFirst=upper')"), "1")
        XCTAssertEqual(try string("compare('Chap2', 'Chap10', '\(uca)?numeric=yes')"), "-1")
        XCTAssertEqual(try string("compare('DATABÃSE', 'DÃTABASE', '\(uca)?backwards=yes')"), "1")
        XCTAssertEqual(try string("compare('database', 'data base', '\(uca)?alternate=shifted')"), "0")
        XCTAssertEqual(try string("compare('a', 'A', 'http://www.w3.org/2010/09/qt-fots-catalog/collation/caseblind')"), "0")
        XCTAssertEqual(try string("substring-before('banana', 'a', 'collation/codepoint')"), "b")
    }

    func testSubstringsMatchCollationUnits() throws {
        let blanked = "\(uca)?alternate=blanked;strength=primary"
        XCTAssertEqual(try string("contains('abcdefghi', '-d-e-f-', '\(blanked)')"), "true")
        XCTAssertEqual(try string("substring-before('abc--d-e-fghi', '--d-e-', '\(blanked)')"), "abc--")
        XCTAssertEqual(try string("substring-after('abc--d-e-fghi', '--d-e-', '\(blanked)')"), "-fghi")
        XCTAssertEqual(try string("starts-with('âtÅbase', 'âtabÃse', '\(uca)?strength=primary')"), "true")
    }

    func testTheFallbackRule() {
        for query in ["fallback=no;strength=unknown", "fallback=no;caseFirst=unknown", "fallback=no;lang=de"] {
            XCTAssertThrowsError(try string("compare('a', 'b', '\(uca)?\(query)')"), query) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FOCH0002)
            }
        }
        XCTAssertEqual(try? string("compare('a', 'b', '\(uca)?strength=unknown')"), "-1")
    }

    func testCollationKeysOrderAsTheCollation() throws {
        XCTAssertEqual(try string("collation-key('abc', '\(uca)?strength=primary') eq collation-key('ABC', '\(uca)?strength=primary')"), "true")
        XCTAssertEqual(try string("collation-key('abc', '\(uca)?caseFirst=upper') gt collation-key('ABC', '\(uca)?caseFirst=upper')"), "true")
        XCTAssertEqual(try string("collation-key('abc') instance of xs:base64Binary"), "true")
        XCTAssertThrowsError(try string("collation-key(123)")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }
}
