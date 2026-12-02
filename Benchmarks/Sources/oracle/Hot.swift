import Foundation
import XDM
import XPath
import XSLT

/// A loop to point a sampler at. macOS `sample` needs a live process
/// doing the work; a benchmark that finishes in milliseconds gives it
/// nothing to see.
func runHot() throws {
    var xml = "<catalog>"
    for index in 0..<2000 {
        xml += "<book id=\"\(index)\" price=\"\(Double(index) * 1.5)\">"
            + "<title>Book number \(index)</title><author>Author \(index % 37)</author></book>"
    }
    xml += "</catalog>"
    let which = ProcessInfo.processInfo.environment["HOT"] ?? "identity"
    let sheet = which == "filter" ? """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:for-each select="//book[@price > 50]"><xsl:value-of
            select="title"/>|</xsl:for-each></xsl:template>
        </xsl:stylesheet>
        """ : """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy></xsl:template>
        </xsl:stylesheet>
        """
    let compiled = try StylesheetCompiler.compile(source: sheet)
    let tree = try XMLLoader.load(string: xml)
    let deadline = ProcessInfo.processInfo.systemUptime + 25
    var runs = 0
    while ProcessInfo.processInfo.systemUptime < deadline {
        _ = try Transformer(compiled).run(on: tree)
        runs += 1
    }
    print("\(which): \(runs) transforms")
}
