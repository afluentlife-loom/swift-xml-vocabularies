import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:key` and `fn:key` — cross-references, which is how a
/// stylesheet joins two parts of a document without a quadratic walk.
final class KeyTests: XCTestCase {

    private let db = "<db><a id='1'>Alpha</a><a id='2'>Beta</a><r ref='2'/><r ref='1'/></db>"

    private func run(_ body: String, on xml: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    func testKeyResolvesAReference() throws {
        XCTAssertEqual(try run("""
          <xsl:key name="byId" match="a" use="@id"/>
          <xsl:template match="/"><xsl:for-each select="//r">[<xsl:value-of
            select="key('byId',@ref)"/>]</xsl:for-each></xsl:template>
        """, on: db), "[Beta][Alpha]")
    }

    func testKeyInsideForEachKeepsTheHostSeam() throws {
        // The test above is also this one: a fresh Focus inside
        // xsl:for-each lost the key resolver, and fn:key answered "not
        // in XSLT" — a host seam dropped by a copy that was not one.
        XCTAssertNoThrow(try run("""
          <xsl:key name="k" match="a" use="@id"/>
          <xsl:template match="/"><xsl:for-each select="//r"><xsl:value-of
            select="count(key('k',@ref))"/></xsl:for-each></xsl:template>
        """, on: db))
    }

    func testSeveralValuesAtOnce() throws {
        XCTAssertEqual(try run("""
          <xsl:key name="k" match="a" use="@id"/>
          <xsl:template match="/">[<xsl:value-of select="key('k',('1','2'))"/>]</xsl:template>
        """, on: db), "[Alpha Beta]")
    }

    func testAKeyMayMatchAttributes() throws {
        // `match="@id"` is ordinary; a walk over children alone would
        // index nothing and report an empty key rather than a missing
        // one.
        XCTAssertEqual(try run("""
          <xsl:key name="k" match="@id" use="."/>
          <xsl:template match="/">[<xsl:value-of select="count(key('k','1'))"/>]</xsl:template>
        """, on: db), "[1]")
    }

    func testTwoDeclarationsShareOneName() throws {
        XCTAssertEqual(try run("""
          <xsl:key name="k" match="a" use="@id"/>
          <xsl:key name="k" match="r" use="@ref"/>
          <xsl:template match="/">[<xsl:value-of select="count(key('k','1'))"/>]</xsl:template>
        """, on: db), "[2]")
    }

    func testAnUnmatchedValueIsEmptyNotAnError() throws {
        XCTAssertEqual(try run("""
          <xsl:key name="k" match="a" use="@id"/>
          <xsl:template match="/">[<xsl:value-of select="count(key('k','99'))"/>]</xsl:template>
        """, on: db), "[0]")
    }

    func testAnUndeclaredKeyNameIsAnError() throws {
        // Distinct from a key with no matches — one is a stylesheet
        // bug, the other is data.
        XCTAssertThrowsError(try run("""
          <xsl:key name="k" match="a" use="@id"/>
          <xsl:template match="/"><xsl:value-of select="key('nope','1')"/></xsl:template>
        """, on: db)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTDE1260)
        }
    }

    func testKeyOutsideXSLTSaysSo() throws {
        // fn:key is not an XPath function: without a stylesheet there
        // are no keys, and the error should say that rather than
        // report an empty result.
        let ir = try XPathParser.parse("key('k','1')")
        let doc = try XMLLoader.load(string: db)
        XCTAssertThrowsError(try XPathEvaluator.eval(
            ir, XPathEnvironment(contextItem: .node(doc)))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPST0017)
        }
    }
}
