import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:attribute-set` and `xsl:strip-space` — two declarations that
/// were SILENTLY IGNORED, which is the failure this codebase treats as
/// worst: the transform succeeded and the output was quietly wrong.
final class AttributeSetTests: XCTestCase {

    private func run(_ body: String, on xml: String = "<d/>") throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    func testASetSuppliesAttributes() throws {
        let out = try run("""
          <xsl:attribute-set name="base">
            <xsl:attribute name="class">row</xsl:attribute>
            <xsl:attribute name="id">x</xsl:attribute></xsl:attribute-set>
          <xsl:template match="/"><div xsl:use-attribute-sets="base"/></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<div class=\"row\" id=\"x\"/>"), "got \(out)")
    }

    func testSetsMayUseOtherSets() throws {
        let out = try run("""
          <xsl:attribute-set name="a"><xsl:attribute name="p">1</xsl:attribute></xsl:attribute-set>
          <xsl:attribute-set name="b" use-attribute-sets="a">
            <xsl:attribute name="q">2</xsl:attribute></xsl:attribute-set>
          <xsl:template match="/"><div xsl:use-attribute-sets="b"/></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<div p=\"1\" q=\"2\"/>"), "got \(out)")
    }

    func testTheElementsOwnAttributeWins() throws {
        // §10.2: sets are applied first, so an attribute written on the
        // element overrides one from a set. And it REPLACES it — two
        // attributes of one name is not XML that parses back, which is
        // what appending produced.
        let out = try run("""
          <xsl:attribute-set name="a"><xsl:attribute name="p">set</xsl:attribute></xsl:attribute-set>
          <xsl:template match="/"><div xsl:use-attribute-sets="a" p="own"/></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<div p=\"own\"/>"), "got \(out)")
    }

    func testComputedElementsTakeSetsToo() throws {
        let out = try run("""
          <xsl:attribute-set name="a"><xsl:attribute name="p">1</xsl:attribute></xsl:attribute-set>
          <xsl:template match="/"><xsl:element name="e" use-attribute-sets="a"/></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<e p=\"1\"/>"), "got \(out)")
    }

    func testAnAttributeValueMayBeComputed() throws {
        let out = try run("""
          <xsl:attribute-set name="a"><xsl:attribute name="n"><xsl:value-of
            select="count(//i)"/></xsl:attribute></xsl:attribute-set>
          <xsl:template match="/"><div xsl:use-attribute-sets="a"/></xsl:template>
        """, on: "<d><i/><i/></d>")
        XCTAssertTrue(out.hasSuffix("<div n=\"2\"/>"), "got \(out)")
    }

    // MARK: xsl:strip-space

    private let spaced = "<d>\n  <i>x</i>\n  <i> </i>\n</d>"

    func testStripSpaceRemovesWhitespaceOnlyText() throws {
        XCTAssertEqual(try run("""
          <xsl:output method="text"/>
          <xsl:strip-space elements="*"/>
          <xsl:template match="/"><xsl:value-of select="count(//text())"/></xsl:template>
        """, on: spaced), "1")
    }

    func testPreserveSpaceWinsWhenItComesLater() throws {
        // "all but this one" is the ordinary way to write it, and it
        // works only because the LAST matching declaration decides.
        XCTAssertEqual(try run("""
          <xsl:output method="text"/>
          <xsl:strip-space elements="*"/><xsl:preserve-space elements="i"/>
          <xsl:template match="/"><xsl:value-of select="count(//text())"/></xsl:template>
        """, on: spaced), "2")
    }

    func testTheCallersDocumentIsNotEdited() throws {
        // The stripping happens on a COPY: a transform that quietly
        // edited the caller's tree would change what their next query
        // returns.
        let document = try XPathDocument(string: spaced)
        let before = try document.query("//text()").count
        _ = try document.transformed(by: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:strip-space elements="*"/>
          <xsl:template match="/"><o/></xsl:template>
        </xsl:stylesheet>
        """)
        XCTAssertEqual(try document.query("//text()").count, before)
    }
}

/// `xpath-default-namespace` (§5.2) — what makes a stylesheet over
/// XHTML readable.
final class DefaultElementNamespaceTests: XCTestCase {

    private let xhtml = """
    <html xmlns="http://www.w3.org/1999/xhtml"><body><p>one</p><p>two</p></body></html>
    """

    private func run(_ attributes: String, _ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0" \(attributes)>
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xhtml)
    }

    func testWithoutItAnUnprefixedNameIsInNoNamespace() throws {
        // Which matches nothing here, silently — no error, no result.
        // That is the mistake the attribute exists to prevent.
        XCTAssertEqual(try run("", """
          <xsl:template match="/"><xsl:value-of select="count(//p)"/></xsl:template>
        """), "0")
    }

    func testItAppliesToExpressions() throws {
        XCTAssertEqual(try run("xpath-default-namespace='http://www.w3.org/1999/xhtml'", """
          <xsl:template match="/"><xsl:value-of select="count(//p)"/></xsl:template>
        """), "2")
    }

    func testItAppliesToPatternsToo() throws {
        // A pattern resolving differently from the expression that
        // selected the node would match nodes the selection never
        // reached.
        XCTAssertEqual(try run("xpath-default-namespace='http://www.w3.org/1999/xhtml'", """
          <xsl:template match="/"><xsl:apply-templates select="//p"/></xsl:template>
          <xsl:template match="p">[<xsl:value-of select="."/>]</xsl:template>
        """), "[one][two]")
    }

    func testItIsInheritedAndMayBeDeclaredLocally() throws {
        XCTAssertEqual(try run("", """
          <xsl:template match="/"><xsl:value-of
            xpath-default-namespace="http://www.w3.org/1999/xhtml"
            select="count(//p)"/></xsl:template>
        """), "2")
    }
}
