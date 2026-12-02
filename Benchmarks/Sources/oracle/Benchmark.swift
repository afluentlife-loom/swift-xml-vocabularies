import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// Like-for-like throughput: precompiled stylesheet, source STRING in,
/// result STRING out — the shape both engines expose and the one an
/// app actually performs. Both parse the source on every call, so the
/// XML parser is inside the measurement for both.
private func time(_ label: String, iterations: Int, _ body: () throws -> Void) rethrows -> Double {
    // One warm-up: Saxon's GraalVM image and this engine's lazy tables
    // both pay a first-call cost that is not throughput.
    try body()
    let start = ProcessInfo.processInfo.systemUptime
    for _ in 0..<iterations { try body() }
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    print(String(format: "  %-26@ %8.3f ms/transform", label as NSString,
                 elapsed * 1000 / Double(iterations)))
    return elapsed / Double(iterations)
}

private func document(elements: Int) -> String {
    var out = "<catalog>"
    for index in 0..<elements {
        out += "<book id=\"\(index)\" price=\"\(Double(index) * 1.5)\">"
            + "<title>Book number \(index)</title><author>Author \(index % 37)</author></book>"
    }
    return out + "</catalog>"
}

func runBenchmark() throws {
    let workloads: [(name: String, sheet: String, sizes: [Int])] = [
        ("identity", """
         <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
           <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy></xsl:template>
         </xsl:stylesheet>
         """, [100, 2000]),
        ("value-of + predicate", """
         <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
           <xsl:output method="text"/>
           <xsl:template match="/"><xsl:for-each select="//book[@price > 50]"><xsl:value-of
             select="title"/>|</xsl:for-each></xsl:template>
         </xsl:stylesheet>
         """, [100, 2000]),
        ("group + sort", """
         <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
           <xsl:template match="/"><out><xsl:for-each-group select="//book" group-by="author">
             <xsl:sort select="current-grouping-key()"/>
             <g n="{current-grouping-key()}" c="{count(current-group())}"/>
           </xsl:for-each-group></out></xsl:template>
         </xsl:stylesheet>
         """, [100, 2000]),
    ]

    let processor = try SaxonProcessor()
    print("\n===== throughput: this engine vs Saxon HE 12.9 =====")
    print("  (debug build of this engine; Saxon is a release native image)\n")
    for workload in workloads {
        let compiledSaxon = try processor.compileStylesheet(fromString: workload.sheet)
        let compiledOurs = try StylesheetCompiler.compile(source: workload.sheet)
        for size in workload.sizes {
            let xml = document(elements: size)
            let iterations = size > 1000 ? 5 : 40
            print("  \(workload.name), \(size) books:")
            let ours = try time("this engine", iterations: iterations) {
                let tree = try XMLLoader.load(string: xml)
                let result = try Transformer(compiledOurs).run(on: tree)
                _ = Serializer.serialize(result, method: compiledOurs.outputMethod)
            }
            let saxon = try time("saxon", iterations: iterations) {
                _ = try compiledSaxon.transformString(xml)
            }
            print(String(format: "  %-26@ %8.2fx\n", "ratio (ours/saxon)" as NSString, ours / saxon))
        }
    }

}
