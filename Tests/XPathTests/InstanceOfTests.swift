import XCTest
import Foundation
@testable import XPath
@testable import XDM
@testable import XDMGenerated

/// `instance of`, tested by HAND-BUILT IR.
///
/// Deliberately not through the QT3 harness. The harness was the
/// suspect — its JSON bridge is a second place where type information
/// can be lost — and testing a suspect with itself proves nothing.
/// Everything here constructs `XPathIR` directly, so a failure is the
/// matcher's and a pass exonerates it.
final class InstanceOfTests: XCTestCase {

    private func check(_ value: XPathIR, _ type: SequenceType) throws -> Bool {
        let result = try XPathEvaluator.eval(.instanceOf(value, type), XPathEnvironment())
        guard result.count == 1, case .atomic(.boolean(let b)) = result[0] else {
            XCTFail("instance of did not return a single boolean")
            return false
        }
        return b
    }

    // MARK: - The subtype chain, which comes from the emitted spine

    func testIntegerIsADecimalIsAnAnyAtomicType() throws {
        let one = XPathIR.integer(1)
        XCTAssertTrue(try check(one, SequenceType(.atomic("integer"))))
        XCTAssertTrue(try check(one, SequenceType(.atomic("decimal"))))
        XCTAssertTrue(try check(one, SequenceType(.atomic("anyAtomicType"))))
        // ...but not a double: the tower is a subtype chain, not a
        // numeric coercion.
        XCTAssertFalse(try check(one, SequenceType(.atomic("double"))))
    }

    func testTheChainComesFromTheGeneratedSpine() {
        // If this fails the emitted hierarchy is wrong, not the
        // matcher — worth separating, since one is data and the other
        // is code.
        XCTAssertEqual(AtomicTypes.baseType["integer"], "decimal")
        XCTAssertTrue(AtomicTypes.isSubtype("integer", of: "anyAtomicType"))
        XCTAssertFalse(AtomicTypes.isSubtype("decimal", of: "integer"))
    }

    // MARK: - The decimal/double distinction the bridge loses

    func testDecimalLiteralIsADecimalAndNotADouble() throws {
        // THE POINT OF THIS FILE. In XPath, `1.5` is an xs:decimal and
        // `1.5e0` is an xs:double — CL keeps them apart, representing
        // the first as the exact ratio 3/2.
        let decimal = XPathIR.decimal(Decimal(string: "1.5")!)
        XCTAssertTrue(try check(decimal, SequenceType(.atomic("decimal"))))
        XCTAssertFalse(try check(decimal, SequenceType(.atomic("double"))))
        XCTAssertTrue(try check(decimal, SequenceType(.atomic("anyAtomicType"))))
    }

    func testDoubleLiteralIsADoubleAndNotADecimal() throws {
        let double = XPathIR.number(1.5)
        XCTAssertTrue(try check(double, SequenceType(.atomic("double"))))
        XCTAssertFalse(try check(double, SequenceType(.atomic("decimal"))))
    }

    // MARK: - Derived types carry their annotation

    private func construct(_ type: String, _ text: String) -> XPathIR {
        .call(Constructors.namespaceURI, type, [.literal(text)])
    }

    func testDerivedIntegerTypesRememberWhatTheyAre() throws {
        // The 46-case failure: a value constructed as xs:byte must
        // answer `instance of xs:byte`, and integer is the SUPERtype,
        // so an unannotated integer cannot.
        let byte = construct("byte", "0")
        XCTAssertTrue(try check(byte, SequenceType(.atomic("byte"))))
        XCTAssertTrue(try check(byte, SequenceType(.atomic("short"))),
                      "byte derives from short")
        XCTAssertTrue(try check(byte, SequenceType(.atomic("integer"))))
        XCTAssertTrue(try check(byte, SequenceType(.atomic("decimal"))))

        // ...and the reverse must be false.
        XCTAssertFalse(try check(.integer(0), SequenceType(.atomic("byte"))))
    }

    func testEachDerivedIntegerTypeAnswersForItself() throws {
        for type in ["long", "int", "short", "byte", "nonNegativeInteger",
                     "positiveInteger", "nonPositiveInteger", "negativeInteger",
                     "unsignedInt", "unsignedShort", "unsignedByte"] {
            let sample = ["nonPositiveInteger", "negativeInteger"].contains(type) ? "-1" : "1"
            XCTAssertTrue(try check(construct(type, sample), SequenceType(.atomic(type))),
                          "xs:\(type) should be an instance of itself")
        }
    }

    func testDerivedStringTypes() throws {
        let token = construct("token", "abc")
        XCTAssertTrue(try check(token, SequenceType(.atomic("token"))))
        XCTAssertTrue(try check(token, SequenceType(.atomic("normalizedString"))))
        XCTAssertTrue(try check(token, SequenceType(.atomic("string"))))
        XCTAssertFalse(try check(.literal("abc"), SequenceType(.atomic("token"))))
    }

    // MARK: - The annotation is TYPE space only

    func testAnnotatedValuesCompareAsTheirValue() throws {
        // xs:byte(1) eq xs:integer(1) is TRUE — the annotation changes
        // the type, not the value. Getting this wrong the other way
        // cost 20 corpus cases when the comparison path did not strip.
        let byte = construct("byte", "1")
        let result = try XPathEvaluator.eval(.valueEqual(byte, .integer(1)),
                                             XPathEnvironment())
        XCTAssertEqual(result.map(\.stringValue), ["true"])
    }

    func testAnnotatedValuesShareTheirLexicalForm() throws {
        let result = try XPathEvaluator.eval(
            .call(fnNamespace, "string", [construct("byte", "7")]),
            XPathEnvironment())
        XCTAssertEqual(result.map(\.stringValue), ["7"])
    }

    func testArithmeticOnADerivedTypePromotesToTheBase() throws {
        // xs:byte(1) + 1 is an xs:integer, not an xs:byte — the value
        // may leave the subtype's range, so the annotation does not
        // survive arithmetic.
        let sum = XPathIR.add(construct("byte", "1"), .integer(1))
        XCTAssertTrue(try check(sum, SequenceType(.atomic("integer"))))
        XCTAssertFalse(try check(sum, SequenceType(.atomic("byte"))))
    }

    // MARK: - Range checking

    func testDerivedIntegerConstructorsEnforceTheirRange() {
        for (type, outOfRange) in [("byte", "128"), ("byte", "-129"),
                                   ("unsignedByte", "256"), ("unsignedByte", "-1"),
                                   ("short", "32768"), ("positiveInteger", "0"),
                                   ("negativeInteger", "0")] {
            XCTAssertThrowsError(
                try XPathEvaluator.eval(construct(type, outOfRange), XPathEnvironment()),
                "xs:\(type)(\(outOfRange)) should be out of range"
            ) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FORG0001)
            }
        }
    }

    func testInRangeValuesAreAccepted() throws {
        XCTAssertTrue(try check(construct("byte", "127"), SequenceType(.atomic("byte"))))
        XCTAssertTrue(try check(construct("byte", "-128"), SequenceType(.atomic("byte"))))
    }

    // MARK: - Occurrence indicators

    func testOccurrenceIndicators() throws {
        let empty = XPathIR.emptySequence
        let one = XPathIR.integer(1)
        let two = XPathIR.sequence([.integer(1), .integer(2)])

        XCTAssertTrue(try check(one, SequenceType(.atomic("integer"), .one)))
        XCTAssertFalse(try check(empty, SequenceType(.atomic("integer"), .one)))
        XCTAssertFalse(try check(two, SequenceType(.atomic("integer"), .one)))

        XCTAssertTrue(try check(empty, SequenceType(.atomic("integer"), .optional)))
        XCTAssertTrue(try check(one, SequenceType(.atomic("integer"), .optional)))
        XCTAssertFalse(try check(two, SequenceType(.atomic("integer"), .optional)))

        XCTAssertTrue(try check(empty, SequenceType(.atomic("integer"), .zeroOrMore)))
        XCTAssertTrue(try check(two, SequenceType(.atomic("integer"), .zeroOrMore)))

        XCTAssertFalse(try check(empty, SequenceType(.atomic("integer"), .oneOrMore)))
        XCTAssertTrue(try check(two, SequenceType(.atomic("integer"), .oneOrMore)))
    }

    func testEmptySequenceTypeIgnoresOccurrence() throws {
        // empty-sequence() takes no indicator and matches only the
        // empty sequence.
        XCTAssertTrue(try check(.emptySequence, SequenceType(.emptySequence)))
        XCTAssertFalse(try check(.integer(1), SequenceType(.emptySequence)))
    }

    func testMixedSequenceMatchesOnlyTheCommonType() throws {
        let mixed = XPathIR.sequence([.integer(1), .literal("x")])
        XCTAssertFalse(try check(mixed, SequenceType(.atomic("integer"), .zeroOrMore)))
        XCTAssertTrue(try check(mixed, SequenceType(.anyItem, .zeroOrMore)))
        XCTAssertTrue(try check(mixed, SequenceType(.atomic("anyAtomicType"), .zeroOrMore)))
    }

    // MARK: - Nodes

    func testNodeKindTests() throws {
        let doc = try XMLLoader.load(string: "<r><a>x</a></r>", options: .stripWhitespace)
        let env = XPathEnvironment(contextItem: .node(doc))
        let element: XPathIR = .path([.root, .step(.descendant, .name("a"), [])])

        func matches(_ type: SequenceType) throws -> Bool {
            let result = try XPathEvaluator.eval(.instanceOf(element, type), env)
            guard case .atomic(.boolean(let b)) = result[0] else { return false }
            return b
        }

        XCTAssertTrue(try matches(SequenceType(.node(.element))))
        XCTAssertTrue(try matches(SequenceType(.node(nil))))       // node()
        XCTAssertTrue(try matches(SequenceType(.anyItem)))
        XCTAssertFalse(try matches(SequenceType(.node(.text))))
        // A node is NOT an atomic value: matching would mean
        // atomizing, and `instance of` does not atomize.
        XCTAssertFalse(try matches(SequenceType(.atomic("string"))))
    }

    // MARK: - The date/time family carries its type names too

    func testTemporalTypeNames() throws {
        let date = XPathIR.call(Constructors.namespaceURI, "date", [.literal("2026-01-01")])
        XCTAssertTrue(try check(date, SequenceType(.atomic("date"))))
        XCTAssertFalse(try check(date, SequenceType(.atomic("dateTime"))))
        XCTAssertTrue(try check(date, SequenceType(.atomic("anyAtomicType"))))

        let ymd = XPathIR.call(Constructors.namespaceURI, "yearMonthDuration", [.literal("P1Y")])
        XCTAssertTrue(try check(ymd, SequenceType(.atomic("yearMonthDuration"))))
        XCTAssertTrue(try check(ymd, SequenceType(.atomic("duration"))),
                      "yearMonthDuration derives from duration in the spine")
    }
}
