import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// XSLT 3.0 §4.4: xsl:strip-space applies to "any document containing a
/// node that is returned by the functions document, doc, or collection",
/// not only to the principal source. The W3C regex-classes stylesheet
/// deep-equals its result with doc()-loaded references under
/// `<xsl:strip-space elements="*"/>`, and could never say <true/> without it.
final class DocumentWhitespaceTests: XCTestCase {
    static func run(_ declaration: String) throws -> String {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(declaration)
          <xsl:template match="/">
            <out n="{count(doc('ref.xml')//text())}" same="{doc('ref.xml') is doc('ref.xml')}"
                 equal="{deep-equal(doc('ref.xml'), parse-xml('&lt;r>&lt;a>1&lt;/a>&lt;/r>'))}"/>
          </xsl:template>
        </xsl:stylesheet>
        """
        var transformer = Transformer(try StylesheetCompiler.compile(source: sheet))
        transformer.documents = { _ in "<r>\n  <a>1</a>\n</r>" }
        let result = try transformer.run(on: try XMLLoader.load(string: "<d/>"))
        return Serializer.serialize(result, method: .xml)
    }

    func testDocLoadedDocumentsAreStripped() throws {
        let stripped = try Self.run(#"<xsl:strip-space elements="*"/>"#)
        XCTAssertTrue(stripped.contains(#"<out equal="true" n="1" same="true"/>"#), stripped)
        let kept = try Self.run("")
        XCTAssertTrue(kept.contains(#"<out equal="false" n="3" same="true"/>"#), kept)
    }
}
