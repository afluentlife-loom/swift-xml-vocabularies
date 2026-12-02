import XCTest
@testable import XPath
@testable import XDM

/// The XPath namespace axis (XPath 3.1 §3.3.2.1).
///
/// Deprecated as of XPath 2.0 and implementation-defined outside 1.0
/// compatibility mode — an engine that declines it must raise
/// err:XPST0010 rather than parse it and quietly return nothing. THIS
/// ENGINE SUPPORTS IT, for the reason the spec itself gives: "required
/// in some languages that use XPath, including XSLT". Concretely, 180
/// XSLT30TS stylesheets refuse to compile without it — they became
/// visible only when the EQName fix let them past their function
/// declarations.
///
/// Every expectation below was measured against the CL oracle before
/// the code was written, not derived from my reading of the spec.
final class NamespaceAxisTests: XCTestCase {

    private func eval(_ expression: String, _ xml: String) throws -> String {
        let tree = try XMLLoader.load(string: xml)
        let env = XPathEnvironment(contextItem: .node(tree))
        return try XPathEvaluator.eval(try XPathParser.parse(expression), env)
            .map(\.stringValue).joined(separator: "|")
    }

    private func count(_ expression: String, _ xml: String) throws -> Int {
        let tree = try XMLLoader.load(string: xml)
        let env = XPathEnvironment(contextItem: .node(tree))
        return try XPathEvaluator.eval(try XPathParser.parse(expression), env).count
    }

    /// NOTE THE `*` IN EVERY PATH BELOW. This document declares a
    /// DEFAULT namespace, so `r` is in `urn:d` and an unprefixed name
    /// test — which resolves against the default ELEMENT namespace,
    /// absent here — matches nothing. `/r/...` silently selects the
    /// empty sequence and every cell reads 0, which is what the first
    /// run of this file did ([[feedback_uniform_probe_answer_is_harness]]:
    /// a uniform answer is evidence about the PROBE).
    ///
    /// The CL oracle answers these paths with `/r`, because it matches
    /// a bare name test against any namespace — its documented
    /// leniency, re-confirmed here. The measured EXPECTATIONS are
    /// unaffected (which prefixes are in scope does not depend on how
    /// the element was selected); only the selector had to change.
    static let doc = "<r xmlns:a='urn:a' xmlns='urn:d'><c xmlns:b='urn:b'/></r>"

    // MARK: - the axis itself

    func testTheAxisParsesAtAll() throws {
        // [LB]: `namespace::` was not in the parser's axis table, so
        // this was XPST0003 "expected )" — the refusal that 180 suite
        // stylesheets hit, one per file, killing every case in it.
        XCTAssertEqual(try count("/*/namespace::*", Self.doc), 3)
    }

    func testPrefixesAndURIs() throws {
        // Name = prefix, string value = URI. The default namespace's
        // prefix is the zero-length string, which is why the first
        // entry below is empty.
        XCTAssertEqual(try eval("/*/namespace::* ! name()", Self.doc), "|a|xml")
        XCTAssertEqual(try eval("/*/namespace::* ! string()", Self.doc),
                       "urn:d|urn:a|\(Namespaces.xml)")
    }

    func testBindingsAreInherited() throws {
        // `c` declares only `b` and has four: its own, the two from
        // `r`, and `xml`.
        XCTAssertEqual(try eval("/*/*/namespace::* ! name()", Self.doc), "|a|b|xml")
        XCTAssertEqual(try eval("/*/*/namespace::* ! string()", Self.doc),
                       "urn:d|urn:a|urn:b|\(Namespaces.xml)")
    }

    func testXMLIsAlwaysInScope() throws {
        // Never declared, never declarable, always there (XML Names §3).
        XCTAssertEqual(try eval("/*/namespace::* ! name()", "<r/>"), "xml")
    }

    func testUndeclaredDefaultNamespaceMakesNoNode() throws {
        // `xmlns=""` UNDECLARES; it does not bind the default prefix to
        // nothing. So `c` here is back to just `xml` — measured on the
        // oracle, and the arm that filters an empty URI exists for
        // exactly this cell.
        XCTAssertEqual(try eval("/*/*/namespace::* ! name()",
                                "<r xmlns='urn:d'><c xmlns=''/></r>"), "xml")
    }

    func testNameTestSelectsOnePrefix() throws {
        // A namespace node's name is in NO namespace, so an unprefixed
        // name test is the right shape for it.
        XCTAssertEqual(try eval("/*/namespace::a ! string()", Self.doc), "urn:a")
        XCTAssertEqual(try count("/*/namespace::nope", Self.doc), 0)
    }

    // MARK: - the axis is empty off an element

    func testEmptyOnNonElements() throws {
        XCTAssertEqual(try count("/namespace::*", Self.doc), 0)
        XCTAssertEqual(try count("/*/@*/namespace::*",
                                 "<r x='1' xmlns:a='urn:a'/>"), 0)
        XCTAssertEqual(try count("/*/text()/namespace::*",
                                 "<r xmlns:a='urn:a'>t</r>"), 0)
    }

    // MARK: - the node's own accessors

    func testAccessorsOnANamespaceNode() throws {
        // local-name is the prefix; namespace-uri is EMPTY — the node
        // is *about* a namespace, it is not *in* one.
        XCTAssertEqual(try eval("local-name(/*/namespace::a)", Self.doc), "a")
        XCTAssertEqual(try eval("namespace-uri(/*/namespace::a)", Self.doc), "")
        XCTAssertEqual(try eval("string(/*/namespace::a)", Self.doc), "urn:a")
        XCTAssertEqual(try eval("name(/*/namespace::a/parent::*)", Self.doc), "r")
    }

    func testNodeKindTests() throws {
        XCTAssertEqual(try count("/*/namespace::node()", Self.doc), 3)
        // `*` is the principal kind of the axis, which for this axis is
        // `namespace` — not `element`.
        XCTAssertEqual(try count("/*/namespace::*", Self.doc), 3)
    }

    // MARK: - identity, which is why the nodes are cached

    func testNamespaceNodesHaveIdentity() throws {
        // TWO EVALUATIONS OF ONE PATH ARE ONE NODE. XDM gives namespace
        // nodes identity, so `is` is true and a union of a path with
        // itself is one node — which only holds because TreeNode
        // caches them.
        //
        // ▶ THE CL ORACLE DISAGREES: it synthesises a fresh node per
        // step, answering false and 2 (measured 2026-09-14). This side
        // follows the REC and the divergence is filed, not copied —
        // the same call made for fn:dateTime's FORG0008 and
        // fn:resolve-QName's FONS0004 in the XPST0017 arc.
        XCTAssertEqual(try eval("/*/namespace::a is /*/namespace::a", Self.doc), "true")
        XCTAssertEqual(try count("/*/namespace::a | /*/namespace::a", Self.doc), 1)
    }

    func testDistinctElementsHaveDistinctNamespaceNodes() throws {
        // The same PREFIX on two elements is two nodes: a namespace
        // node belongs to its element. `//namespace::*` is r's three
        // plus c's four.
        XCTAssertEqual(try count("//namespace::*", Self.doc), 7)
        XCTAssertEqual(try eval("/*/namespace::a is /*/*/namespace::a", Self.doc), "false")
    }
}
