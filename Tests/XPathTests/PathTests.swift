import XCTest
@testable import XPath
@testable import XDM

/// Paths, axes, predicates, node comparisons and set operators over
/// the first concrete tree.
final class PathTests: XCTestCase {

    /// <doc>
    ///   <chapter id="a"><title>One</title><para>alpha</para><para>beta</para></chapter>
    ///   <chapter id="b"><title>Two</title><para>gamma</para></chapter>
    /// </doc>
    private func makeDocument() -> TreeNode {
        TreeNode.document(
            TreeNode.element("doc", children: [
                TreeNode.element("chapter", attributes: ["id": "a"], children: [
                    TreeNode.element("title", children: [.text("One")]),
                    TreeNode.element("para", children: [.text("alpha")]),
                    TreeNode.element("para", children: [.text("beta")]),
                ]),
                TreeNode.element("chapter", attributes: ["id": "b"], children: [
                    TreeNode.element("title", children: [.text("Two")]),
                    TreeNode.element("para", children: [.text("gamma")]),
                ]),
            ])
        )
    }

    private func env(_ doc: TreeNode) -> XPathEnvironment {
        XPathEnvironment(contextItem: .node(doc))
    }

    private func strings(_ ir: XPathIR, _ doc: TreeNode) throws -> [String] {
        try XPathEvaluator.eval(ir, env(doc)).map { item in
            switch item {
            case .node(let n): return n.stringValue
            case .atomic(let a): return String(describing: a)
            case .map, .array, .function: return "(function item)"
            case .jnode: return "(jnode)"
            }
        }
    }

    private func step(_ axis: Axis, _ name: String,
                      _ predicates: [XPathIR] = []) -> XPathIR {
        .step(axis, .name(name), predicates)
    }

    // MARK: - Basic navigation

    func testChildAxis() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root, step(.child, "doc"), step(.child, "chapter")])
        XCTAssertEqual(try strings(ir, doc).count, 2)
    }

    func testDescendantReachesThrough() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root, .step(.descendant, .name("para"), [])])
        XCTAssertEqual(try strings(ir, doc), ["alpha", "beta", "gamma"])
    }

    func testResultsAreInDocumentOrder() throws {
        // Two chapters each contribute paras; the step must interleave
        // them by document position, not concatenate per origin.
        let doc = makeDocument()
        let ir: XPathIR = .path([.root,
                                 .step(.descendant, .name("chapter"), []),
                                 step(.child, "para")])
        XCTAssertEqual(try strings(ir, doc), ["alpha", "beta", "gamma"])
    }

    func testAttributeAxis() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root,
                                 .step(.descendant, .name("chapter"), []),
                                 .step(.attribute, .name("id"), [])])
        XCTAssertEqual(try strings(ir, doc), ["a", "b"])
    }

    func testAttributesAreNotChildren() throws {
        // The data model's asymmetry: an attribute has a parent, but
        // that parent does not list it among its children.
        let doc = makeDocument()
        let ir: XPathIR = .path([.root,
                                 .step(.descendant, .name("chapter"), []),
                                 .step(.child, .anyNode, [])])
        // title + 3 paras across both chapters — no attributes.
        XCTAssertEqual(try strings(ir, doc), ["One", "alpha", "beta", "Two", "gamma"])
    }

    func testKindTestSelectsText() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root,
                                 .step(.descendant, .name("title"), []),
                                 .step(.child, .kind(.text), [])])
        XCTAssertEqual(try strings(ir, doc), ["One", "Two"])
    }

    // MARK: - Predicates

    func testPositionalPredicate() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root,
                                 .step(.descendant, .name("chapter"), []),
                                 step(.child, "para", [.integer(1)])])
        XCTAssertEqual(try strings(ir, doc), ["alpha", "gamma"])
    }

    func testBooleanPredicate() throws {
        let doc = makeDocument()
        // chapter[@id eq "b"]
        let ir: XPathIR = .path([
            .root,
            .step(.descendant, .name("chapter"),
                  [.valueEqual(.path([.step(.attribute, .name("id"), [])]),
                               .literal("b"))]),
            step(.child, "para"),
        ])
        XCTAssertEqual(try strings(ir, doc), ["gamma"])
    }

    func testReverseAxisPredicateCountsFromTheOrigin() throws {
        // preceding-sibling::para[1] is the NEAREST preceding para,
        // not the first in document order. This is the ordering rule
        // that is easy to implement backwards.
        let doc = makeDocument()
        let ir: XPathIR = .path([
            .root,
            .step(.descendant, .name("para"), [.integer(2)]),   // "beta"
            .step(.precedingSibling, .name("para"), [.integer(1)]),
        ])
        XCTAssertEqual(try strings(ir, doc), ["alpha"])
    }

    // MARK: - Axes that need document order

    func testFollowingExcludesDescendants() throws {
        let doc = makeDocument()
        let firstChapter: XPathIR = .path([.root,
                                           .step(.descendant, .name("chapter"), []),
                                           .filter(.contextItem, [])])
        _ = firstChapter
        // following::para from the first chapter's title reaches every
        // later para, including the one in the second chapter.
        let ir: XPathIR = .path([
            .root,
            .step(.descendant, .name("title"), [.integer(1)]),
            .step(.following, .name("para"), []),
        ])
        XCTAssertEqual(try strings(ir, doc), ["alpha", "beta", "gamma"])
    }

    /// XPath 3.1 §3.3.2.1: following and preceding contain "descendants of
    /// the root of the tree", and an attribute is not a descendant. The
    /// walk both axes filter used to include every attribute (sequence-0125:
    /// a parentless <aaa>'s following:: reached its own child's @att-a).
    func testFollowingAndPrecedingHoldNoAttributes() throws {
        let doc = makeDocument()
        func count(_ expression: String) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse(expression), env(doc))
                .map(\.stringValue).joined()
        }
        // para, text, para, text, chapter, title, text, para, text
        XCTAssertEqual(try count("count(//title[1]/following::node())"), "9")
        XCTAssertEqual(try count("count(//title[1]/following::node()[. instance of attribute()])"), "0")
        XCTAssertEqual(try count("count(//para[3]/preceding::node()[. instance of attribute()])"), "0")
        // from an attribute, what follows its element's start is still there
        XCTAssertEqual(try count("count(/doc/chapter[1]/@id/following::para)"), "3")
    }

    func testAncestorAxis() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([
            .root,
            .step(.descendant, .name("para"), [.integer(3)]),   // "gamma"
            .step(.ancestor, .name("chapter"), []),
            .step(.attribute, .name("id"), []),
        ])
        XCTAssertEqual(try strings(ir, doc), ["b"])
    }

    // MARK: - Node comparisons

    func testNodeIdentityIsIdentityNotValue() throws {
        let doc = makeDocument()
        // The two <title> elements have different content, but the
        // point here is that `is` compares which node, so a node is
        // always itself.
        let firstTitle: XPathIR = .path([.root, .step(.descendant, .name("title"), [.integer(1)])])
        let secondTitle: XPathIR = .path([.root, .step(.descendant, .name("title"), [.integer(2)])])

        XCTAssertEqual(try strings(.nodeIs(firstTitle, firstTitle), doc), ["boolean(true)"])
        XCTAssertEqual(try strings(.nodeIs(firstTitle, secondTitle), doc), ["boolean(false)"])
    }

    func testPrecedesAndFollows() throws {
        let doc = makeDocument()
        let first: XPathIR = .path([.root, .step(.descendant, .name("para"), [.integer(1)])])
        let last: XPathIR = .path([.root, .step(.descendant, .name("para"), [.integer(3)])])
        XCTAssertEqual(try strings(.nodePrecedes(first, last), doc), ["boolean(true)"])
        XCTAssertEqual(try strings(.nodeFollows(first, last), doc), ["boolean(false)"])
    }

    func testNodeComparisonWithEmptyIsEmpty() throws {
        let doc = makeDocument()
        let none: XPathIR = .path([.root, .step(.descendant, .name("nothing"), [])])
        let some: XPathIR = .path([.root, .step(.descendant, .name("para"), [.integer(1)])])
        XCTAssertTrue(try XPathEvaluator.eval(.nodeIs(none, some), env(doc)).isEmpty)
    }

    // MARK: - Set operators

    func testUnionIsDocumentOrderedAndDeduplicated() throws {
        let doc = makeDocument()
        let titles: XPathIR = .path([.root, .step(.descendant, .name("title"), [])])
        let paras: XPathIR = .path([.root, .step(.descendant, .name("para"), [])])
        XCTAssertEqual(try strings(.union(titles, paras), doc),
                       ["One", "alpha", "beta", "Two", "gamma"])
        // Union with itself deduplicates by identity.
        XCTAssertEqual(try strings(.union(titles, titles), doc), ["One", "Two"])
    }

    func testIntersectAndExcept() throws {
        let doc = makeDocument()
        let allInFirst: XPathIR = .path([
            .root,
            .step(.descendant, .name("chapter"), [.integer(1)]),
            .step(.descendant, .anyNode, []),
        ])
        let paras: XPathIR = .path([.root, .step(.descendant, .name("para"), [])])

        XCTAssertEqual(try strings(.intersect(paras, allInFirst), doc), ["alpha", "beta"])
        XCTAssertEqual(try strings(.except(paras, allInFirst), doc), ["gamma"])
    }

    // MARK: - String value

    func testElementStringValueConcatenatesDescendantText() throws {
        let doc = makeDocument()
        let ir: XPathIR = .path([.root, .step(.descendant, .name("chapter"), [.integer(1)])])
        XCTAssertEqual(try strings(ir, doc), ["Onealphabeta"])
    }
}
