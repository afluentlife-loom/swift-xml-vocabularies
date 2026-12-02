import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// fn:snapshot (XSLT 3.0 §18.4): a deep copy of the node under copies of
/// its ancestors — their names, attributes and namespaces, and no children
/// but the one on the path (plan-0028 S3).
final class SnapshotTests: XCTestCase {

    private let arena = NodeArena()

    private func eval(_ expression: String) throws -> String {
        let document = try XMLLoader.load(string:
            "<a xmlns:p='urn:p' x='1'><b y='2'><c/></b><d/></a>")
        var env = XPathEnvironment(contextItem: .node(document))
        env.nodeArena = arena
        let value = try XPathEvaluator.eval(try XPathParser.parse(expression), env)
        return value.map(\.stringValue).joined(separator: " ")
    }

    func testTheAncestorsAreCopiedWithNoOtherChildren() throws {
        XCTAssertEqual(try eval("count(snapshot(/a/b)/../*)"), "1")
        XCTAssertEqual(try eval("name(snapshot(/a/b)/..)"), "a")
        XCTAssertEqual(try eval("string(snapshot(/a/b)/../@x)"), "1")
        XCTAssertEqual(try eval("snapshot(/a/b)/c => count()"), "1")
        XCTAssertEqual(try eval("snapshot(/a/b)/root() instance of document-node()"), "true")
        XCTAssertEqual(try eval("in-scope-prefixes(snapshot(/a/b)/..) = 'p'"), "true")
    }

    func testANewTreeEachTime() throws {
        XCTAssertEqual(try eval("snapshot(/a/b) is /a/b"), "false")
        XCTAssertEqual(try eval("snapshot(/a/b) is snapshot(/a/b)"), "false")
    }

    func testAnAttributeIsItsCopiedParentsAttribute() throws {
        XCTAssertEqual(try eval("name(snapshot(/a/b/@y)/..)"), "b")
        XCTAssertEqual(try eval("count(snapshot(/a/b/@y)/../*)"), "0")
        XCTAssertEqual(try eval("name(snapshot(/a/b/@y)/../..)"), "a")
    }

    func testAnAtomicValueIsReturnedUnchanged() throws {
        XCTAssertEqual(try eval("snapshot((1, 'x'))"), "1 x")
    }
}
