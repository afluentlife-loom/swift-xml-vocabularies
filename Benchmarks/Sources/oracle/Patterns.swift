import Foundation
import XDM
import XPath
import XSLT

/// Time each MATCH PATTERN of the workload stylesheet
/// (Benchmarks/workload/outline.xsl) the way a transform pays for it.
///
/// A general pattern answers "does this node match" by evaluating
/// itself once from the document ROOT and remembering the matched set
/// in the RUN's `PatternMemo`; every later test is a set lookup. So per
/// pattern this prints:
///
///   first   the test that builds the memo — what one transform pays;
///   after   each later test against the same memo (the mean of 1,000);
///   bare    one test with NO memo — a full evaluation, every time;
///   peak    the child process's peak resident memory above a child
///           that only loads the document.
///
/// Each pattern runs in its own child process (this executable, with
/// PATTERN=i), so one pattern's allocations cannot hide behind another's
/// and a runaway pattern is visible as itself.
///
/// The memo is passed explicitly. Until 2026-10-14 this benchmark called
/// `matches(_:_:)` WITHOUT one — written when the memo lived on the
/// compiled pattern, and never updated when c0f228e moved it onto the
/// run — so its 1,000-test loop became 1,001 full evaluations per
/// pattern: past 90 s at HEAD, and 11 GB at a0b1046.
let workloadPatterns = [
    "w:body/w:p",
    "w:body/w:p/w:r[matches(string(.), '^Schedule 9')]",
    "w:body/w:p[not(. = ../w:p[4646])]/w:r[1][matches(string(.), '^Schedule [4-7]')]",
    "w:body/w:p[matches(string(.), '^Schedule 8')]/(w:r[1] | w:r[2])",
    "(w:p[4642] | w:p[4643] | w:p[4645] | w:p[4646])/w:pPr/w:pStyle",
]

func runPatterns() throws {
    let environment = ProcessInfo.processInfo.environment
    if let index = environment["PATTERN"].flatMap(Int.init) {
        try runOnePattern(index)
        return
    }
    print("\n===== the workload's match patterns, one child process each =====")
    print("     first      after       bare   peak MB   pattern")
    let baseline = try child(-1)
    let baselinePeak = Double(baseline.split(separator: " ").last ?? "0") ?? 0
    for index in workloadPatterns.indices {
        let line = try child(index)
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 4, let peak = Double(fields[3]) else { print("  \(line)"); continue }
        print(String(format: "%@ %@ %@ %9.1f   %@",
                     String(fields[0]) as NSString, String(fields[1]) as NSString,
                     String(fields[2]) as NSString, peak - baselinePeak,
                     workloadPatterns[index].prefix(62) as NSString))
    }
}

/// Run this executable for pattern INDEX and return its one result line.
private func child(_ index: Int) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    var environment = ProcessInfo.processInfo.environment
    environment["PATTERN"] = String(index)
    environment["MODE"] = "patterns"
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
        .split(separator: "\n").last.map(String.init) ?? "(no output)"
}

private func runOnePattern(_ index: Int) throws {
    let sourcePath = ProcessInfo.processInfo.environment["SOURCE"]!
    let document = try XMLLoader.load(string:
        try String(contentsOfFile: sourcePath, encoding: .utf8))
    guard index >= 0 else { print("- - - \(peakMegabytes())"); return }

    let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    let env = XPathEnvironment(contextItem: .node(document))
    // A node deep in the body, so a match test has to do the work.
    var probe: (any XDMNode)?
    func findRun(_ node: any XDMNode) {
        if probe != nil { return }
        if node.nodeName?.localName == "r" { probe = node; return }
        for child in node.children { findRun(child) }
    }
    findRun(document)

    let pattern = try Pattern.compile(workloadPatterns[index], namespaces: ["w": w])
    func milliseconds(_ body: () -> Void) -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        body()
        return (ProcessInfo.processInfo.systemUptime - start) * 1000
    }
    let memo = Pattern.PatternMemo()
    let first = milliseconds { _ = pattern.matches(probe!, env, memo: memo) }
    let after = milliseconds {
        for _ in 0..<1000 { _ = pattern.matches(probe!, env, memo: memo) }
    } / 1000
    // BARE_REPEAT=n repeats the memo-less test n times — the old
    // harness's loop — so growth per evaluation shows in `peak`.
    let repeats = ProcessInfo.processInfo.environment["BARE_REPEAT"].flatMap(Int.init) ?? 1
    let bare = milliseconds {
        for _ in 0..<repeats { _ = pattern.matches(probe!, env) }
    } / Double(repeats)
    print(String(format: "%7.1fms %8.4fms %8.1fms %.1f", first, after, bare, peakMegabytes()))
}

/// This process's peak resident memory, in MB.
private func peakMegabytes() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_maxrss) / 1_048_576     // bytes on Darwin
}
