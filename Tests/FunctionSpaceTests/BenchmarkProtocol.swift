// LAW-STATUS: live
import XCTest

/// LAW L12 — the benchmark protocol exists, and says what it measures
/// (brief §6.3, docs/function-space-spec.md §6.10).
///
/// A protocol that lives only in a document is one nobody runs. These
/// checks are file-shaped rather than behavioural on purpose: the
/// benchmark is in the `Benchmarks` package, which the main package
/// cannot see (it needs Saxon, a 93 MB native image), so the most this
/// suite can do is refuse to let the protocol disappear — the mode, the
/// eight workloads, the comparison script, and the baseline numbers
/// phase B recorded, which phase D reports against.
///
/// The numbers themselves are in `docs/function-space-benchmark.md`.
final class BenchmarkProtocolTests: XCTestCase {

    private func read(_ path: String) throws -> String {
        let url = Corpus.repositoryRoot.appendingPathComponent(path)
        #if os(iOS)
        try SourceTree.require(url, "\(path) (a source check)")
        #endif
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("\(path) is not in this checkout")
        }
        return text
    }

    func testTheBenchmarkModeIsWiredIn() throws {
        let main = try read("Benchmarks/Sources/oracle/main.swift")
        XCTAssertTrue(main.contains("case \"functions\":"),
                      "MODE=functions is not dispatched in the oracle's main")
    }

    /// The eight workloads brief §6.3 names, each identifiable in the
    /// source. A benchmark that quietly drops the 40-function variant
    /// measures the one case that cannot show the effect.
    func testEveryWorkloadIsPresent() throws {
        let source = try read("Benchmarks/Sources/oracle/Functions.swift")
        for workload in ["identity", "value-of + predicate", "call-dense",
                         "parse the call-dense", "recursive fold",
                         "declaredFunctions: declared", "host function", "no signature",
                         "WITH signature", "real workload"] {
            XCTAssertTrue(source.contains(workload),
                          "the benchmark no longer mentions `\(workload)`")
        }
    }

    /// Median and spread, not mean — brief §6.3: "a change below the
    /// spread is 'no change', say so".
    func testTheProtocolReportsMedianAndSpread() throws {
        let source = try read("Benchmarks/Sources/oracle/Functions.swift")
        XCTAssertTrue(source.contains("var median:"), "no median is computed")
        XCTAssertTrue(source.contains("var spread:"), "no spread is computed")
        XCTAssertTrue(source.contains("RESULT\\t"),
                      "no machine-readable RESULT line — the before/after comparison "
                      + "would be a reading of two screens")
    }

    func testTheComparisonScriptExists() throws {
        _ = try read("tools/functions-bench-compare.sh")
        _ = try read("tools/equivalence.sh")
    }

    /// Phase B measured the baseline; the document that carries the
    /// numbers has to still carry them. A baseline nobody recorded
    /// turns D's "before/after" into "after".
    func testTheRecordedBaselineIsInTheDocument() throws {
        let document = try read("docs/function-space-benchmark.md")
        XCTAssertTrue(document.contains("RESULT"),
                      "the benchmark document has no recorded RESULT lines")
        XCTAssertTrue(document.contains("median"),
                      "the benchmark document does not report medians")
    }
}
