import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: the built-in fn: rows' arguments go through the
/// function conversion rules of their emitted signatures, where they were
/// only atomized — compare(123, 456) answered -1 (17 QT3 cases).
final class BuiltinArgumentTypeTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testAWrongTypedArgumentIsXPTY0004() {
        for source in ["compare(123, 456)", "upper-case(1)", "string-length(('one', 'two'))",
                       "matches('input', ())", "translate('arg', (), 'x')", "string-join('a', ())"] {
            XCTAssertThrowsError(try string(source), source) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPTY0004, source)
            }
        }
    }

    func testConversionStillPromotesAndCoerces() throws {
        XCTAssertEqual(try string("abs(xs:untypedAtomic('-2'))"), "2")
        XCTAssertEqual(try string("string-length(xs:anyURI('abc'))"), "3")
        XCTAssertEqual(try string("sum(for-each(('ab', 'c'), string-to-codepoints#1))"), "294")
        XCTAssertEqual(try string("count(data(parse-xml('<a>1</a>')))"), "1")
    }
}
