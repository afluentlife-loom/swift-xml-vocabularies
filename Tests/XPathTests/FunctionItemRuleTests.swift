import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: the rules of XPath 3.1 for function items the tail
/// found unenforced — a dynamic call's count and arity (XPath 3.1 §3.2.2), `||` as
/// fn:concat, partial application anonymous (XPath 3.1 §3.1.5.1), no conversion
/// inside a map or array, an inline function held to its signature, a
/// function option's arity, and XPST0051 for a type that is not atomic.
final class FunctionItemRuleTests: XCTestCase {

    private func eval(_ source: String) throws -> XDMSequence {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
    }

    private func code(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch { return (error as? XDMError)?.code.value ?? "\(error)" }
    }

    func testADynamicCallNeedsOneFunctionOfTheRightArity() {
        XCTAssertEqual(code { try XPathEvaluator.dynamicCall([], [[.atomic(.string("two"))]], XPathEnvironment()) }, "XPTY0004")
        XCTAssertEqual(code { try self.eval("concat#2('one', ?, 'three')") }, "XPTY0004")
        XCTAssertEqual(code { try self.eval("concat#4('one', ?, 'three')") }, "XPTY0004")
        XCTAssertNil(code { try self.eval("concat#3('one', ?, 'three')") })
    }

    func testConcatOperatorOperands() throws {
        XCTAssertEqual(code { try self.eval("'abc' || concat#3") }, "FOTY0013")
        XCTAssertEqual(code { try self.eval("('a', 'b') || 'c'") }, "XPTY0004")
        XCTAssertEqual(try eval("() || 'c' || 1").map(\.stringValue), ["c1"])
    }

    func testAPartialApplicationIsAnonymous() throws {
        XCTAssertEqual(try eval("function-name(substring(?, 1))").count, 0)
        XCTAssertEqual(try eval("local-name-from-QName(function-name(substring#2))").map(\.stringValue), ["substring"])
    }

    func testNoConversionInsideAMapOrArray() {
        let type = SequenceType(.map(key: "integer", value: SequenceType(.atomic("integer"))))
        let map: XDMSequence = [.map(XDMMap([(.number(.integer(17)), [.atomic(.untypedAtomic("234"))])]))]
        XCTAssertEqual(code { try Coercion.convert(map, to: type, function: QName(localName: "f"), position: 1,
                                                   in: .builtins) }, "XPTY0004")
        let array: XDMSequence = [.array(XDMArray([[.atomic(.string("a"))], [.map(XDMMap())]]))]
        XCTAssertEqual(code { try Coercion.convert(array, to: SequenceType(.array(SequenceType(.atomic("anyAtomicType"), .oneOrMore))),
                                                   function: QName(localName: "f"), position: 1, in: .builtins) }, "XPTY0004")
    }

    func testAnInlineFunctionIsHeldToItsSignature() throws {
        let f = try XPathEvaluator.eval(.inlineFunction([.init(name: "a", type: nil), .init(name: "b", type: nil)],
                                                        result: nil, body: .variable("a")), XPathEnvironment())
        let integers = SequenceType(.function(.typed(parameters: [SequenceType(.atomic("integer")), SequenceType(.atomic("integer"))],
                                                     result: SequenceType(.anyItem, .zeroOrMore))))
        let returningInteger = SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore)],
                                                             result: SequenceType(.atomic("integer")))))
        XCTAssertTrue(integers.matches(f))
        XCTAssertFalse(returningInteger.matches(f))
        XCTAssertFalse(SequenceType(.array(returningInteger)).matches([.array(XDMArray([f]))]))
    }

    func testAFallbackOfTheWrongArityIsXPTY0004() {
        XCTAssertEqual(code { try self.eval(#"parse-json('"\uDEAD"', map{'fallback': concat#2})"#) }, "XPTY0004")
    }

    func testANonAtomicTypeNameIsXPST0051() {
        let node = try! JSONSerialization.jsonObject(with: #"""
            {"h": "inline-fn", "a": [[{"h": "fn-param", "a": ["in", {"h": "seq-type", "a": [{"h": "atomic-type",
              "a": [{"h": "literal", "a": ["xs"]}, {"h": "literal", "a": ["NMTOKENS"]}], "uri": "http://www.w3.org/2001/XMLSchema"}]}]}],
              {"h": "empty-sequence", "a": []}, {"h": "variable", "a": ["in"]}]}
            """#.data(using: .utf8)!)
        XCTAssertEqual(code { try QT3ConformanceTests().decode(node) }, "XPST0051")
    }
}
