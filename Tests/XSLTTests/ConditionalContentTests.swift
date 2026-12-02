import XCTest
import XDM
import XPath
@testable import XSLT

/// Conditional content construction (XSLT 3.0 §8.4) — xsl:on-empty,
/// xsl:on-non-empty, xsl:where-populated — and the instructions their
/// test sets are built from: xsl:fork (§16.1), xsl:map / xsl:map-entry
/// (§21.3), xsl:document (§11.5), xsl:comment / xsl:processing-instruction
/// with @select (§11.6, §11.8).
///
/// The two judgments are pinned against each other: an EMPTY ELEMENT is
/// not vacuous (it stops xsl:on-empty) and is deemed empty (xsl:where-populated
/// drops it). A break that conflated them goes red on both sides.
final class ConditionalContentTests: XCTestCase {

    private func run(_ template: String, on xml: String = "<doc/>",
                     extra: String = "") throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                xmlns:xs="http://www.w3.org/2001/XMLSchema"
                xmlns:f="urn:f" exclude-result-prefixes="xs f">
              \(extra)
              <xsl:template match="/">\(template)</xsl:template>
            </xsl:stylesheet>
            """, document: xml)
        // the XML declaration, when there is one, is not what is pinned
        guard let end = out.range(of: "?>"), out.hasPrefix("<?xml") else { return out }
        return String(out[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func code(_ body: () throws -> String) -> String? {
        do { _ = try body(); return nil } catch { return Transformer.errorCode(of: error).value }
    }

    // MARK: xsl:on-empty (§8.4.2)

    func testOnEmptyRunsWhenEverySiblingIsVacuous() throws {
        // a zero-length text node and a zero-length string are vacuous
        XCTAssertEqual(try run("""
            <out><xsl:value-of select="''"/><xsl:sequence select="''"/>\
            <xsl:apply-templates select="nothing"/><xsl:on-empty>E</xsl:on-empty></out>
            """), "<out>E</out>")
    }

    func testAnEmptyElementIsNotVacuous() throws {
        XCTAssertEqual(try run("<out><a/><xsl:on-empty>E</xsl:on-empty></out>"), "<out><a/></out>")
    }

    func testAnAttributeStopsOnEmpty() throws {
        // "Attribute and namespace nodes created by the sequence constructor
        // are significant"; the LRE's own attributes are not in it
        XCTAssertEqual(try run("""
            <out><xsl:attribute name="x" select="1"/><xsl:on-empty>E</xsl:on-empty></out>
            """), "<out x=\"1\"/>")
        XCTAssertEqual(try run("<out y=\"2\"><xsl:on-empty>E</xsl:on-empty></out>"),
                       "<out y=\"2\">E</out>")
    }

    func testOnEmptyDiscardsTheVacuousItems() throws {
        // "the result of the containing sequence constructor is the result
        // of the xsl:on-empty instruction" — in a function, countable
        XCTAssertEqual(try run("<out><xsl:value-of select=\"count(f:f())\"/></out>", extra: """
            <xsl:function name="f:f" as="item()*">
              <xsl:sequence select="'', ''"/>
              <xsl:on-empty select="42"/>
            </xsl:function>
            """), "<out>1</out>")
    }

    func testOnEmptyMustBeLast() {
        XCTAssertEqual(code { try self.run("<out><xsl:on-empty>E</xsl:on-empty><a/></out>") },
                       "XTSE0010")
        XCTAssertEqual(code { try self.run(
            "<out><xsl:on-empty>E</xsl:on-empty><xsl:on-empty>F</xsl:on-empty></out>") },
                       "XTSE0010")
        XCTAssertEqual(code { try self.run(
            "<out><xsl:on-empty select=\"1\">E</xsl:on-empty></out>") }, "XTSE3185")
    }

    func testOnEmptyMayBeFollowedByCatchAndFallback() throws {
        XCTAssertEqual(try run("""
            <out><xsl:try><xsl:sequence select="()"/><xsl:on-empty>E</xsl:on-empty>\
            <xsl:catch>C</xsl:catch></xsl:try></out>
            """), "<out>E</out>")
        XCTAssertEqual(try run("""
            <out><xsl:on-empty>E</xsl:on-empty><xsl:fallback>F</xsl:fallback></out>
            """), "<out>E</out>")
    }

    // MARK: xsl:on-non-empty (§8.4.3)

    func testOnNonEmptyKeepsItsPosition() throws {
        let sheet = """
            <out><xsl:on-non-empty><h/></xsl:on-non-empty>\
            <xsl:apply-templates select="//i"/><xsl:on-non-empty><t/></xsl:on-non-empty></out>
            """
        let rule = "<xsl:template match=\"i\"><x/></xsl:template>"
        XCTAssertEqual(try run(sheet, on: "<doc><i/><i/></doc>", extra: rule),
                       "<out><h/><x/><x/><t/></out>")
        XCTAssertEqual(try run(sheet, on: "<doc/>", extra: rule), "<out/>")
    }

    func testOnNonEmptyIsNotEvaluatedWhenNothingElseIs() throws {
        XCTAssertEqual(try run("<out><xsl:on-non-empty select=\"error()\"/></out>"), "<out/>")
    }

    func testOnNonEmptySeesTheVariablesBeforeIt() throws {
        // on-non-empty-007's shape: a later xsl:variable of the same name
        // shadows for its OWN following siblings only (§9.9)
        XCTAssertEqual(try run("""
            <out><xsl:variable name="x" select="21"/><xsl:on-non-empty select="$x"/>\
            <xsl:variable name="x" select="23"/><xsl:on-non-empty select="$x"/><in/></out>
            """), "<out>21 23<in/></out>")
    }

    func testOnEmptyAndOnNonEmptyTogether() throws {
        let sheet = """
            <out><xsl:on-non-empty>H</xsl:on-non-empty><xsl:copy-of select="//i"/>\
            <xsl:on-empty>none</xsl:on-empty></out>
            """
        XCTAssertEqual(try run(sheet, on: "<doc><i/></doc>"), "<out>H<i/></out>")
        XCTAssertEqual(try run(sheet), "<out>none</out>")
    }

    // MARK: xsl:where-populated (§8.4.1)

    func testWherePopulatedDropsADeemedEmptyElement() throws {
        // an element's attributes do not make it non-empty
        XCTAssertEqual(try run("""
            <out><xsl:where-populated><ul class="c"><xsl:copy-of select="//li"/></ul>\
            </xsl:where-populated></out>
            """), "<out/>")
        XCTAssertEqual(try run("""
            <out><xsl:where-populated><ul class="c"><xsl:copy-of select="//li"/></ul>\
            </xsl:where-populated></out>
            """, on: "<doc><li/></doc>"), "<out><ul class=\"c\"><li/></ul></out>")
    }

    func testWherePopulatedKeepsAnElementWithEmptyChildren() throws {
        XCTAssertEqual(try run("<out><xsl:where-populated><a><b/></a></xsl:where-populated></out>"),
                       "<out><a><b/></a></out>")
    }

    func testDeemedEmptyItems() throws {
        // coco-103's arrays, plus a map and an attribute: each is dropped,
        // and 42 in an array is not
        XCTAssertEqual(try run("""
            <out><xsl:variable name="v" as="item()*"><xsl:where-populated>\
            <xsl:sequence select="[], [[]], [()], [''], map{}, ''"/>\
            <xsl:attribute name="a"/><xsl:comment/><xsl:sequence select="[42]"/>\
            </xsl:where-populated></xsl:variable><xsl:value-of select="count($v)"/></out>
            """), "<out>1</out>")
    }

    // MARK: The instructions the sets use

    func testForkIsItsContent() throws {
        XCTAssertEqual(try run("""
            <out><xsl:fork><xsl:sequence select="1"/><xsl:fallback/><xsl:sequence select="2"/>\
            </xsl:fork></out>
            """), "<out>1 2</out>")
        XCTAssertEqual(code { try self.run("<out><xsl:fork><a/></xsl:fork></out>") }, "XTSE0010")
    }

    func testMapMergesItsEntries() throws {
        XCTAssertEqual(try run("""
            <out><xsl:variable name="m" as="map(*)"><xsl:map>\
            <xsl:map-entry key="'a'" select="1"/><xsl:map-entry key="xs:untypedAtomic('b')">\
            <xsl:sequence select="2, 3"/></xsl:map-entry></xsl:map></xsl:variable>\
            <xsl:value-of select="$m?a, $m('b'), map:size($m)"\
             xmlns:map="http://www.w3.org/2005/xpath-functions/map"/></out>
            """), "<out>1 2 3 2</out>")
        XCTAssertEqual(code { try self.run("""
            <out><xsl:variable name="m" as="map(*)"><xsl:map><xsl:map-entry key="1" select="1"/>\
            <xsl:map-entry key="1" select="2"/></xsl:map></xsl:variable></out>
            """) }, "XTDE3365")
        XCTAssertEqual(code { try self.run("""
            <out><xsl:variable name="m" as="map(*)"><xsl:map><a/></xsl:map></xsl:variable></out>
            """) }, "XTTE3375")
        XCTAssertEqual(code { try self.run(
            "<out><xsl:map><xsl:map-entry key=\"1\" select=\"1\">x</xsl:map-entry></xsl:map></out>") },
                       "XTSE3280")
    }

    func testDocumentIsOneNode() throws {
        XCTAssertEqual(try run("""
            <out><xsl:variable name="d" as="item()*"><xsl:document><a/><b/></xsl:document>\
            </xsl:variable><xsl:value-of select="count($d), $d instance of document-node()"/></out>
            """), "<out>1 true</out>")
        XCTAssertEqual(code { try self.run(
            "<out><xsl:document validation=\"strict\"/></out>") }, "XTSE1660")
        XCTAssertEqual(code { try self.run(
            "<out><xsl:document type=\"xs:untyped\"/></out>") }, "XTSE1660")
    }

    func testCommentAndProcessingInstructionSelect() throws {
        XCTAssertEqual(try run("""
            <out><xsl:comment select="'a--b-'"/><xsl:processing-instruction name="p" \
            select="'x?>', 'y'"/></out>
            """), "<out><!--a- -b- --><?p x? > y?></out>")
        XCTAssertEqual(code { try self.run("<out><xsl:comment select=\"1\">x</xsl:comment></out>") },
                       "XTSE0940")
    }
}
