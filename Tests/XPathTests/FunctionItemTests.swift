import XCTest
@testable import XPath
@testable import XDM

/// Function items and the F&O 3.1 §16 higher-order library.
///
/// The corpus reaches only the ERROR paths — its eight
/// `named-fn-ref` cases all pass a function where an atomic is
/// required, to check that the right code comes back. Everything that
/// makes function items *useful* is unmeasured by it, so these tests
/// are the verification rather than a supplement to it. Stated
/// plainly, as with the map/array work: "implemented but unmeasured"
/// and "implemented and measured" are different claims.
final class FunctionItemTests: XCTestCase {

    private func eval(_ ir: XPathIR) throws -> XDMSequence {
        try XPathEvaluator.eval(ir, XPathEnvironment())
    }

    private func fn(_ name: String, _ arity: Int) -> XPathIR {
        .reference(fnNamespace, name, arity: arity)
    }

    private func call(_ name: String, _ arguments: [XPathIR]) -> XPathIR {
        .call(fnNamespace, name, arguments)
    }

    private func strings(_ sequence: XDMSequence) -> [String] {
        sequence.map(\.stringValue)
    }

    // MARK: - A reference is a VALUE

    func testANamedReferenceEvaluatesToAFunctionItem() throws {
        let result = try eval(fn("abs", 1))
        guard case .function(let f) = result.first, result.count == 1 else {
            return XCTFail("expected a single function item, got \(result)")
        }
        XCTAssertEqual(f.arity, 1)
        XCTAssertEqual(f.name?.localName, "abs")
        XCTAssertEqual(f.name?.namespaceURI, fnNamespace)
    }

    func testAnUnresolvableReferenceIsAStaticError() {
        // XPath 3.1 §3.1.6: the reference names nothing, whatever anyone later
        // does with it — so it fails at the reference, not at a call.
        //
        // It now fails EARLIER than that: at the parse of the
        // reference rather than at its evaluation. The IR cannot even
        // express `fn:abs#7` any more — a `namedFunctionRef` carries a
        // FunctionID, and there is no id for a function that does not
        // exist — so this asks the parser, which is the only place
        // left that can be asked.
        for source in ["abs#7", "no-such-function#1"] {
            XCTAssertThrowsError(try XPathParser.parse(source), source) { error in
                XCTAssertEqual((error as? ParseDiagnostic)?.code.value, "XPST0017", source)
            }
        }
    }

    func testAFunctionItemIsCallable() throws {
        XCTAssertEqual(strings(try eval(.dynamicCall(fn("abs", 1), [.integer(-5)]))), ["5"])
        XCTAssertEqual(strings(try eval(.dynamicCall(fn("concat", 2),
                                                     [.literal("a"), .literal("b")]))),
                       ["ab"])
    }

    func testCallingWithTheWrongCountIsXPTY0004() {
        XCTAssertThrowsError(try eval(.dynamicCall(fn("abs", 1),
                                                   [.integer(1), .integer(2)]))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    // MARK: - F&O 3.1 §16 higher-order functions

    func testForEach() throws {
        XCTAssertEqual(strings(try eval(call("for-each",
                                             [.sequence([.integer(-1), .integer(-2)]),
                                              fn("abs", 1)]))),
                       ["1", "2"])
    }

    func testFilterRequiresAnActualBoolean() throws {
        // F&O 3.1 §16.2.2 wants xs:boolean, NOT an effective boolean value —
        // otherwise `filter($seq, string#1)` would keep everything
        // instead of being a type error.
        let evens = call("filter", [.sequence([.integer(1), .integer(2), .integer(3)]),
                                    fn("boolean", 1)])
        XCTAssertEqual(strings(try eval(evens)), ["1", "2", "3"])

        XCTAssertThrowsError(try eval(call("filter",
                                           [.sequence([.integer(1)]), fn("string", 1)]))) {
            XCTAssertEqual(($0 as? XDMError)?.code, .XPTY0004)
        }
    }

    func testFoldLeftAndFoldRightDifferInArgumentOrder() throws {
        let items = XPathIR.sequence([.literal("a"), .literal("b"), .literal("c")])
        // concat#2 is not associative over the accumulator, so the two
        // folds give different strings — which is the point of having
        // both.
        XCTAssertEqual(strings(try eval(call("fold-left",
                                             [items, .literal(""), fn("concat", 2)]))),
                       ["abc"])
        XCTAssertEqual(strings(try eval(call("fold-right",
                                             [items, .literal(""), fn("concat", 2)]))),
                       ["abc"])
    }

    func testForEachPairStopsAtTheShorterSequence() throws {
        let result = try eval(call("for-each-pair",
                                   [.sequence([.literal("a"), .literal("b"), .literal("c")]),
                                    .sequence([.literal("1"), .literal("2")]),
                                    fn("concat", 2)]))
        XCTAssertEqual(strings(result), ["a1", "b2"])
    }

    func testApplyAndItsArityError() throws {
        let arguments = XPathIR.squareArray([.integer(-9)])
        XCTAssertEqual(strings(try eval(call("apply", [fn("abs", 1), arguments]))), ["9"])

        let wrong = XPathIR.squareArray([.integer(1), .integer(2)])
        XCTAssertThrowsError(try eval(call("apply", [fn("abs", 1), wrong]))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FOAP0001,
                           "fn:apply has its own code for an arity mismatch")
        }
    }

    func testReflection() throws {
        XCTAssertEqual(strings(try eval(call("function-arity", [fn("concat", 3)]))), ["3"])
        let name = try eval(call("function-name", [fn("abs", 1)]))
        guard case .atomic(.qName(let qname)) = name.first else {
            return XCTFail("expected an xs:QName")
        }
        XCTAssertEqual(qname.localName, "abs")
        XCTAssertEqual(qname.namespaceURI, fnNamespace)
    }

    // MARK: - Maps and arrays ARE function items

    func testMapsAndArraysAreFunctionsAndMatchFunctionStar() throws {
        let map = XPathIR.mapConstructor([(.literal("a"), .integer(1))])
        let array = XPathIR.squareArray([.literal("x"), .literal("y")])
        for subject in [map, array, fn("abs", 1)] {
            let matched = try eval(.instanceOf(subject, SequenceType(.function(.wildcard))))
            XCTAssertEqual(strings(matched), ["true"],
                           "XPath 3.1 §2.5.5.7: maps, arrays and functions all match function(*)")
        }
    }

    func testAMapCanBeUsedAsTheFunctionInForEach() throws {
        // A map IS a function from key to value, which is why $map(k)
        // is call syntax. So it can be passed where a function is
        // wanted.
        let map = XPathIR.mapConstructor([(.integer(1), .literal("one")),
                                          (.integer(2), .literal("two"))])
        let result = try eval(call("for-each", [.sequence([.integer(1), .integer(2)]), map]))
        XCTAssertEqual(strings(result), ["one", "two"])
    }

    func testAnArrayIsAFunctionFromPositionToMember() throws {
        let array = XPathIR.squareArray([.literal("x"), .literal("y")])
        XCTAssertEqual(strings(try eval(.dynamicCall(array, [.integer(2)]))), ["y"])
    }

    // MARK: - What a function item is NOT

    func testAFunctionHasNoTypedValueNoStringValueAndNoEBV() {
        let expectations: [(XPathIR, ErrorCode)] = [
            (call("data", [fn("abs", 1)]), .FOTY0013),
            (call("string", [fn("abs", 1)]), .FOTY0014),
            (call("boolean", [fn("abs", 1)]), .FORG0006),
            (call("deep-equal", [fn("abs", 1), fn("abs", 1)]), .FOTY0015),
        ]
        for (ir, code) in expectations {
            XCTAssertThrowsError(try eval(ir), "\(code) expected") { error in
                XCTAssertEqual((error as? XDMError)?.code, code)
            }
        }
    }

    func testAFunctionIsNeitherAtomicNorANode() throws {
        for type in [SequenceType(.atomic("anyAtomicType")), SequenceType(.node(nil))] {
            let matched = try eval(.instanceOf(fn("abs", 1), type))
            XCTAssertEqual(strings(matched), ["false"])
        }
        XCTAssertEqual(strings(try eval(.instanceOf(fn("abs", 1), SequenceType(.anyItem)))),
                       ["true"])
    }

    // MARK: - Typed function tests: the variance rule

    private func typed(_ parameters: [SequenceType], _ result: SequenceType) -> SequenceType {
        SequenceType(.function(.typed(parameters: parameters, result: result)))
    }

    /// The five cases that pinned the rule on the CL side, asked here
    /// against the EMITTED signature table. Each falls to a different
    /// clause, which is what makes them worth keeping together.
    func testTypedFunctionTestsFollowTheVarianceRule() throws {
        // fn:name#1 is (node()?) as xs:string.
        let name1 = fn("name", 1)

        // RETURN COVARIANCE: xs:string is not an xs:NCName (NCName is
        // the narrower type), so the test fails.
        XCTAssertEqual(strings(try eval(.instanceOf(
            name1, typed([SequenceType(.node(.element))], SequenceType(.atomic("NCName")))))),
                       ["false"], "return type is covariant")

        // PARAMETER CONTRAVARIANCE: node()* is wider than node()?, so
        // a function accepting only node()? cannot stand in.
        XCTAssertEqual(strings(try eval(.instanceOf(
            name1, typed([SequenceType(.node(nil), .zeroOrMore)],
                         SequenceType(.atomic("string")))))),
                       ["false"], "parameter occurrence is contravariant")

        // ...and item() is wider than node()?, for the same reason.
        XCTAssertEqual(strings(try eval(.instanceOf(
            name1, typed([SequenceType(.anyItem)], SequenceType(.atomic("string")))))),
                       ["false"], "parameter item type is contravariant")

        // ARITY alone: fn:name#0 takes none, the test wants one.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("name", 0), typed([SequenceType(.anyItem)], SequenceType(.atomic("string")))))),
                       ["false"], "arity decides before any type does")

        // Through a NESTED function type: fn:filter#2's second
        // parameter is function(item()) as xs:boolean, and item()* is
        // not a subtype of that.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("filter", 2),
            typed([SequenceType(.function(.wildcard)), SequenceType(.anyItem, .zeroOrMore)],
                  SequenceType(.anyItem, .zeroOrMore))))),
                       ["false"], "contravariance through a nested function type")
    }

    func testTypedFunctionTestsAcceptWhatTheyShould() throws {
        // The exact signature matches.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("name", 1), typed([SequenceType(.node(nil), .optional)],
                                 SequenceType(.atomic("string")))))),
                       ["true"])
        // And a WIDER return with a NARROWER parameter still matches —
        // both variances in one question.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("abs", 1), typed([SequenceType(.atomic("integer"))],
                                SequenceType(.atomic("numeric"), .optional))))),
                       ["true"], "xs:integer is an xs:numeric — a union, not a base type")
    }

    /// A VARIADIC function is not variadic as a value.
    ///
    /// fn:concat is the only function in F&O 3.1 with variable arity,
    /// and XPath 3.1 §3.1.6 fixes the arity at the REFERENCE — so concat#3 is an
    /// ordinary fixed-arity item of type
    /// `function(xs:anyAtomicType?, ×3) as xs:string`. Its type
    /// depends on the arity chosen there, never on how many arguments
    /// some later call supplies: there is no variadic function type in
    /// XPath for anything to depend on.
    func testAVariadicFunctionHasAFixedTypeAtEachArity() throws {
        let atomic = SequenceType(.atomic("anyAtomicType"), .optional)
        // The exact synthesised signature matches.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("concat", 3), typed([atomic, atomic, atomic],
                                   SequenceType(.atomic("string")))))),
                       ["true"])
        // Return covariance still bites: concat returns xs:string,
        // which is not an xs:integer.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("concat", 3), typed([atomic, atomic, atomic],
                                   SequenceType(.atomic("integer")))))),
                       ["false"], "return type is covariant, even synthesised")
        // And contravariance: item() is wider than xs:anyAtomicType?,
        // because a node is an item and not an atomic value.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("concat", 3), typed([SequenceType(.anyItem), SequenceType(.anyItem),
                                    SequenceType(.anyItem)],
                                   SequenceType(.atomic("string")))))),
                       ["false"], "parameters are contravariant, even synthesised")
        // Each arity is its own type.
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("concat", 3), typed([atomic], SequenceType(.atomic("string")))))),
                       ["false"], "arity decides first")
        XCTAssertEqual(strings(try eval(.instanceOf(
            fn("concat", 5), typed(Array(repeating: atomic, count: 5),
                                   SequenceType(.atomic("string")))))),
                       ["true"], "synthesised at whatever arity is referenced")
    }

    /// A map used as a function is matched by its VALUES (XPath 3.1
    /// §2.5.6.2; QT3 MapTest-059…066), not by arity alone, which this
    /// asserted until plan-0019 S4: its parameter must be atomic, its
    /// result type must admit the empty sequence an absent key gives, and
    /// every value must match it.
    func testAMapIsCheckedOnItsValues() throws {
        let map = XPathIR.mapConstructor([(.integer(1), .literal("one"))])
        XCTAssertEqual(strings(try eval(.instanceOf(
            map, typed([SequenceType(.anyItem)], SequenceType(.atomic("integer")))))),
                       ["false"], "item() is not atomic, and 'one' is no integer")
        XCTAssertEqual(strings(try eval(.instanceOf(
            map, typed([SequenceType(.atomic("integer"))], SequenceType(.atomic("string"), .optional))))),
                       ["true"], "every value a string, and an absent key ()")
    }

    /// fn:function-lookup (F&O 3.1 §16.1.1): the item `NAME#ARITY` gives,
    /// or the empty sequence when there is no such function.
    func testFunctionLookupIsTheNamedReference() throws {
        func run(_ source: String) throws -> [String] {
            strings(try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()))
        }
        XCTAssertEqual(try run("function-lookup(xs:QName('fn:abs'), 1)(-3)"), ["3"])
        XCTAssertEqual(try run("function-lookup(QName('http://www.w3.org/2005/xpath-functions', 'concat'), 3)('a', 'b', 'c')"),
                       ["abc"])
        XCTAssertEqual(try run("count(function-lookup(xs:QName('fn:abs'), 2))"), ["0"])
        XCTAssertEqual(try run("count(function-lookup(QName('urn:none', 'f'), 0))"), ["0"])
    }
}
