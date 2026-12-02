import XCTest
import XDM
import XPath
@testable import XSLT

/// The attribute judgments at the children door
/// (`StylesheetCompiler.refuseUndefinedAttributes`): XTSE0090 against the
/// W3C schema's attribute models, XTSE0110 for [xsl:]version, and the
/// XTSE0020 sentences of §9.2 and §9.6.
final class StaticRefusalTests: XCTestCase {

    private func code(_ declarations: String, version: String = "3.0",
                      root: String = "xsl:stylesheet", rootAttributes: String = "") -> String? {
        do {
            _ = try StylesheetCompiler.compile(source: """
            <\(root) xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="\(version)" \(rootAttributes)>
              \(declarations)
            </\(root)>
            """)
            return nil
        } catch {
            return ShadowAttributeTests.code(of: error) ?? "\(error)"
        }
    }

    // MARK: - XTSE0090

    func testAnUndefinedAttributeIsXTSE0090() {
        XCTAssertEqual(code(#"<xsl:template match="/"><xsl:element name="e" select="1"/></xsl:template>"#),
                       "XTSE0090")
        XCTAssertEqual(code(#"<xsl:param name="p" visibility="private"/>"#), "XTSE0090")
        XCTAssertEqual(code(#"<xsl:template match="/" frobnicate="1"/>"#), "XTSE0090")
        XCTAssertEqual(code(#"<xsl:template match="/"><xsl:sort select="." bogus="1"/></xsl:template>"#),
                       "XTSE0090")
        // The outermost element, and with its children excluded.
        XCTAssertEqual(code("", rootAttributes: #"bogus="1""#), "XTSE0090")
        XCTAssertEqual(code("", rootAttributes: #"bogus="1" use-when="false()""#), "XTSE0090")
        // A use-when-excluded element is not judged.
        XCTAssertNil(code(#"<xsl:template match="/" frobnicate="1" use-when="false()"/>"#))
    }

    /// The defined attributes compile, shadows included; a foreign-namespace
    /// attribute is always allowed.
    func testDefinedAttributesCompile() {
        XCTAssertNil(code(#"""
            <xsl:variable name="v" static="yes" select="1" visibility="private"/>
            <xsl:template match="/" name="t" priority="1" mode="#default" as="item()*"
                visibility="public" _use-when="true()" xmlns:o="urn:o" o:anything="x">
              <xsl:element name="e" namespace="urn:e" inherit-namespaces="no"/>
            </xsl:template>
            """#))
        XCTAssertNil(code("", root: "xsl:transform", rootAttributes: #"id="x" input-type-annotations="unspecified""#))
    }

    /// §3.9: in forwards-compatible mode an undefined attribute is ignored —
    /// a 4.0 stylesheet's xsl:for-each/@separator, here — on the element or
    /// inherited.
    func testForwardsCompatibleModeIgnoresThem() {
        let body = #"<xsl:template match="/"><xsl:for-each select="1" separator=","/></xsl:template>"#
        XCTAssertEqual(code(body), "XTSE0090")
        XCTAssertNil(code(body, version: "4.0"))
        XCTAssertNil(code(#"<xsl:template match="/" version="4.0"><xsl:for-each select="1" separator=","/></xsl:template>"#))
        XCTAssertEqual(code(#"<xsl:template match="/" version="3.0"><xsl:for-each select="1" separator=","/></xsl:template>"#,
                            version: "4.0"), "XTSE0090")
    }

    // MARK: - XTSE0110

    /// "The value of the version attribute must be a number: specifically,
    /// it must be a valid instance of the type xs:decimal".
    func testVersionMustBeADecimal() {
        for bad in ["'2.0'", "three", "", "1e0", "3.0.1", "."] {
            XCTAssertEqual(code("", version: bad), "XTSE0110", bad)
        }
        for good in ["3.0", " 2.0 ", "1", "3.", ".5", "+3.0"] {
            XCTAssertNil(code("", version: good), good)
        }
        XCTAssertEqual(code(#"<xsl:template match="/" version="x"/>"#), "XTSE0110")
        XCTAssertEqual(code(#"<xsl:template match="/"><r xsl:version="x"/></xsl:template>"#), "XTSE0110")
        // The outermost element's, under use-when="false()" (use-when-0227).
        XCTAssertEqual(code("", version: "'2.0'", rootAttributes: #"use-when="false()""#), "XTSE0110")
    }

    // MARK: - XTSE0020

    /// §9.2: "the value yes may be specified only for template parameters".
    func testTunnelOnlyOnATemplateParameter() {
        XCTAssertEqual(code(#"<xsl:param name="p" tunnel="yes"/>"#), "XTSE0020")
        XCTAssertEqual(code(#"<xsl:param name="p" static="yes" tunnel="yes"/>"#), "XTSE0020")
        XCTAssertEqual(code(#"""
            <xsl:function name="f:f" xmlns:f="urn:f"><xsl:param name="p" tunnel="true"/></xsl:function>
            """#), "XTSE0020")
        XCTAssertNil(code(#"<xsl:param name="p" tunnel="no"/>"#))
        XCTAssertNil(code(#"<xsl:template name="t"><xsl:param name="p" tunnel="yes"/></xsl:template>"#))
    }

    /// §9.6: static only at the top level; a static declaration private.
    func testStaticOnlyAtTheTopLevelAndPrivate() {
        XCTAssertEqual(code(#"<xsl:template name="t"><xsl:param name="p" static="yes" select="2"/></xsl:template>"#),
                       "XTSE0020")
        XCTAssertEqual(code(#"<xsl:template name="t"><xsl:variable name="v" static="1" select="2"/></xsl:template>"#),
                       "XTSE0020")
        XCTAssertEqual(code(#"<xsl:variable name="v" static="yes" select="2" visibility="final"/>"#), "XTSE0020")
        XCTAssertNil(code(#"<xsl:variable name="v" static="yes" select="2" visibility="private"/>"#))
        XCTAssertNil(code(#"<xsl:variable name="v" static="no" select="2" visibility="final"/>"#))
        XCTAssertNil(code(#"<xsl:template name="t"><xsl:variable name="v" static="no" select="2"/></xsl:template>"#))
    }

    /// The generated table: its provenance, and the rows these refusals
    /// lean on.
    func testTheAttributeTableIsTheSchemas() {
        XCTAssertTrue(StylesheetCompiler.xsltAttributesSchemaSource.contains("6f8fd9e966ae"))
        XCTAssertEqual(StylesheetCompiler.xsltElementAttributes.count, 78)
        XCTAssertFalse(StylesheetCompiler.xsltElementAttributes["param"]!.contains("visibility"))
        XCTAssertTrue(StylesheetCompiler.xsltElementAttributes["variable"]!.contains("visibility"))
        XCTAssertTrue(StylesheetCompiler.xsltElementAttributes["stylesheet"]!.contains("_version"))
    }
}
