import XCTest
import CodeDOM   // NOT @testable: the public door must be enough

/// The WHOLE census against the CL oracle — development time only, so it
/// skips unless pointed at both trees:
///
///     CODEDOM_ENGINE_ROOT=/path/to/cl-xml-vocabularies \
///     CODEDOM_ORACLE=/path/to/cl-xml \
///       swift test --filter CensusDifferentialTests
///
/// CODEDOM_ORACLE is what tools/code-dom-oracle.sh writes: one
/// <path>.xml per census file and census.tsv. A differing file's Swift XML
/// is written beside it as <path>.swift.xml, and a summary table to
/// CODEDOM_ORACLE/differential.tsv.
final class CensusDifferentialTests: XCTestCase {
    func testEveryCensusFileMatchesTheOracle() throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["CODEDOM_ENGINE_ROOT"], let oracle = env["CODEDOM_ORACLE"] else {
            throw XCTSkip("set CODEDOM_ENGINE_ROOT and CODEDOM_ORACLE to run the census differential")
        }
        let rootURL = URL(fileURLWithPath: root)
        let oracleURL = URL(fileURLWithPath: oracle)
        let census = try String(contentsOf: oracleURL.appendingPathComponent("census.tsv"), encoding: .utf8)
        var rows = ["path\tresult\tswift_ms\tdetail"]
        var identical = 0, differing = 0, refused = 0
        var times: [(String, Double)] = []
        for line in census.split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            let path = String(fields[0])
            guard fields[1] != "refused" else { rows.append("\(path)\tcl-refused\t\t"); continue }
            let expectedURL = oracleURL.appendingPathComponent(path + ".xml")
            let expected = try String(contentsOf: expectedURL, encoding: .utf8)
            let t0 = Date()
            let got: CodeDocument
            do {
                got = try CodeDocument.read(contentsOf: rootURL.appendingPathComponent(path), path: path)
            } catch {
                refused += 1
                rows.append("\(path)\tswift-refused\t\t\(error)")
                continue
            }
            let ms = Date().timeIntervalSince(t0) * 1000
            times.append((path, ms))
            if got.xml == expected {
                identical += 1
                rows.append("\(path)\tidentical\t\(Int(ms))\t")
            } else {
                differing += 1
                let a = Array(expected.unicodeScalars), b = Array(got.xml.unicodeScalars)
                var i = 0
                while i < min(a.count, b.count) && a[i] == b[i] { i += 1 }
                func around(_ s: [Unicode.Scalar]) -> String {
                    String(String.UnicodeScalarView(s[max(0, i - 60)..<min(s.count, i + 60)]))
                        .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t")
                }
                rows.append("\(path)\tdiffering\t\(Int(ms))\tat \(i): CL «\(around(a))» SWIFT «\(around(b))»")
                try got.xml.write(to: oracleURL.appendingPathComponent(path + ".swift.xml"),
                                  atomically: true, encoding: .utf8)
            }
        }
        try rows.joined(separator: "\n").write(to: oracleURL.appendingPathComponent("differential.tsv"),
                                               atomically: true, encoding: .utf8)
        print("CENSUS identical \(identical) differing \(differing) swift-refused \(refused)")
        let sorted = times.map(\.1).sorted()
        if let slowest = times.max(by: { $0.1 < $1.1 }), !sorted.isEmpty {
            print(String(format: "CENSUS-TIME files %d total %.0f ms median %.2f ms slowest %.1f ms (%@)",
                         sorted.count, sorted.reduce(0, +), sorted[sorted.count / 2], slowest.1, slowest.0))
        }
        XCTAssertEqual(differing, 0)
        XCTAssertEqual(refused, 0)
    }
}
