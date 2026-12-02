// LAW-STATUS: live
import XCTest
import XDM
@testable import XPath
@testable import XSLT

/// LAW L1 — equivalence.
///
/// Brief §6.1: for every expression and stylesheet the existing suites
/// run, the result under the new implementation must equal the result
/// under the baseline. The brief's mechanism is a git worktree at the
/// pre-build commit, built once, run beside the new build and diffed.
///
/// This suite does that in two halves, because the worktree half alone
/// leaves the law un-run on every ordinary `swift test`:
///
/// 1. **A recorded transcript, checked in** (`Resources/equivalence-baseline.tsv`),
///    produced by this same code at the pre-build commit. The law runs
///    on every `swift test`, needs no second build, and fails at the
///    exact case that moved. Phase B recorded it; phase D must not
///    re-record it — re-recording is how a golden master stops being
///    evidence — except through `tools/equivalence.sh`, which records
///    from the WORKTREE, never from the working build.
/// 2. **`tools/equivalence.sh`**, which builds the pre-build commit in
///    a worktree, records the transcript there, and leaves it here for
///    (1) to judge. It also diffs the QT3 and W3C tallies printed by
///    the two `swift test` runs, which are corpora too large to
///    transcribe (87 MB, and not in git).
///
/// **The comparison is a rule, not `==`.** The spec deliberately moves
/// error PHASES: XPST0017 that is raised at evaluation today is raised
/// at parse afterwards, and that is the arc's headline, not a
/// regression. So:
///
/// - a case that produced a VALUE must produce the identical value;
/// - a case that produced an ERROR must produce the same CODE;
/// - its phase may move `eval → parse`, `eval → compile` or
///   `run → compile`, and may never move the other way;
/// - a case may not disappear, and may not turn from a value into an
///   error;
/// - an error may become a value only for the handful of names the
///   spec says phase D implements (`Corpus.sanctioned`), which also
///   names the two cases whose ANSWER the spec deliberately changes.
///
/// The rule lives here, in Swift, rather than in the shell script, so
/// that there is ONE implementation of it for phase C to review.
final class EquivalenceTests: XCTestCase {

    // MARK: - The transcript

    static var baselinePath: URL {
        #if os(iOS)
        // cl plan-0238: on a device, the copy built into the bundle (read
        // only: FUNCTION_SPACE_RECORD writes the tree's, on a Mac).
        Bundle.module.url(forResource: "equivalence-baseline", withExtension: "tsv")!
        #else
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/equivalence-baseline.tsv")
        #endif
    }

    /// Every case, run twice, in a stable order.
    static func transcript() -> [(name: String, outcome: Corpus.Outcome)] {
        var entries: [(String, Corpus.Outcome)] = []

        for expression in Corpus.expressions {
            entries.append((expression.name,
                            Corpus.stable { Corpus.run(expression: expression.text) }))
        }
        for sheet in Corpus.sheets {
            entries.append((sheet.name, Corpus.stable {
                Corpus.run(stylesheet: sheet.stylesheet, document: sheet.document)
            }))
        }
        if let cases = Corpus.qt3Cases() {
            for testCase in cases {
                guard let expression = testCase.expr else { continue }
                entries.append(("qt3/" + testCase.name,
                                Corpus.stable { Corpus.run(expression: expression) }))
            }
        }
        if let cases = Corpus.xsltCases() {
            for testCase in cases {
                entries.append(("xslt-corpus/" + testCase.name, Corpus.stable {
                    Corpus.run(stylesheet: testCase.stylesheet, document: testCase.source)
                }))
            }
        }
        // Duplicate names would silently drop a case in the dictionary
        // the comparison builds, so they are an error in the CORPUS,
        // reported by `testTheCorpusIsWellFormed` rather than here.
        return entries.sorted { $0.0 < $1.0 }
    }

    // MARK: - LAW L1

    func testTheTranscriptMatchesTheRecordedBaseline() throws {
        let entries = Self.transcript()

        if ProcessInfo.processInfo.environment["FUNCTION_SPACE_RECORD"] != nil {
            // Recording MERGES with whatever is already there, marking
            // any entry the two disagree about as unstable.
            //
            // `Corpus.stable` runs each case twice, which catches a
            // clock or a random-number generator but cannot catch
            // Swift's per-PROCESS Dictionary seeding: `map:keys` comes
            // back in one order all through a run and a different order
            // in the next process. Exactly one case in 3,560 does this
            // (`qt3/map-keys-012`), it recorded a concrete value one
            // time and `unstable` the next, and left alone it would
            // have failed for phase D as a phantom regression.
            //
            // So `tools/equivalence.sh` records TWICE, and the second
            // pass demotes anything that moved. Re-recording is
            // therefore safe against noise and still refuses to hide a
            // real change: two runs of the SAME commit is all this ever
            // compares.
            var merged = entries
            if let existing = try? String(contentsOf: Self.baselinePath, encoding: .utf8) {
                let previous = Self.parse(existing)
                var demoted = 0
                merged = entries.map { entry in
                    guard let was = previous[entry.name], was != entry.outcome else { return entry }
                    // Already known unstable: keep it so, and do not
                    // report it again — otherwise every re-record
                    // announces the same case for ever.
                    if was != .unstable { demoted += 1 }
                    return (entry.name, Corpus.Outcome.unstable)
                }
                if demoted > 0 {
                    print("demoted \(demoted) entr(ies) to unstable: they answered "
                          + "differently in two processes of the same build")
                }
            }
            try Self.write(merged, to: Self.baselinePath)
            print("recorded \(merged.count) transcript entries to \(Self.baselinePath.path)")
            return
        }
        guard let text = try? String(contentsOf: Self.baselinePath, encoding: .utf8) else {
            throw XCTSkip("""
                no recorded baseline at \(Self.baselinePath.path). \
                Record one from the PRE-BUILD commit with tools/equivalence.sh, \
                never from the working build.
                """)
        }
        let baseline = Self.parse(text)
        XCTAssertFalse(baseline.isEmpty, "the recorded baseline is empty")

        var missing: [String] = []
        var changed: [String] = []
        let now = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.outcome) })

        for (name, was) in baseline {
            guard let is_ = now[name] else { missing.append(name); continue }
            if was == .unstable || is_ == .unstable { continue }
            if let complaint = Self.judge(name: name, was: was, is: is_) {
                changed.append(complaint)
            }
        }
        XCTAssertTrue(missing.isEmpty,
                      "\(missing.count) case(s) vanished from the corpus, e.g. "
                      + missing.sorted().prefix(10).joined(separator: ", "))
        XCTAssertTrue(changed.isEmpty,
                      "\(changed.count) case(s) changed outcome:\n"
                      + changed.sorted().prefix(40).joined(separator: "\n"))
    }

    /// The rule. Nil when the move is permitted.
    static func judge(name: String, was: Corpus.Outcome, is now: Corpus.Outcome) -> String? {
        if was == now { return nil }
        let sanctioned = Corpus.sanctioned[name]

        // A value may change only where the spec says today's answer is
        // wrong — and then only into the error it names.
        if !was.isError {
            if case .becomesError(let code, _)? = sanctioned, now.code == code { return nil }
            return "  \(name): was \(was.phase) \(was.detail), now \(now.phase) \(now.detail)"
                + (now.isError ? "  [a value became an error]" : "  [the value changed]")
        }
        // An error may become a value only where the spec says phase D
        // implements the function.
        if !now.isError {
            if case .startsWorking? = sanctioned { return nil }
            return "  \(name): was \(was.detail) at \(was.phase), now returns \(now.detail)"
                + "  [an error started working, and no sanctioned change says it may]"
        }
        if was.code != now.code {
            if case .codeChanges(let to, _)? = sanctioned, now.code == to { return nil }
            return "  \(name): the code changed, \(was.code ?? "?") -> \(now.code ?? "?")"
        }
        // Same code, different phase: only earlier is allowed. This is
        // the arc's headline and needs no per-case sanction.
        let earlier: Set<String> = ["parse", "compile"]
        if earlier.contains(now.phase) && !earlier.contains(was.phase) { return nil }
        return "  \(name): \(was.code ?? "?") moved \(was.phase) -> \(now.phase)"
            + "  [static errors may move earlier, never later]"
    }

    // MARK: - The corpus itself

    func testTheCorpusIsWellFormed() {
        var seen = Set<String>()
        for name in Corpus.expressions.map(\.name) + Corpus.sheets.map(\.name) {
            XCTAssertTrue(seen.insert(name).inserted, "duplicate corpus case name `\(name)`")
        }
        // ▶ PHASE D, 2026-08-19: widened from the curated names to
        // the whole transcript. A sanctioned change can land on a QT3
        // case — one did — and the check as written could only see
        // `Corpus.expressions` and `Corpus.sheets`, so recording it
        // made the well-formedness test fail for a case that was
        // perfectly well formed.
        let everything = Set(Self.transcript().map(\.name))
        for name in Corpus.sanctioned.keys {
            XCTAssertTrue(everything.contains(name),
                          "`\(name)` has a sanctioned change but is not in the corpus")
        }
        XCTAssertNotNil(Corpus.qt3Cases(),
                        "the QT3 export is missing or unreadable — the transcript would "
                        + "silently shrink to the curated corpus")
    }

    /// The transcript is only evidence if it is REPRODUCIBLE. Anything
    /// that answers differently twice in one build is marked unstable
    /// and excluded; this reports how many, because a corpus that is
    /// mostly unstable proves nothing and should be seen to be so.
    func testTheTranscriptIsMostlyStable() {
        let entries = Self.transcript()
        let unstable = entries.filter { $0.outcome == .unstable }
        print("""

            ============ function-space equivalence transcript ============
              cases        : \(entries.count)
              values       : \(entries.filter { !$0.outcome.isError && $0.outcome != .unstable }.count)
              errors       : \(entries.filter(\.outcome.isError).count)
              unstable     : \(unstable.count)\(unstable.isEmpty ? "" : "  (" + unstable.prefix(6).map(\.name).joined(separator: ", ") + ")")
            ===============================================================
            """)
        XCTAssertLessThan(unstable.count, max(20, entries.count / 100),
                          "too much of the corpus is unstable to be evidence of anything")
    }

    // MARK: - File format

    static func write(_ entries: [(name: String, outcome: Corpus.Outcome)], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var text = """
            # function-space equivalence baseline — recorded by Tests/FunctionSpaceTests
            # name<TAB>phase<TAB>detail ; see EquivalenceTests for the comparison rule.
            # Recorded from the PRE-BUILD commit. Do not re-record from a working build.

            """
        for entry in entries {
            text += "\(entry.name)\t\(entry.outcome.phase)\t\(escape(entry.outcome.detail))\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func parse(_ text: String) -> [String: Corpus.Outcome] {
        var result: [String: Corpus.Outcome] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let columns = line.components(separatedBy: "\t")
            guard columns.count == 3 else { continue }
            result[columns[0]] = Corpus.Outcome(phase: columns[1], detail: unescape(columns[2]))
        }
        return result
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }

    static func unescape(_ text: String) -> String {
        var result = ""
        var escaped = false
        for character in text {
            if escaped {
                switch character {
                case "t": result.append("\t")
                case "n": result.append("\n")
                case "r": result.append("\r")
                default: result.append(character)
                }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}
