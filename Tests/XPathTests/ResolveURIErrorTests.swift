import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: fn:resolve-uri's FORG0002 (F&O 3.1 §6.1).
final class ResolveURIErrorTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
    }

    func testInvalidReferencesAndBasesAreFORG0002() {
        for source in ["resolve-uri(':', 'http://www.example.com/')", "resolve-uri('examples', 'http:%%')",
                       "resolve-uri('a.html', 'b.html')", "resolve-uri('b.html', 'http://www.example.com/a.html#f')",
                       "resolve-uri('../../', '../../')"] {
            XCTAssertThrowsError(try string(source), source) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FORG0002, source)
            }
        }
    }

    func testValidOnesResolve() throws {
        XCTAssertEqual(try string("resolve-uri('b.html', 'http://www.example.com/a/a.html')"), "http://www.example.com/a/b.html")
        XCTAssertEqual(try string("resolve-uri('http://x.org/', 'not a base')"), "http://x.org/")
    }
}
