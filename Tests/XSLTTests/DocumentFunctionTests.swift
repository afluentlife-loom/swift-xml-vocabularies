import XCTest
import XDM
import XPath
@testable import XSLT

/// `fn:doc`, `document()`, `fn:doc-available` — reading other
/// documents, which is how an app splits its data across files.
final class DocumentFunctionTests: XCTestCase {

    private let library = [
        "authors.xml": "<authors><a id='1'>Herbert</a><a id='2'>Austen</a></authors>",
    ]

    private let books = "<c><book author='2'><title>Emma</title></book></c>"

    private func run(_ body: String, resolving: Bool = true) throws -> String {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """
        let document = try XPathDocument(string: books, preserveWhitespace: false)
        let library = self.library
        return try document.transformed(by: sheet, documents: resolving ? { href in
            guard let text = library[href] else { throw XDMError(.FODC0002, href) }
            return text
        } : nil).root.stringValue
    }

    func testDocReadsAnotherDocument() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of
            select="count(doc('authors.xml')//a)"/></xsl:template>
        """), "2")
    }

    func testAJoinAcrossDocuments() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//book"><xsl:variable name="b"
            select="."/><xsl:value-of select="doc('authors.xml')//a[@id=$b/@author]"
            /></xsl:for-each></xsl:template>
        """), "Austen")
    }

    func testTheSameURIYieldsTheSameNODE() throws {
        // §16.1. Not an optimisation: a second parse returns an equal
        // document that `is` and generate-id() both call different.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of
            select="doc('authors.xml') is doc('authors.xml')"/></xsl:template>
        """), "true")
    }

    func testWithoutAResolverItSaysSo() throws {
        // FODC0002, not an empty result — a caller asking for a
        // document and getting nothing would read it as an empty one.
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:value-of select="count(doc('x.xml'))"/></xsl:template>
        """, resolving: false)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODC0002)
        }
    }

    func testDocAvailableAnswersRatherThanRaising() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of select="doc-available('authors.xml')"
            />/<xsl:value-of select="doc-available('missing.xml')"/></xsl:template>
        """), "true/false")
    }

    func testTheLoadedDocumentKnowsWhereItCameFrom() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of
            select="base-uri(doc('authors.xml'))"/></xsl:template>
        """), "authors.xml")
    }

    /// `xsl:strip-space` strips a COPY of the source; the copy is still
    /// the document that was loaded, with its URI, so its base URI,
    /// document-uri and a document() reference relative to one of its
    /// nodes are what they are without stripping (document-0116, -0120,
    /// -0204). Both sinks, which share the stripping owner.
    func testAStrippedSourceKeepsItsURI() throws {
        for strip in ["", #"<xsl:strip-space elements="*"/>"#] {
            let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output method="text"/>\(strip)
              <xsl:template match="/"><o><xsl:value-of separator="|" select="base-uri(/c), document-uri(/),
                  document(string(c/ref), c/ref)//a"/></o></xsl:template>
            </xsl:stylesheet>
            """)
            let source = try XMLLoader.load(string: "<c> <ref>authors.xml</ref> </c>")
            source.documentURI = "file:///data/books.xml"
            var transformer = Transformer(compiled)
            let library = self.library
            transformer.documents = { uri in
                guard uri == "file:///data/authors.xml" else { throw XDMError(.FODC0002, uri) }
                return library["authors.xml"]!
            }
            let expected = "file:///data/books.xml|file:///data/books.xml|Herbert|Austen"
            XCTAssertEqual(try transformer.run(on: source).stringValue, expected, strip)
            XCTAssertEqual(try transformer.runPieces(on: source).stringValue, expected, strip)
        }
    }
}
