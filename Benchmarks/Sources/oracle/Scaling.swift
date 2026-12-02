import Foundation
import XDM
import XPath
import XSLT

/// Time against document SIZE, which is the measurement that tells a
/// constant factor apart from a shape. The CL engine had two
/// quadratics that looked like slowness until they were plotted.
func runScaling() throws {
    func document(elements: Int) -> String {
        var out = "<catalog>"
        for index in 0..<elements {
            out += "<book id=\"\(index)\" price=\"\(Double(index) * 1.5)\">"
                + "<title>Book number \(index)</title><author>Author \(index % 37)</author></book>"
        }
        return out + "</catalog>"
    }

    func time(_ iterations: Int, _ body: () throws -> Void) rethrows -> Double {
        try body()
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<iterations { try body() }
        return (ProcessInfo.processInfo.systemUptime - start) / Double(iterations)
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

    print("\n===== scaling: 2x the input should cost about 2x =====")
    for (name, sheet) in sheets {
        let compiled = try StylesheetCompiler.compile(source: sheet)
        print("\n  \(name):")
        var previous: [String: Double] = [:]
        for size in [250, 500, 1000, 2000] {
            let xml = document(elements: size)
            let tree = try XMLLoader.load(string: xml)
            let iterations = size > 1000 ? 5 : 20
            let phases: [(String, () throws -> Void)] = [
                ("parse", { _ = try XMLLoader.load(string: xml) }),
                ("transform", { _ = try Transformer(compiled).run(on: tree) }),
            ]
            var line = String(format: "    %5d books ", size)
            for (label, body) in phases {
                let each = try time(iterations, body) * 1000
                let ratio = previous[label].map { each / $0 } ?? 0
                line += String(format: " %@ %7.2f ms%@", label as NSString, each,
                               (ratio > 0 ? String(format: " (%.2fx)", ratio) : "     ")
                                as NSString)
                previous[label] = each
            }
            print(line)
        }
    }
}
