// xpath-closure-bench — plan-0004 S4: the closure compiler against the
// interpreter (docs/xpath-closure-compiler.md), in the style of
// docs/function-space-benchmark.md: release build, one discarded
// warm-up, RUNS samples, median with the observed range, one RESULT
// line per row.
//
//   swift run -c release xpath-closure-bench            # RUNS=9
//   RUNS=15 ONLY=path swift run -c release xpath-closure-bench
//
// Not in the Benchmarks package: that one needs Saxon, and this
// needs nothing but XPath and XDM.

import Foundation
import XDM
import XPath

let runs = Int(ProcessInfo.processInfo.environment["RUNS"] ?? "") ?? 9
let only = ProcessInfo.processInfo.environment["ONLY"]
/// Wall time one SAMPLE aims at; the repetition count per sample is
/// calibrated to it once per row.
let sampleTarget = 0.020

// MARK: - The fixed document

/// 300 books, generated deterministically: the same document on every
/// run and every machine.
func catalogue() -> String {
    var xml = "<catalog>"
    let names = ["Ann", "Bo", "Cy", "Di", "Ed"]
    for i in 1...300 {
        let price = Double((i * 37) % 50) + 0.5
        xml += "<book id=\"b\(i)\" year=\"\(1990 + i % 35)\">"
        xml += "<title>Title \(i)</title><price>\(price)</price>"
        xml += "<author>\(names[i % 5])</author>"
        if i % 3 == 0 { xml += "<author>\(names[(i + 2) % 5])</author>" }
        xml += "</book>"
    }
    return xml + "</catalog>"
}

let document = try XPathDocument(string: catalogue())
let environment = XPathEnvironment(variables: ["a": [.atomic(.number(.integer(17)))],
                                               "b": [.atomic(.number(.integer(250)))]],
                                   contextItem: .node(document.root),
                                   contextPosition: 1, contextSize: 1)

// MARK: - The fixed expressions

/// (group, label, expression). The groups are what H2 predicts
/// differently: operators and calls gain most, axis walks least.
let expressions: [(String, String, String)] = [
    ("operators", "arithmetic over variables", "$a * 2 + $b div 3 - ($a mod 7)"),
    ("operators", "comparisons and logic", "($a gt 3 and $b lt 100) or $a eq $b or $a + 1 = $b"),
    ("operators", "constant expression", "1 + 2 * 3 - 4 div 2"),
    ("bindings", "for/if over 1 to 100", "sum(for $i in 1 to 100 return if ($i mod 3 eq 0) then $i * $i else -$i)"),
    ("bindings", "quantifier over 1 to 200", "some $i in 1 to 200 satisfies $i * $i eq 39601"),
    ("bindings", "let chain", "let $x := $a, $y := $x * 2, $z := $y + $x return $z * $z - $y"),
    ("calls", "string calls x50", "string-join(for $i in 1 to 50 return upper-case(concat('x', string($i))), ',')"),
    ("calls", "numeric calls x100", "sum(for $i in 1 to 100 return abs(floor($i div 3) - round($i div 7)))"),
    ("path", "child path, literal position", "/catalog/book[150]/title"),
    ("path", "descendant with value predicate", "count(//book[price > 20])"),
    ("path", "two predicates and a general comparison", "//book[@year >= 2010][author = 'Ann']/title/string()"),
    ("path", "string call per node", "//book[contains(title, '7')]/@id/string()"),
    ("path", "simple map and filter", "count((//price ! (. * 1.1))[. gt 30])"),
    ("fallback", "map and array (interpreted subtrees)", "map { 'k': $a }?k + array:size([1, 2, $b])"),
]

// MARK: - Measurement

struct Sample {
    var times: [Double]
    var median: Double { times.sorted()[times.count / 2] }
    var min: Double { times.min()! }
    var max: Double { times.max()! }
    /// The observed range as a share of the median.
    var spread: Double { (max - min) / median }
}

/// Microseconds per repetition of `body`: one warm-up sample
/// discarded, then `runs` samples of `count` repetitions.
func measure(_ count: Int, _ body: () throws -> Void) rethrows -> Sample {
    func one() throws -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<count { try body() }
        let end = DispatchTime.now().uptimeNanoseconds
        return Double(end - start) / 1000 / Double(count)
    }
    _ = try one()
    return Sample(times: try (0..<runs).map { _ in try one() })
}

/// Repetitions that make one sample about `sampleTarget` long.
func calibrate(_ body: () throws -> Void) rethrows -> Int {
    var count = 1
    while true {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<count { try body() }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        if elapsed >= sampleTarget / 4 || count >= 1 << 22 {
            return Swift.max(1, Int(Double(count) * sampleTarget / Swift.max(elapsed, 1e-9)))
        }
        count *= 4
    }
}

func result(_ label: String, _ sample: Sample) {
    print("RESULT\t\(label)\t" + [sample.median, sample.min, sample.max]
        .map { String(format: "%.3f", $0) }.joined(separator: "\t") + "\t\(runs)")
}

/// Ratios across the set, per run index, so the set's figure has a
/// range of its own (H2, H3).
var manyRatios: [[Double]] = Array(repeating: [], count: runs)
/// The same without rows the compiler folded to a constant: those
/// measure folding, not closures, and one of them outweighs the rest.
var manyRatiosUnfolded: [[Double]] = Array(repeating: [], count: runs)
var onceRatios: [[Double]] = Array(repeating: [], count: runs)
var table: [String] = []
/// H5: the Studio entry point with no observer, and at summary and
/// profile level, each against the bare compiled evaluation.
var seamRatios: [[Double]] = Array(repeating: [], count: runs)
var summaryRatios: [[Double]] = Array(repeating: [], count: runs)
var profileRatios: [[Double]] = Array(repeating: [], count: runs)
var seamTable: [String] = []

/// Receives records and drops them: the cost measured is the engine's.
final class Discard: XPathTelemetryObserver {
    var count = 0
    func compiled(_ record: XPathCompileRecord) { count += 1 }
    func evaluated(_ record: XPathEvaluationRecord) { count += 1 }
}
let discard = Discard()

print("# xpath-closure-bench: \(runs) runs, microseconds per evaluation, median min max n")
print("# document: 300 books (tree backend); parse excluded from every row")
for (group, label, text) in expressions {
    if let only, !group.contains(only), !label.contains(only) { continue }
    let ir = try XPathParser.parse(text)
    let compiled = ir.prepared(.compile)
    let env = environment
    // Same answer, or the row means nothing.
    let a = try XPathEvaluator.eval(ir, env).map(\.stringValue)
    let b = try compiled.evaluate(env).map(\.stringValue)
    precondition(a == b, "\(label): the strategies disagree")

    let interpret = { _ = try XPathEvaluator.eval(ir, env) }
    let evaluate = { _ = try compiled.evaluate(env) }
    let oneShot = { _ = try ir.prepared(.compile).evaluate(env) }
    let compileOnly = { _ = ir.prepared(.compile) }

    let n = try calibrate(interpret)
    let i = try measure(n, interpret)
    let c = try measure(n, evaluate)
    // The seam rows (H5). The environment is passed in, so the clock
    // read a fresh XPathEnvironment makes is not charged to telemetry.
    let query = try XPathQuery.compile(text)
    let summary = XPathTelemetry(observer: discard, level: .summary)
    let profile = XPathTelemetry(observer: discard, level: .profile)
    let viaQuery = { _ = try query.evaluate(contextItem: env.contextItem, environment: env) }
    let viaSummary = { _ = try query.evaluate(contextItem: env.contextItem, environment: env,
                                              telemetry: summary) }
    let viaProfile = { _ = try query.evaluate(contextItem: env.contextItem, environment: env,
                                              telemetry: profile) }
    let bare = try measure(n, evaluate)
    let q = try measure(n, viaQuery)
    let qs = try measure(n, viaSummary)
    let qp = try measure(n, viaProfile)
    result("\(label): query, no observer", q)
    result("\(label): query, summary observer", qs)
    result("\(label): query, profile observer", qp)
    for r in 0..<runs {
        seamRatios[r].append(q.times[r] / bare.times[r])
        summaryRatios[r].append(qs.times[r] / bare.times[r])
        profileRatios[r].append(qp.times[r] / bare.times[r])
    }
    func verdict(_ x: Sample) -> String {
        x.min > bare.max ? "outside" : (x.max < bare.min ? "faster, outside" : "inside")
    }
    seamTable.append(String(format: "| %@ | %.3f | %.3f (%@) | %.3f (%@) | %.3f |",
                            label, bare.median, q.median, verdict(q), qs.median, verdict(qs),
                            qp.median))

    let n1 = try calibrate(oneShot)
    let i1 = try measure(n1, interpret)
    let o1 = try measure(n1, oneShot)
    let k = measure(n1, compileOnly)
    result("\(label): interpret", i)
    result("\(label): compiled evaluate", c)
    result("\(label): compile + evaluate once", o1)
    result("\(label): compile only", k)
    for r in 0..<runs {
        manyRatios[r].append(i.times[r] / c.times[r])
        if !compiled.report.constant {
            manyRatiosUnfolded[r].append(i.times[r] / c.times[r])
        }
        onceRatios[r].append(o1.times[r] / i1.times[r])
    }
    let outside = c.max < i.min ? "outside spread" : (c.min > i.max ? "SLOWER, outside spread" : "inside spread")
    table.append(String(format: "| %@ | %@ | %.3f | %.3f | %.2fx | %@ | %.2fx | %d |",
                        group, label, i.median, c.median, i.median / c.median, outside,
                        o1.median / i1.median, compiled.report.fallbackNodes))
}

func geometricMean(_ xs: [Double]) -> Double {
    exp(xs.map(log).reduce(0, +) / Double(xs.count))
}
let many = Sample(times: manyRatios.map(geometricMean))
let manyUnfolded = Sample(times: manyRatiosUnfolded.map(geometricMean))
let once = Sample(times: onceRatios.map(geometricMean))
let seam = Sample(times: seamRatios.map(geometricMean))
let summarySet = Sample(times: summaryRatios.map(geometricMean))
let profileSet = Sample(times: profileRatios.map(geometricMean))
print("""

    | group | expression | interpret µs | compiled µs | speed-up | vs spread | one-shot cost | fallback nodes |
    |---|---|---|---|---|---|---|---|
    \(table.joined(separator: "\n"))

    | expression | bare compiled µs | query, no observer µs | query, summary µs | query, profile µs |
    |---|---|---|---|---|
    \(seamTable.joined(separator: "\n"))

    SET\tevaluate-many speed-up (geometric mean, interpret / compiled)\t\
    \(String(format: "%.3f\t%.3f\t%.3f", many.median, many.min, many.max))\t\(runs)
    SET\tevaluate-many speed-up, the constant row left out\t\
    \(String(format: "%.3f\t%.3f\t%.3f", manyUnfolded.median, manyUnfolded.min, manyUnfolded.max))\t\(runs)
    SET\tseam, no observer (geometric mean, query / bare compiled)\t\
    \(String(format: "%.3f\t%.3f\t%.3f", seam.median, seam.min, seam.max))\t\(runs)
    SET\tseam, summary observer (geometric mean, query / bare compiled)\t\
    \(String(format: "%.3f\t%.3f\t%.3f", summarySet.median, summarySet.min, summarySet.max))\t\(runs)
    SET\tseam, profile observer (geometric mean, query / bare compiled)\t\
    \(String(format: "%.3f\t%.3f\t%.3f", profileSet.median, profileSet.min, profileSet.max))\t\(runs)
    SET\tone-shot cost (geometric mean, compile + evaluate / interpret)\t\
    \(String(format: "%.3f\t%.3f\t%.3f", once.median, once.min, once.max))\t\(runs)
    """)
withExtendedLifetime(document) {}
