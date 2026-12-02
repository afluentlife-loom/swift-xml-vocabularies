import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: rounding at extreme precisions, decimal mod truncating,
/// subsequence by fn:round, a duration divided past Decimal's range,
/// index-of over untypedAtomic and anyURI, and a general comparison
/// raising its first error in order.
final class NumericEdgeTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testRoundingAtAnExtremePrecision() throws {
        XCTAssertEqual(try string("round-half-to-even(3.567812E+3, 4294967296)"), "3567.812")
        XCTAssertEqual(try string("round-half-to-even(3.567812, 4294967296)"), "3.567812")
        XCTAssertEqual(try string("round-half-to-even(3.567812E+3, -4294967296)"), "0")
        XCTAssertEqual(try string("round-half-to-even(2.5, 0)"), "2")
        XCTAssertEqual(try string("round(1.25, 1)"), "1.3")
    }

    func testDecimalModTruncates() throws {
        XCTAssertEqual(try string("xs:decimal('-999999999999999999') mod xs:decimal('617375191608514839')"), "-382624808391485160")
        XCTAssertEqual(try string("-7.5 mod 2"), "-1.5")
        XCTAssertEqual(try string("7.5 mod -2"), "1.5")
    }

    func testSubsequenceRoundsHalfUp() throws {
        XCTAssertEqual(try string("subsequence((0, 2, 4, 6, 8, 10), 3, 2.5)"), "4 6 8")
        XCTAssertEqual(try string("subsequence((1, 2, 3, 4), 1.5, 1)"), "2")
    }

    func testATinyDurationQuotientIsZero() throws {
        XCTAssertEqual(try string("xs:dayTimeDuration('P15DT11H59M59S') div xs:double('-1.7976931348623157E308')"), "PT0S")
    }

    func testIndexOfComparesUntypedWithAnyURI() throws {
        XCTAssertEqual(try string("index-of(xs:untypedAtomic('example.com/'), xs:anyURI('example.com/'))"), "1")
    }

    func testTheFirstErrorInOrderIsRaised() throws {
        XCTAssertThrowsError(try string("(xs:anyURI('a'), 1, QName('u', 'n')) = (xs:anyURI('b'), 0, QName('u', 'p:n'))")) {
            XCTAssertEqual(($0 as? XDMError)?.code, .XPTY0004)
        }
        XCTAssertEqual(try string("(1, 'x') = 1"), "true")
    }
}
