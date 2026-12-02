import Foundation
import XDM
import XPath
import XSLT

/// The real workload split into its phases — attribution by
/// measurement, after two rounds of attribution by sample proved
/// approximate.
func runRealPhases() throws {
    let environment = ProcessInfo.processInfo.environment
    let sourcePath = environment["SOURCE"]!, sheetPath = environment["SHEET"]!
    let xml = try String(contentsOfFile: sourcePath, encoding: .utf8)
    let sheet = try String(contentsOfFile: sheetPath, encoding: .utf8)
    let base = URL(fileURLWithPath: sheetPath).deletingLastPathComponent()
    let resolve: (String) throws -> String = { href in
        try String(contentsOf: base.appendingPathComponent(href), encoding: .utf8)
    }
    func time(_ label: String, _ body: () throws -> Void) rethrows {
        let start = ProcessInfo.processInfo.systemUptime
        try body()
        print(String(format: "  %-22@ %9.1f ms", label as NSString,
                     (ProcessInfo.processInfo.systemUptime - start) * 1000))
    }
    var compiled: Stylesheet!
    try time("compile stylesheet") { compiled = try StylesheetCompiler.compile(source: sheet, resolve: resolve) }
    var tree: TreeNode!
    try time("parse source") { tree = try XMLLoader.load(string: xml) }
    var result: TreeNode!
    try time("transform") { result = try Transformer(compiled).run(on: tree) }
    try time("serialise") {
        _ = Serializer.serialize(result, method: compiled.outputMethod,
                                 characterMap: compiled.characterMap)
    }
}
