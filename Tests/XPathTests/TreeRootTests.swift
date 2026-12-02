import XCTest
@testable import XPath
@testable import XDM

/// cl plan-0364 (decision 598): a tree held only through one of its
/// descendants. TreeNode's parent link is weak, so a tree a function built
/// is kept by its run's NodeArena (a node holding its root while the root
/// holds the node would be a strong cycle: measured, every such tree
/// leaked); a run with no host arena makes its own.
final class TreeRootTests: XCTestCase {
    private func eval(_ text: String, _ env: XPathEnvironment = XPathEnvironment()) throws -> XDMSequence {
        try XPathEvaluator.eval(try XPathParser.parse(text), env)
    }

    private func string(_ text: String) throws -> String {
        try eval(text).map(\.stringValue).joined(separator: " ")
    }

    /// The parent of a node inside fn:parse-xml's document, the document
    /// held by nothing else: the engine's `a', not the empty sequence.
    func testABuiltTreeOutlivesThePathIntoIt() throws {
        XCTAssertEqual(try string("count(parse-xml('<a><b/></a>')/a/b/..)"), "1")
        XCTAssertEqual(try string("parse-xml('<a><b/><c/></a>')/a/b/following-sibling::* ! name()"), "c")
        XCTAssertEqual(try string("parse-xml('<a><b/></a>')/a/b/root() instance of document-node()"), "true")
        XCTAssertEqual(try string("json-to-xml('[1]')/*/*/.. ! local-name()"), "array")
        XCTAssertEqual(try string("count(parse-xml-fragment('<a><b/></a>')/a/b/..)"), "1")
    }

    /// In-scope namespaces inherited from an ancestor nothing else holds
    /// (fn-update-xnode-026's and -078's shape).
    func testANodeInheritsFromABuiltTreesAncestors() throws {
        XCTAssertEqual(try string("sort(in-scope-prefixes(parse-xml(\"<a xmlns:p='u'><b/></a>\")/a/b))"), "p xml")
    }

    /// THE LEAK CELL: a tree built in a run, its run and result dropped, is
    /// freed; while the host holds the run's arena a node returned out of the
    /// run keeps its parent.
    func testABuiltTreeIsFreedWithItsRun() throws {
        weak var root: (any XDMNode)?
        var held: (any XDMNode)?
        var env: XPathEnvironment? = XPathEnvironment()
        env!.nodeArena = NodeArena()
        do {
            let result = try eval("let $d := parse-xml('<a><b/></a>') return ($d, $d/a/b)", env!)
            guard case .node(let r) = result[0], case .node(let b) = result[1] else { return XCTFail("two nodes") }
            root = r
            held = b
        }
        XCTAssertNotNil(held?.parent, "the host's arena keeps the root")
        env = nil
        held = nil
        XCTAssertNil(root, "the tree is freed with its run")
    }

    /// cl plan-0366 (decision 610), the README's note: a node a run returned
    /// out of a tree the run built outlives the run with its ancestors when
    /// the host passed — and holds — its own NodeArena; with none, the run's
    /// own arena goes with the run and the node has lost its parent.
    func testAHostKeepsReturnedNodesByHoldingItsOwnArena() throws {
        let query = "parse-xml('<a><b/></a>')/a/b"
        let arena = NodeArena()
        var env = XPathEnvironment()
        env.nodeArena = arena
        var kept: (any XDMNode)?
        do {
            guard case .node(let b) = try eval(query, env).first else { return XCTFail("a node") }
            kept = b
        }
        env = XPathEnvironment()
        XCTAssertEqual(kept?.parent?.nodeName?.localName, "a", "held by the host's arena")
        withExtendedLifetime(arena) {}

        var lost: (any XDMNode)?
        do {
            guard case .node(let b) = try eval(query).first else { return XCTFail("a node") }
            lost = b
        }
        XCTAssertNotNil(lost)
        XCTAssertNil(lost?.parent, "the run's own arena went with the run")
    }
}
