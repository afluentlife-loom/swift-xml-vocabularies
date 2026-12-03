import Foundation
import XDM
import XPath
import XSLT

/// `MODE=functions` — the benchmark protocol for the function space
/// (brief §6.3, spec §6.10).
///
/// The question this exists to decide is narrow and stated in advance:
/// **did per-call hashing matter?** Every call in this engine costs two
/// SipHashes of the local name (`FunctionLibrary.byName` and
/// `ArgConventions.byFunctionName`), a linear scan over the entries of
/// that name, and — for an `xsl:function` — a scan of
/// `stylesheet.functions` with two `String ==` per candidate. Interning
/// removes all of it. The spec predicts −5 % to −15 % of evaluation
/// time on a call-dense expression and NO movement anywhere else, and
/// the honest outcome of this benchmark may well be "no change" — in
/// which case the arc still stands on static errors and one id space,
/// and this says so in numbers rather than in adjectives.
///
/// ## Protocol
///
/// * Release build, same machine, both sides. A debug build measures
///   the optimiser, not the design.
/// * N ≥ 5 runs per workload; **median** reported, with the spread
///   (min…max) beside it. A difference smaller than the wider of the
///   two spreads is NO CHANGE and is printed as such.
/// * **Parse/compile time and evaluation time are reported
///   separately.** Resolution MOVES from evaluation into parsing, so a
///   single wall-clock number can hide the whole effect: the parse side
///   must be shown not to have grown by more than the evaluation side
///   saved.
/// * Every workload prints a machine-readable `RESULT` line so the
///   before/after comparison is a diff of two files rather than a
///   reading of two screens. `tools/functions-bench-compare.sh` applies
///   the spread rule to them.
///
/// Run it:
/// ```bash
/// cd Benchmarks && MODE=functions swift run -c release oracle
/// ```
/// `RUNS=9` to raise N; `SCALE=…` to change the item counts.

// MARK: - Measurement

struct Measurement {
    let label: String
    let samples: [Double]        // seconds per iteration

    var median: Double {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted.count % 2 == 1
            ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }
    var low: Double { samples.min() ?? 0 }
    var high: Double { samples.max() ?? 0 }
    /// The half-width of the observed range, as a fraction of the
    /// median — what a difference has to beat to be a difference.
    var spread: Double { median == 0 ? 0 : (high - low) / 2 / median }

    func report() {
        print(String(format: "  %-46@ %9.3f ms   [%.3f … %.3f]  ±%.1f%%",
                     label as NSString, median * 1000, low * 1000, high * 1000,
                     spread * 100))
        // Machine-readable, one line per workload, tab separated.
        print(String(format: "RESULT\t%@\t%.6f\t%.6f\t%.6f\t%d",
                     label, median * 1000, low * 1000, high * 1000, samples.count))
    }
}

/// Run `body` `iterations` times per sample, `runs` samples, after one
/// discarded warm-up. The warm-up matters here more than usual: the
/// engine's lookup tables are lazy `static let`s and the FIRST call to
/// any function builds them, which is precisely the cost this
/// benchmark must not attribute to the calls.
@discardableResult
func measure(_ label: String, runs: Int, iterations: Int,
             _ body: () throws -> Void) rethrows -> Measurement {
    try body()
    var samples: [Double] = []
    for _ in 0..<runs {
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<iterations { try body() }
        samples.append((ProcessInfo.processInfo.systemUptime - start) / Double(iterations))
    }
    let measurement = Measurement(label: label, samples: samples)
    measurement.report()
    return measurement
}

// MARK: - The workloads

func runFunctions() throws {
    let runs = Int(ProcessInfo.processInfo.environment["RUNS"] ?? "") ?? 5
    let scale = Int(ProcessInfo.processInfo.environment["SCALE"] ?? "") ?? 100_000

    print("""

        ===== MODE=functions — the function-space benchmark =====
          runs per workload : \(runs)   (median reported, spread beside it)
          scale             : \(scale) items
          build             : \(isDebugBuild ? "*** DEBUG — the numbers are not comparable ***" : "release")
          prediction        : call-dense evaluation −5…−15 %; everything else
                              inside the spread; parse side +≤2 %.
        """)

    // ---- 1. The workloads that must NOT move -------------------------
    //
    // `identity` has no function calls on its hot path at all, and
    // `value-of + predicate` has a handful against thousands of node
    // steps. They are here as the control: if these move, the change did
    // something other than what it says.
    print("\n  1. the control workloads (spec §6.10: no change)\n")
    let catalogue = catalogueDocument(elements: 2_000)
    let identity = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates
            select="@*|node()"/></xsl:copy></xsl:template>
        </xsl:stylesheet>
        """)
    let filtered = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:for-each select="//book[@price > 50]"><xsl:value-of
            select="title"/>|</xsl:for-each></xsl:template>
        </xsl:stylesheet>
        """)
    let catalogueTree = try XMLLoader.load(string: catalogue)
    try measure("identity, 2000 books (transform only)", runs: runs, iterations: 3) {
        _ = try Transformer(identity).run(on: catalogueTree)
    }
    try measure("value-of + predicate, 2000 books", runs: runs, iterations: 3) {
        _ = try Transformer(filtered).run(on: catalogueTree)
    }

    // ---- 2. Call-dense XPath — THE number ----------------------------
    //
    // Three built-in calls per item and as little else as the language
    // allows. Two shapes: over atomics, which isolates the call cost
    // almost completely, and over nodes, which is what a real
    // stylesheet does and where the call cost is a smaller share.
    print("\n  2. call-dense XPath — three built-in calls per item (spec §6.10: −5…−15 %)\n")
    let atomicCalls = "for $i in 1 to \(scale) return substring(normalize-space(string($i)), 1, 3)"
    let nodeCalls = "for $b in //book return substring(normalize-space(string($b/title)), 1, 3)"
    let noCalls = "for $i in 1 to \(scale) return $i"

    let atomicIR = try XPathParser.parse(atomicCalls)
    let nodeIR = try XPathParser.parse(nodeCalls)
    let noCallIR = try XPathParser.parse(noCalls)
    let emptyEnvironment = XPathEnvironment()
    var catalogueEnvironment = XPathEnvironment(contextItem: .node(catalogueTree))
    catalogueEnvironment.variables = [:]

    try measure("call-dense over atomics, \(scale)x3 calls (eval)", runs: runs, iterations: 1) {
        _ = try XPathEvaluator.eval(atomicIR, emptyEnvironment)
    }
    // The same loop with NO calls in it. Subtracting this from the row
    // above is what turns "the expression got faster" into "the CALLS
    // got faster" — without it, a change in `for` or in range
    // materialisation would be read as a function-space win.
    try measure("the same loop with no calls at all (eval)", runs: runs, iterations: 1) {
        _ = try XPathEvaluator.eval(noCallIR, emptyEnvironment)
    }
    try measure("call-dense over 2000 nodes (eval)", runs: runs, iterations: 5) {
        _ = try XPathEvaluator.eval(nodeIR, catalogueEnvironment)
    }

    // ---- 3. The parse side, which must not eat the saving -------------
    print("\n  3. the parse side (spec §6.10: grows ≤ 2 %)\n")
    try measure("parse the call-dense expression", runs: runs, iterations: 200) {
        _ = try XPathParser.parse(atomicCalls)
    }
    let manyCalls = (0..<200).map { "substring(string(\($0)), 1, 2)" }.joined(separator: ", ")
    try measure("parse 200 calls in one expression", runs: runs, iterations: 20) {
        _ = try XPathParser.parse("(\(manyCalls))")
    }

    // ---- 4. Recursive xsl:function ------------------------------------
    //
    // The workload the linear scan in `callStylesheetFunction` taxes
    // once per recursion level. The 1-declaration sheet cannot show the
    // tax — the scan finds its answer immediately — so the 40-function
    // variant is the one that can, and the spec asks for both
    // (§6.10, the row the spec adds for B).
    print("\n  4. recursive xsl:function (spec §6.10: 1 fn within spread; 40 fns −5…−10 %)\n")
    // 2,000 and not more: the transformer refuses past 3,000 nested
    // calls ("template recursion exceeded 3000 levels"), and a fold of
    // depth N is N levels deep. Measured the hard way — depth 10,000
    // aborts the run rather than reporting a slow one. `DEPTH=` to
    // change it, if phase D raises the limit.
    let depth = Int(ProcessInfo.processInfo.environment["DEPTH"] ?? "") ?? 2_000
    // 1 and 40 are the brief's variants; 400 is phase B's addition,
    // and the measurement below is why. At depth 2,000 the 40-function
    // sheet ran 1.7 % slower than the 1-function sheet, with run-to-run
    // spreads of ±2.9 % and ±1.3 % — i.e. the entire cost the id lookup
    // removes is INSIDE the noise, so the spec's predicted −5…−10 % for
    // that variant cannot be observed however carefully D measures it.
    // Either the scan must be given more to scan, or the row must be
    // reported as "no change" honestly. `DECLARED=1,40,400` to vary it.
    let declaredCounts = (ProcessInfo.processInfo.environment["DECLARED"] ?? "1,40,400")
        .split(separator: ",").compactMap { Int($0) }
    for declared in declaredCounts {
        let sheet = foldStylesheet(declaredFunctions: declared, depth: depth)
        let compiled = try StylesheetCompiler.compile(source: sheet)
        let tree = try XMLLoader.load(string: "<d/>")
        try measure("recursive fold to \(depth), \(declared) function(s) declared",
                runs: runs, iterations: 1) {
            _ = try Transformer(compiled).run(on: tree)
        }
        try measure("compile that \(declared)-function stylesheet", runs: runs, iterations: 20) {
            _ = try StylesheetCompiler.compile(source: sheet)
        }
    }

    // ---- 5. A host function -------------------------------------------
    //
    // Before: the only route a host has is `XPathEnvironment.functionLookup`,
    // the by-name closure the transformer uses for `xsl:function` — which
    // is exactly what the spec predicts against ("within spread vs
    // today's functionLookup closure path"). After: `Builder.register`,
    // once without a signature and once with, because the function conversion rules is
    // expected to be SLOWER and that is a feature, not a regression.
    print("\n  5. a host function, \(scale) calls (spec §6.10: raw within spread; "
          + "signature slower, by design)\n")
    try measureHostFunction(runs: runs, scale: scale)

    // ---- 6. The real workload ------------------------------------------
    //
    // Optional because it needs the workload files (Benchmarks/workload/
    // generates them). `MODE=real` runs the same thing standalone; this
    // reads the same environment variables so one command can produce
    // the whole table.
    //
    // It is also the workload most likely to REFUSE rather than run:
    // the baseline in docs/function-space-benchmark.md was recorded on a
    // private document whose first-choice stylesheet called `fn:max#1`
    // before this engine had it, so a second stylesheet over a sibling
    // document was measured instead. A refusal is reported and the run
    // continues: a benchmark that dies on its last workload throws away
    // the five that succeeded.
    if let source = ProcessInfo.processInfo.environment["SOURCE"],
       let sheetPath = ProcessInfo.processInfo.environment["SHEET"] {
        print("\n  6. the real workload (spec §6.10: within spread)\n")
        do {
            let xml = try String(contentsOfFile: source, encoding: .utf8)
            let sheet = try String(contentsOfFile: sheetPath, encoding: .utf8)
            // The modules resolve beside the stylesheet, as MODE=real
            // does — without the resolver the compile refuses, which is
            // how the first run of this ended.
            let base = URL(fileURLWithPath: sheetPath).deletingLastPathComponent()
            let resolve: (String) throws -> String = { href in
                try String(contentsOf: base.appendingPathComponent(href), encoding: .utf8)
            }
            let compiled = try StylesheetCompiler.compile(source: sheet, resolve: resolve)
            let tree = try XMLLoader.load(string: xml)
            try measure("the real workload (transform only)", runs: runs, iterations: 1) {
                _ = try Transformer(compiled).run(on: tree)
            }
            // The parse side of a real stylesheet: several modules, and
            // every expression in them resolved at compile after D.
            try measure("the real workload (compile only)", runs: runs, iterations: 3) {
                _ = try StylesheetCompiler.compile(source: sheet, resolve: resolve)
            }
        } catch {
            print("  the real workload REFUSED: \(error)")
        }
    } else {
        print("\n  6. the real workload — SKIPPED (set SOURCE= and SHEET= to include it)")
    }

    print("""

        ===== end MODE=functions =====
          Compare two runs with tools/functions-bench-compare.sh before.tsv after.tsv,
          which applies the rule: a difference smaller than the wider spread is NO CHANGE.
        """)
}

// MARK: - Host function, both spellings

private func measureHostFunction(runs: Int, scale: Int) throws {
    let expression = "count(for $i in 1 to \(scale) return h:echo($i))"
    let namespaces = ["h": "urn:host"]

    // The BEFORE run measured `XPathEnvironment.functionLookup`, the
    // by-name closure that was the only route a host had. Phase D
    // removed it (spec §6.9) and this row now measures the registered
    // path, which is what the prediction was against: "within spread
    // vs today's functionLookup closure path".
    var builder = FunctionSpace.Builder()
    try builder.register(namespace: "urn:host", localName: "echo", arity: 1) { arguments, _ in
        arguments.first ?? []
    }
    let raw = builder.build()
    var rawEnvironment = XPathEnvironment()
    rawEnvironment.functions = raw
    let rawIR = try XPathParser.parse(expression, namespaces: namespaces, functions: raw)
    try measure("host function, registered, no signature", runs: runs, iterations: 1) {
        _ = try XPathEvaluator.eval(rawIR, rawEnvironment)
    }

    var typedBuilder = FunctionSpace.Builder()
    try typedBuilder.register(
        namespace: "urn:host", localName: "echo", arity: 1,
        signature: FunctionSignature(parameters: [SequenceType(.atomic("integer"))],
                                     result: SequenceType(.atomic("integer")))
    ) { arguments, _ in arguments.first ?? [] }
    let typed = typedBuilder.build()
    var typedEnvironment = XPathEnvironment()
    typedEnvironment.functions = typed
    let typedIR = try XPathParser.parse(expression, namespaces: namespaces, functions: typed)
    try measure("host function, registered, WITH signature (coerced)",
                runs: runs, iterations: 1) {
        _ = try XPathEvaluator.eval(typedIR, typedEnvironment)
    }
}

// MARK: - Fixtures

private func catalogueDocument(elements: Int) -> String {
    var out = "<catalog>"
    for index in 0..<elements {
        out += "<book id=\"\(index)\" price=\"\(Double(index) * 1.5)\">"
            + "<title>Book number \(index)</title><author>Author \(index % 37)</author></book>"
    }
    return out + "</catalog>"
}

/// A stylesheet whose `my:fold` recurses `depth` levels, with
/// `declaredFunctions - 1` decoys declared BEFORE it so that the linear
/// scan has something to scan. The decoys are never called: the cost
/// being measured is the search, not their bodies.
private func foldStylesheet(declaredFunctions: Int, depth: Int) -> String {
    var declarations = ""
    for index in 0..<max(0, declaredFunctions - 1) {
        declarations += """
            <xsl:function name="my:decoy\(index)"><xsl:param name="a"/>
              <xsl:value-of select="$a"/></xsl:function>

            """
    }
    return """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:my="urn:my" version="3.0">
          <xsl:output method="text"/>
          \(declarations)
          <xsl:function name="my:fold"><xsl:param name="n"/>
            <xsl:choose>
              <xsl:when test="$n &lt;= 0">0</xsl:when>
              <xsl:otherwise><xsl:value-of select="$n + my:fold($n - 1)"/></xsl:otherwise>
            </xsl:choose></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:fold(\(depth))"/></xsl:template>
        </xsl:stylesheet>
        """
}

private var isDebugBuild: Bool {
    #if DEBUG
    return true
    #else
    return false
    #endif
}
