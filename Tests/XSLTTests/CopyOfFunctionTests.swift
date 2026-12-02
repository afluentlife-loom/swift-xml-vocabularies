import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `fn:copy-of` (XSLT 3.0 §18.3.4): a deep copy of each node of its
/// argument, or of the context item, each the root of a new tree; any
/// other item unchanged. The streaming sets reach it through
/// xsl:source-document, where 644 survey stylesheets found it missing.
final class CopyOfFunctionTests: XCTestCase {

    private func run(_ body: String,
                     _ document: String = "<r xmlns:p='urn:p'><p:b a='1'>one</p:b><b>two</b></r>") throws -> String {
        try Transformer.transform(stylesheet: """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            xmlns:p="urn:p" exclude-result-prefixes="p">
              <xsl:output method="text"/>
              <xsl:template match="/">\(body)</xsl:template>
            </xsl:stylesheet>
            """, document: document)
    }

    func testTheCopyIsEqualInContent() throws {
        XCTAssertEqual(try run("""
            <xsl:variable name="c" select="copy-of(/r/*[1])"/><xsl:value-of select="deep-equal($c, /r/*[1]), local-name($c), $c/@a, string($c)"/>
            """), "true b 1 one")
    }

    func testTheCopyIsADifferentNodeWithNoParent() throws {
        XCTAssertEqual(try run("""
            <xsl:value-of select="copy-of(/r/b) is /r/b, count(copy-of(/r/b)/..), name(copy-of(/r/b)), string(copy-of(/r/b))"/>
            """), "false 0 b two")
    }

    func testEachNodeIsTheRootOfItsOwnTree() throws {
        // Two copies are two trees: neither is an ancestor of the other,
        // and each root is itself.
        XCTAssertEqual(try run("""
            <xsl:variable name="c" select="copy-of(/r/*)"/><xsl:value-of select="count($c), count($c/root()), $c[1]/root() is $c[1]"/>
            """), "2 2 true")
    }

    func testANamespaceInScopeTravelsWithTheCopy() throws {
        XCTAssertEqual(try run("""
            <xsl:value-of select="namespace-uri(copy-of(/r/*[1])), local-name(copy-of(/r/*[1]))"/>
            """), "urn:p b")
    }

    func testNonNodeItemsAreReturnedAsTheyAre() throws {
        XCTAssertEqual(try run("<xsl:value-of select=\"copy-of((1, 'x', 2.5))\"/>"), "1 x 2.5")
        XCTAssertEqual(try run("<xsl:value-of select='count(copy-of(()))'/>"), "0")
    }

    func testNoArgumentCopiesTheContextItem() throws {
        XCTAssertEqual(try run("""
            <xsl:for-each select="/r/b"><xsl:value-of select="copy-of() is ., string(copy-of())"/></xsl:for-each>
            """), "false two")
    }

    func testAnAttributeCopiesAsAParentlessAttribute() throws {
        XCTAssertEqual(try run("""
            <xsl:value-of select="string(copy-of(/r/*[1]/@a)), count(copy-of(/r/*[1]/@a)/..)"/>
            """), "1 0")
    }
}
