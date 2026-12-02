import Foundation
import XDM
import XPath
import XSLT

func runStability() throws {
    let sheet = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:output method="text"/>
      <xsl:template match="/"><xsl:for-each select="//i"><xsl:value-of
        select="current-dateTime()"/>|</xsl:for-each></xsl:template>
    </xsl:stylesheet>
    """
    var xml = "<d>"
    for _ in 0..<400 { xml += "<i/>" }
    xml += "</d>"
    let out = try Transformer.transform(stylesheet: sheet, document: xml)
    let stamps = Set(out.split(separator: "|").map(String.init))
    print("distinct current-dateTime() in ONE transform: \(stamps.count) (must be 1)")
    print("  value: \(stamps.first ?? "-")")
    // Two separate executions must be free to differ.
    let again = try Transformer.transform(stylesheet: sheet, document: "<d><i/></d>")
    print("  a second execution: \(again.replacingOccurrences(of: "|", with: ""))")
}
