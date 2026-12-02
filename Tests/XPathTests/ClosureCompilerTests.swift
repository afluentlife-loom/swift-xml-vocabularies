import XCTest
@testable import XPath
@testable import XDM

/// The closure compiler's own pins (plan-0004 S2): what it compiles
/// directly, what it folds, what it defers to evaluation, and what it
/// hands back to the interpreter — counted.
final class ClosureCompilerTests: XCTestCase {

    private let xml = """
        <lib><book id="b1" year="2001"><title>Alpha</title><price>10</price></book>\
        <book id="b2" year="1999"><title>Beta</title><price>25.5</price></book>\
        <book id="b3"><title>Gamma</title><price>7</price></book></lib>
        """

    private func environment(_ root: any XDMNode,
                             _ variables: [String: XDMSequence] = [:]) -> XPathEnvironment {
        var env = XPathEnvironment(variables: variables, contextItem: .node(root),
                                   contextPosition: 1, contextSize: 1)
        env.currentDateTime = XSDDateTime(year: 2026, month: 10, day: 26, timezone: nil)
        return env
    }

    /// Both strategies over one environment; fails on any
    /// disagreement and returns the compiled outcome.
    @discardableResult
    private func agree(_ expression: String, root: any XDMNode,
                       file: StaticString = #filePath, line: UInt = #line) throws -> XPathOutcome {
        let ir = try XPathParser.parse(expression)
        let env = environment(root, ["n": [.atomic(.number(.integer(3)))]])
        let interpreted = XPathOutcome.of { try ir.prepared(.interpret).evaluate(env) }
        let compiled = XPathOutcome.of { try ir.prepared(.compile).evaluate(env) }
        if let difference = XPathOutcome.disagreement(interpreted, compiled) {
            XCTFail("\(expression): \(difference)", file: file, line: line)
        }
        return compiled
    }

    func testTheCoreAgreesOnBothBackends() throws {
        let core = [
            "1", "1.5", "1e0", "'a'", "()", "$n", ".", "/",
            "1 + 2 * $n", "-$n", "+'a'", "7 idiv 2", "7 mod 2", "1 div 0", "1 div 0e0",
            "$n eq 3", "$n lt 'a'", "(1, 2) = 2", "(1, 'x') = 1", "() = 1",
            "1 and 0", "'' or $n", "if ($n) then 'y' else 'n'", "1 to $n", "() to 3",
            "for $x in 1 to $n, $y in ($x, 10) return $x * $y",
            "let $a := $n, $b := $a + 1 return $b",
            "some $x in 1 to 5 satisfies $x eq $n", "every $x in 1 to 5 satisfies $x lt 9",
            "//book", "//book/title", "/lib/book[2]/title", "lib/book[@year > 2000]/@id",
            "//book[price > 9][last()]/title/string()", "(//book)[1]", "//title[. = 'Beta']",
            "//book/(title, price)", "//book/count(*)", "//book/(1, title)", "lib/book/..",
            "//book[1] is //book[1]", "//book[1] << //book[2]", "//book[3] >> //book",
            "//title | //price", "//book/* intersect //title", "//book/* except //title",
            "count(//book)", "sum(//price)", "string-join(//title, ',')", "concat('a', 'b', $n)",
            "//book ! title", "(1, 2, 3) ! (. * position())", "'a' || 1 || ()",
            "$n instance of xs:integer", "$n treat as xs:integer", "'5' cast as xs:integer",
            "'x' castable as xs:integer", "$n instance of xs:nosuch", "//book treat as xs:string",
            "$unbound", "./book", "1/book", "lib/(1)/book", "//book/(., 1)",
            "descendant::title[1]", "//book/preceding-sibling::book[1]/@id",
        ]
        for backend in ["tree", "scaffold"] {
            // The document is held: scaffold nodes borrow it.
            let document = backend == "tree" ? try XPathDocument(string: xml)
                                             : try XPathDocument(scaffold: xml)
            let root = document.root
            for expression in core {
                try agree(expression, root: root)
                let report = try XPathParser.parse(expression).prepared(.compile).report
                XCTAssertEqual(report.fallbacks, [:], "\(expression) fell back")
            }
            withExtendedLifetime(document) {}
        }
    }

    /// The function-item, map and array group compiles (plan-0004 R3,
    /// plan-0014 S4): no fallback, the same answers as the interpreter.
    /// Until 2026-10-26 the group was the interpreter's for every
    /// compiled tree — and the whole of plan-0004 H4's refutation.
    func testTheFunctionItemMapAndArrayGroupCompiles() throws {
        let root = try XPathDocument(string: xml).root
        for expression in [
            "map { 'a': 1 }?a + count([1, 2]) + sum((1, 2) ! abs#1(.))",
            "concat(?, 'b')('a')", "array { 1 to 3 }?*", "[4, 5, 6]?(1, 3)",
            "map { 1: 'x', 2: 'y' }?(2, 1)", "map { 'a': 1 }('a')", "[(1, 2), 3](1)",
            "string-join(?, '-')(('a', 'b'))", "map { 'a': 1, 'a': 2 }",
        ] {
            try agree(expression, root: root)
            let report = try XPathParser.parse(expression).prepared(.compile).report
            XCTAssertEqual(report.fallbacks, [:], "\(expression) fell back")
            XCTAssertEqual(report.fallbackNodes, 0, expression)
        }
        // `?(k1, k2)` looks up every key, in order (XPath 3.1 §3.11.3.1);
        // the interpreter took a singleton key only.
        guard case .value(let picked) = try agree("[4, 5, 6]?(1, 3)", root: root) else {
            return XCTFail("[4, 5, 6]?(1, 3) raised")
        }
        XCTAssertEqual(picked.map(\.stringValue), ["4", "6"])

        // An inline function, by hand-built IR (this package's parser
        // has no syntax for one; the CL front end sends it, QT3 302 cases):
        // function($x as xs:integer) { $x + 1 }(2), and `.` inside one is
        // absent.
        let increment = XPathIR.inlineFunction(
            [.init(name: "x", type: SequenceType(.atomic("integer")))], result: nil,
            body: .add(.variable("x"), .integer(1)))
        let env = environment(root, [:])
        for (ir, expected) in [(XPathIR.dynamicCall(increment, [.integer(2)]), XPathOutcome.value([.atomic(.number(.integer(3)))])),
                               (.dynamicCall(increment, [.literal("2")]), .error("XPTY0004")),
                               (.dynamicCall(.inlineFunction([], result: nil, body: .contextItem), []), .error("XPDY0002"))] {
            let compiled = ir.prepared(.compile)
            XCTAssertEqual(compiled.report.fallbackNodes, 0)
            let interpreted = XPathOutcome.of { try ir.prepared(.interpret).evaluate(env) }
            let result = XPathOutcome.of { try compiled.evaluate(env) }
            XCTAssertNil(XPathOutcome.disagreement(interpreted, result))
            XCTAssertNil(XPathOutcome.disagreement(result, expected), "\(ir.caseName)")
        }
    }

    func testConstantsFoldAndFailuresWaitForEvaluation() throws {
        let folded = try XPathParser.parse("1 + 2 * 3").prepared(.compile)
        XCTAssertEqual(folded.report.folded, 2)
        XCTAssertTrue(folded.report.constant)
        XCTAssertFalse(try XPathParser.parse("1 + $n").prepared(.compile).report.constant)
        // A fold that raises is not a fold: FOAR0001 belongs to the
        // evaluation, which may never happen.
        let failing = try XPathParser.parse("if ($n) then 1 div 0 else 0").prepared(.compile)
        XCTAssertEqual(failing.report.folded, 0)
        let env = XPathEnvironment(variables: ["n": []])
        XCTAssertEqual(try failing.evaluate(env).map(\.stringValue), ["0"])
        // A statically settled type check raises at evaluation too.
        let unknown = try XPathParser.parse("1 instance of xs:nosuch").prepared(.compile)
        guard case .error(let code) = XPathOutcome.of({ try unknown.evaluate(env) }) else {
            return XCTFail("an unknown type evaluated")
        }
        XCTAssertEqual(code, "XPST0051")
    }

    func testNodeIDsAreThePreOrderOfTheIR() throws {
        // Every node is numbered once, compiled or not, folded or not.
        for expression in ["//book[1]/title", "1 + 2", "map {1: 2}?1",
                           "for $x in 1 to 3 return $x", "./a/b[@c]", "a", "//a//b"] {
            let ir = try XPathParser.parse(expression)
            XCTAssertEqual(ir.prepared(.compile).report.nodes, ir.nodeCount, expression)
        }
    }

    /// The three cases no differential set reaches, because the parser
    /// never writes them: `boolean` and `withDefaultCollation` come
    /// from XSLT, `malformed` from parse recovery.
    func testTheCasesNoParserWrites() throws {
        let root = try XPathDocument(string: xml).root
        let env = environment(root)
        let compare = try XPathParser.parse("(compare('a', 'B'), default-collation())")
        let cases: [XPathIR] = [
            .boolean(true),
            .withDefaultCollation(uri: Collation.codepointURI, compare),
            .withDefaultCollation(uri: "urn:no-such-collation", compare),
            .malformed("half-typed"),
            .sequence([.boolean(false), .malformed("hole")]),
        ]
        for ir in cases {
            let interpreted = XPathOutcome.of { try ir.prepared(.interpret).evaluate(env) }
            let compiled = XPathOutcome.of { try ir.prepared(.compile).evaluate(env) }
            XCTAssertNil(XPathOutcome.disagreement(interpreted, compiled), ir.caseName)
            XCTAssertEqual(ir.prepared(.compile).report.fallbacks, [:])
        }
        guard case .error(let code) = XPathOutcome.of({
            try XPathIR.withDefaultCollation(uri: "urn:no-such-collation", compare)
                .prepared(.compile).evaluate(env)
        }) else { return XCTFail("an unknown collation evaluated") }
        XCTAssertEqual(code, "FOCH0002")
    }

    /// The benchmark (plan-0004 S4) keeps reporting what the record's
    /// H2 and H3 were judged by: a median with its observed range per
    /// row, and the set's ratios with theirs. File-shaped, like
    /// FunctionSpaceTests' BenchmarkProtocolTests: an executable target
    /// cannot be run from here.
    func testTheBenchmarkReportsMedianAndRange() throws {
        let main = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/xpath-closure-bench/main.swift")
        #if os(iOS)
        try SourceTree.require(main, "Sources/xpath-closure-bench/main.swift (a source check)")
        #endif
        let source = try String(contentsOf: main, encoding: .utf8)
        for needle in ["var median:", "var min:", "var max:", "RESULT\\t",
                       "evaluate-many speed-up", "one-shot cost", "the constant row left out",
                       "precondition(a == b"] {
            XCTAssertTrue(source.contains(needle), "the benchmark no longer has `\(needle)`")
        }
    }

    func testTheSeamPreparesBothWays() throws {
        let ir = try XPathParser.parse("1 + 1")
        XCTAssertEqual(ir.prepared(.interpret).strategy, .interpret)
        XCTAssertEqual(ir.prepared().strategy, XPathStrategy.standard)
        XCTAssertEqual(ir.prepared(.interpret).report.folded, 0)
    }
}
