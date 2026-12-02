// xquery-parity (plan-0036): the generated parser held to the CL engine's
// IR, over an export the repository does not commit.
//
//   swift run -c release xquery-parity xquery qt3-xquery-cases.json [ROWS.tsv]
//   swift run -c release xquery-parity xpath  qt3-universe.json     [ROWS.tsv]
//   swift run -c release xquery-parity oracle qt3-universe.json qt3-xpath-oracle.json [ROWS.tsv]
//   swift run -c release xquery-parity oracle40 qt4-xpath-oracle.json [ROWS.tsv]
//   swift run -c release xquery-parity time   qt3-universe.json [REPEAT]
//   swift run xquery-parity read xquery|xpath TEXT
//
// xquery and xpath print the counts by kind and outcome and, given ROWS,
// write one row per expression: kind, set, name, outcome, the first
// difference. time parses every universe expression in XPath mode (H4).
import Foundation
import XQueryParser

func load(_ path: String) -> JSON {
    do {
        return try JSON.parse(Data(contentsOf: URL(fileURLWithPath: path)))
    } catch {
        FileHandle.standardError.write(Data("xquery-parity: \(path): \(error)\n".utf8))
        exit(2)
    }
}

func report(_ rows: [Parity.Row], _ dump: String?) {
    var counts: [String: [String: Int]] = [:]
    for r in rows { counts[r.kind, default: [:]][r.outcome.label, default: 0] += 1 }
    for (kind, c) in counts.sorted(by: { $0.key < $1.key }) {
        let total = c.values.reduce(0, +)
        print("\(kind): \(c.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) (of \(total))")
    }
    let same = rows.filter { if case .same = $0.outcome { return true } else { return false } }.count
    let oracle = rows.filter { if case .noOracle = $0.outcome { return false } else { return true } }.count
    print("all: same \(same) of \(oracle) with IR")
    if let dump {
        var out = ""
        for r in rows {
            let detail = r.outcome.detail.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            out += "\(r.kind)\t\(r.set)\t\(r.name)\t\(r.outcome.label)\t\(detail)\n"
        }
        try? Data(out.utf8).write(to: URL(fileURLWithPath: dump))
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    print("usage: xquery-parity xquery|xpath|time FILE [ROWS] | oracle UNIVERSE ORACLE [ROWS] | read xquery|xpath TEXT")
    exit(2)
}
switch command {
case "xquery", "xpath":
    let doc = load(args[1])
    let started = Date()
    let rows = XQueryReader.onParserStack { command == "xquery" ? Parity.xqueryRows(doc) : Parity.xpathRows(doc) }
    report(rows, args.count > 2 ? args[2] : nil)
    print(String(format: "%.2f s", Date().timeIntervalSince(started)))
case "oracle":
    // plan-0038 S0: the universe's expressions held to qt3-xpath-oracle.json
    let doc = load(args[1]), oracle = load(args[2])
    let started = Date()
    let rows = XQueryReader.onParserStack { Parity.xpathOracleRows(doc, oracle: oracle) }
    report(rows, args.count > 3 ? args[3] : nil)
    print(String(format: "%.2f s", Date().timeIntervalSince(started)))
case "oracle40":
    // plan-0046 S5: qt4-xpath-oracle.json read by the XPath 4.0 mode, in
    // each case's own static context (its "namespaces" and "xquery-only",
    // cl plan-0054 S6; plan-0065 S2)
    let oracle = load(args[1])
    let started = Date()
    let rows = XQueryReader.onParserStack { Parity.xpath40OracleRows(oracle) }
    report(rows, args.count > 2 ? args[2] : nil)
    print(String(format: "%.2f s", Date().timeIntervalSince(started)))
case "time":
    let doc = load(args[1])
    let texts = Parity.universeTexts(doc)
    let repeats = args.count > 2 ? Int(args[2]) ?? 1 : 1
    let started = Date()
    var refused = 0
    for _ in 0..<repeats {
        refused = XQueryReader.onParserStack {
            texts.filter { (t, x11) in (try? XQueryReader.readHere(t, mode: .xpath, xml11: x11)) == nil }.count
        }
    }
    let seconds = Date().timeIntervalSince(started) / Double(repeats)
    print("\(texts.count) expressions parsed in XPath mode, \(refused) refused, "
          + String(format: "%.3f s (%.1f µs each)", seconds, seconds * 1e6 / Double(max(texts.count, 1))))
case "read":
    let mode: Mode = args[1] == "xpath" ? .xpath : args[1] == "xpath40" ? .xpath40 : .xquery
    do {
        let (ir, bindings) = try XQueryReader.read(args[2], mode: mode)
        print(ir)
        if !bindings.isEmpty { print("bindings: \(bindings)") }
        let st = Statics(namespaces: bindings + xqueryPredeclaredNamespaces + implicitNamespaces, defaultElementNamespace: "")
        if mode == .xquery {
            let m = try st.moduleJSON(ir)
            for (k, v) in m.members { print("\(k): \(v.text)") }
            print("ir: \(m.body?.text ?? "null")")
        } else {
            print(try st.ir(ir).text)
        }
    } catch {
        print("error: \(error)")
    }
default:
    print("unknown command \(command)")
    exit(2)
}
