import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// A stylesheet function call runs THAT function's body, whatever order
/// the functions are declared in.
///
/// Until 2026-10-21 the call indexed the declarations (document order)
/// by the row id (FunctionPrePass.winners' order: precedence, name,
/// arity), so declaring my:pair before my:hidden ran my:square's body for
/// my:pair(1, 2) and answered 1. Found by N5's initial-function pins.
final class FunctionOrderTests: XCTestCase {
    func testEachCallRunsItsOwnFunction() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                        xmlns:my="urn:my" exclude-result-prefixes="my">
          <xsl:function name="my:zeta"><xsl:param name="a"/><xsl:sequence select="'z' || $a"/></xsl:function>
          <xsl:function name="my:pair" as="item()*">
            <xsl:param name="a"/><xsl:param name="b"/><xsl:sequence select="$a, $b"/>
          </xsl:function>
          <xsl:function name="my:square"><xsl:param name="n"/><xsl:sequence select="$n * $n"/></xsl:function>
          <xsl:function name="my:alpha"><xsl:param name="a"/><xsl:sequence select="'a' || $a"/></xsl:function>
          <xsl:template match="/"><o><xsl:value-of
            select="my:pair(1, 2), my:square(12), my:zeta(1), my:alpha(1)" separator="|"/></o></xsl:template>
        </xsl:stylesheet>
        """
        XCTAssertEqual(try Transformer.transform(stylesheet: sheet, document: "<d/>"),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<o>1|2|144|z1|a1</o>")
    }
}
