import XCTest
@testable import XPath
@testable import XDM
@testable import XDMGenerated

/// The fn: library, and — the reason it was worth doing next — the
/// generated argument-conventions table becoming load-bearing.
final class FunctionTests: XCTestCase {

    private func call(_ name: String, _ args: XPathIR...,
                      env: XPathEnvironment = XPathEnvironment()) throws -> XDMSequence {
        try XPathEvaluator.eval(
            .call(fnNamespace, name, args),
            env)
    }

    private func string(_ name: String, _ args: XPathIR...) throws -> String {
        try XPathEvaluator.eval(
            .call(fnNamespace, name, args),
            XPathEnvironment()).map(\.stringValue).joined()
    }

    private func document() throws -> TreeNode {
        try XMLLoader.load(string:
            #"<doc><a id="1">alpha</a><a id="2">beta</a><b>gamma</b></doc>"#,
            options: .stripWhitespace)
    }

    // MARK: - The conventions table is doing work

    func testItemStarConventionKeepsItemsUnatomized() throws {
        // fn:count is declared :item*. If the default (atomize) were
        // applied it would still count the same here — so the test
        // that matters is on a NODE argument, where atomizing would
        // turn three element nodes into three strings and any
        // downstream node use would be lost.
        XCTAssertEqual(ArgConventions.byFunctionName["count"], [.itemStar])

        let doc = try document()
        let env = XPathEnvironment(contextItem: .node(doc))
        let nodes: XPathIR = .path([.root, .step(.descendant, .name("a"), [])])
        let counted = try XPathEvaluator.eval(
            .call(fnNamespace, "count", [nodes]),
            env)
        XCTAssertEqual(counted.map(\.stringValue), ["2"])
    }

    func testNodeConventionPreservesTheNodeItself() throws {
        // fn:local-name is declared :node. Atomizing would hand it the
        // string value and the name would be unrecoverable — the
        // conventions table is what prevents that.
        XCTAssertEqual(ArgConventions.byFunctionName["local-name"], [.node])

        let doc = try document()
        let env = XPathEnvironment(contextItem: .node(doc))
        let firstA: XPathIR = .path([.root, .step(.descendant, .name("a"), [.integer(1)])])
        let name = try XPathEvaluator.eval(
            .call(fnNamespace, "local-name", [firstA]),
            env)
        XCTAssertEqual(name.map(\.stringValue), ["a"])
    }

    func testNodeConventionRejectsAnAtomicArgument() {
        XCTAssertThrowsError(try call("local-name", .literal("not a node"))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testAbsentConventionMeansAtomize() throws {
        // fn:concat has no row: the table records EXCEPTIONS to
        // atomization, so absence is the default stated once.
        XCTAssertNil(ArgConventions.byFunctionName["concat"])
        XCTAssertEqual(try string("concat", .literal("a"), .integer(1)), "a1")
    }

    func testAtomicOfConventionCoercesToTheNamedType() throws {
        // fn:upper-case declares (:ATOMIC :XS-STRING) — the pair form
        // that the emitter's first run collapsed onto the bare
        // :ATOMIC case. It survives the crossing and does real work.
        XCTAssertEqual(ArgConventions.byFunctionName["upper-case"],
                       [.atomicOf("xs-string")])
        XCTAssertEqual(try string("upper-case", .literal("hello")), "HELLO")
    }

    func testAtomicOfAppliesTheFunctionConversionRules() throws {
        // What may reach an xs:string parameter is not "anything with
        // a lexical form" — it is xs:string, xs:untypedAtomic (cast),
        // xs:anyURI (promoted), and the string subtypes (substituted).
        //
        // This test used to assert upper-case(12) == "12", which is
        // what THIS implementation did rather than what the language
        // says. The oracle disagrees, and was asked directly:
        //
        //   upper-case(xs:untypedAtomic('ab')) => "AB"
        //   upper-case(xs:anyURI('ab'))        => "AB"
        //   upper-case(xs:NCName('ab'))        => "AB"
        //   upper-case(12)                     => XPTY0004
        //   upper-case(true())                 => XPTY0004
        //   upper-case(xs:date('2000-01-01'))  => XPTY0004
        func constructed(_ type: String, _ lexical: String) -> XPathIR {
            .call(Constructors.namespaceURI, type, [.literal(lexical)])
        }
        XCTAssertEqual(try string("upper-case", constructed("untypedAtomic", "ab")), "AB")
        XCTAssertEqual(try string("upper-case", constructed("anyURI", "ab")), "AB")
        XCTAssertEqual(try string("upper-case", constructed("NCName", "ab")), "AB")

        for rejected: XPathIR in [.integer(12), .boolean(true),
                                  constructed("date", "2000-01-01")] {
            XCTAssertThrowsError(try call("upper-case", rejected)) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
            }
        }
    }

    // MARK: - Unknown functions

    /// XPST0017, at PARSE.
    ///
    /// These asked the evaluator, because that is where the code was
    /// raised: the IR carried a name and `FunctionLibrary.call` failed
    /// on it. Neither expression can be built as IR any more — a call
    /// carries a `FunctionID`, and an unknown name and a wrong arity
    /// both fail to produce one — so the question moves to the parser,
    /// which is the whole point of the change rather than an accident
    /// of it. The code is the same; the phase is earlier.
    func testUnknownFunctionRaisesXPST0017() {
        XCTAssertThrowsError(try XPathParser.parse("no-such-function('x')")) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0017")
        }
    }

    func testWrongArityRaisesXPST0017() {
        XCTAssertThrowsError(try XPathParser.parse("upper-case()")) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0017")
        }
    }

    // MARK: - Strings

    func testStringFunctions() throws {
        XCTAssertEqual(try string("concat", .literal("a"), .literal("b"), .literal("c")), "abc")
        XCTAssertEqual(try string("string-length", .literal("hello")), "5")
        XCTAssertEqual(try string("normalize-space", .literal("  a \n b  ")), "a b")
        XCTAssertEqual(try string("lower-case", .literal("MiXeD")), "mixed")
        XCTAssertEqual(try string("substring-before", .literal("a/b"), .literal("/")), "a")
        XCTAssertEqual(try string("substring-after", .literal("a/b"), .literal("/")), "b")
    }

    func testEmptyStringIsContainedInEverything() throws {
        XCTAssertEqual(try string("contains", .literal("abc"), .literal("")), "true")
        XCTAssertEqual(try string("starts-with", .literal("abc"), .literal("")), "true")
    }

    func testSubstringRoundsAndClamps() throws {
        // F&O 3.1 §5.4.3's traps: positions are doubles, rounded half-to-even,
        // and the range clamps rather than erroring.
        XCTAssertEqual(try string("substring", .literal("hello"), .integer(2)), "ello")
        XCTAssertEqual(try string("substring", .literal("hello"), .integer(0)), "hello")
        XCTAssertEqual(try string("substring", .literal("hello"), .integer(2), .integer(2)), "el")
        // Start before the string still yields from the beginning.
        XCTAssertEqual(try string("substring", .literal("hello"), .number(-3), .integer(5)), "h")
        // 1.5 rounds to 2.
        XCTAssertEqual(try string("substring", .literal("hello"), .number(1.5)), "ello")
    }

    // MARK: - Numerics

    func testNumericFunctions() throws {
        XCTAssertEqual(try string("abs", .integer(-5)), "5")
        XCTAssertEqual(try string("ceiling", .number(1.2)), "2")
        XCTAssertEqual(try string("floor", .number(1.8)), "1")
        XCTAssertEqual(try string("round", .number(2.5)), "3")
        XCTAssertEqual(try string("sum", .sequence([.integer(1), .integer(2), .integer(3)])), "6")
    }

    func testSumOfEmptyIsZeroNotEmpty() throws {
        // F&O 3.1 §14.4.5 — the one aggregate that does NOT propagate empty.
        XCTAssertEqual(try string("sum", .emptySequence), "0")
    }

    func testNumberReturnsNaNRatherThanRaising() throws {
        // fn:number is the lenient counterpart to a cast.
        XCTAssertEqual(try string("number", .literal("nonsense")), "NaN")
        XCTAssertEqual(try string("number", .literal("42")), "42")
    }

    func testAbsOfEmptyIsEmpty() throws {
        XCTAssertTrue(try call("abs", .emptySequence).isEmpty)
    }

    // MARK: - Booleans

    func testBooleanAndNotUseEBV() throws {
        XCTAssertEqual(try string("boolean", .literal("")), "false")
        XCTAssertEqual(try string("boolean", .literal("x")), "true")
        XCTAssertEqual(try string("not", .integer(0)), "true")
        XCTAssertEqual(try string("true"), "true")
    }

    func testBooleanOfMultipleAtomicsRaisesFORG0006() {
        XCTAssertThrowsError(
            try call("boolean", .sequence([.literal("a"), .literal("b")]))
        ) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0006)
        }
    }

    // MARK: - Sequences

    func testSequenceFunctions() throws {
        let three: XPathIR = .sequence([.integer(1), .integer(2), .integer(3)])
        XCTAssertEqual(try string("count", three), "3")
        XCTAssertEqual(try string("head", three), "1")
        XCTAssertEqual(try call("tail", three).map(\.stringValue), ["2", "3"])
        XCTAssertEqual(try call("reverse", three).map(\.stringValue), ["3", "2", "1"])
        XCTAssertEqual(try call("subsequence", three, .integer(2)).map(\.stringValue),
                       ["2", "3"])
        XCTAssertEqual(try call("subsequence", three, .integer(2), .integer(1)).map(\.stringValue),
                       ["2"])
        XCTAssertEqual(try string("empty", .emptySequence), "true")
    }

    func testSubsequenceClampsRatherThanFailing() throws {
        let three: XPathIR = .sequence([.integer(1), .integer(2), .integer(3)])
        XCTAssertEqual(try call("subsequence", three, .integer(-5)).map(\.stringValue),
                       ["1", "2", "3"])
        XCTAssertTrue(try call("subsequence", three, .integer(9)).isEmpty)
    }

    // MARK: - Context-dependent

    func testPositionAndLastComeFromTheFocus() throws {
        // (10,20,30) ! position() — simple map supplies the focus.
        let ir: XPathIR = .simpleMap(
            .sequence([.integer(10), .integer(20), .integer(30)]),
            .call(fnNamespace, "position", []))
        XCTAssertEqual(try XPathEvaluator.eval(ir, XPathEnvironment()).map(\.stringValue),
                       ["1", "2", "3"])

        let lastIR: XPathIR = .simpleMap(
            .sequence([.integer(10), .integer(20), .integer(30)]),
            .call(fnNamespace, "last", []))
        XCTAssertEqual(try XPathEvaluator.eval(lastIR, XPathEnvironment()).map(\.stringValue),
                       ["3", "3", "3"])
    }

    func testStringOfANodeIsItsStringValue() throws {
        let doc = try document()
        let env = XPathEnvironment(contextItem: .node(doc))
        let firstA: XPathIR = .path([.root, .step(.descendant, .name("a"), [.integer(1)])])
        let result = try XPathEvaluator.eval(
            .call(fnNamespace, "string", [firstA]),
            env)
        XCTAssertEqual(result.map(\.stringValue), ["alpha"])
    }

    // MARK: - The operators defined in terms of functions

    func testStringConcatTreatsEmptyAsEmptyString() throws {
        // `||` is fn:concat, and concat is the one place the empty
        // sequence does not win.
        XCTAssertEqual(
            try XPathEvaluator.eval(.stringConcat(.literal("a"), .emptySequence),
                                    XPathEnvironment()).map(\.stringValue),
            ["a"])
    }

    func testSimpleMapConcatenatesResults() throws {
        let ir: XPathIR = .simpleMap(
            .sequence([.integer(1), .integer(2)]),
            .sequence([.contextItem, .contextItem]))
        XCTAssertEqual(try XPathEvaluator.eval(ir, XPathEnvironment()).map(\.stringValue),
                       ["1", "1", "2", "2"])
    }

    // MARK: - Lexical forms

    func testCanonicalLexicalForms() {
        XCTAssertEqual(XSDNumber.integer(42).lexicalForm, "42")
        XCTAssertEqual(XSDNumber.double(.nan).lexicalForm, "NaN")
        XCTAssertEqual(XSDNumber.double(.infinity).lexicalForm, "INF")
        XCTAssertEqual(XSDNumber.double(-.infinity).lexicalForm, "-INF")
        XCTAssertEqual(XSDNumber.double(1).lexicalForm, "1")
        XCTAssertEqual(XSDNumber.double(1e25).lexicalForm, "1.0E25")
        XCTAssertEqual(AtomicValue.boolean(true).lexicalForm, "true")
    }

    // MARK: - The three arms regen 248c08d added (2026-09-11)

    func testIntegerConventionRefusesNonIntegerNumerics() throws {
        XCTAssertEqual(ArgConventions.byFunctionName["round"], [.numeric, .integer])
        // F&O declares $precision xs:integer. A double or a decimal is
        // xs:numeric and NOT an xs:integer; XPath 3.1 §B.1 promotes in no such
        // direction. Saxon HE 13 and the CL engine both answer
        // XPTY0004 for round(1.5, 2.0) and round(1.5, 2e0).
        for precision: XPathIR in [.number(2.0), .decimal(2)] {
            XCTAssertThrowsError(try call("round", .decimal(1.5), precision)) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
            }
        }
        XCTAssertEqual(try string("round", .decimal(1.234), .integer(2)), "1.23")
    }

    func testIntegerConventionCastsUntypedAtomicAndKeepsSubtypes() throws {
        func constructed(_ type: String, _ lexical: String) -> XPathIR {
            .call(Constructors.namespaceURI, type, [.literal(lexical)])
        }
        let abc: XPathIR = .sequence([.literal("a"), .literal("b"), .literal("c")])
        // XPath 3.1 §3.1.5.2: an untypedAtomic is CAST to the declared type — a
        // node's typed value takes this path — and a failed cast is
        // FORG0001, not XPTY0004. An xs:short IS an xs:integer.
        XCTAssertEqual(try string("remove", abc, constructed("untypedAtomic", "2")), "ac")
        XCTAssertEqual(try string("remove", abc, constructed("short", "2")), "ac")
        XCTAssertThrowsError(try call("remove", abc, constructed("untypedAtomic", "x"))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0001)
        }
    }

    func testAnyAtomicStarKeepsUntypedAtomicDistinctFromString() throws {
        XCTAssertEqual(ArgConventions.byFunctionName["sum"], [.anyatomicStarSum, .anyatomicStar])
        // A literal xs:string is not summable (FORG0006, as Saxon HE 13
        // answers for sum(("1","2"))); a node's untypedAtomic text is,
        // by the XPath 3.1 §B.1 cast to xs:double — which is the whole reason the
        // convention keeps untypedAtomic distinct from xs:string.
        XCTAssertThrowsError(try call("sum", .sequence([.literal("1"), .literal("2")]))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0006)
        }
        let doc = try document()
        let env = XPathEnvironment(contextItem: .node(doc))
        let ids: XPathIR = .path([.root,
                                  .step(.descendant, .name("a"), []),
                                  .step(.attribute, .name("id"), [])])
        let summed = try XPathEvaluator.eval(.call(fnNamespace, "sum", [ids]), env)
        XCTAssertEqual(summed.map(\.stringValue), ["3"])
    }
}
