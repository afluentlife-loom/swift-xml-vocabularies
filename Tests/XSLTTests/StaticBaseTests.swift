import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// An expression's static base URI is where it was WRITTEN (XSLT 3.0
/// §5.1): its module's base resolved through every xml:base above it — not
/// the principal module's, which is all a run's environment carries
/// (plan-0028 S3, `XPathIR.withStaticBase`).
final class StaticBaseTests: XCTestCase {

    private func run(_ sheet: String, base: String, modules: [String: String] = [:]) throws -> String {
        let compiled = try StylesheetCompiler.compile(
            source: sheet, baseURI: base,
            resolve: { href in
                guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
                return text
            })
        let out = Serializer.serialize(try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>")),
                                       method: .xml)
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testXMLBaseOnTheStylesheetAndOnAnElement() throws {
        XCTAssertEqual(try run("""
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xml:base="http://example.org/tests/">
              <xsl:template match="/">
                <out><xsl:value-of select="resolve-uri('a.xml')"/>
                  <in xsl:use-when="true()"><xsl:value-of select="static-base-uri()" xml:base="sub/"/></in></out>
              </xsl:template>
            </xsl:stylesheet>
            """, base: "file:///s/main.xsl"),
            "<out>http://example.org/tests/a.xml<in>http://example.org/tests/sub/</in></out>")
    }

    func testAnIncludedModuleHasItsOwnBase() throws {
        let included = """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template name="where"><x><xsl:value-of select="static-base-uri()"/></x></xsl:template>
            </xsl:stylesheet>
            """
        XCTAssertEqual(try run("""
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:include href="lib/inc.xsl"/>
              <xsl:template match="/"><out><y><xsl:value-of select="static-base-uri()"/></y>
                <xsl:call-template name="where"/></out></xsl:template>
            </xsl:stylesheet>
            """, base: "file:///s/main.xsl", modules: ["file:///s/lib/inc.xsl": included]),
            "<out><y>file:///s/main.xsl</y><x>file:///s/lib/inc.xsl</x></out>")
    }
    /// An element a literal result element constructs has the static base
    /// of where it was written, its own xml:base on top (§11.1.2).
    func testAConstructedElementsBaseURI() throws {
        XCTAssertEqual(try run("""
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xml:base="http://example.org/main/">
              <xsl:template match="/">
                <xsl:variable name="e" as="element()"><e xml:base="sub/"><f/></e></xsl:variable>
                <out><xsl:value-of select="base-uri($e), base-uri($e/f)"/></out>
              </xsl:template>
            </xsl:stylesheet>
            """, base: "file:///s/main.xsl"),
            "<out>http://example.org/main/sub/ http://example.org/main/sub/</out>")
    }
}
