import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// The real workload at several SIZES.
///
/// 54x Saxon on the full document, against 3-4x on synthetic ones,
/// says the real stylesheet exercises something the synthetic ones do
/// not. Whether that something is a constant or a SHAPE is the first
/// question, and only truncation answers it.
func runTruncated() throws {
    let environment = ProcessInfo.processInfo.environment
    let sourcePath = environment["SOURCE"]!, sheetPath = environment["SHEET"]!
    let sheet = try String(contentsOfFile: sheetPath, encoding: .utf8)
    let base = URL(fileURLWithPath: sheetPath).deletingLastPathComponent()
    let resolve: (String) throws -> String = { href in
        try String(contentsOf: base.appendingPathComponent(href), encoding: .utf8)
    }
    let processor = try SaxonProcessor()

    // Cut the body down with Saxon, so the truncation itself is not
    // this engine's work and cannot colour the measurement.
    let cutter = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
                    version="2.0">
      <xsl:param name="keep" select="500"/>
      <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy></xsl:template>
      <xsl:template match="w:body">
        <xsl:copy><xsl:apply-templates select="@*|*[position() &lt;= $keep]"/></xsl:copy>
      </xsl:template>
    </xsl:stylesheet>
    """
    let compiledOurs = try StylesheetCompiler.compile(source: sheet, resolve: resolve)

    print("\n===== the real stylesheet at several sizes =====")
    var previous: Double = 0
    for keep in [250, 500, 1000, 2000] {
        let cut = try processor.compileStylesheet(fromString:
            cutter.replacingOccurrences(of: "select=\"500\"", with: "select=\"\(keep)\""))
        let xml = try cut.transformFile(sourcePath)
        let tree = try XMLLoader.load(string: xml)
        let start = ProcessInfo.processInfo.systemUptime
        _ = try Transformer(compiledOurs).run(on: tree)
        let each = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let ratio = previous > 0 ? each / previous : 0
        print(String(format: "  %5d paragraphs  %9.1f ms%@", keep, each,
                     ratio > 0 ? String(format: "   (%.2fx for 2x the input)", ratio) as NSString
                               : "" as NSString))
        previous = each
    }
}
