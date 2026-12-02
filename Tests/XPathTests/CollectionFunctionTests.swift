import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: fn:collection and fn:uri-collection over the host's
/// collections, declared and not implemented until then (41 QT3 cases).
final class CollectionFunctionTests: XCTestCase {

    private func environment() throws -> XPathEnvironment {
        var env = XPathEnvironment()
        env.staticBaseURI = "http://example.com/base/"
        let a = try XMLLoader.load(string: "<a/>"), b = try XMLLoader.load(string: "<b/>")
        a.documentURI = "http://example.com/a.xml"
        b.documentURI = "http://example.com/b.xml"
        env.collections = ["": [.node(a)], "http://example.com/base/c": [.node(a), .node(b)]]
        return env
    }

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), try environment())
            .map(\.stringValue).joined(separator: " ")
    }

    func testCollectionsByURIAndTheDefault() throws {
        XCTAssertEqual(try string("count(collection())"), "1")
        XCTAssertEqual(try string("count(collection(()))"), "1")
        XCTAssertEqual(try string("collection('c')/*/name()"), "a b")
        XCTAssertEqual(try string("uri-collection('http://example.com/base/c')"),
                       "http://example.com/a.xml http://example.com/b.xml")
        XCTAssertThrowsError(try string("collection('nonexistent')")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODC0002)
        }
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("collection()"), XPathEnvironment())) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODC0002)
        }
    }
}
