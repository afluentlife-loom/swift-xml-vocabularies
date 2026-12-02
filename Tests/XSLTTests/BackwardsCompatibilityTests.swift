import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// XSLT 1.0 behaviour (XSLT 3.0 §3.9): an element whose effective version
/// is below 2.0 is evaluated in XPath 1.0 compatibility mode, and
/// xsl:value-of and value templates take the first item (plan-0028 S3).
final class BackwardsCompatibilityTests: XCTestCase {

    private func run(_ select: String, version: String = "1.0") throws -> String {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/"><out><xsl:value-of select="\(select)" version="\(version)"/></out></xsl:template>
            </xsl:stylesheet>
            """, document: "<d><n>1</n><n>2</n><s>x</s></d>")
        return String(out.drop { $0 != ">" }.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testFirstItemArithmeticComparisonsAndArguments() throws {
        XCTAssertEqual(try run("//n"), "<out>1</out>")
        XCTAssertEqual(try run("//n", version: "2.0"), "<out>1 2</out>")
        XCTAssertEqual(try run("//n + 1"), "<out>2</out>")
        XCTAssertEqual(try run("//s + 1"), "<out>NaN</out>")
        XCTAssertEqual(try run("(1 + 1) instance of xs:double"
                               .replacingOccurrences(of: "xs:", with: "Q{http://www.w3.org/2001/XMLSchema}")),
                       "<out>true</out>")
        XCTAssertEqual(try run("1 = true()"), "<out>true</out>")
        XCTAssertEqual(try run("'' = false()"), "<out>true</out>")
        XCTAssertEqual(try run("substring(//n, 1)"), "<out>1</out>")
    }
}
