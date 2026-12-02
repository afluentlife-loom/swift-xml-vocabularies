import XCTest
@testable import XPath
@testable import XDM

/// `element(NAME)` and `attribute(NAME)` in a SEQUENCE TYPE — the name
/// is part of the test (XPath 3.1 §2.5.5.3).
///
/// Until 2026-09-14 the sequence-type parser skipped the parenthesised
/// content with a depth counter and returned the bare kind, so the
/// name was parsed and discarded: `instance of element(zzz)` was true
/// for every element, and `as="element(foo)"` rejected nothing. Four
/// W3C cases named it — si-try-003/009 and sx-instance-of-003/009,
/// where a `treat as element(BOOKLIST)*` is supposed to FAIL and be
/// caught — but the silent hole under every declared `as` was the
/// larger half.
///
/// Note this is the SEQUENCE TYPE parser. Named kind tests on a PATH
/// STEP (`child::element(a)`) went through a different branch and were
/// already right; the two are tested together below so the pair cannot
/// drift apart again.
final class NamedKindTestTests: XCTestCase {

    static let xml = "<a xmlns:p='urn:p'><b/><c/><p:b/><d x='1'/></a>"

    /// NOTE THE EXPLICIT NAMESPACES. A prefix in an XPath expression
    /// resolves against the STATIC context, never against the instance
    /// document — declaring `xmlns:p` on the input does not make `p:`
    /// usable in a path. My first draft of this file omitted them and
    /// got XPST0081, correctly, for a context the parser had not been
    /// given.
    private func eval(_ source: String, _ document: String? = nil) throws -> String {
        let tree = try XMLLoader.load(string: document ?? Self.xml)
        let env = XPathEnvironment(contextItem: .node(tree))
        let ir = try XPathParser.parse(source, namespaces: ["p": "urn:p"])
        return try XPathEvaluator.eval(ir, env).map(\.stringValue).joined(separator: " ")
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value ?? (error as? ParseDiagnostic)?.code.value
    }

    // MARK: - [LB] the name is now part of the test

    func testInstanceOfRejectsAWrongName() throws {
        XCTAssertEqual(try eval("/a instance of element(a)"), "true")
        XCTAssertEqual(try eval("/a instance of element(zzz)"), "false")
        XCTAssertEqual(try eval("/a/b instance of element(c)"), "false")
        XCTAssertEqual(try eval("/a/b instance of element(b)"), "true")
    }

    func testAttributeNameLikewise() throws {
        XCTAssertEqual(try eval("/a/d/@x instance of attribute(x)"), "true")
        XCTAssertEqual(try eval("/a/d/@x instance of attribute(zzz)"), "false")
    }

    func testTreatAsFailsOnAWrongName() {
        // THE SUITE'S SHAPE. `treat as` raises XPDY0050 when the value
        // does not match, and si-try wraps exactly this in an
        // xsl:try/xsl:catch expecting "caught".
        XCTAssertThrowsError(try eval("(/a/b, /a/c) treat as element(b)*")) { error in
            XCTAssertEqual(code(error), "XPDY0050", "\(error)")
        }
    }

    func testTreatAsSucceedsWhenEveryNameMatches() throws {
        XCTAssertEqual(try eval("count((/a/b, /a/p:b) treat as element()*)"), "2")
        XCTAssertEqual(try eval("count(/a/b treat as element(b))"), "1")
    }

    // MARK: - [C] names are EXPANDED, not lexical

    func testPrefixedNameComparesByNamespace() throws {
        // `p:b` and `b` are different elements; the test must not
        // compare local names alone.
        XCTAssertEqual(try eval("/a/p:b instance of element(p:b)"), "true")
        XCTAssertEqual(try eval("/a/p:b instance of element(b)"), "false")
        XCTAssertEqual(try eval("/a/b instance of element(p:b)"), "false")
    }

    func testURIQualifiedNameIsTheSameTest() throws {
        // Two spellings of one name, again.
        XCTAssertEqual(try eval("/a/p:b instance of element(Q{urn:p}b)"), "true")
        XCTAssertEqual(try eval("/a/b instance of element(Q{urn:p}b)"), "false")
    }

    func testUnprefixedKindTestNameIsInNoNamespace() throws {
        // §2.5.5.3: a kind test's name does NOT take the default
        // element namespace, which is the opposite of what "it names an
        // element" suggests.
        let d = "<a xmlns='urn:d'><b/></a>"
        XCTAssertEqual(try eval("/* instance of element(a)", d), "false")
        XCTAssertEqual(try eval("/* instance of element(Q{urn:d}a)", d), "true")
    }

    // MARK: - [C] what must NOT have changed

    func testWildcardAndBareKindsStillAdmitAnything() throws {
        XCTAssertEqual(try eval("/a/b instance of element()"), "true")
        XCTAssertEqual(try eval("/a/b instance of element(*)"), "true")
        XCTAssertEqual(try eval("/a/b instance of node()"), "true")
        XCTAssertEqual(try eval("/a/b instance of item()"), "true")
    }

    func testNodeKindStillDiscriminates() throws {
        XCTAssertEqual(try eval("/a/d/@x instance of element(x)"), "false")
        XCTAssertEqual(try eval("/a/b instance of attribute(b)"), "false")
        XCTAssertEqual(try eval("/a instance of text()"), "false")
    }

    func testNamedKindTestOnAPathStep() throws {
        // [LB], NOT the [C] I wrote it as. I assumed the step parser
        // was already right and added this to keep the two spellings
        // together; it answered 4 and 4 for a document with four
        // element children, because that branch skipped the name too.
        // The assumption was the thing worth testing.
        XCTAssertEqual(try eval("count(/a/child::element(b))"), "1")
        XCTAssertEqual(try eval("count(/a/child::element(zzz))"), "0")
    }

    func testOccurrenceIndicatorsStillApply() throws {
        XCTAssertEqual(try eval("(/a/b, /a/c) instance of element()*"), "true")
        XCTAssertEqual(try eval("(/a/b, /a/c) instance of element(b)*"), "false")
        XCTAssertEqual(try eval("() instance of element(b)?"), "true")
        XCTAssertEqual(try eval("/a/b instance of element(b)+"), "true")
    }

    // MARK: - the kind tests the table lacked until 2026-10-19

    /// `namespace-node()` in both doors, and `schema-element(N)` /
    /// `schema-attribute(N)` as the named element / attribute test (no
    /// schema types to check). Each was XPST0003 at its `(`.
    func testNamespaceNodeAndSchemaKindTests() throws {
        XCTAssertEqual(try eval("count(/a/namespace::namespace-node()) ge 2"), "true")
        XCTAssertEqual(try eval("/a/namespace::p instance of namespace-node()"), "true")
        XCTAssertEqual(try eval("/a instance of namespace-node()"), "false")
        XCTAssertEqual(try eval("/a/p:b instance of schema-element(p:b)"), "true")
        XCTAssertEqual(try eval("/a/b instance of schema-element(p:b)"), "false")
        XCTAssertEqual(try eval("/a/d/@x instance of schema-attribute(x)"), "true")
        XCTAssertEqual(try eval("count(/a/schema-element(p:b))"), "1")
    }

    /// `element(N, T)` with T outside the xs: built-ins is XPST0008: no
    /// schema is imported, so no such type is in scope (XPath 3.1
    /// §2.5.5.3). context-item-903 wants it on xsl:context-item/@as. An
    /// xs: type is still accepted unchecked.
    func testAnElementTestsUnknownTypeIsXPST0008() throws {
        XCTAssertThrowsError(try eval("/a/b instance of element(b, p:percentage)")) {
            XCTAssertEqual(code($0), "XPST0008", "\($0)")
        }
        XCTAssertThrowsError(try eval("/a/d/@x instance of attribute(*, Q{urn:q}t)")) {
            XCTAssertEqual(code($0), "XPST0008", "\($0)")
        }
        XCTAssertEqual(try eval("/a/b instance of element(b, Q{http://www.w3.org/2001/XMLSchema}anyType)"),
                       "true")
    }
}
