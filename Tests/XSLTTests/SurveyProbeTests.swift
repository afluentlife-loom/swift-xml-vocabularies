import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// One set of the W3C survey at a time, every case reported — the
/// survey prints outcomes for cases that produce output and folds
/// refusals into counts, which is right for a ratchet and useless for
/// asking "why does this SET produce nothing". Skipped unless
/// SURVEY_SETS names the sets (comma-separated); never a gate.
final class SurveyProbeTests: XCTestCase {
    func testProbeNamedSets() throws {
        guard let wanted = ProcessInfo.processInfo.environment["SURVEY_SETS"] else {
            throw XCTSkip("set SURVEY_SETS=set1,set2 to probe")
        }
        let sets = Set(wanted.split(separator: ",").map(String.init))
        // Unbuffered, so a case that dies with a fatal error still
        // leaves its name on the console — a probe exists for exactly
        // the case the survey cannot report.
        setvbuf(stdout, nil, _IONBF, 0)
        guard let corpus = try W3CSuiteTests.loadCorpus() else {
            throw XCTSkip("xslt30-cases.json not present")
        }
        for testCase in corpus.cases where sets.contains("*") || sets.contains(testCase.set) {
            let label = "\(testCase.set)/\(testCase.name)"
            guard let expected = testCase.expected else {
                print("PROBE \(label): oracle errored (\(testCase.error ?? "?"))")
                continue
            }
            guard let stylesheet = corpus.stylesheets[testCase.stylesheet] else {
                print("PROBE \(label): stylesheet text missing"); continue
            }
            if let arbitration = W3CSuiteTests.arbitrated[label] {
                // as the survey credits it: the spec's answer, not the oracle's
                let holds = W3CSuiteTests.satisfies(arbitration.verdict, testCase,
                                                    stylesheet: stylesheet, in: corpus)
                print("PROBE \(label): arbitrated \(holds ? "(holds)" : "(DOES NOT HOLD)") "
                      + "— \(arbitration.verdict)")
                if holds { continue }
            }
            do {
                // The survey's own invocation, so the probe answers for
                // exactly what the survey ran.
                let actual = try W3CSuiteTests.run(testCase, stylesheet: stylesheet, in: corpus)
                if let dir = ProcessInfo.processInfo.environment["SURVEY_OUT"] {
                    // The port's full output, for a differential against
                    // an engine OTHER than the export's oracle.
                    try? actual.write(toFile: "\(dir)/\(testCase.name).swift.txt",
                                      atomically: true, encoding: .utf8)
                }
                if actual == expected {
                    print("PROBE \(label): pass")
                } else if XSLTCorpusTests.sameTree(actual, expected) {
                    print("PROBE \(label): equiv")
                } else {
                    print("PROBE \(label): FAIL\n   mine: \(actual.prefix(160).debugDescription)\n   CL:   \(expected.prefix(160).debugDescription)")
                }
            } catch {
                print("PROBE \(label): refused — \(String(describing: error).prefix(220))")
            }
        }
    }
}
