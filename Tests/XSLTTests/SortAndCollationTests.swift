import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// xsl:sort as XSLT 3.0 §13.1 has it, xsl:key's collation (§20.2.1), and a
/// comparison under an [xsl:]default-collation (XPath 3.1 §3.7.1):
/// plan-0028 S3.
final class SortAndCollationTests: XCTestCase {

    private static let caseBlind = "http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive"

    private func run(_ body: String, source: String = "<d/>", outer: String = "") throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs">
              \(outer)
              <xsl:template match="/"><out>\(body)</out></xsl:template>
            </xsl:stylesheet>
            """, document: source)
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sorted(_ sort: String, _ items: String = "('b', 'a', 'C')") throws -> String {
        try run("<xsl:for-each select=\"\(items)\">\(sort)<xsl:value-of select=\".\"/>,</xsl:for-each>")
    }

    func testNumbersSortWithNaNFirstAndTypedValuesNumerically() throws {
        XCTAssertEqual(try sorted("<xsl:sort data-type='number'/>", "('10', 'x', '9', '-1')"),
                       "<out>x,-1,9,10,</out>")
        // no data-type: the values' own types decide, so doubles compare as numbers
        XCTAssertEqual(try sorted("<xsl:sort select='number(.)'/>", "('10', '9', '-1')"),
                       "<out>-1,9,10,</out>")
    }

    func testASequenceConstructorComputesTheKey() throws {
        XCTAssertEqual(try sorted("<xsl:sort><xsl:sequence select='string-length(.) * -1'/></xsl:sort>",
                                  "('aa', 'a', 'aaa')"),
                       "<out>aaa,aa,a,</out>")
    }

    func testCollationAndCaseOrderAndAVTs() throws {
        XCTAssertEqual(try sorted("<xsl:sort collation='\(Self.caseBlind)'/>"), "<out>a,b,C,</out>")
        XCTAssertEqual(try sorted("<xsl:sort lang='en' case-order='lower-first'/>", "('B', 'b', 'a', 'A')"),
                       "<out>a,A,b,B,</out>")
        XCTAssertEqual(try sorted("<xsl:sort order=\"{'descending'}\"/>"), "<out>b,a,C,</out>")
    }

    func testAKeyOfTwoItemsIsXTTE1020() {
        XCTAssertThrowsError(try sorted("<xsl:sort select='(1, 2)'/>")) {
            XCTAssertEqual(Transformer.errorCode(of: $0).value, "XTTE1020")
        }
    }

    func testAKeyComparesUnderItsCollation() throws {
        XCTAssertEqual(try run("<xsl:value-of select=\"count(key('k', 'thou'))\"/>",
                               source: "<w><x>thou</x><x>THOU</x><x>other</x></w>",
                               outer: "<xsl:key name='k' match='x' use='.' collation='\(Self.caseBlind)'/>"),
                       "<out>2</out>")
    }

    func testValueComparisonUsesTheDefaultCollation() throws {
        XCTAssertEqual(try run("<xsl:value-of select=\"'ABC' eq 'abc', 'ABC' = 'abc'\""
                               + " default-collation='\(Self.caseBlind)'/>"),
                       "<out>true true</out>")
    }
}
