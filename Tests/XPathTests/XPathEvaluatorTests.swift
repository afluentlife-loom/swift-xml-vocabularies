import XCTest
import Foundation
@testable import XPath
@testable import XDM

/// The nineteen parity tests carried over from the 2026-07-03 port,
/// rewritten against the sequence-returning API and the spec-coded
/// errors. That rewrite is itself the check the merge needed: if the
/// new kernel could not express what the old value type expressed,
/// this file is where it would have shown up.
final class XPathEvaluatorTests: XCTestCase {

    // Sequences are `[Item]`, and `Item` is deliberately not
    // Equatable — atomic values compare by value, nodes by identity,
    // and one `==` cannot be right for both. Tests therefore assert
    // on the atomized projection, which is Equatable.
    private func atoms(_ ir: XPathIR,
                       _ env: XPathEnvironment = XPathEnvironment()) throws -> [AtomicValue] {
        try XPathEvaluator.eval(ir, env).atomized()
    }

    private func expectError(_ code: ErrorCode,
                             _ ir: XPathIR,
                             _ env: XPathEnvironment = XPathEnvironment(),
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertThrowsError(try XPathEvaluator.eval(ir, env), file: file, line: line) { error in
            XCTAssertEqual((error as? XDMError)?.code, code, file: file, line: line)
        }
    }

    // MARK: - Literals and variables

    func testStringLiteral() throws {
        XCTAssertEqual(try atoms(.literal("hello")), [.string("hello")])
    }

    func testIntegerLiteral() throws {
        XCTAssertEqual(try atoms(.integer(42)), [.number(.integer(42))])
    }

    func testUnboundVariableRaisesXPST0008() {
        // The July port threw `.unboundVariable("missing")` — legible,
        // but uncheckable against a corpus that asserts on codes.
        expectError(.XPST0008, .variable("missing"))
    }

    func testBoundVariable() throws {
        let env = XPathEnvironment(variables: ["x": [.atomic(.number(.integer(7)))]])
        XCTAssertEqual(try atoms(.variable("x"), env), [.number(.integer(7))])
    }

    func testAbsentContextItemRaisesXPDY0002() {
        expectError(.XPDY0002, .contextItem)
    }

    // MARK: - Arithmetic

    func testBasicArithmetic() throws {
        // 1 + 2 * 3 = 7
        XCTAssertEqual(try atoms(.add(.integer(1), .multiply(.integer(2), .integer(3)))),
                       [.number(.integer(7))])
    }

    func testIntegerArithmeticStaysExact() throws {
        // The July port routed every operand pair through Double, so
        // this expression came back as a double and lost the last
        // digits. Integers stay integers now.
        let big: Int64 = 9_007_199_254_740_993   // 2^53 + 1, unrepresentable in Double
        XCTAssertEqual(try atoms(.add(.integer(big), .integer(0))),
                       [.number(.integer(BigInt(big)))])
    }

    func testIntegerArithmeticIsUnbounded() throws {
        // THIS TEST USED TO ASSERT THE OPPOSITE. It pinned
        // FOAR0002 at 2^63 and its own comment said the CL engine
        // "simply succeeds — the declared limit made observable".
        // That was never a limit anyone declared on purpose: xs:integer
        // is unbounded in XSD, so raising there is a conformance
        // defect, and a test asserting a defect keeps it.
        //
        // Inverted deliberately, and left in place rather than deleted,
        // because the wrong version is the more instructive artifact.
        let sum = try atoms(.add(.integer(Int64.max), .integer(1)))
        XCTAssertEqual(sum, [.number(.integer(BigInt(decimal: "9223372036854775808")!))])
        XCTAssertEqual(sum.first?.lexicalForm, "9223372036854775808")
    }

    func testIntegerArithmeticStaysExactFarBeyondAMachineWord() throws {
        let big = BigInt(decimal: "123456789012345678901234567890")!
        let doubled = try XSDNumber.add(.integer(big), .integer(big))
        XCTAssertEqual("\(doubled.lexicalForm)", "246913578024691357802469135780")
    }

    func testIntegerDivideRoundsTowardZero() throws {
        XCTAssertEqual(try atoms(.integerDivide(.integer(7), .integer(2))),
                       [.number(.integer(3))])
    }

    func testIntegerDivYieldsDecimalNotDouble() throws {
        // F&O §4.2.4: integer div integer is xs:decimal. The July port
        // documented skipping this ("always return a double").
        XCTAssertEqual(try atoms(.divide(.integer(7), .integer(2))),
                       [.number(.decimal(Decimal(string: "3.5")!))])
    }

    func testDivisionByZeroRaisesFOAR0001() {
        expectError(.FOAR0001, .divide(.integer(1), .integer(0)))
    }

    func testDoubleDivisionByZeroIsInfinityNotAnError() throws {
        // Exact-typed zero divisors raise; IEEE ones produce values.
        let result = try atoms(.divide(.number(1.0), .number(0.0)))
        guard case .number(.double(let d)) = result[0] else {
            return XCTFail("expected a double, got \(result)")
        }
        XCTAssertTrue(d.isInfinite)
    }

    func testNegate() throws {
        XCTAssertEqual(try atoms(.negate(.integer(5))), [.number(.integer(-5))])
    }

    func testUnaryPlusIsNumericOnly() throws {
        // B.2's Unary Operators table has two rows and both are
        // numeric: `+A` is A's number in its promoted type, and
        // everything else is XPTY0004. Saxon HE 12.9 agrees for
        // `+"a string"` and `+xs:date('2007-11-29')` (CL grammar note).
        XCTAssertEqual(try atoms(.positive(.integer(5))), [.number(.integer(5))])
        XCTAssertEqual(try atoms(.positive(.emptySequence)), [])
        XCTAssertEqual(try atoms(.negate(.positive(.negate(.integer(1))))), [.number(.integer(1))])
        expectError(.XPTY0004, .positive(.literal("a")))
        // A literal string is xs:string, not untypedAtomic: no cast.
        expectError(.XPTY0004, .positive(.literal("3")))
        expectError(.XPTY0004, .positive(.sequence([.integer(1), .integer(2)])))
        func constructed(_ type: String, _ lexical: String) -> XPathIR {
            .call(Constructors.namespaceURI, type, [.literal(lexical)])
        }
        XCTAssertEqual(try atoms(.positive(constructed("untypedAtomic", "3"))), [.number(.double(3))])
        XCTAssertEqual(try atoms(.positive(constructed("short", "2"))), [.number(.integer(2))])
        expectError(.XPTY0004, .positive(constructed("date", "2007-11-29")))
    }

    func testEmptyOperandMakesArithmeticEmpty() throws {
        // XPath 3.1 §3.5, and the engine's gap 33: an empty atomized operand
        // makes the result empty — not zero, and not an error.
        XCTAssertEqual(try atoms(.add(.integer(1), .emptySequence)), [])
    }

    // MARK: - Comparisons

    func testValueEqualNumeric() throws {
        XCTAssertEqual(try atoms(.valueEqual(.integer(3), .integer(3))), [.boolean(true)])
    }

    func testValueLessThanString() throws {
        XCTAssertEqual(try atoms(.valueLessThan(.literal("abc"), .literal("xyz"))),
                       [.boolean(true)])
    }

    func testValueComparisonWithEmptyIsEmptyNotFalse() throws {
        // XPath 3.1 §3.7.1 is strict in presence: the result is xs:boolean?, and
        // the empty case is the option's None. Collapsing it to false
        // is the mistake that makes `not(() ne 'x')` come out wrong.
        XCTAssertEqual(try atoms(.valueEqual(.emptySequence, .integer(1))), [])
    }

    func testValueComparisonWithMultipleItemsRaisesXPTY0004() {
        expectError(.XPTY0004,
                    .valueEqual(.sequence([.integer(1), .integer(2)]), .integer(1)))
    }

    func testGeneralEqualSequenceMatch() throws {
        // (1, 2, 3) = 2 is true — existential over the product.
        XCTAssertEqual(
            try atoms(.generalEqual(.sequence([.integer(1), .integer(2), .integer(3)]),
                                    .integer(2))),
            [.boolean(true)])
    }

    func testGeneralComparisonSkipsIncomparablePairs() throws {
        // (1, "x") = 1 is true: the pair that would raise is skipped,
        // not propagated. Same rule the CL engine implements by
        // catching per-pair inside the product loop.
        XCTAssertEqual(
            try atoms(.generalEqual(.sequence([.integer(1), .literal("x")]), .integer(1))),
            [.boolean(true)])
    }

    func testGeneralComparisonWithEmptyIsFalse() throws {
        // General comparison is existential, so empty is false —
        // the opposite of the value-comparison rule above, and the
        // pair is worth testing together because the asymmetry is
        // the thing that gets misremembered.
        XCTAssertEqual(try atoms(.generalEqual(.emptySequence, .integer(1))),
                       [.boolean(false)])
    }

    // MARK: - Range, sequence, binding forms

    func testRange() throws {
        XCTAssertEqual(try atoms(.range(.integer(1), .integer(5))),
                       [.number(.integer(1)), .number(.integer(2)), .number(.integer(3)),
                        .number(.integer(4)), .number(.integer(5))])
    }

    func testDescendingRangeIsEmpty() throws {
        XCTAssertEqual(try atoms(.range(.integer(5), .integer(1))), [])
    }

    func testForExpression() throws {
        // for $x in 1 to 3 return $x * $x
        let ir: XPathIR = .for(
            [.init(name: "x", value: .range(.integer(1), .integer(3)))],
            .multiply(.variable("x"), .variable("x")))
        XCTAssertEqual(try atoms(ir),
                       [.number(.integer(1)), .number(.integer(4)), .number(.integer(9))])
    }

    func testForConcatenatesRatherThanNesting() throws {
        // for $x in (1,2) return ($x, $x) is a flat 4-item sequence.
        // Under the old fromSequence/unwrap convention this is exactly
        // where nesting used to creep back in.
        let ir: XPathIR = .for(
            [.init(name: "x", value: .sequence([.integer(1), .integer(2)]))],
            .sequence([.variable("x"), .variable("x")]))
        XCTAssertEqual(try atoms(ir),
                       [.number(.integer(1)), .number(.integer(1)),
                        .number(.integer(2)), .number(.integer(2))])
    }

    func testLetExpression() throws {
        let ir: XPathIR = .let([.init(name: "x", value: .integer(10))],
                               .add(.variable("x"), .integer(5)))
        XCTAssertEqual(try atoms(ir), [.number(.integer(15))])
    }

    func testIfTrueBranch() throws {
        let ir: XPathIR = .if(.valueGreaterThan(.integer(5), .integer(3)),
                              .literal("yes"),
                              .literal("no"))
        XCTAssertEqual(try atoms(ir), [.string("yes")])
    }

    func testSomeQuantified() throws {
        let ir: XPathIR = .some(
            [.init(name: "x", value: .sequence([.integer(1), .integer(2), .integer(3)]))],
            .valueEqual(.variable("x"), .integer(2)))
        XCTAssertEqual(try atoms(ir), [.boolean(true)])
    }

    func testEveryQuantified() throws {
        let ir: XPathIR = .every(
            [.init(name: "x", value: .sequence([.integer(2), .integer(4), .integer(6)]))],
            .valueEqual(.modulo(.variable("x"), .integer(2)), .integer(0)))
        XCTAssertEqual(try atoms(ir), [.boolean(true)])
    }

    func testEveryOverEmptyIsVacuouslyTrue() throws {
        let ir: XPathIR = .every([.init(name: "x", value: .emptySequence)],
                                 .boolean(false))
        XCTAssertEqual(try atoms(ir), [.boolean(true)])
    }

    // MARK: - Short-circuit logical

    func testAndShortCircuits() throws {
        // "" and (1 div 0) is false, and the division never happens.
        XCTAssertEqual(try atoms(.and(.literal(""), .divide(.integer(1), .integer(0)))),
                       [.boolean(false)])
    }

    func testOrShortCircuits() throws {
        XCTAssertEqual(try atoms(.or(.literal("x"), .divide(.integer(1), .integer(0)))),
                       [.boolean(true)])
    }
}
