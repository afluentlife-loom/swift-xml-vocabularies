import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: the built-in union types xs:numeric and xs:error (XPath
/// 3.1 §2.5.4.2), which this engine refused as unknown types (XPST0051)
/// and whose constructors it lacked (51 QT3 cases).
final class UnionTypeTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    private func code(_ source: String) -> String? {
        do { _ = try string(source); return nil } catch { return (error as? XDMError)?.code.value }
    }

    func testNumericHoldsTheNumericTypes() throws {
        XCTAssertEqual(try string("(3, 3.1, 3e0, xs:float(3), xs:short(3)) ! (. instance of xs:numeric)"),
                       "true true true true true")
        XCTAssertEqual(try string("'3' instance of xs:numeric"), "false")
        XCTAssertEqual(try string("xs:numeric('12') instance of xs:double"), "true")
        XCTAssertEqual(try string("xs:short(256) cast as xs:numeric instance of xs:short"), "true")
        XCTAssertEqual(try string("'12.5.7' castable as xs:numeric"), "false")
    }

    func testErrorHoldsNothing() throws {
        XCTAssertEqual(try string("1 castable as xs:error"), "false")
        XCTAssertEqual(try string("() castable as xs:error?"), "true")
        XCTAssertEqual(code("xs:error(1)"), "FORG0001")
        XCTAssertEqual(try string("count(xs:error(()))"), "0")
        XCTAssertEqual(code("1 treat as xs:error"), "XPDY0050")
        XCTAssertEqual(try string("xs:error#1 instance of function(xs:anyAtomicType?) as empty-sequence()"), "true")
    }
}
