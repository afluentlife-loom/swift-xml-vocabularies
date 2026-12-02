import XCTest
@testable import XPath
@testable import XDM

/// Parsing, and then evaluating over what was parsed — the first
/// point at which this package does something end to end.
final class XMLLoaderTests: XCTestCase {

    private func strings(_ ir: XPathIR, _ doc: TreeNode) throws -> [String] {
        try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(doc)))
            .map { item in
                switch item {
                case .node(let n): return n.stringValue
                case .atomic(let a): return String(describing: a)
                case .map, .array, .function: return "(function item)"
                case .jnode: return "(jnode)"
                }
            }
    }

    // MARK: - Round trip through a real document

    func testParseThenEvaluate() throws {
        let doc = try XMLLoader.load(string: """
            <doc>
              <chapter id="a"><title>One</title><para>alpha</para><para>beta</para></chapter>
              <chapter id="b"><title>Two</title><para>gamma</para></chapter>
            </doc>
            """, options: .stripWhitespace)

        XCTAssertEqual(try strings(.path([.root, .step(.descendant, .name("para"), [])]), doc),
                       ["alpha", "beta", "gamma"])
        XCTAssertEqual(try strings(.path([.root,
                                          .step(.descendant, .name("chapter"), []),
                                          .step(.attribute, .name("id"), [])]), doc),
                       ["a", "b"])
    }

    // MARK: - The data model's rules, enforced at the event boundary

    func testAdjacentCharacterDataBecomesOneTextNode() throws {
        // XMLParser splits character data at entity boundaries, so
        // this arrives as at least three callbacks. The data model has
        // no adjacent text nodes — it must come back as ONE.
        let doc = try XMLLoader.load(string: "<p>a &amp; b</p>")
        let texts = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .name("p"), []),
                   .step(.child, .kind(.text), [])]),
            XPathEnvironment(contextItem: .node(doc)))

        XCTAssertEqual(texts.count, 1, "character data did not coalesce")
        XCTAssertEqual(try strings(.path([.root, .step(.descendant, .name("p"), [])]), doc),
                       ["a & b"])
    }

    func testCDATAIsTextAndCoalesces() throws {
        let doc = try XMLLoader.load(string: "<p>before<![CDATA[ & inside ]]>after</p>")
        let texts = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .name("p"), []),
                   .step(.child, .kind(.text), [])]),
            XPathEnvironment(contextItem: .node(doc)))
        XCTAssertEqual(texts.count, 1)
        // The CDATA section's content includes its own leading and
        // trailing spaces — CDATA changes how characters are escaped,
        // not which characters there are.
        XCTAssertEqual(try strings(.path([.root, .step(.descendant, .name("p"), [])]), doc),
                       ["before & inside after"])
    }

    func testNamespaceDeclarationsAreNotAttributes() throws {
        // xmlns:* are namespace nodes, not attributes; they must not
        // appear on the attribute axis.
        let doc = try XMLLoader.load(string:
            #"<r xmlns:e="urn:example" id="keep"><e:a/></r>"#)
        let attributes = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .name("r"), []),
                   .step(.attribute, .anyNode, [])]),
            XPathEnvironment(contextItem: .node(doc)))
        XCTAssertEqual(attributes.count, 1, "xmlns leaked onto the attribute axis")
    }

    func testPrefixedElementsCarryTheirNamespace() throws {
        let doc = try XMLLoader.load(string:
            #"<r xmlns:e="urn:example"><e:a>ns</e:a><a>plain</a></r>"#)

        // A qname test matches the namespaced one only.
        XCTAssertEqual(
            try strings(.path([.root,
                               .step(.descendant,
                                     .qname(namespaceURI: "urn:example", localName: "a"),
                                     [])]), doc),
            ["ns"])

        // An unprefixed name test matches the no-namespace one only —
        // the gotcha that trips everyone, and correct.
        XCTAssertEqual(
            try strings(.path([.root, .step(.descendant, .name("a"), [])]), doc),
            ["plain"])
    }

    func testDefaultNamespaceMakesUnprefixedTestsMatchNothing() throws {
        // The classic surprise: with xmlns="…" on the document, a bare
        // name test selects nothing, because it resolves against the
        // default ELEMENT namespace, which this evaluator has none of.
        let doc = try XMLLoader.load(string:
            #"<r xmlns="urn:example"><item>x</item></r>"#)
        XCTAssertEqual(
            try strings(.path([.root, .step(.descendant, .name("item"), [])]), doc),
            [])
        XCTAssertEqual(
            try strings(.path([.root,
                               .step(.descendant,
                                     .qname(namespaceURI: "urn:example", localName: "item"),
                                     [])]), doc),
            ["x"])
    }

    func testUnprefixedAttributesAreInNoNamespace() throws {
        // An unprefixed attribute does NOT inherit the default
        // namespace — an XML rule distinct from the element rule.
        let doc = try XMLLoader.load(string:
            #"<r xmlns="urn:example"><item id="7"/></r>"#)
        XCTAssertEqual(
            try strings(.path([.root,
                               .step(.descendant,
                                     .qname(namespaceURI: "urn:example", localName: "item"),
                                     []),
                               .step(.attribute, .name("id"), [])]), doc),
            ["7"])
    }

    func testCommentsAndProcessingInstructionsArePresent() throws {
        let doc = try XMLLoader.load(string:
            "<r><!-- note --><?target data?><x/></r>", options: .stripWhitespace)
        let comments = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .kind(.comment), [])]),
            XPathEnvironment(contextItem: .node(doc)))
        XCTAssertEqual(comments.count, 1)

        let pis = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .kind(.processingInstruction), [])]),
            XPathEnvironment(contextItem: .node(doc)))
        XCTAssertEqual(pis.count, 1)
    }

    // MARK: - Whitespace policy

    func testWhitespaceIsPreservedByDefault() throws {
        let xml = "<r>\n  <a/>\n</r>"
        let kept = try XMLLoader.load(string: xml)
        let stripped = try XMLLoader.load(string: xml, options: .stripWhitespace)

        let keptText = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .name("r"), []),
                   .step(.child, .kind(.text), [])]),
            XPathEnvironment(contextItem: .node(kept)))
        let strippedText = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .name("r"), []),
                   .step(.child, .kind(.text), [])]),
            XPathEnvironment(contextItem: .node(stripped)))

        XCTAssertEqual(keptText.count, 2, "the data model keeps whitespace text")
        XCTAssertEqual(strippedText.count, 0)
    }

    // MARK: - Failure

    func testMalformedInputRaisesFODC0006() {
        XCTAssertThrowsError(try XMLLoader.load(string: "<r><unclosed></r>")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODC0006)
        }
    }

    func testDocumentOrderIsSealedAcrossTheWholeTree() throws {
        let doc = try XMLLoader.load(string: "<r><a/><b/><c/></r>", options: .stripWhitespace)
        let nodes = try XPathEvaluator.eval(
            .path([.root, .step(.descendant, .wildcard, [])]),
            XPathEnvironment(contextItem: .node(doc)))
        let positions = nodes.compactMap { item -> Int? in
            guard case .node(let n) = item else { return nil }
            return n.documentPosition
        }
        XCTAssertEqual(positions, positions.sorted())
        XCTAssertEqual(Set(positions).count, positions.count, "positions must be distinct")
    }
}
