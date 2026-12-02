import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: what value and general comparisons do with an
/// xs:untypedAtomic operand (XPath 3.1 §3.7.1, §3.7.2) — one rule each,
/// where both had shared compareAtoms' numeric promotion (52 QT3 cases).
final class ComparisonOperandTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
    }

    private func code(_ source: String) -> String? {
        do { _ = try string(source); return nil } catch { return (error as? XDMError)?.code.value }
    }

    func testAValueComparisonReadsUntypedAsAString() {
        XCTAssertEqual(code("xs:untypedAtomic('1') eq 1"), "XPTY0004")
        XCTAssertEqual(try? string("xs:untypedAtomic('a') eq 'a'"), "true")
    }

    func testAGeneralComparisonCastsUntypedToTheOtherType() throws {
        XCTAssertEqual(try string("xs:untypedAtomic('false') = false()"), "true")
        XCTAssertEqual(try string("xs:untypedAtomic('true') > false()"), "true")
        XCTAssertEqual(try string("xs:untypedAtomic('P1999Y10M') = xs:yearMonthDuration('P1999Y10M')"), "true")
        XCTAssertEqual(try string("xs:untypedAtomic('1.0') = 1"), "true")
        XCTAssertEqual(try string("xs:untypedAtomic('0001') < xs:hexBinary('0002')"), "true")
        XCTAssertEqual(code("xs:untypedAtomic('falseERR') = false()"), "FORG0001")
    }
}
