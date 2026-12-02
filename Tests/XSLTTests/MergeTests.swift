import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// xsl:merge (XSLT 3.0 §15): plan-0028 S3.
final class MergeTests: XCTestCase {

    private func run(_ body: String) throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/"><out>\(body)</out></xsl:template>
            </xsl:stylesheet>
            """, document: "<d><a k='1'/><a k='3'/><b k='2'/><b k='3'/></d>")
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testGroupsInKeyOrderEarlierSourcesFirst() throws {
        XCTAssertEqual(try run("""
            <xsl:merge>
              <xsl:merge-source name="a" select="//a"><xsl:merge-key select="number(@k)"/></xsl:merge-source>
              <xsl:merge-source name="b" select="//b"><xsl:merge-key select="number(@k)"/></xsl:merge-source>
              <xsl:merge-action>[<xsl:value-of select="current-merge-key(), count(current-merge-group()),
                 count(current-merge-group('b')), name(), position(), last()"/>]</xsl:merge-action>
            </xsl:merge>
            """), "<out>[1 1 0 a 1 3][2 1 1 b 2 3][3 2 1 a 3 3]</out>")
    }

    func testSortBeforeMergeAndAtomics() throws {
        XCTAssertEqual(try run("""
            <xsl:merge>
              <xsl:merge-source select="(5, 1, 3)" sort-before-merge="yes"><xsl:merge-key select="."/></xsl:merge-source>
              <xsl:merge-source select="(2, 3)"><xsl:merge-key select="."/></xsl:merge-source>
              <xsl:merge-action><xsl:value-of select="current-merge-group()" separator="+"/>;</xsl:merge-action>
            </xsl:merge>
            """), "<out>1;2;3+3;5;</out>")
    }

    func testOutsideAMergeActionIsXTDE3480() {
        XCTAssertThrowsError(try run("<xsl:value-of select='current-merge-group()'/>")) {
            XCTAssertEqual(Transformer.errorCode(of: $0).value, "XTDE3480")
        }
    }
}
