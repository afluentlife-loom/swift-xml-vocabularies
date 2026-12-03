import XCTest
import XPath
import XSLT

/// README.md's first example, run: tools/docs-check.py holds the README's block
/// to these lines, and this holds the answers its comments give (cl plan-0716).
final class ReadmeExampleTests: XCTestCase {
    func testTheReadmesFirstExample() throws {
        let xml = """
        <library><book id="1" price="9"><title>Dune</title></book>\
        <book id="2" price="12"><title>Emma</title></book></library>
        """
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let titles = try doc.query("//book/title/string()").map(\.string)
        XCTAssertEqual(titles, ["Dune", "Emma"])
        let dear = try doc.string("//book[@price > 10]/title")
        XCTAssertEqual(dear, "Emma")

        let stylesheet = """
        <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
          <xsl:template match="/"><n><xsl:value-of select="count(//book)"/></n></xsl:template>
        </xsl:stylesheet>
        """
        let count = try doc.transformed(by: stylesheet).string("/n")
        XCTAssertEqual(count, "2")
    }
}
