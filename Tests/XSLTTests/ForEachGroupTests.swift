import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:for-each-group` (§14) — all four grouping attributes, and the
/// two dynamic-context components they publish.
///
/// Grouping is the instruction a display layer reaches for first:
/// sections from a flat list, headings from adjacent runs, a table
/// from repeated keys. None of that is expressible with `for-each`.
final class ForEachGroupTests: XCTestCase {

    private func run(_ body: String, on xml: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    private let keyed = "<c><b g='a'>1</b><b g='b'>2</b><b g='a'>3</b><b g='b'>4</b></c>"
    private let flat = "<c><h>A</h><p>1</p><p>2</p><h>B</h><p>3</p></c>"

    func testGroupByCollectsEveryItemWithTheSameKey() throws {
        // And in order of the key's FIRST appearance, not of the keys.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="@g">[<xsl:value-of
            select="current-grouping-key()"/>:<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: keyed), "[a:1 3][b:2 4]")
    }

    func testGroupAdjacentBreaksWhereTheKeyChanges() throws {
        // Same four items, same keys, four groups: adjacency is the
        // whole difference from group-by.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-adjacent="@g">[<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: keyed), "[1][2][3][4]")
    }

    func testGroupStartingWithOpensAGroupAtEachMatch() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//c/*" group-starting-with="h">[<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: flat), "[A 1 2][B 3]")
    }

    func testGroupEndingWithClosesAGroupAtEachMatch() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//c/*" group-ending-with="p">[<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: flat), "[A 1][2][B 3]")
    }

    func testTheGroupFocusIsItsFirstItemAndGroupsArePositioned() throws {
        // §14.3: the context item is the group's first item; position()
        // and last() count GROUPS, not items.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="@g">[<xsl:value-of
            select="position()"/>/<xsl:value-of select="last()"/>=<xsl:value-of
            select="."/>]</xsl:for-each-group></xsl:template>
        """, on: keyed), "[1/2=1][2/2=2]")
    }

    func testGroupsCanBeSorted() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="@g">
            <xsl:sort select="current-grouping-key()" order="descending"/>[<xsl:value-of
            select="current-grouping-key()"/>:<xsl:value-of
            select="count(current-group())"/>]</xsl:for-each-group></xsl:template>
        """, on: keyed), "[b:2][a:2]")
    }

    func testAnItemWithSeveralKeysJoinsSeveralGroups() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="tokenize(@g,' ')">[<xsl:value-of
            select="current-grouping-key()"/>:<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: "<c><b g='x y'>1</b><b g='y'>2</b></c>"), "[x:1][y:1 2]")
    }

    func testKeysUseTheSameKeyRelationNotEq() throws {
        // 1 and 1.0 are one key — the relation fn:distinct-values uses,
        // which is why that function's comparator is shared rather than
        // reimplemented here.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="xs:double(@n)">[<xsl:value-of
            select="current-group()"/>]</xsl:for-each-group></xsl:template>
        """, on: "<c><b n='1'>a</b><b n='1.0'>b</b><b n='2'>c</b></c>"), "[a b][c]")
    }

    func testCurrentGroupIsEmptyOutsideAGrouping() throws {
        // Answerable rather than an error: the XPath layer would
        // otherwise have to know an XSLT rule to raise one.
        XCTAssertEqual(try run("""
          <xsl:template match="/">[<xsl:value-of select="count(current-group())"/>]</xsl:template>
        """, on: keyed), "[0]")
    }

    func testGroupAdjacentRequiresExactlyOneKey() throws {
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//b" group-adjacent="(1,2)">
            <xsl:value-of select="."/></xsl:for-each-group></xsl:template>
        """, on: keyed)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTTE1100)
        }
    }

    func testPositionalGroupingRequiresNodes() throws {
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:for-each-group select="1 to 3" group-starting-with="x">
            <xsl:value-of select="."/></xsl:for-each-group></xsl:template>
        """, on: keyed)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTTE1120)
        }
    }

    func testExactlyOneGroupingAttribute() throws {
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><xsl:for-each-group select="//b" group-by="@g" group-adjacent="@g"/></xsl:template>
        </xsl:stylesheet>
        """))
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><xsl:for-each-group select="//b"/></xsl:template>
        </xsl:stylesheet>
        """))
    }
}
