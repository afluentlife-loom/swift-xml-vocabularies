import Foundation
import XDM
import XPath

/// A PROOF-OF-FLOOR for slice-scaffold parsing (the VTD-XML family):
/// scan the raw UTF-8 once, record token boundaries as offsets — no
/// strings, no nodes, no tree. What it measures is the cost a
/// zero-copy source representation cannot go below, side by side with
/// what parse-and-build costs today. The design this
/// floor argued for is now Sources/XDM/Scaffold.swift.
///
/// It understands just enough XML to walk a real document and TRUSTS
/// well-formedness — a real scaffold would check as it scans, which
/// is bounded extra work, not a different shape.
struct Scaffold {
    // One record per token: kind, byte offset, byte length, depth.
    // 16 bytes/token, flat, append-only — the whole "tree".
    enum Kind: UInt8 { case open, close, text, attrName, attrValue, comment, pi, cdata }
    var kinds: [UInt8] = []
    var offsets: [Int32] = []
    var lengths: [Int32] = []
    var depths: [Int32] = []

    mutating func add(_ kind: Kind, _ offset: Int, _ length: Int, _ depth: Int) {
        kinds.append(kind.rawValue)
        offsets.append(Int32(offset))
        lengths.append(Int32(length))
        depths.append(Int32(depth))
    }
}

func scan(_ bytes: [UInt8]) -> Scaffold {
    var s = Scaffold()
    s.kinds.reserveCapacity(bytes.count / 16)
    s.offsets.reserveCapacity(bytes.count / 16)
    s.lengths.reserveCapacity(bytes.count / 16)
    s.depths.reserveCapacity(bytes.count / 16)
    var i = 0, depth = 0
    let n = bytes.count
    func starts(_ pattern: String, at index: Int) -> Bool {
        let p = Array(pattern.utf8)
        guard index + p.count <= n else { return false }
        for k in 0..<p.count where bytes[index + k] != p[k] { return false }
        return true
    }
    while i < n {
        if bytes[i] == UInt8(ascii: "<") {
            if starts("<!--", at: i) {
                let start = i; i += 4
                while i + 2 < n && !starts("-->", at: i) { i += 1 }
                i += 3
                s.add(.comment, start, i - start, depth)
            } else if starts("<![CDATA[", at: i) {
                let start = i; i += 9
                while i + 2 < n && !starts("]]>", at: i) { i += 1 }
                i += 3
                s.add(.cdata, start, i - start, depth)
            } else if starts("<?", at: i) {
                let start = i; i += 2
                while i + 1 < n && !starts("?>", at: i) { i += 1 }
                i += 2
                s.add(.pi, start, i - start, depth)
            } else if starts("</", at: i) {
                i += 2
                let start = i
                while i < n && bytes[i] != UInt8(ascii: ">") { i += 1 }
                depth -= 1
                s.add(.close, start, i - start, depth)
                i += 1
            } else {
                // Open tag: name, then attributes, then > or />.
                i += 1
                let nameStart = i
                while i < n, bytes[i] != UInt8(ascii: ">"), bytes[i] != UInt8(ascii: "/"),
                      bytes[i] != UInt8(ascii: " "), bytes[i] != 0x0A, bytes[i] != 0x09,
                      bytes[i] != 0x0D { i += 1 }
                s.add(.open, nameStart, i - nameStart, depth)
                depth += 1
                // Attributes.
                while i < n, bytes[i] != UInt8(ascii: ">") {
                    if bytes[i] == UInt8(ascii: "/") && i + 1 < n
                        && bytes[i + 1] == UInt8(ascii: ">") {
                        depth -= 1
                        i += 1
                        break
                    }
                    if bytes[i] == UInt8(ascii: " ") || bytes[i] == 0x0A
                        || bytes[i] == 0x09 || bytes[i] == 0x0D {
                        i += 1; continue
                    }
                    let aStart = i
                    while i < n, bytes[i] != UInt8(ascii: "=") { i += 1 }
                    s.add(.attrName, aStart, i - aStart, depth)
                    i += 1                       // =
                    let quote = bytes[i]; i += 1 // " or '
                    let vStart = i
                    while i < n, bytes[i] != quote { i += 1 }
                    s.add(.attrValue, vStart, i - vStart, depth)
                    i += 1
                }
                i += 1
            }
        } else {
            let start = i
            while i < n, bytes[i] != UInt8(ascii: "<") { i += 1 }
            s.add(.text, start, i - start, depth)
        }
    }
    return s
}


func runScaffold() throws {
    try realScaffold()
    try floorScaffold()
}

/// The REAL loader — full checks, namespaces, entity decoding — not
/// the floor scan below it, measured on the same document with the
/// same queries running through the actual XPath evaluator.
func realScaffold() throws {
    let sourcePath = ProcessInfo.processInfo.environment["SOURCE"]!
    let data = try Data(contentsOf: URL(fileURLWithPath: sourcePath))
    let bytes = [UInt8](data)
    let xml = String(decoding: data, as: UTF8.self)
    let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

    print("\n===== the real scaffold loader =====")
    func time(_ label: String, _ iterations: Int, _ body: () throws -> Void) rethrows {
        try body()
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<iterations { try body() }
        print(String(format: "  %-26@ %8.1f ms",
                     label as NSString,
                     (ProcessInfo.processInfo.systemUptime - start) * 1000 / Double(iterations)))
    }
    try time("scaffold load (checked)", 5) { _ = try ScaffoldLoader.load(bytes: bytes) }
    try time("XMLLoader load", 3) { _ = try XMLLoader.load(string: xml) }

    let scaffoldDocument = try ScaffoldLoader.load(bytes: bytes)
    let scaffold = scaffoldDocument.root
    let tree = try XMLLoader.load(string: xml)
    for query in ["count(//w:p)", "count(//w:body/w:p[@w:rsidRDefault])",
                  "string-length(string(/))"] {
        let ir = try XPathParser.parse(query, namespaces: ["w": w])
        var viaScaffold = "", viaTree = ""
        try time("scaffold: \(query)", 3) {
            viaScaffold = try XPathEvaluator.eval(
                ir, XPathEnvironment(contextItem: .node(scaffold)))
                .first?.stringValue ?? ""
        }
        try time("tree:     \(query)", 3) {
            viaTree = try XPathEvaluator.eval(
                ir, XPathEnvironment(contextItem: .node(tree)))
                .first?.stringValue ?? ""
        }
        print("      -> \(viaScaffold) / \(viaTree)  \(viaScaffold == viaTree ? "AGREE" : "*** DISAGREE ***")")
    }
}

func floorScaffold() throws {

    let sourcePath = ProcessInfo.processInfo.environment["SOURCE"]!
    let data = try Data(contentsOf: URL(fileURLWithPath: sourcePath))
    let bytes = [UInt8](data)
    let xml = String(decoding: data, as: UTF8.self)
    print("\n===== slice-scaffold floor vs today's parse =====")
    print("  file: \(bytes.count / 1024) KB")

    var best = Double.greatestFiniteMagnitude
    var scaffold = Scaffold()
    for _ in 0..<5 {
        let t0 = ProcessInfo.processInfo.systemUptime
        scaffold = scan(bytes)
        best = min(best, ProcessInfo.processInfo.systemUptime - t0)
    }
    let elements = scaffold.kinds.filter { $0 == Scaffold.Kind.open.rawValue }.count
    print(String(format: "  scaffold scan   %7.1f ms   %d tokens, %d elements, %d KB",
                 best * 1000, scaffold.kinds.count, elements,
                 scaffold.kinds.count * 13 / 1024))

    let t1 = ProcessInfo.processInfo.systemUptime
    let tree = try XMLLoader.load(string: xml)
    let parse = ProcessInfo.processInfo.systemUptime - t1
    print(String(format: "  parse+build     %7.1f ms", parse * 1000))

    // The same question both ways: every element named w:p.
    let wp = Array("w:p".utf8)
    var count = 0
    let t2 = ProcessInfo.processInfo.systemUptime
    for t in 0..<scaffold.kinds.count where scaffold.kinds[t] == Scaffold.Kind.open.rawValue {
        let off = Int(scaffold.offsets[t]), len = Int(scaffold.lengths[t])
        if len == wp.count {
            var match = true
            for k in 0..<len where bytes[off + k] != wp[k] { match = false; break }
            if match { count += 1 }
        }
    }
    let sliceQuery = ProcessInfo.processInfo.systemUptime - t2
    let t3 = ProcessInfo.processInfo.systemUptime
    let ir = try XPathParser.parse("count(//w:p)",
        namespaces: ["w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"])
    let viaTree = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(tree)))
    let treeQuery = ProcessInfo.processInfo.systemUptime - t3
    print(String(format: "  count(//w:p)    %7.1f ms scaffold  vs %7.1f ms tree   (%@ / %@)",
                 sliceQuery * 1000, treeQuery * 1000,
                 "\(count)" as NSString, viaTree.first?.stringValue ?? "?" as NSString))
}
