import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// xsl:strip-space and xsl:preserve-space (XSLT 3.0 §4.3): NameTests by
/// namespace, the most specific rule winning, and xml:space="preserve"
/// over every rule (plan-0028 S3).
final class StripSpaceRuleTests: XCTestCase {

    private func run(_ rules: String, _ source: String) throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xmlns:p="urn:one" exclude-result-prefixes="p">
              \(rules)
              <xsl:template match="/"><out><xsl:value-of select="count(//text())"/></out></xsl:template>
            </xsl:stylesheet>
            """, document: source)
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let source = "<d xmlns:q='urn:one'><q:e> <a> </a> </q:e><f> </f></d>"

    func testTheMoreSpecificRuleWins() throws {
        // * strips everywhere; *:e (priority -0.25) keeps q:e's two
        XCTAssertEqual(try run("<xsl:strip-space elements='*'/><xsl:preserve-space elements='*:e'/>",
                               source), "<out>2</out>")
        // a prefix of the STYLESHEET's names the namespace, not the source's prefix
        XCTAssertEqual(try run("<xsl:strip-space elements='*'/><xsl:preserve-space elements='p:e'/>",
                               source), "<out>2</out>")
        // ...and the later of two equal rules wins
        XCTAssertEqual(try run("<xsl:preserve-space elements='*'/><xsl:strip-space elements='*'/>",
                               source), "<out>0</out>")
    }

    func testXMLSpacePreserveKeepsWhitespace() throws {
        XCTAssertEqual(try run("<xsl:strip-space elements='*'/>",
                               "<d><e xml:space='preserve'> <a> </a></e><f> </f></d>"), "<out>2</out>")
    }
}
