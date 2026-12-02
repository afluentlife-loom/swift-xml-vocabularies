import Foundation
import CodeDOM
import XPath

// codedom-bench ROOT [ORACLE-DIR]
//
// Reads every .lisp and .asd under ROOT's src/, test/, tools/ and the
// root .asd files (the census of tools/code-dom-oracle.sh) through
// CodeDocument.read, and prints the whole-tree time, the per-file median
// and the largest file. With ORACLE-DIR, also compares each file's XML
// with ORACLE-DIR/<path>.xml.

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("usage: codedom-bench ROOT [ORACLE-DIR]"); exit(2)
}
let root = URL(fileURLWithPath: args[1])
let oracle = args.count > 2 ? URL(fileURLWithPath: args[2]) : nil

var paths: [String] = []
let fm = FileManager.default
for dir in ["src", "test", "tools"] {
    let base = root.appendingPathComponent(dir)
    guard let e = fm.enumerator(atPath: base.path) else { continue }
    for case let rel as String in e where rel.hasSuffix(".lisp") || rel.hasSuffix(".asd") {
        paths.append(dir + "/" + rel)
    }
}
for f in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where f.hasSuffix(".asd") { paths.append(f) }
paths.sort()

var times: [(String, Double, Int)] = []
var loads: [Double] = []
var identical = 0, differing = 0
let wall0 = Date()
for p in paths {
    let url = root.appendingPathComponent(p)
    let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    let t0 = Date()
    let doc = try CodeDocument.read(contentsOf: url, path: p)
    times.append((p, Date().timeIntervalSince(t0) * 1000, size))
    // the scaffold load alone, again, to split the door's time in two
    let t1 = Date()
    _ = try XPathDocument(scaffold: doc.xml)
    loads.append(Date().timeIntervalSince(t1) * 1000)
    if let oracle {
        let expected = try String(contentsOf: oracle.appendingPathComponent(p + ".xml"), encoding: .utf8)
        if expected == doc.xml { identical += 1 } else { differing += 1; print("DIFFERS \(p)") }
    }
}
let wall = Date().timeIntervalSince(wall0) * 1000 - loads.reduce(0, +)
let ms = times.map(\.1).sorted()
let largest = times.max { $0.2 < $1.2 }!
print(String(format: "files %d  whole tree %.0f ms  median %.2f ms  largest %@ (%d bytes) %.1f ms",
             times.count, wall, ms[ms.count / 2], largest.0, largest.2, largest.1))
let ls = loads.sorted()
print(String(format: "of which the scaffold load: total %.0f ms  median %.2f ms  (the reader alone: total %.0f ms)",
             ls.reduce(0, +), ls[ls.count / 2], times.map(\.1).reduce(0, +) - ls.reduce(0, +)))
let slowest = times.max { $0.1 < $1.1 }!
print(String(format: "slowest %@ %.1f ms", slowest.0, slowest.1))
if oracle != nil { print("identical \(identical) differing \(differing)") }
