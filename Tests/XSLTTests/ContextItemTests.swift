import XCTest
import XDM
import XPath
@testable import XSLT

/// xsl:context-item (XSLT 3.0 §10.1.1) through `ContextItemDeclaration`:
/// the static rules (XTSE0010, XTSE0020, XTSE3088, XTSE0090), and the door
/// at each way into a template — call-template, apply-templates, next-match
/// and the initial named template — with XTTE0590, XTTE3090 and the
/// absent focus of use="absent". Also §4.3's xml:space="preserve", which
/// decides whether the whitespace around a declaration is content.
final class ContextItemTests: XCTestCase {

    /// TEMPLATES inside a stylesheet, run from the template named `main`
    /// (or from the source when MAIN is nil). ABSENT runs `main` with no
    /// global context item.
    private func run(_ templates: String, main: String? = "main",
                     absent: Bool = false) throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs">
              \(templates)
            </xsl:stylesheet>
            """)
        var transformer = Transformer(compiled)
        transformer.initialTemplate = main
        transformer.globalContextItemAbsent = absent
        let out = Serializer.serialize(try transformer.run(on: try XMLLoader.load(string: "<doc/>")),
                                       method: compiled.outputMethod)
        guard let end = out.range(of: "?>"), out.hasPrefix("<?xml") else { return out }
        return String(out[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func code(_ body: () throws -> String) -> String? {
        do { _ = try body(); return nil } catch { return Transformer.errorCode(of: error).value }
    }

    private let callFromIntegers = """
        <xsl:template name="main"><out><xsl:for-each select="1 to 3">\
        <xsl:call-template name="t"/></xsl:for-each></out></xsl:template>
        """

    // MARK: The type (XTTE0590)

    func testASatisfiedTypeLetsTheContextItemThrough() throws {
        XCTAssertEqual(try run("""
            <xsl:template name="t"><xsl:context-item as="xs:integer"/>\
            <xsl:sequence select=". * 10"/></xsl:template>\(callFromIntegers)
            """), "<out>10 20 30</out>")
    }

    func testTheContextItemIsNotConverted() {
        // "No attempt is made to convert the context item to the required
        // type": an integer is not an xs:double, a node is not atomized
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item as="xs:double"/>\
            <xsl:sequence select="."/></xsl:template>\(callFromIntegers)
            """) }, "XTTE0590")
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="doc"><xsl:context-item as="xs:string" use="required"/>\
            <xsl:sequence select="."/></xsl:template>
            """, main: nil) }, "XTTE0590")
    }

    func testARuleIsCheckedWhenAppliedAndOnNextMatch() throws {
        XCTAssertEqual(try run("""
            <xsl:template match="/"><out><xsl:apply-templates select="doc"/></out></xsl:template>
            <xsl:template match="doc"><xsl:context-item as="element(doc)" use="required"/>\
            <ok/></xsl:template>
            """, main: nil), "<out><ok/></out>")
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="/"><out><xsl:apply-templates select="doc"/></out></xsl:template>
            <xsl:template match="*"><xsl:context-item as="element(other)" use="required"/>\
            <ok/></xsl:template>
            """, main: nil) }, "XTTE0590")
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="doc" priority="2"><xsl:next-match/></xsl:template>
            <xsl:template match="doc"><xsl:context-item as="document-node()" use="required"/>\
            <ok/></xsl:template>
            """, main: nil) }, "XTTE0590")
    }

    // MARK: use (XTTE3090 and the absent focus)

    func testRequiredWithNoContextItemIsXTTE3090() {
        // through a template that made the focus absent ...
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="main"><xsl:context-item use="absent"/>\
            <xsl:call-template name="t"/></xsl:template>
            <xsl:template name="t"><xsl:context-item use="required"/><x/></xsl:template>
            """) }, "XTTE3090")
        // ... and as the initial template, invoked with none
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="main"><xsl:context-item use="required"/><x/></xsl:template>
            """, absent: true) }, "XTTE3090")
        XCTAssertEqual(try run("""
            <xsl:template name="main"><xsl:context-item use="optional"/><x/></xsl:template>
            """, absent: true), "<x/>")
    }

    func testAbsentHidesTheCallersContextItem() throws {
        // "the contained sequence constructor, and any xsl:param elements,
        // are evaluated with an absent focus"
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item use="absent"/>\
            <xsl:sequence select="."/></xsl:template>\(callFromIntegers)
            """) }, "XPDY0002")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item use="absent"/>\
            <xsl:param name="p" select="."/><xsl:sequence select="$p"/></xsl:template>\(callFromIntegers)
            """) }, "XPDY0002")
        // "It is not an error to call such a template with a non-absent focus"
        XCTAssertEqual(try run("""
            <xsl:template name="t"><xsl:context-item use="absent"/>\
            <xsl:param name="p" select="6"/><xsl:sequence select="$p"/></xsl:template>\(callFromIntegers)
            """), "<out>6 6 6</out>")
        // and a new focus below it is present again
        XCTAssertEqual(try run("""
            <xsl:template name="t"><xsl:context-item use="absent"/>\
            <xsl:for-each select="7"><xsl:sequence select="."/></xsl:for-each></xsl:template>\
            \(callFromIntegers)
            """), "<out>7 7 7</out>")
        // xsl:iterate moves the focus by assigning the item, not by
        // building a new focus: that assignment makes it present
        XCTAssertEqual(try run("""
            <xsl:template name="t"><xsl:context-item use="absent"/>\
            <xsl:iterate select="8"><xsl:sequence select="."/></xsl:iterate></xsl:template>\
            \(callFromIntegers)
            """), "<out>8 8 8</out>")
        // next-match into a use="absent" rule
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="doc" priority="2"><xsl:next-match/></xsl:template>
            <xsl:template match="doc" name="n"><xsl:context-item use="absent"/>\
            <xsl:copy-of select="."/></xsl:template>
            """, main: nil) }, "XPDY0002")
    }

    func testTheInitialTemplateSeesTheSourceUnlessAbsent() throws {
        XCTAssertEqual(try run("""
            <xsl:template name="main"><xsl:context-item as="document-node(element(doc))"/>\
            <out><xsl:copy-of select="*"/></out></xsl:template>
            """), "<out><doc/></out>")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="main"><xsl:context-item as="document-node(element(cod))"/>\
            <out/></xsl:template>
            """) }, "XTTE0590")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="main"><out><xsl:copy-of select="*"/></out></xsl:template>
            """, absent: true) }, "XPDY0002")
    }

    // MARK: The static rules

    func testTheDeclarationIsTheFirstChildOnly() {
        for misplaced in [
            "<xsl:template name=\"t\"><xsl:param name=\"p\"/><xsl:context-item/></xsl:template>",
            "<xsl:template name=\"t\"><xsl:context-item/><xsl:context-item/></xsl:template>",
            "<xsl:template name=\"t\">text<xsl:context-item/></xsl:template>",
            "<xsl:template name=\"t\"><out><xsl:context-item/></out></xsl:template>",
            "<xsl:function name=\"Q{f}f\"><xsl:context-item/><x/></xsl:function>",
        ] {
            XCTAssertEqual(code { try self.run(misplaced + callFromIntegers) }, "XTSE0010", misplaced)
        }
        // whitespace and comments before it are not content (§4.3)
        XCTAssertEqual(try run("""
            <xsl:template name="t" xml:space="preserve">  <!--c--> <xsl:context-item/>\
            <xsl:sequence select="."/></xsl:template>\(callFromIntegers)
            """), "<out>1 2 3</out>")
    }

    func testTheAttributes() {
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item use="no-way"/></xsl:template>\(callFromIntegers)
            """) }, "XTSE0020")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item as="xs:integer?"/></xsl:template>\(callFromIntegers)
            """) }, "XTSE0020")
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="doc"><xsl:context-item use="optional"/></xsl:template>\(callFromIntegers)
            """) }, "XTSE0020")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item use="absent" as="xs:integer"/>\
            </xsl:template>\(callFromIntegers)
            """) }, "XTSE3088")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item select="1"/></xsl:template>\(callFromIntegers)
            """) }, "XTSE0090")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="t"><xsl:context-item as="xs:nonsense"/></xsl:template>\(callFromIntegers)
            """) }, "XPST0051")
    }

    // MARK: §4.3, xml:space="preserve" in the stylesheet

    func testPreservedWhitespaceIsContent() throws {
        XCTAssertEqual(try run("""
            <xsl:template name="main" xml:space="preserve"><out> <xsl:sequence select="1"/> </out>\
            </xsl:template>
            """), "<out> 1 </out>")
        // a closer xml:space="default" strips again (and, on a literal
        // result element, is copied like any other attribute)
        XCTAssertEqual(try run("""
            <xsl:template name="main" xml:space="preserve"><out xml:space="default"> <b/> </out>\
            </xsl:template>
            """), "<out xml:space=\"default\"><b/></out>")
        // without it, whitespace between instructions is not content
        XCTAssertEqual(try run("""
            <xsl:template name="main"><out> <b/> </out></xsl:template>
            """), "<out><b/></out>")
    }

    func testSomeWhitespaceIsStrippedRegardless() throws {
        // before xsl:param, and inside xsl:choose (§4.3's list)
        XCTAssertEqual(try run("""
            <xsl:template name="main" xml:space="preserve"><xsl:call-template name="t"/></xsl:template>
            <xsl:template name="t" xml:space="preserve"> <xsl:param name="p" select="1"/><out>\
            <xsl:choose> <xsl:when test="$p = 1">a</xsl:when> </xsl:choose></out></xsl:template>
            """), "<out>a</out>")
    }
}
