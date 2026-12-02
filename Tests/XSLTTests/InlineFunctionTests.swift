import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// Inline function expressions (XPath 3.1 §3.1.7) read by the TEXT parser,
/// which every XSLT expression goes through: the IR existed for the QT3
/// export, the parser had no rule for it (plan-0028 S3).
final class InlineFunctionTests: XCTestCase {

    private func eval(_ expression: String) throws -> String {
        var env = XPathEnvironment()
        env.staticNamespaces = ["xs": "http://www.w3.org/2001/XMLSchema"]
        let ir = try XPathParser.parse(expression, namespaces: env.staticNamespaces)
        return try XPathEvaluator.eval(ir, env).map(\.stringValue).joined(separator: " ")
    }

    func testTypedAndUntypedInlineFunctions() throws {
        XCTAssertEqual(try eval("function($x as xs:integer) as xs:integer { $x * 2 }(21)"), "42")
        XCTAssertEqual(try eval("for-each((1, 2), function($x) { $x + 1 })"), "2 3")
        XCTAssertEqual(try eval("function() { }() => count()"), "0")
        XCTAssertEqual(try eval("let $y := 10 return function($x) { $x + $y }(1)"), "11")
    }

    func testInAStylesheetAClosureOverAParameter() throws {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                            xmlns:xs="http://www.w3.org/2001/XMLSchema">
              <xsl:param name="p" select="2"/>
              <xsl:template match="/">
                <out><xsl:value-of select="let $f := function($v as xs:decimal) { round($v, $p) } return $f(3.14159)"/></out>
              </xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertTrue(out.hasSuffix(">3.14</out>"), out)
    }

    func testAMissingBraceIsXPST0003() {
        XCTAssertThrowsError(try eval("function($x) $x")) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0003")
        }
    }
}
