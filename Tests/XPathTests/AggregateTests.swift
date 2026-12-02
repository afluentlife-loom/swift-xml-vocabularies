import XCTest
@testable import XPath
@testable import XDM

/// fn:min, fn:max (F&O 3.1 §14.4.2, §14.4.3) and fn:avg (§14.4.4) —
/// missing from this port until 2026-09-11, when a downstream
/// stylesheet reached `max((1, xs:integer(...)))`. Every expectation
/// arbitrated against the CL engine (`xpath-min-max-impl`, `fn:|avg|`).
final class AggregateTests: XCTestCase {

    private func strings(_ expression: String) throws -> String {
        let ir = try XPathParser.parse(
            "string-join(for $i in (\(expression)) return string($i), ' ')")
        return try XPathEvaluator.eval(ir, XPathEnvironment()).map(\.stringValue).joined()
    }

    private func expectCode(_ code: String, _ expression: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try strings(expression), file: file, line: line) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, code, file: file, line: line)
        }
    }

    func testNumbersPromoteAndKeepTheirType() throws {
        XCTAssertEqual(try strings("max((1, 2.5))"), "2.5")
        XCTAssertEqual(try strings("max((1, 2.5)) instance of xs:decimal"), "true")
        XCTAssertEqual(try strings("max((1, 2e0)) instance of xs:double"), "true")
        XCTAssertEqual(try strings("min((3, 1, 2))"), "1")
        XCTAssertEqual(try strings("max(())"), "")
    }

    func testUntypedAtomicIsCastToDoubleAndStringsCompareAsStrings() throws {
        XCTAssertEqual(try strings("min((xs:untypedAtomic('3'), 2))"), "2")
        XCTAssertEqual(try strings("min((xs:untypedAtomic('3'), 2)) instance of xs:double"), "true")
        XCTAssertEqual(try strings("max(('a', 'b'))"), "b")
        // Strings compare as strings: "10" precedes "9" (Saxon HE 13
        // agrees). The CL engine answers "9" here — a return leg.
        XCTAssertEqual(try strings("min(('10', '9'))"), "10")
        XCTAssertEqual(try strings("max((xs:anyURI('b'), 'a'))"), "b")
        expectCode("FORG0001", "max((xs:untypedAtomic('x')))")
    }

    func testNaNWinsAndMixedFamiliesAreFORG0006() throws {
        XCTAssertEqual(try strings("max((1, xs:double('NaN')))"), "NaN")
        XCTAssertEqual(try strings("max((xs:float('NaN'), 1))"), "NaN")
        expectCode("FORG0006", "max((1, 'a'))")
        expectCode("FORG0006", "avg(('a'))")
    }

    func testDatesBooleansAndDurations() throws {
        XCTAssertEqual(try strings("min((xs:date('2001-01-01'), xs:date('2000-01-01')))"), "2000-01-01")
        XCTAssertEqual(try strings("max((true(), false()))"), "true")
        XCTAssertEqual(try strings("avg((xs:dayTimeDuration('PT1H'), xs:dayTimeDuration('PT3H')))"), "PT2H")
    }

    func testAverage() throws {
        XCTAssertEqual(try strings("avg((1, 2, 3, 4))"), "2.5")
        XCTAssertEqual(try strings("avg(())"), "")
        XCTAssertEqual(try strings("avg((1, xs:untypedAtomic('3')))"), "2")
    }
}
