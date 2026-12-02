import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// xsl:evaluate (XSLT 3.0 §10.4): plan-0028 S3.
final class EvaluateTests: XCTestCase {

    private func run(_ body: String) throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs">
              <xsl:variable name="hidden" select="'in scope here, not there'"/>
              <xsl:template match="/"><out>\(body)</out></xsl:template>
            </xsl:stylesheet>
            """, document: "<d><e>5</e></d>")
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testTheTargetExpressionItsParametersAndFocus() throws {
        XCTAssertEqual(try run("<xsl:evaluate xpath=\"'2 + 2'\"/>"), "<out>4</out>")
        XCTAssertEqual(try run("<xsl:evaluate xpath=\"'e * $n'\" context-item=\"d\">"
                               + "<xsl:with-param name=\"n\" select=\"3\"/></xsl:evaluate>"), "<out>15</out>")
        // the with-params map wins over xsl:with-param (§10.4.1)
        XCTAssertEqual(try run("<xsl:evaluate xpath=\"'$p'\" with-params=\"map{xs:QName('p'): 42}\">"
                               + "<xsl:with-param name=\"p\" select=\"6\"/></xsl:evaluate>"), "<out>42</out>")
    }

    func testStaticErrorsAndScope() {
        for xpath in ["'1 +'", "'$hidden'"] {
            XCTAssertThrowsError(try run("<xsl:evaluate xpath=\"\(xpath)\"/>"), xpath) {
                XCTAssertEqual(Transformer.errorCode(of: $0).value, "XTDE3160")
            }
        }
        // no context item unless one is given
        XCTAssertThrowsError(try run("<xsl:evaluate xpath=\"'.'\"/>")) {
            XCTAssertEqual(Transformer.errorCode(of: $0).value, "XPDY0002")
        }
    }
}
