import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// An embedded stylesheet module (XSLT 3.0 §3.13): the xsl:stylesheet
/// element of a document, named by its id, compiled as the principal module
/// with the namespaces in scope where it stands (plan-0028 S3).
final class EmbeddedStylesheetTests: XCTestCase {

    static let document = """
        <doc xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:p="urn:p">
          <head>
            <xsl:stylesheet id="style1" version="3.0">
              <xsl:template match="/"><out><xsl:value-of select="count(//p:item)"/></out></xsl:template>
            </xsl:stylesheet>
          </head>
          <p:item/><p:item/>
        </doc>
        """

    func testTheElementWithTheIdIsThePrincipalModule() throws {
        let host = try XMLLoader.load(string: Self.document)
        let compiled = try StylesheetCompiler.compile(document: host, embeddedID: "style1")
        let result = try Transformer(compiled).run(on: host)
        XCTAssertEqual(Serializer.serialize(result, method: .xml),
                       // `p` is in scope on the literal result element, so copied
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<out xmlns:p=\"urn:p\">2</out>")
    }

    func testNoSuchIdIsNotAStylesheet() throws {
        let host = try XMLLoader.load(string: Self.document)
        XCTAssertThrowsError(try StylesheetCompiler.compile(document: host, embeddedID: "nope")) {
            guard case XSLTError.notAStylesheet = $0 else { return XCTFail("\($0)") }
        }
    }
}
