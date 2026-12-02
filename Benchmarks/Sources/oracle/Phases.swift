import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// Where the time actually goes.
///
/// The headline "3–6× Saxon" is a whole-pipeline number: parse the
/// source, run the transform, serialise the result. Those are three
/// different pieces of engineering and a ratio over their sum says
/// nothing about which one is slow. This splits them.
func runPhases() throws {
    func document(elements: Int) -> String {
        var out = "<catalog>"
        for index in 0..<elements {
            out += "<book id=\"\(index)\" price=\"\(Double(index) * 1.5)\">"
                + "<title>Book number \(index)</title><author>Author \(index % 37)</author></book>"
        }
        return out + "</catalog>"
    }

    func time(_ label: String, _ iterations: Int, _ body: () throws -> Void) rethrows -> Double {
        try body()
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<iterations { try body() }
        let each = (ProcessInfo.processInfo.systemUptime - start) / Double(iterations)
        print(String(format: "    %-30@ %8.3f ms", label as NSString, each * 1000))
        return each
    }

    let sheets: [(String, String)] = [
        ("identity", """
         <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
           <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy></xsl:template>
         </xsl:stylesheet>
         """),
        ("filter", """
         <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
           <xsl:output method="text"/>
           <xsl:template match="/"><xsl:for-each select="//book[@price > 50]"><xsl:value-of
             select="title"/>|</xsl:for-each></xsl:template>
         </xsl:stylesheet>
         """),
    ]

    let processor = try SaxonProcessor()
    let size = 2000
    let xml = document(elements: size)
    let iterations = 5

    print("\n===== where the time goes (\(size) books, release) =====")
    for (name, sheet) in sheets {
        print("\n  \(name):")
        let compiled = try StylesheetCompiler.compile(source: sheet)
        let saxonSheet = try processor.compileStylesheet(fromString: sheet)

        let parse = try time("ours: parse only", iterations) {
            _ = try XMLLoader.load(string: xml)
        }
        let tree = try XMLLoader.load(string: xml)
        let transform = try time("ours: transform only", iterations) {
            _ = try Transformer(compiled).run(on: tree)
        }
        let result = try Transformer(compiled).run(on: tree)
        let serialise = try time("ours: serialise only", iterations) {
            _ = Serializer.serialize(result, method: compiled.outputMethod)
        }
        let whole = try time("ours: all three", iterations) {
            let tree = try XMLLoader.load(string: xml)
            let out = try Transformer(compiled).run(on: tree)
            _ = Serializer.serialize(out, method: compiled.outputMethod)
        }
        let saxon = try time("saxon: all three", iterations) {
            _ = try saxonSheet.transformString(xml)
        }
        print(String(format: "    %-30@ parse %2.0f%%  transform %2.0f%%  serialise %2.0f%%",
                     "share of ours" as NSString,
                     parse / whole * 100, transform / whole * 100, serialise / whole * 100))
        print(String(format: "    %-30@ %5.2fx whole, %5.2fx transform-only",
                     "vs saxon" as NSString, whole / saxon, transform / saxon))
    }
}
