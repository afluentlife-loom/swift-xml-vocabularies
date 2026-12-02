import XCTest
import XDM
import XPath
@testable import XSLT

/// Attributes in the XSLT namespace on a literal result element: the
/// defined set is read as directives (`StylesheetCompiler.standardAttribute`
/// is the one reader of the `[xsl:]` rule), anything else is XTSE0805;
/// and the no-namespace spellings of those names are ordinary attributes
/// of the result.
final class LiteralResultAttributeTests: XCTestCase {

    private func transform(_ template: String, on xml: String = "<d><p>x</p></d>") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/">\(template)</xsl:template>
        </xsl:stylesheet>
        """)
        return Serializer.fragment(try Transformer(compiled).run(on: try XMLLoader.load(string: xml)))
    }

    private func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return ShadowAttributeTests.code(of: error) }
    }

    // MARK: - XTSE0805

    func testAnUndefinedXSLTAttributeIsXTSE0805() {
        XCTAssertEqual(code { _ = try self.transform(#"<o xsl:if="1"/>"#) }, "XTSE0805")
        // a shadow spelling is not a shadow on a literal result element
        XCTAssertEqual(code {
            _ = try self.transform(#"<o xsl:_default-collation="http://www.w3.org/2005/xpath-functions/collation/codepoint"/>"#)
        }, "XTSE0805")
        // nor is an attribute the spec defines only on XSLT elements
        XCTAssertEqual(code { _ = try self.transform(#"<o xsl:select="1"/>"#) }, "XTSE0805")
    }

    /// §3.10: under forwards-compatible behaviour (an effective version
    /// above 3.0, inherited here from the template's) the undefined
    /// attribute is ignored, not refused (forwards-103). At 3.0 it is
    /// still XTSE0805, above.
    func testAnUndefinedXSLTAttributeIsIgnoredForwardsCompatibly() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/" version="4"><o xsl:ambidextrous="true">ok</o></xsl:template>
        </xsl:stylesheet>
        """)
        XCTAssertEqual(Serializer.fragment(try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))),
                       "<o>ok</o>")
        XCTAssertEqual(code { _ = try self.transform(#"<o xsl:version="4" xsl:ambidextrous="1"/>"#) }, nil)
    }

    /// The defined ones compile, and none is copied to the result.
    func testTheDefinedXSLTAttributesAreDirectives() throws {
        XCTAssertEqual(try transform("""
          <o xsl:exclude-result-prefixes="#default" xsl:extension-element-prefixes=""
             xsl:inherit-namespaces="yes" xsl:use-when="true()" xsl:version="3.0"
             xsl:default-collation="http://www.w3.org/2005/xpath-functions/collation/codepoint"
             xsl:xpath-default-namespace="" a="1"/>
        """), #"<o a="1"/>"#)
    }

    /// An excluded literal result element reports nothing (§3.13.1).
    func testAnExcludedElementIsNotChecked() throws {
        XCTAssertEqual(try transform(#"<o><p xsl:use-when="false()" xsl:if="1"/></o>"#), "<o/>")
    }

    // MARK: - The [xsl:] reading on literal result elements

    /// `xsl:xpath-default-namespace` on a literal result element governs
    /// the expressions inside it; a no-namespace `xpath-default-namespace`
    /// there is output and governs nothing.
    func testXPathDefaultNamespaceOnALiteralResultElement() throws {
        let xml = "<d xmlns='urn:n'><p>in</p></d>"
        XCTAssertEqual(try transform(#"<o xsl:xpath-default-namespace="urn:n"><xsl:value-of select="count(//p)"/></o>"#,
                                     on: xml), "<o>1</o>")
        XCTAssertEqual(try transform(#"<o xpath-default-namespace="urn:n"><xsl:value-of select="count(//p)"/></o>"#,
                                     on: xml), #"<o xpath-default-namespace="urn:n">0</o>"#)
        // inherited by a nested XSLT instruction's expressions, and a nested
        // xsl:xpath-default-namespace wins
        XCTAssertEqual(try transform("""
          <o xsl:xpath-default-namespace="urn:n"><i xsl:xpath-default-namespace="urn:m"><xsl:value-of
            select="count(//p)"/></i><xsl:value-of select="count(//p)"/></o>
        """, on: xml), "<o><i>0</i>1</o>")
    }

    /// `xsl:exclude-result-prefixes` excludes; a no-namespace
    /// `exclude-result-prefixes` on a literal result element is an
    /// attribute of the result and excludes nothing.
    func testExcludeResultPrefixesOnALiteralResultElement() throws {
        XCTAssertEqual(try transform(#"<o xmlns:x="urn:x" xsl:exclude-result-prefixes="x"><i/></o>"#),
                       "<o><i/></o>")
        XCTAssertEqual(try transform(#"<o xmlns:x="urn:x" exclude-result-prefixes="x"/>"#),
                       #"<o xmlns:x="urn:x" exclude-result-prefixes="x"/>"#)
    }

    /// The XSLT element's own spelling is the no-namespace one, unchanged.
    func testOnAnXSLTElementTheNoNamespaceSpellingStillApplies() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:x="urn:x" exclude-result-prefixes="x" xpath-default-namespace="urn:n">
          <xsl:template match="/"><o><xsl:value-of select="count(//p)"/></o></xsl:template>
        </xsl:stylesheet>
        """)
        XCTAssertEqual(Serializer.fragment(try Transformer(compiled).run(
            on: try XMLLoader.load(string: "<d xmlns='urn:n'><p/></d>"))), "<o>1</o>")
    }
}
