import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:function` — stylesheet-defined functions.
final class StylesheetFunctionTests: XCTestCase {

    private func run(_ body: String, on xml: String = "<d><i>1</i><i>2</i></d>") throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:my="urn:my" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    func testAFunctionIsCalledFromAnExpression() throws {
        XCTAssertEqual(try run("""
          <xsl:function name="my:double"><xsl:param name="n"/>
            <xsl:value-of select="$n * 2"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:double(21)"/></xsl:template>
        """), "42")
    }

    func testAFunctionMayRecurse() throws {
        // And its result must be USABLE AS A NUMBER. A text-only body
        // returns a document node, which atomizes to untypedAtomic and
        // converts; returning xs:string instead — the first draft —
        // made `$n * my:fact($n - 1)` XPTY0004, since XPath 2.0 stopped
        // converting strings to numbers implicitly.
        XCTAssertEqual(try run("""
          <xsl:function name="my:fact"><xsl:param name="n"/>
            <xsl:choose><xsl:when test="$n &lt;= 1">1</xsl:when>
              <xsl:otherwise><xsl:value-of select="$n * my:fact($n - 1)"/></xsl:otherwise>
            </xsl:choose></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:fact(5)"/></xsl:template>
        """), "120")
    }

    func testFunctionsAreDistinguishedByArity() throws {
        XCTAssertEqual(try run("""
          <xsl:function name="my:f"><xsl:param name="a"/>one</xsl:function>
          <xsl:function name="my:f"><xsl:param name="a"/><xsl:param name="b"/>two</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/>/<xsl:value-of
            select="my:f(1,2)"/></xsl:template>
        """), "one/two")
    }

    func testAFunctionSeesGlobalsButNotTheCallSite() throws {
        // Globals yes — a function is not lexically inside its caller,
        // so local variables and the context node are not visible.
        XCTAssertEqual(try run("""
          <xsl:variable name="g" select="10"/>
          <xsl:function name="my:g"><xsl:param name="n"/>
            <xsl:value-of select="$n + $g"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:g(5)"/></xsl:template>
        """), "15")
    }

    func testAFunctionMayReturnNodes() throws {
        // CORRECTED 2026-09-14. This asserted `count(my:items(/)//i) = 2`,
        // which held only because xsl:function returned ONE DOCUMENT NODE
        // wrapping its body: `//i` then found both copies inside it. XSLT
        // 3.0 §10.3 returns the sequence itself — here two parentless `i`
        // elements — and `$x//i` is `$x/descendant-or-self::node()/child::i`,
        // which never includes `$x`, so the old expression is 0.
        //
        // NOT decided by my reading alone: Saxon HE 13.0 answers 0 for the
        // old expression and 2 for the one below, on the same stylesheet.
        // The CL oracle still answers 2 — it wraps element-only function
        // bodies too — and that divergence is filed, not copied.
        //
        // The test's INTENT was that a function may return nodes, so it now
        // asserts that directly: two items, and both are `i` elements.
        let items = """
          <xsl:function name="my:items"><xsl:param name="d"/>
            <xsl:copy-of select="$d//i"/></xsl:function>
        """
        XCTAssertEqual(try run(items + """
          <xsl:template match="/"><xsl:value-of select="count(my:items(/))"/></xsl:template>
        """), "2")
        XCTAssertEqual(try run(items + """
          <xsl:template match="/"><xsl:value-of select="every $n in my:items(/) satisfies $n instance of element(i)"/></xsl:template>
        """), "true")
    }

    func testAnUndeclaredFunctionIsStillXPST0017() throws {
        // With the URI it resolved to, so the message names the
        // function the author meant.
        //
        // Still XPST0017, and now from the COMPILER rather than from
        // the transform: the declaration pre-pass runs before any
        // expression is parsed, so a call to a function no module
        // declares fails where it is written. It arrives as a
        // ParseDiagnostic because the XPath parser is what refused it.
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:value-of select="my:nope(1)"/></xsl:template>
        """)) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0017")
            XCTAssertEqual(Transformer.errorCodeQName(error), "err:XPST0017",
                           "the code must survive the transformer's error channel, "
                           + "or xsl:catch and the W3C harness read err:XTDE0000")
        }
    }

    func testAFunctionNameMustBeInANamespace() throws {
        // XTSE0740: an unprefixed name would sit where fn: lives.
        XCTAssertThrowsError(try run("""
          <xsl:function name="plain"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """))
    }

    func testAPrefixedFunctionNameResolvesThroughTheStylesheet() throws {
        // The parser resolved name-test prefixes through the static
        // context but not FUNCTION prefixes — so `my:double` kept "my"
        // as its namespace URI and every call reported "no function
        // my:double in scope", with the prefix in the message as the
        // tell.
        //
        // What this asserted then was that the NAME came out right.
        // There is no name in the IR any more: a call is resolved when
        // it is parsed, so the same expression against a space that
        // does not declare `my:f` is XPST0017 HERE rather than a name
        // kept for a later failure. The prefix still has to resolve
        // through the static context — if it did not, this would be
        // XPST0081 about `my:` instead, which is the distinction the
        // test is really guarding.
        XCTAssertThrowsError(
            try XPathParser.parse("my:f(1)", namespaces: ["my": "urn:my"])
        ) { error in
            guard let diagnostic = error as? ParseDiagnostic else {
                return XCTFail("not a ParseDiagnostic: \(error)")
            }
            XCTAssertEqual(diagnostic.code.value, "XPST0017",
                           "the prefix resolved; the function is what is missing")
        }
        XCTAssertThrowsError(
            try XPathParser.parse("nope:f(1)", namespaces: ["my": "urn:my"])
        ) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0081")
        }
    }
}
