import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: an explicitly empty argument is not "use the context
/// item", and position(), last() and generate-id() need a focus (13
/// QT3 cases).
final class FocusAndEmptyArgumentTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
    }

    func testAnExplicitlyEmptyArgument() throws {
        XCTAssertEqual(try string("name(()) eq ''"), "true")
        XCTAssertEqual(try string("local-name(()) eq ''"), "true")
        XCTAssertEqual(try string("namespace-uri(()) eq ''"), "true")
        XCTAssertEqual(try string("count(root(()))"), "0")
    }

    func testNoFocusIsXPDY0002() {
        for source in ["last()", "position()", "generate-id()", "name()"] {
            XCTAssertThrowsError(try string(source), source) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPDY0002, source)
            }
        }
    }
}
