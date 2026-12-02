import Foundation
import XCTest
import XDM
@testable import RelaxNG

/// James Clark's RELAX NG test suite (Resources/spectest.xml, from
/// jing-trang; BSD, COPYING.jing-trang), driven as the CL engine's
/// test/relaxng/driver.lisp drives it, and compared ROW BY ROW with that
/// engine's answers (Resources/spectest-oracle.tsv, tools/relaxng-oracle.sh).
///
/// Each testCase holds one schema — <incorrect> (must be rejected) or
/// <correct> (must compile) — plus <valid>/<invalid> instances for a
/// correct one, and optionally virtual files (<dir name>/<resource name>)
/// its include/externalRef resolve to.
final class SpecSuiteTests: XCTestCase {

    /// The suite's checks, with Swift's answer beside the CL oracle's.
    struct Row {
        let key: String        // CASE \t KIND \t N
        let expected: String   // what the suite requires
        let swift: String
        let detail: String
    }

    static func resource(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil))
    }

    static func elements(_ n: any XDMNode) -> [any XDMNode] { n.children.filter { $0.nodeKind == .element } }
    static func named(_ n: any XDMNode, _ name: String) -> [any XDMNode] {
        elements(n).filter { $0.nodeName?.localName == name }
    }

    /// Path → element for the testCase's virtual files.
    static func resources(_ tc: any XDMNode) -> [String: any XDMNode] {
        var map: [String: any XDMNode] = [:]
        func walk(_ n: any XDMNode, _ prefix: String) {
            for c in elements(n) {
                let name = c.attributes.first { $0.nodeName?.localName == "name" }?.stringValue ?? ""
                switch c.nodeName?.localName {
                case "resource": map[prefix + name] = elements(c).first
                case "dir": walk(c, prefix + name + "/")
                default: break
                }
            }
        }
        walk(tc, "")
        return map
    }

    /// The driver's path normalization: `.` and empty segments dropped,
    /// `..` pops.
    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for seg in path.split(separator: "/", omittingEmptySubsequences: false) {
            if seg == "." || seg.isEmpty { continue }
            if seg == ".." { _ = parts.popLast() } else { parts.append(seg) }
        }
        return parts.joined(separator: "/")
    }

    struct MapResolver: RelaxNGResolver {
        let map: [String: any XDMNode]
        func load(_ uri: String) throws -> (any XDMNode)? { map[SpecSuiteTests.normalize(uri)] }
    }

    static func testCases(_ doc: any XDMNode) -> [any XDMNode] {
        var out: [any XDMNode] = []
        func walk(_ n: any XDMNode) {
            for c in elements(n) {
                if c.nodeName?.localName == "testCase" { out.append(c) } else { walk(c) }
            }
        }
        walk(doc)
        return out
    }

    static func run() throws -> [Row] {
        let doc = try XMLLoader.load(contentsOf: try resource("spectest.xml"))
        var rows: [Row] = []
        for (index, tc) in testCases(doc).enumerated() {
            let k = index + 1
            let resolver = MapResolver(map: resources(tc))
            if let incorrect = named(tc, "incorrect").first {
                let schema = elements(incorrect).first!
                do {
                    _ = try RelaxNGSchema(root: schema, resolver: resolver)
                    rows.append(Row(key: "\(k)\tincorrect\t1", expected: "rejected", swift: "accepted", detail: ""))
                } catch let e as RelaxNGSchemaError {
                    rows.append(Row(key: "\(k)\tincorrect\t1", expected: "rejected", swift: "rejected", detail: e.section))
                }
            } else if let correct = named(tc, "correct").first {
                let schema: RelaxNGSchema
                do {
                    schema = try RelaxNGSchema(root: elements(correct).first!, resolver: resolver)
                } catch {
                    rows.append(Row(key: "\(k)\tcorrect\t1", expected: "accepted", swift: "rejected", detail: "\(error)"))
                    continue
                }
                rows.append(Row(key: "\(k)\tcorrect\t1", expected: "accepted", swift: "accepted", detail: ""))
                for kind in ["valid", "invalid"] {
                    for (i, v) in named(tc, kind).enumerated() {
                        let result = schema.validate(elements(v).first!)
                        var detail = ""
                        if case .invalid(let e) = result { detail = e.description }
                        rows.append(Row(key: "\(k)\t\(kind)\t\(i + 1)", expected: kind,
                                        swift: result.isValid ? "valid" : "invalid", detail: detail))
                    }
                }
            }
        }
        return rows
    }

    /// The CL engine's answers: CASE \t KIND \t N → ANSWER.
    static func oracle(_ name: String, answerColumn: Int, keyColumns: Int) throws -> [String: String] {
        let text = try String(contentsOf: try resource(name), encoding: .utf8)
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            map[f[0..<keyColumns].joined(separator: "\t")] = f[answerColumn]
        }
        return map
    }

    func testSpecSuiteAgainstTheCLOracle() throws {
        let rows = try Self.run()
        let oracle = try Self.oracle("spectest-oracle.tsv", answerColumn: 3, keyColumns: 3)
        let pass = rows.filter { $0.swift == $0.expected }.count
        let differences = rows.filter { oracle[$0.key] != $0.swift }
        var report = "RELAX NG spectest (Swift): \(pass) pass, \(rows.count - pass) fail of \(rows.count); CL oracle: \(oracle.values.count) rows\n"
        for kind in ["incorrect", "correct", "valid", "invalid"] {
            let r = rows.filter { $0.key.split(separator: "\t")[1] == kind }
            report += "  \(kind): pass \(r.filter { $0.swift == $0.expected }.count) fail \(r.filter { $0.swift != $0.expected }.count)\n"
        }
        for d in differences {
            report += "  DIFF \(d.key.replacingOccurrences(of: "\t", with: " ")): swift \(d.swift), CL \(oracle[d.key] ?? "absent") — \(d.detail)\n"
        }
        print(report)
        if let out = ProcessInfo.processInfo.environment["RELAXNG_REPORT"] {
            try report.write(toFile: out, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(rows.count, oracle.count, "every oracle row has a Swift answer")
        XCTAssertEqual(differences.count, 0, "Swift and the CL engine disagree")
    }
}
