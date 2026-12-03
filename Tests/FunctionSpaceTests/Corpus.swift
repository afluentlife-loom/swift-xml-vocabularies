import Foundation
import XDM
@testable import XPath
@testable import XSLT

/// The corpus the equivalence transcript is taken over, and the small
/// utilities every law shares.
///
/// Three sources, deliberately: a CURATED list that aims straight at
/// what the function space changes (every arity shape, every
/// namespace, every error the spec moves to parse time); the QT3
/// export, 3,386 expressions written by people with no interest in
/// this refactor, which is where an unforeseen regression will
/// actually show; and the XSLT corpus, because `xsl:function`
/// resolution is half of the work and none of it is visible from an
/// XPath expression.
enum Corpus {

    // MARK: - Shared vocabulary

    static let my = "urn:my"
    static let namespaces: [String: String] =
        XPathParser.predeclaredNamespaces.merging(["my": my]) { current, _ in current }

    /// The spec error code of an error, whatever type it arrived as.
    ///
    /// Three spellings reach a caller today — `ParseDiagnostic.code`,
    /// `XDMError.code`, and `XSLTError`, which carries NO code at all
    /// for the static errors this arc introduces (finding B-2). The
    /// laws assert on this accessor rather than on a concrete type so
    /// that they say what the brief asks them to say — the CODE — and
    /// stay true whichever spelling phase D picks for XTSE0740 and
    /// its siblings.
    static func specCode(of error: Error) -> String? {
        if let diagnostic = error as? ParseDiagnostic { return diagnostic.code.value }
        if let xdm = error as? XDMError { return xdm.code.value }
        if let xslt = error as? XSLTError {
            switch xslt {
            case .terminated: return "XTMM9000"
            case .noSuchTemplate: return "XTSE0650"
            case .missingAttribute: return "XTSE0010"
            default: return nil          // finding B-2: no code to read
            }
        }
        return nil
    }

    /// The span of an error, when it has one. Only `ParseDiagnostic`
    /// carries one today, and the spec (§6.6) says XSLT still will not.
    static func span(of error: Error) -> SourceSpan? {
        (error as? ParseDiagnostic)?.span
    }

    // MARK: - Canonical outcomes

    /// What a case did, in a form that is stable across runs of one
    /// build and comparable across two builds.
    struct Outcome: Equatable {
        /// `ok`, `parse`, `compile`, `eval`, or `unstable`.
        let phase: String
        /// `value:…` or `error:CODE` or `-`.
        let detail: String

        static let unstable = Outcome(phase: "unstable", detail: "-")
        var isError: Bool { detail.hasPrefix("error:") }
        var code: String? { isError ? String(detail.dropFirst("error:".count)) : nil }
    }

    /// A sequence, rendered so that a TYPE change shows up.
    ///
    /// `String(describing:)` of the atomic value rather than its
    /// lexical form: `xs:integer(1)` and `xs:double(1)` have the same
    /// lexical form in some spellings, and a refactor that silently
    /// changed one into the other would pass a transcript built on
    /// `stringValue`. Nodes render by kind, name and string value —
    /// identity is not comparable across builds and is not what this
    /// asks.
    static func canonical(_ sequence: XDMSequence) -> String {
        let text = rendered(sequence)
        // A conformance case that returns 40 kB of codepoints is
        // evidence like any other, but not 40 kB of it: past 300
        // characters the transcript keeps a length and a digest.
        // FNV-1a rather than `Hasher`, which is seeded per process and
        // would make the file differ from itself run to run.
        guard text.count > 300 else { return text }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "#len=\(text.count):fnv=\(String(hash, radix: 16))"
    }

    private static func rendered(_ sequence: XDMSequence) -> String {
        "(" + sequence.map { item -> String in
            switch item {
            case .atomic(let value): return String(describing: value)
            case .node(let node):
                return "node[\(node.nodeKind)|\(node.nodeName?.localName ?? "")|\(node.stringValue)]"
            case .map(let map): return "map[\(map.count)]"
            case .array(let array): return "array[\(array.count)]"
            case .function(let function):
                return "function[\(function.name?.localName ?? "inline")#\(function.arity)]"
            case .jnode(let j): return "jnode[\(j.path)]"
            }
        }.joined(separator: ", ") + ")"
    }

    /// Parse and evaluate once, reporting the phase the outcome came
    /// from. The phase is the whole point: the spec moves XPST0017
    /// from `eval` to `parse` and the equivalence law has to be able
    /// to see that happen without calling it a regression.
    static func run(expression: String,
                    namespaces: [String: String] = Corpus.namespaces) -> Outcome {
        let ir: XPathIR
        do {
            ir = try XPathParser.parse(expression, namespaces: namespaces)
        } catch {
            return Outcome(phase: "parse", detail: "error:\(specCode(of: error) ?? "?")")
        }
        do {
            return Outcome(phase: "ok", detail: "value:" + canonical(
                try XPathEvaluator.eval(ir, XPathEnvironment())))
        } catch {
            return Outcome(phase: "eval", detail: "error:\(specCode(of: error) ?? "?")")
        }
    }

    /// Compile and transform, in two separately observed phases.
    ///
    /// `Transformer.transform(stylesheet:document:)` does both behind
    /// one `throws`, and the first draft of this called it and guessed
    /// the phase from the error's TYPE — `ParseDiagnostic` meant
    /// compile, anything else meant run. That guess is wrong the moment
    /// phase D gives XSLT its own code-carrying error (finding B-2):
    /// a compile-time XTSE0770 arriving as an `XSLTError` would be
    /// recorded as a runtime failure, and the very migration this
    /// transcript exists to watch would be invisible. So the two calls
    /// are made here, and the phase is where the throw HAPPENED.
    static func run(stylesheet: String, document: String) -> Outcome {
        let compiled: Stylesheet
        do {
            compiled = try StylesheetCompiler.compile(source: stylesheet)
        } catch {
            return Outcome(phase: "compile", detail: "error:\(specCode(of: error) ?? "?")")
        }
        do {
            let input = try XMLLoader.load(string: document)
            let result = try Transformer(compiled).run(on: input)
            return Outcome(phase: "ok", detail: "value:" + Serializer.serialize(
                result, method: compiled.outputMethod, characterMap: compiled.characterMap))
        } catch {
            return Outcome(phase: "run", detail: "error:\(specCode(of: error) ?? "?")")
        }
    }

    /// Twice, and `unstable` when the two disagree.
    ///
    /// `fn:current-dateTime`, the random-number generator and anything
    /// that renders an address are not equivalence evidence; excluding
    /// them by MEASUREMENT rather than by a hand-kept deny-list means
    /// the exclusion cannot go stale.
    static func stable(_ body: () -> Outcome) -> Outcome {
        let first = body()
        return first == body() ? first : .unstable
    }

    // MARK: - The curated corpus

    struct Expression {
        let name: String
        let text: String
        init(_ name: String, _ text: String) { self.name = name; self.text = text }
    }

    /// The ONLY outcome changes phase D is permitted, each one named
    /// with the section of the spec that sanctions it.
    ///
    /// Written out case by case rather than as a rule, because the
    /// value of a golden master is precisely that a change nobody
    /// predicted is a failure. Everything absent from this table must
    /// answer after D exactly as it answers now.
    enum Sanctioned {
        /// An error becomes a value: phase D implements the function.
        case startsWorking(String)
        /// A value becomes an error: today's answer is wrong and quiet.
        case becomesError(code: String, why: String)
        /// The same failure, reclassified.
        case codeChanges(to: String, why: String)
    }

    static let sanctioned: [String: Sanctioned] = [
        // F&O 3.1 §14.4.2–§14.4.4 — fn:min, fn:max and fn:avg were
        // rows in the generated table with no implementation until
        // 2026-09-11, when a downstream stylesheet reached
        // `max((1, …))`; implemented on one classifier with the CL
        // engine's xpath-min-max-impl as the reference (swift-sort arc).
        // F&O 3.1 §4.8 — the math library, implemented 2026-09-11
        // (MathFunctions.swift); the corpus calls two of its rows.
        "math/pi": .startsWorking("math:pi, F&O §4.8.1"),
        "math/sqrt": .startsWorking("math:sqrt, F&O §4.8.7"),
        "call/min": .startsWorking("fn:min, F&O §14.4.4"),
        "call/max": .startsWorking("fn:max, F&O §14.4.3"),
        "call/avg": .startsWorking("fn:avg, F&O §14.4.2"),
        // F&O 3.1 §14.1.5 — declared, not implemented, until plan-0014
        // S4 (2026-10-26) found it under 47 QT3 cases.
        "call/insert-before": .startsWorking("fn:insert-before, F&O §14.1.5"),
        // XPath 3.1 §3.1.7 — the text parser read no inline function
        // until plan-0028 S3; the IR and its evaluation existed for the
        // QT3 export, so these five were XPST0003 at parse only.
        "higher/filter": .startsWorking("inline function expressions, XPath 3.1 §3.1.7"),
        "higher/fold-left": .startsWorking("inline function expressions, XPath 3.1 §3.1.7"),
        "higher/for-each": .startsWorking("inline function expressions, XPath 3.1 §3.1.7"),
        "item/inline-arity": .startsWorking("inline function expressions, XPath 3.1 §3.1.7"),
        "type/inline-typed": .startsWorking("inline function expressions, XPath 3.1 §3.1.7"),
        // §1, §6.7 — neither function exists in this engine today.
        "dynamic/function-lookup-abs": .startsWorking("fn:function-lookup, spec §6.7"),
        "dynamic/function-lookup-missing": .startsWorking("fn:function-lookup, spec §6.7"),
        "dynamic/function-lookup-then-call": .startsWorking("fn:function-lookup, spec §6.7"),
        "dynamic/function-available-1": .startsWorking("fn:function-available, spec §6.7"),
        "dynamic/function-available-2": .startsWorking("fn:function-available, spec §6.7"),
        "dynamic/function-available-missing": .startsWorking("fn:function-available, spec §6.7"),
        // §6.7 — tier 2 becomes referenceable. `FunctionRegistry.functionItem`
        // lets only fn:/map:/array:/xs: through today, so `my:f#1` is
        // XPST0017 at evaluation however the stylesheet declared it.
        "xsl/function-item-of-stylesheet-function":
            .startsWorking("a stylesheet function as a function item, spec §6.7"),
        "xsl/function-name-of-stylesheet-function":
            .startsWorking("a stylesheet function as a function item, spec §6.7"),
        // §6.8, F4 — `.` in a function body answers the empty string
        // today, because `Focus.item` cannot express absence. XSLT 3.0
        // §10.3 says the focus is absent, so the right answer is an
        // error, and the wrong answer it replaces was silent.
        "xsl/context-item-in-body":
            .becomesError(code: "XPDY0002", why: "the focus is absent in a function body, spec §6.8"),
        // §4.2 — an unbound prefix in a function name stops being
        // XPST0017-at-evaluation and becomes XPST0081-at-parse. The
        // spec flags this as the one decision here that can move
        // conformance counts; see finding B-9 for why this corpus
        // cannot answer that question.
        "error/unbound-prefix-call":
            .codeChanges(to: "XPST0081", why: "an unbound prefix is XPST0081, spec §4.2"),
        "error/unbound-prefix-ref":
            .codeChanges(to: "XPST0081", why: "an unbound prefix is XPST0081, spec §4.2"),
        // ▶ ADDED BY PHASE D, 2026-08-19, with the finding it
        // exposes: **a static error moving earlier can PREEMPT a
        // different runtime error the expression would also have hit.**
        //
        // `(1 to 10)/count()` has two faults: `count#0` does not exist
        // (static, XPST0017) and the left operand of `/` is not a node
        // (dynamic, XPTY0019). Resolution used to happen after the
        // path step was evaluated, so the dynamic fault was reported;
        // now the expression never runs. Both codes are correct about
        // this expression and the corpus accepts either — QT3 stayed
        // at 3382/3382 — but the transcript's rule says an error must
        // keep its code, and it has no category for "an earlier phase
        // caught a different fault first".
        //
        // Recorded as a named case rather than by widening the rule:
        // a rule that allowed any code change would have let the five
        // inline-function regressions through in the same run, and
        // those were real.
        "qt3/K2-SeqCountFunc-1":
            .codeChanges(to: "XPST0017",
                         why: "a static arity error preempts the runtime XPTY0019"),
    ]

    static let expressions: [Expression] = [
        // Calls: one per shape of the fn: library the space has to keep working.
        .init("call/count-range", "count(1 to 5)"),
        .init("call/count-sequence", "fn:count((1, 2, 3))"),
        .init("call/concat-2", "concat('a', 'b')"),
        .init("call/concat-5", "concat('a', 'b', 'c', 'd', 'e')"),
        .init("call/substring-2", "substring('abcdef', 2)"),
        .init("call/substring-3", "substring('abcdef', 2, 3)"),
        .init("call/normalize-space", "normalize-space('  a   b  ')"),
        .init("call/string-of-integer", "string(1)"),
        .init("call/upper-case", "upper-case('abc')"),
        .init("call/matches", "matches('abc', '^a')"),
        .init("call/replace", "replace('abc', 'b', 'x')"),
        .init("call/tokenize", "tokenize('a b c', ' ')"),
        .init("call/translate", "translate('abc', 'ab', 'xy')"),
        .init("call/string-join-2", "string-join(('a', 'b'), '-')"),
        .init("call/number", "number('3.5')"),
        .init("call/abs", "abs(-1)"),
        .init("call/round", "round(1.5)"),
        .init("call/sum", "sum((1, 2, 3))"),
        .init("call/avg", "avg((1, 2, 3))"),
        .init("call/min", "min((3, 1, 2))"),
        .init("call/max", "max((3, 1, 2))"),
        .init("call/boolean", "boolean(1)"),
        .init("call/not", "not(false())"),
        .init("call/true", "true()"),
        .init("call/empty", "empty(())"),
        .init("call/exists", "exists(1)"),
        .init("call/reverse", "reverse((1, 2, 3))"),
        .init("call/distinct-values", "distinct-values((1, 1, 2))"),
        .init("call/index-of", "index-of((1, 2, 3), 2)"),
        .init("call/subsequence-2", "subsequence((1, 2, 3), 2)"),
        .init("call/subsequence-3", "subsequence((1, 2, 3), 2, 1)"),
        .init("call/insert-before", "insert-before((1, 2), 1, 0)"),
        .init("call/remove", "remove((1, 2), 1)"),
        .init("call/head", "head((1, 2))"),
        .init("call/tail", "tail((1, 2))"),
        .init("call/codepoints-to-string", "codepoints-to-string(65)"),
        .init("call/string-to-codepoints", "string-to-codepoints('AB')"),
        .init("call/nested-three-deep", "substring(normalize-space(string(42)), 1, 1)"),
        // Higher order: the library taking a function item as an argument.
        .init("higher/for-each", "for-each(1 to 3, function($x) { $x * 2 })"),
        .init("higher/filter", "filter(1 to 5, function($x) { $x > 3 })"),
        .init("higher/fold-left", "fold-left(1 to 4, 0, function($a, $b) { $a + $b })"),
        .init("higher/for-each-named-ref", "for-each((-1, -2), abs#1)"),
        // The arrow, which RE-ARITIES the call after it is parsed (spec F1, §4.4).
        .init("arrow/one", "'abc' => upper-case()"),
        .init("arrow/chained", "'  a  ' => normalize-space() => upper-case()"),
        .init("arrow/with-argument", "'abcdef' => substring(2, 3)"),
        .init("arrow/onto-sequence", "(1, 2, 3) => count()"),
        // Named references and partial application.
        .init("item/abs-ref", "abs#1"),
        .init("item/count-ref", "count#1"),
        .init("item/concat-3-ref", "concat#3"),
        .init("item/call-a-ref", "let $f := abs#1 return $f(-3)"),
        .init("item/partial-middle", "let $f := substring('abcdef', ?, 2) return $f(2)"),
        .init("item/partial-first", "let $f := concat('a', ?) return $f('b')"),
        .init("item/function-name", "function-name(abs#1)"),
        .init("item/function-arity", "function-arity(concat#3)"),
        .init("item/inline-arity", "function-arity(function($x, $y) { 1 })"),
        // Typed function tests — docs/function-space-spec.md §4.6 changes what answers these.
        .init("type/abs-star", "abs#1 instance of function(*)"),
        .init("type/abs-typed", "abs#1 instance of function(xs:numeric?) as xs:numeric?"),
        .init("type/count-typed", "count#1 instance of function(item()*) as xs:integer"),
        .init("type/inline-typed", "function($x) { $x } instance of function(item()*) as item()*"),
        // map:, array:, xs: — tier 0 too (docs/function-space-spec.md §5.3), and unchecked at reference today (F6).
        .init("maparray/map-get", "map:get(map { 'a': 1 }, 'a')"),
        .init("maparray/map-size", "map:size(map { 'a': 1, 'b': 2 })"),
        .init("maparray/map-keys-count", "count(map:keys(map { 'a': 1 }))"),
        .init("maparray/map-lookup", "map { 'a': 1 }?a"),
        .init("maparray/array-size", "array:size([1, 2, 3])"),
        .init("maparray/array-lookup", "[1, 2, 3]?2"),
        .init("maparray/array-flatten", "array:flatten([1, [2, 3]])"),
        .init("constructor/integer", "xs:integer('5')"),
        .init("constructor/double", "xs:double('1.5')"),
        .init("constructor/string", "xs:string(1)"),
        .init("constructor/boolean", "xs:boolean('true')"),
        .init("constructor/date", "xs:date('2020-01-01')"),
        .init("constructor/qname", "xs:QName('fn:count')"),
        // math: — declared by the CL side, implemented by neither engine face.
        // The spec keeps it unimplemented and only moves WHEN it fails.
        .init("math/pi", "math:pi()"),
        .init("math/sqrt", "math:sqrt(4)"),
        // The errors the spec moves to parse time.
        .init("error/unknown-name", "no-such-function(1)"),
        .init("error/unknown-name-prefixed", "fn:no-such-function(1)"),
        .init("error/wrong-arity-too-many", "count(1, 2, 3)"),
        .init("error/wrong-arity-too-few", "substring('abc')"),
        .init("error/unknown-ref", "no-such-function#1"),
        .init("error/wrong-arity-ref", "abs#7"),
        .init("error/unbound-prefix-call", "nope:f(1)"),
        .init("error/unbound-prefix-ref", "nope:f#1"),
        .init("error/unknown-constructor", "xs:noSuchType('x')"),
        .init("error/unknown-map-function", "map:no-such-function(map { })"),
        .init("error/unknown-array-function", "array:no-such-function([])"),
        .init("error/unknown-math-function", "math:no-such-function(1)"),
        .init("error/host-namespace-call", "my:not-registered(1)"),
        .init("error/arrow-unknown", "'abc' => no-such-function()"),
        .init("error/arrow-wrong-arity", "'abc' => substring(2, 3, 4)"),
        // Runtime errors that must STAY runtime errors.
        .init("error/stays-runtime-type", "abs('not a number')"),
        .init("error/stays-runtime-cast", "xs:integer('not a number')"),
        .init("error/stays-runtime-context", "string-length()"),
        .init("error/stays-runtime-cardinality", "abs((1, 2))"),
        // Identity of function items — unchanged by the arc (docs/function-space-spec.md §6.7).
        .init("identity/is-on-functions", "abs#1 is abs#1"),
        .init("identity/deep-equal-on-functions", "deep-equal(abs#1, abs#1)"),
        .init("identity/same-name-twice", "function-name(abs#1) eq function-name(abs#1)"),
        // The dynamic paths the spec ADDS. Listed in `sanctioned`.
        .init("dynamic/function-lookup-abs", "function-lookup(xs:QName('fn:abs'), 1)"),
        .init("dynamic/function-lookup-missing",
              "count(function-lookup(xs:QName('fn:no-such-function'), 1))"),
        .init("dynamic/function-lookup-then-call",
              "let $f := function-lookup(xs:QName('fn:abs'), 1) return $f(-4)"),
        .init("dynamic/function-available-1", "function-available('fn:abs')"),
        .init("dynamic/function-available-2", "function-available('fn:abs', 1)"),
        .init("dynamic/function-available-missing", "function-available('fn:no-such-function')"),
    ]

    // MARK: - The curated stylesheets

    struct Sheet {
        let name: String
        let stylesheet: String
        let document: String
        init(_ name: String, _ stylesheet: String, document: String = "<d><i>1</i><i>2</i></d>") {
            self.name = name
            self.stylesheet = Sheet.wrap(stylesheet)
            self.document = document
        }
        /// Raw — for the cases that need their own root element attributes.
        init(raw name: String, _ stylesheet: String,
             document: String = "<d><i>1</i><i>2</i></d>") {
            self.name = name
            self.stylesheet = stylesheet
            self.document = document
        }
        static func wrap(_ body: String) -> String {
            """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            xmlns:my="urn:my" version="3.0">
              <xsl:output method="text"/>\(body)
            </xsl:stylesheet>
            """
        }
    }

    static let sheets: [Sheet] = [
        .init("xsl/simple-call", """
          <xsl:function name="my:double"><xsl:param name="n"/>
            <xsl:value-of select="$n * 2"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:double(21)"/></xsl:template>
        """),
        .init("xsl/recursion", """
          <xsl:function name="my:fact"><xsl:param name="n"/>
            <xsl:choose><xsl:when test="$n &lt;= 1">1</xsl:when>
              <xsl:otherwise><xsl:value-of select="$n * my:fact($n - 1)"/></xsl:otherwise>
            </xsl:choose></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:fact(6)"/></xsl:template>
        """),
        .init("xsl/arity-overload", """
          <xsl:function name="my:f"><xsl:param name="a"/>one</xsl:function>
          <xsl:function name="my:f"><xsl:param name="a"/><xsl:param name="b"/>two</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/>/<xsl:value-of
            select="my:f(1, 2)"/></xsl:template>
        """),
        .init("xsl/forward-reference", """
          <xsl:template match="/"><xsl:value-of select="my:later(3)"/></xsl:template>
          <xsl:function name="my:later"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
        """),
        .init("xsl/mutual-recursion", """
          <xsl:function name="my:even"><xsl:param name="n"/>
            <xsl:value-of select="if ($n = 0) then 'yes' else my:odd($n - 1)"/></xsl:function>
          <xsl:function name="my:odd"><xsl:param name="n"/>
            <xsl:value-of select="if ($n = 0) then 'no' else my:even($n - 1)"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:even(4)"/></xsl:template>
        """),
        .init("xsl/sees-globals", """
          <xsl:variable name="g" select="10"/>
          <xsl:function name="my:g"><xsl:param name="n"/>
            <xsl:value-of select="$n + $g"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:g(5)"/></xsl:template>
        """),
        .init("xsl/function-over-nodes", """
          <xsl:function name="my:label"><xsl:param name="node"/>
            <xsl:value-of select="concat('[', string($node), ']')"/></xsl:function>
          <xsl:template match="/"><xsl:for-each select="//i"><xsl:value-of
            select="my:label(.)"/></xsl:for-each></xsl:template>
        """),
        .init("xsl/function-item-of-stylesheet-function", """
          <xsl:function name="my:inc"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="for-each((1, 2), my:inc#1)"/></xsl:template>
        """),
        .init("xsl/function-name-of-stylesheet-function", """
          <xsl:function name="my:inc"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="local-name-from-QName(function-name(my:inc#1))"/></xsl:template>
        """),
        .init("xsl/undeclared-function", """
          <xsl:template match="/"><xsl:value-of select="my:never-declared(1)"/></xsl:template>
        """),
        .init("xsl/undeclared-arity", """
          <xsl:function name="my:one"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:one(1, 2)"/></xsl:template>
        """),
        .init("xsl/context-item-in-body", """
          <xsl:function name="my:here"><xsl:param name="n"/>
            <xsl:value-of select="string(.)"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:here(1)"/></xsl:template>
        """),
        .init("xsl/builtin-call-in-template", """
          <xsl:template match="/"><xsl:value-of
            select="string-join(for $i in //i return upper-case(string($i)), '-')"/></xsl:template>
        """),
    ]

    // MARK: - The exported corpora, read from the source tree

    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // FunctionSpaceTests
            .deletingLastPathComponent()      // Tests
            .deletingLastPathComponent()      // root
    }

    struct QT3Case: Decodable {
        let name: String
        let expr: String?
    }

    /// The QT3 export, or nil when it is not in this checkout.
    ///
    /// Read from the SOURCE TREE by path rather than as a bundled
    /// resource: it is already a resource of `XPathTests` and copying
    /// 1.2 MB into a second bundle to read the same bytes is waste.
    static func qt3Cases() -> [QT3Case]? {
        #if os(iOS)
        // cl plan-0238: a device cannot reach the tree; bundled by a
        // symlink to XPathTests' file, so never a second copy to update.
        let path = Bundle.module.url(forResource: "qt3-cases", withExtension: "json")!
        #else
        let path = repositoryRoot
            .appendingPathComponent("Tests/XPathTests/Resources/qt3-cases.json")
        #endif
        guard let data = try? Data(contentsOf: path) else { return nil }
        // Version 1 was a bare array; version 2 (plan-0014) wraps the
        // cases in an object beside the environments and documents.
        struct Version2: Decodable { let cases: [QT3Case] }
        return (try? JSONDecoder().decode([QT3Case].self, from: data))
            ?? (try? JSONDecoder().decode(Version2.self, from: data))?.cases
    }

    struct XSLTCase: Decodable {
        let name: String
        let stylesheet: String
        let source: String
    }

    static func xsltCases() -> [XSLTCase]? {
        #if os(iOS)
        let path = Bundle.module.url(forResource: "xslt-cases", withExtension: "json")!
        #else
        let path = repositoryRoot
            .appendingPathComponent("Tests/XSLTTests/Resources/xslt-cases.json")
        #endif
        guard let data = try? Data(contentsOf: path) else { return nil }
        return try? JSONDecoder().decode([XSLTCase].self, from: data)
    }
}
