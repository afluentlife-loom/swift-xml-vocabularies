import XCTest
import XDM
import XPath
@testable import XSLT

/// F&O 3.1 §15.3 — one value per execution.
final class CurrentDateTimeTests: XCTestCase {

    private let sheet = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:output method="text"/>
      <xsl:template match="/"><xsl:for-each select="//i"><xsl:value-of
        select="current-dateTime()"/>|</xsl:for-each></xsl:template>
    </xsl:stylesheet>
    """

    func testOneValuePerExecution() throws {
        // It was computed inside XPathEnvironment.init, which
        // Focus.environment calls on EVERY access — so a transform
        // over 100 nodes produced 100 timestamps and read the clock
        // 100 times to do it.
        let xml = "<d>" + String(repeating: "<i/>", count: 100) + "</d>"
        let out = try Transformer.transform(stylesheet: sheet, document: xml)
        let stamps = Set(out.split(separator: "|").map(String.init))
        XCTAssertEqual(stamps.count, 1, "saw \(stamps.count) distinct values")
    }

    func testSeparateExecutionsMayDiffer() throws {
        // The other half: pinning must be per EXECUTION, not per
        // Transformer or per process.
        let one = try Transformer.transform(stylesheet: sheet, document: "<d><i/></d>")
        Thread.sleep(forTimeInterval: 0.01)
        let two = try Transformer.transform(stylesheet: sheet, document: "<d><i/></d>")
        XCTAssertNotEqual(one, two)
    }
}
