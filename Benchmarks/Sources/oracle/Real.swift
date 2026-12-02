import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// A REAL-SIZED workload: a 3.1 MB flat-OPC WordprocessingML manual
/// through an outline-fixing stylesheet — the pair in
/// Benchmarks/workload/ (`make-workload.swift` writes the document,
/// `outline.xsl` is the stylesheet), or any SOURCE and SHEET you point
/// it at.
///
/// Synthetic benchmarks answer "how fast is this shape". This answers
/// "does it work, and how fast, on the kind of thing someone is really
/// doing" — which is a different question and the one that decides
/// whether any of the earlier numbers matter.
func runReal() throws {
    let environment = ProcessInfo.processInfo.environment
    let sourcePath = environment["SOURCE"] ?? ""
    let sheetPath = environment["SHEET"] ?? ""
    guard !sourcePath.isEmpty, !sheetPath.isEmpty else {
        print("set SOURCE and SHEET"); return
    }
    let xml = try String(contentsOfFile: sourcePath, encoding: .utf8)
    let sheet = try String(contentsOfFile: sheetPath, encoding: .utf8)
    let base = URL(fileURLWithPath: sheetPath).deletingLastPathComponent()
    print("\n===== \(URL(fileURLWithPath: sheetPath).lastPathComponent) over "
          + "\(URL(fileURLWithPath: sourcePath).lastPathComponent) "
          + "(\(xml.count / 1024) KB) =====")

    // Modules resolve beside the stylesheet, which is where a person
    // writing one puts them.
    let resolve: (String) throws -> String = { href in
        try String(contentsOf: base.appendingPathComponent(href), encoding: .utf8)
    }

    func time(_ label: String, _ body: () throws -> String) -> String? {
        do {
            let start = ProcessInfo.processInfo.systemUptime
            let out = try body()
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            print(String(format: "  %-12@ %8.1f ms   %8d bytes out",
                         label as NSString, elapsed, out.utf8.count))
            return out
        } catch {
            print("  \(label)  REFUSED: \(error)")
            return nil
        }
    }

    // Saxon writes no newline after the XML declaration; this serializer
    // does by default. Compared against Saxon, so off: the one oracle's
    // habit is one flag (SerializationParameters.newlineAfterXMLDeclaration).
    func parameters(_ compiled: Stylesheet) -> SerializationParameters {
        var parameters = compiled.serialization
        parameters.newlineAfterXMLDeclaration = false
        return parameters
    }

    let ours = time("this engine") {
        let compiled = try StylesheetCompiler.compile(source: sheet, resolve: resolve)
        let tree = try XMLLoader.load(string: xml)
        let result = try Transformer(compiled).run(on: tree)
        return try Serializer.serialize(result, parameters: parameters(compiled))
    }
    // The same transform through the PIECE-TABLE sink, from a SCAFFOLD
    // source — the pairing the design intends: slices in, records over
    // slices out, and xsl:copy-of a source subtree is a record blit.
    let pieces = time("pieces") {
        let compiled = try StylesheetCompiler.compile(source: sheet, resolve: resolve)
        let scaffold = try ScaffoldLoader.load(string: xml)
        let result = try Transformer(compiled).runPieces(on: scaffold.root)
        return try Serializer.serialize(result, parameters: parameters(compiled))
    }
    // Two variables, compared one at a time. "pieces" above changes the
    // SOURCE (scaffold for tree) and the SINK (pieces for tree) at once,
    // and a difference there once read as the sink's when it was the
    // source's (namespace nodes a scaffold copy dropped; fixed). The
    // sinks over one tree source must be byte-identical. The two
    // sources may differ in attribute ORDER only: XMLParser reports
    // attributes as a dictionary, so the tree loader sorts them, while
    // the scaffold keeps document order (XML 1.0 §3.1: not significant).
    let sameSourcePieces = time("pieces/tree") {
        let compiled = try StylesheetCompiler.compile(source: sheet, resolve: resolve)
        let tree = try XMLLoader.load(string: xml)
        let result = try Transformer(compiled).runPieces(on: tree)
        return try Serializer.serialize(result, parameters: parameters(compiled))
    }
    if let ours, let sameSourcePieces {
        print(ours == sameSourcePieces
              ? "  sinks (tree source): IDENTICAL"
              : "  sinks (tree source) DIFFER (\(ours.utf8.count) vs "
                + "\(sameSourcePieces.utf8.count) bytes)")
    }
    if let ours, let pieces {
        print(ours == pieces
              ? "  sources (tree vs scaffold): IDENTICAL"
              : ours.utf8.count == pieces.utf8.count
                ? "  sources (tree vs scaffold): same length, bytes differ (expected: attribute order)"
                : "  sources (tree vs scaffold) DIFFER (\(ours.utf8.count) vs "
                  + "\(pieces.utf8.count) bytes)")
    }
    let processor = try SaxonProcessor()
    let saxon = time("saxon") {
        // From the FILE, so Saxon resolves includes against it the way
        // the stylesheet expects.
        try processor.transform(sourceFile: sourcePath, stylesheetFile: sheetPath)
    }

    if let ours, let saxon {
        try ours.write(toFile: "/tmp/real-ours.xml", atomically: true, encoding: .utf8)
        try saxon.write(toFile: "/tmp/real-saxon.xml", atomically: true, encoding: .utf8)
        print(ours == saxon
              ? "  outputs: IDENTICAL"
              : "  outputs differ — /tmp/real-ours.xml vs /tmp/real-saxon.xml")
    }
}
