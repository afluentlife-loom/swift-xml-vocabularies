import XCTest
import XDM
import XPath
@testable import XSLT

/// Tunnel parameters, `fn:current()`, and `xsl:value-of` with content.
final class TunnelTests: XCTestCase {

    private let doc = "<d><a><b>x</b></a></d>"

    private func run(_ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: doc)
    }

    func testApplyTemplatesPassesParameters() throws {
        // xsl:apply-templates had no parameters field at all, so its
        // with-param children were silently dropped — the same
        // omission as the ignored top-level declarations, one layer
        // down.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//b">
            <xsl:with-param name="p" select="'P'"/></xsl:apply-templates></xsl:template>
          <xsl:template match="b"><xsl:param name="p" select="'?'"/>
            <xsl:value-of select="$p"/></xsl:template>
        """), "P")
    }

    func testATunnelPassesThroughATemplateThatIgnoresIt() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//a">
            <xsl:with-param name="t" select="'T'" tunnel="yes"/></xsl:apply-templates></xsl:template>
          <xsl:template match="a"><xsl:apply-templates/></xsl:template>
          <xsl:template match="b"><xsl:param name="t" tunnel="yes"/>
            <xsl:value-of select="$t"/></xsl:template>
        """), "T")
    }

    func testATunnelPassesThroughTheBuiltInRule() throws {
        // A node with no rule of its own must not swallow the tunnel:
        // the built-in rule recurses, and what it carries is the whole
        // question.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates>
            <xsl:with-param name="t" select="'T'" tunnel="yes"/></xsl:apply-templates></xsl:template>
          <xsl:template match="b"><xsl:param name="t" tunnel="yes"/>
            <xsl:value-of select="$t"/></xsl:template>
        """), "T")
    }

    func testATunnelIsNotAVariableWhereItIsNotDeclared() throws {
        // The defining property: it passes THROUGH. A template that
        // does not declare it cannot see it, or every tunnel would be
        // a global by another name.
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//a">
            <xsl:with-param name="t" select="'T'" tunnel="yes"/></xsl:apply-templates></xsl:template>
          <xsl:template match="a"><xsl:value-of select="$t"/></xsl:template>
        """)) { error in
            // refused when the stylesheet compiles (StaticVariables)
            XCTAssertEqual(Transformer.errorCodeQName(error), "err:XPST0008")
        }
    }

    func testCurrentFollowsTheInstructionButNotThePredicate() throws {
        // XSLT 3.0 §7.1: xsl:for-each changes the CURRENT NODE as well as the
        // context item. The two differ inside a PREDICATE, where `.`
        // moves and current() does not — which is the whole reason the
        // function exists, and what `//x[@id = current()/@ref]` relies
        // on.
        //
        // This test asserted the opposite until a three-way
        // differential against Saxon disagreed with both this engine
        // and the CL one: the test had encoded the misreading that the
        // implementation was written from.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//a"/></xsl:template>
          <xsl:template match="a"><xsl:for-each select="b"><xsl:value-of
            select="name(current())"/>/<xsl:value-of select="name(.)"/></xsl:for-each></xsl:template>
        """), "b/b")
    }

    func testCurrentInsideAPredicateIsTheEnclosingItem() throws {
        // The distinction that matters: within `[...]` the context
        // item is the node being tested, and current() is still the
        // one the enclosing instruction is on.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//a"><xsl:value-of
            select="//b[name(current()) = 'a']"/></xsl:for-each></xsl:template>
        """), "x")
    }

    func testValueOfMayUseItsContent() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of><xsl:text>from </xsl:text>content</xsl:value-of></xsl:template>
        """), "from content")
    }
}

/// Tunnel and ordinary parameters are separate CHANNELS.
extension TunnelTests {

    func testAnOrdinaryArgumentDoesNotSatisfyATunnelParameter() throws {
        // The callee asked for something passed THROUGH the chain; a
        // value handed to it directly is a different thing that
        // happens to share a name, so the parameter takes its default.
        // Found by a three-way differential — the CL engine and Saxon
        // agreed against this engine.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//a">
            <xsl:with-param name="p" select="'direct'"/></xsl:apply-templates></xsl:template>
          <xsl:template match="a"><xsl:param name="p" select="'default'" tunnel="yes"/>
            <xsl:value-of select="$p"/></xsl:template>
        """), "default")
    }

    func testATunnelledArgumentDoesNotSatisfyAnOrdinaryParameter() throws {
        // And the other direction, which is the same rule.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//a">
            <xsl:with-param name="p" select="'tunnelled'" tunnel="yes"/></xsl:apply-templates></xsl:template>
          <xsl:template match="a"><xsl:param name="p" select="'default'"/>
            <xsl:value-of select="$p"/></xsl:template>
        """), "default")
    }
}
