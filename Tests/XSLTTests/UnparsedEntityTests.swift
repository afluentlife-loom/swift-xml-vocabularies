import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// fn:unparsed-entity-uri and -public-id (XSLT 3.0 §20.2.6-7): the
/// document's NDATA entities, the system identifier resolved against its
/// base URI; XSLT's alone (plan-0028 S3).
final class UnparsedEntityTests: XCTestCase {

    static let source = """
        <?xml version="1.0"?>
        <!DOCTYPE doc [
          <!NOTATION gif SYSTEM "gif">
          <!ENTITY pic PUBLIC "-//P//EN" "../img/p.gif" NDATA gif>
          <!ELEMENT doc (#PCDATA)>
        ]>
        <doc/>
        """

    func testInAStylesheet() throws {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/"><out><xsl:value-of select="unparsed-entity-uri('pic'),
                unparsed-entity-public-id('pic'), unparsed-entity-uri('none') = ''"/></out></xsl:template>
            </xsl:stylesheet>
            """)
        let document = try XMLLoader.load(string: Self.source)
        document.documentURI = "file:///s/dir/d.xml"
        XCTAssertTrue(Serializer.serialize(try Transformer(compiled).run(on: document), method: .xml)
            .hasSuffix("<out>file:///s/img/p.gif -//P//EN true</out>"))
    }

    func testNotInPlainXPath() throws {
        let document = try XMLLoader.load(string: Self.source)
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("unparsed-entity-uri('pic')"),
                                                     XPathEnvironment(contextItem: .node(document)))) {
            XCTAssertEqual(($0 as? XDMError)?.code.value, "XPST0017")
        }
    }
}
