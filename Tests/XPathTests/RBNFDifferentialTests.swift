import XCTest
@testable import XPath

/// plan-0026 S4: the RBNF port against the CL engine, cell by cell. The
/// cells are the engine's own RBNF-FORMAT over every CLDR locale × rule set
/// × a spread of numbers, and its RBNF-RULE-SET-FOR over ordinal × detail
/// (docs/investigations/plan-0026/rbnf-cells.lisp writes them). Opt-in:
/// RBNF_CELLS=<tsv>; without it the test is skipped.
final class RBNFDifferentialTests: XCTestCase {

    func testAgainstTheCLEngine() throws {
        guard let path = ProcessInfo.processInfo.environment["RBNF_CELLS"] else {
            throw XCTSkip("RBNF_CELLS is not set")
        }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var cells = 0, differ: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            cells += 1
            let got: String, want: String
            if f[0] == "CHOICE" {
                got = CLDRRBNF.ruleSet(for: f[1], ordinal: f[2] == "o", detail: f[3].isEmpty ? nil : f[3], code: nil) ?? "<nil>"
                want = f[4]
            } else {
                let w = CLDRRBNF.format(Int(f[2])!, locale: f[0], ruleSet: f[1])
                got = w ?? "<nil>"
                want = f[3] == "<error>" ? "<nil>" : f[3]
            }
            if got != want { differ.append("\(line)  SWIFT: \(got)") }
        }
        print("RBNF differential: \(cells) cells, \(differ.count) differ")
        for d in differ.prefix(30) { print("  DIFF \(d)") }
        XCTAssertEqual(differ.count, 0)
    }
}
