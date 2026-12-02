import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// The SMALL-document case, which is the one an app actually runs: a
/// list of twenty rows, re-rendered on every edit. A fixed per-
/// transform cost that vanishes at 2000 books dominates here.
func runSmall() throws {
    let sheet = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:output method="text"/>
      <xsl:template match="/"><xsl:for-each select="//book"><xsl:value-of
        select="title"/>|</xsl:for-each></xsl:template>
    </xsl:stylesheet>
    """
    var xml = "<catalog>"
    for index in 0..<20 { xml += "<book><title>T\(index)</title></book>" }
    xml += "</catalog>"

    let compiled = try StylesheetCompiler.compile(source: sheet)
    let tree = try XMLLoader.load(string: xml)
    let processor = try SaxonProcessor()
    let saxonSheet = try processor.compileStylesheet(fromString: sheet)

    func time(_ label: String, _ body: () throws -> Void) rethrows {
        try body()
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<300 { try body() }
        let each = (ProcessInfo.processInfo.systemUptime - start) / 300
        print(String(format: "    %-34@ %7.3f ms", label as NSString, each * 1000))
    }

    print("\n===== a 20-row document, 300 transforms =====")
    try time("ours: run(on:) [spawns a thread]") { _ = try Transformer(compiled).run(on: tree) }
    try time("ours: the traversal alone") {
        _ = try Transformer(compiled).runOnThisThread(on: tree)
    }
    try time("saxon: transformString") { _ = try saxonSheet.transformString(xml) }
}
