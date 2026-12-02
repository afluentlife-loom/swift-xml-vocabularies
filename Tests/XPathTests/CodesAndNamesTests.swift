import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: strings compared by code point, fn:QName's NCName,
/// XPTY0117 for an untypedAtomic xs:QName argument, FODC0005 for a
/// string that is no URI reference, and the judge's EQName error codes.
final class CodesAndNamesTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    private func code(_ source: String) -> String? {
        do { _ = try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()); return nil }
        catch { return (error as? XDMError)?.code.value }
    }

    func testStringsCompareByCodePoint() throws {
        // U+212B ANGSTROM SIGN and U+00C5 are canonically equivalent, not equal.
        XCTAssertEqual(try string("codepoints-to-string(8491) eq codepoints-to-string(197)"), "false")
        XCTAssertEqual(try string("codepoints-to-string(8491) gt codepoints-to-string(197)"), "true")
        XCTAssertEqual(try string("index-of(codepoints-to-string(8491), codepoints-to-string(197))"), "")
        XCTAssertEqual(try string("'abc' lt 'abd'"), "true")
    }

    func testQNameLocalPartsAreNCNames() {
        XCTAssertEqual(code("QName('http://www.example.com/example', '@person')"), "FOCA0002")
        XCTAssertEqual(code("QName('http://www.example.com/example', '<person>')"), "FOCA0002")
        XCTAssertNil(code("QName('http://www.example.com/example', 'p:person-1.x')"))
    }

    func testAnUntypedQNameArgumentIsXPTY0117() {
        XCTAssertEqual(code("local-name-from-QName(xs:untypedAtomic('a'))"), "XPTY0117")
    }

    func testAStringThatIsNoURIReferenceIsFODC0005() {
        var env = XPathEnvironment()
        env.documentLookup = { _ in nil }
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("doc(':/')"), env)) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FODC0005)
        }
    }

    func testTheJudgeReadsEQNameCodes() {
        let own = ErrorCode(namespaceURI: "http://www.example.com/", localName: "EXER3141", prefix: "example")
        XCTAssertTrue(QT3ConformanceTests.codeMatches("Q{http://www.example.com/}EXER3141", own))
        XCTAssertFalse(QT3ConformanceTests.codeMatches("Q{http://other/}EXER3141", own))
        XCTAssertTrue(QT3ConformanceTests.codeMatches("Q{}USER9999", ErrorCode(namespaceURI: "", localName: "USER9999", prefix: "")))
        XCTAssertTrue(QT3ConformanceTests.codeMatches("XPTY0004", .XPTY0004))
        XCTAssertTrue(QT3ConformanceTests.codeMatches("*", .XPTY0004))
    }
}
