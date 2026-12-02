import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: fn:min and fn:max return the item itself unless a
/// promotion reaches it, xs:anyURI meets xs:string as xs:string, an
/// xs:duration is not ordered; fn:avg over two duration subtypes is FORG0006.
final class MinMaxTypeTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    private func code(_ source: String) -> String? {
        do { _ = try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()); return nil }
        catch { return (error as? XDMError)?.code.value }
    }

    func testADerivedTypeSurvives() throws {
        XCTAssertEqual(try string("max(xs:unsignedShort('1')) instance of xs:unsignedShort"), "true")
        XCTAssertEqual(try string("max((xs:positiveInteger(123), xs:unsignedShort(124))) instance of xs:unsignedShort"), "true")
        XCTAssertEqual(try string("min((xs:positiveInteger(123), xs:unsignedShort(124))) instance of xs:positiveInteger"), "true")
        XCTAssertEqual(try string("max((1, 2.5)) instance of xs:decimal"), "true")
        XCTAssertEqual(try string("max((xs:unsignedShort(1), 2e0)) instance of xs:double"), "true")
    }

    func testAnyURIMeetsStringAsString() throws {
        XCTAssertEqual(try string("max((xs:anyURI('http://c.com'), 'http://b.com')) instance of xs:string"), "true")
        XCTAssertEqual(try string("min((xs:anyURI('http://a.com'), xs:anyURI('http://b.com'))) instance of xs:anyURI"), "true")
    }

    func testUnorderedDurations() {
        XCTAssertEqual(code("max(xs:duration('P1Y1M1D'))"), "FORG0006")
        XCTAssertEqual(code("min(xs:duration('P1Y1M1D'))"), "FORG0006")
        XCTAssertEqual(code("avg((xs:dayTimeDuration('P1D'), xs:yearMonthDuration('P1M')))"), "FORG0006")
        XCTAssertNil(code("max((xs:dayTimeDuration('P1D'), xs:dayTimeDuration('PT1H')))"))
    }
}
