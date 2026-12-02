import XCTest
import XDM
import XPath
@testable import XSLT

/// Showing what you queried, and querying what you transformed.
///
/// The two ends the corpus never joins: it feeds strings in and
/// compares strings out, so the composition a UI actually performs —
/// parse, query, display the node; transform, then query the RESULT —
/// had no test anywhere.
final class DisplayTests: XCTestCase {

    private let xml = """
    <catalog xmlns:m="urn:meta">
      <book id="1" m:src="x"><title>Dune</title></book>
      <book id="2"><title>Emma</title></book>
    </catalog>
    """

    private let toList = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:template match="/">
        <ul><xsl:for-each select="//book"><li><xsl:value-of select="title"/></li></xsl:for-each></ul>
      </xsl:template>
    </xsl:stylesheet>
    """

    func testFragmentHasNoXMLDeclaration() throws {
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let book = try XCTUnwrap(try doc.first("//book[1]")?.node)
        let text = try XCTUnwrap(book.xmlString)
        XCTAssertFalse(text.contains("<?xml"))
        XCTAssertTrue(text.hasPrefix("<book "))
        XCTAssertTrue(text.contains("<title>Dune</title>"))
    }

    func testFragmentRedeclaresNamespacesItUses() throws {
        // The prefix is bound on the ANCESTOR. A fragment that dropped
        // the declaration would not parse back.
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let book = try XCTUnwrap(try doc.first("//book[1]")?.node)
        let text = try XCTUnwrap(book.xmlString)
        XCTAssertTrue(text.contains("xmlns:m=\"urn:meta\""))
        XCTAssertNoThrow(try XPathDocument(string: text))
    }

    func testTransformResultIsQueryable() throws {
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let out = try doc.transformed(by: toList)
        XCTAssertEqual(try out.query("//li/string()").map(\.string), ["Dune", "Emma"])
        // And displayable, by the same route as any other node.
        let list = try XCTUnwrap(try out.first("//ul")?.node)
        XCTAssertEqual(list.xmlString, "<ul><li>Dune</li><li>Emma</li></ul>")
    }

    func testParametersReachTheStylesheetThroughTheFacade() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:param name="min" select="0"/>
          <xsl:template match="/"><out><xsl:for-each select="//book[@id > $min]">
            <t><xsl:value-of select="title"/></t></xsl:for-each></out></xsl:template>
        </xsl:stylesheet>
        """
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let out = try doc.transformed(
            by: sheet, parameters: ["min": XPathValue(item: .atomic(.number(.double(1))))])
        XCTAssertEqual(try out.query("//t/string()").map(\.string), ["Emma"])
    }

    func testTransformOutputCanBeTransformedAgain() throws {
        let upper = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><n><xsl:value-of select="count(//li)"/></n></xsl:template>
        </xsl:stylesheet>
        """
        let doc = try XPathDocument(string: xml, preserveWhitespace: false)
        let twice = try doc.transformed(by: toList).transformed(by: upper)
        XCTAssertEqual(try twice.string("//n"), "2")
    }
}
