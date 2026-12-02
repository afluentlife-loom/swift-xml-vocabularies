import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:number` (§12) — section numbers, list markers, footnotes.
final class NumberTests: XCTestCase {

    private let doc = "<doc><s><t/><p/><p/><s><p/><p/></s></s><s><p/></s></doc>"

    private func run(_ body: String, on xml: String? = nil) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml ?? doc)
    }

    func testSingleLevelCountsLikeSiblings() throws {
        // With no @count a node counts nodes of its OWN name, which is
        // why xsl:number in a template for `p` numbers paragraphs and
        // not everything around them.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//p">[<xsl:number/>]</xsl:for-each></xsl:template>
        """), "[1][2][1][2][1]")
    }

    func testMultipleGivesOneNumberPerLevelOutermostFirst() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//p">[<xsl:number
            level="multiple" count="s|p"/>]</xsl:for-each></xsl:template>
        """), "[1.1][1.2][1.3.1][1.3.2][2.1]")
    }

    func testAnyCountsAcrossTheWholeDocument() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//p">[<xsl:number
            level="any"/>]</xsl:for-each></xsl:template>
        """), "[1][2][3][4][5]")
    }

    func testFromRestartsAtTheLastPrecedingBoundary() throws {
        // Restarting at each section is the difference between a
        // footnote number and a chapter-local one. The boundary is the
        // LAST PRECEDING node matching @from — not the nearest ancestor
        // matching it, which is what a first reading suggests and what
        // this implementation did until this test disagreed. The two
        // coincide here for the outer sections and differ for the
        // nested one.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//p">[<xsl:number
            level="any" from="s"/>]</xsl:for-each></xsl:template>
        """), "[1][2][1][2][1]")
    }

    func testFormatTokens() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//s">[<xsl:number format="a"/><xsl:number
            format="I"/><xsl:number format="001"/>]</xsl:for-each></xsl:template>
        """), "[aI001][aI001][bII002]")
    }

    func testAlphabeticIsBijectiveBase26() throws {
        // 26 is "z" and 27 is "aa" — not "ba", which is what a plain
        // base-26 conversion gives.
        XCTAssertEqual(NumberFormat.alphabetic(26, uppercase: false), "z")
        XCTAssertEqual(NumberFormat.alphabetic(27, uppercase: false), "aa")
        XCTAssertEqual(NumberFormat.alphabetic(52, uppercase: true), "AZ")
    }

    func testRomanNumerals() throws {
        XCTAssertEqual(NumberFormat.roman(4), "IV")
        XCTAssertEqual(NumberFormat.roman(1994), "MCMXCIV")
    }

    func testValueSkipsTheTreeEntirely() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:number value="42" format="(i)"/></xsl:template>
        """), "(xlii)")
    }

    func testGroupingSeparator() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:number value="1234567"
            grouping-separator="," grouping-size="3"/></xsl:template>
        """), "1,234,567")
    }

    func testTheLastSeparatorRepeatsWhenNumbersOutRunTokens() throws {
        // `format="1.1."` has two tokens and a three-level number; the
        // last separator and token repeat rather than running out.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//p">[<xsl:number
            level="multiple" count="s|p" format="1.1."/>]</xsl:for-each></xsl:template>
        """), "[1.1.][1.2.][1.3.1.][1.3.2.][2.1.]")
    }
    /// §12.3's start-at, the last offset repeating; words and ordinals in a
    /// language through fn:format-integer's picture; and level="any" with
    /// nothing counted formatting to nothing (plan-0028 S3).
    func testStartAtWordsOrdinalsAndAnEmptyCount() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:number value="1, 1, 2, 1" format="a.a.a" start-at="3 2 1"/></xsl:template>
        """), "c.b.b.a")
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:number value="7" format="Ww"/>,<xsl:number value="13" format="w" lang="de"/>,<xsl:number value="2" ordinal="yes"/></xsl:template>
        """), "Seven,dreizehn,2nd")
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//t">[<xsl:number level="any" count="nothing"/>]</xsl:for-each></xsl:template>
        """), "[]")
    }
}
