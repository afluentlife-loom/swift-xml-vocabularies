import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// fn:current-output-uri (XSLT 3.0 §25.3.1): plan-0028 S3.
final class CurrentOutputURITests: XCTestCase {

    func testSetByResultDocumentAbsentInFunctionsGlobalsAndPatterns() throws {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xmlns:f="urn:f" exclude-result-prefixes="f">
              <xsl:variable name="global" select="string(current-output-uri())"/>
              <xsl:function name="f:uri"><xsl:sequence select="string(current-output-uri())"/></xsl:function>
              <xsl:template match="/">
                <xsl:variable name="local" select="current-output-uri()"/>
                <out t="{current-output-uri()}" g="{$global}" f="{f:uri()}" l="{$local}">
                  <xsl:apply-templates select="d"/>
                </out>
                <xsl:result-document href="sub/two.xml"><two u="{current-output-uri()}"/></xsl:result-document>
              </xsl:template>
              <xsl:template match="d[empty(current-output-uri())]"><p/></xsl:template>
            </xsl:stylesheet>
            """)
        var transformer = Transformer(compiled)
        transformer.baseOutputURI = "file:///out/main.xml"
        let result = try transformer.resultDocuments(from: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(Serializer.serialize(result.principal, method: .xml),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<out f=\"\" g=\"\" l=\"file:///out/main.xml\" "
                       + "t=\"file:///out/main.xml\"><p/></out>")
        XCTAssertEqual((result.secondary.first?.document as? TreeNode).map { Serializer.serialize($0, method: .xml) },
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<two u=\"file:///out/sub/two.xml\"/>")
    }
}
