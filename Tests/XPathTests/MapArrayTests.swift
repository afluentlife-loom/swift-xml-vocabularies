import XCTest
import Foundation
@testable import XPath
@testable import XDM

/// Maps and arrays, tested by hand-built IR.
///
/// The corpus cannot reach these yet — the QT3 map/array sets declare
/// an `<environment ref>` and use `<all-of>` result blocks, neither of
/// which the exporter models — so these tests ARE the verification
/// rather than a supplement to it. Stated plainly because "implemented
/// but unmeasured" and "implemented and measured" are different
/// claims.
final class MapArrayTests: XCTestCase {

    private func eval(_ ir: XPathIR) throws -> XDMSequence {
        try XPathEvaluator.eval(ir, XPathEnvironment())
    }

    private func strings(_ ir: XPathIR) throws -> [String] {
        try eval(ir).map(\.stringValue)
    }

    private func mapCall(_ name: String, _ args: XPathIR...) -> XPathIR {
        .call(MapArrayLibrary.mapNamespace, name, args)
    }

    private func arrayCall(_ name: String, _ args: XPathIR...) -> XPathIR {
        .call(MapArrayLibrary.arrayNamespace, name, args)
    }

    private var sampleMap: XPathIR {
        .mapConstructor([(key: .integer(1), value: .literal("a")),
                         (key: .integer(2), value: .literal("b"))])
    }

    private var sampleArray: XPathIR {
        .squareArray([.integer(10), .integer(20), .integer(30)])
    }

    // MARK: - Constructors

    func testSquareArrayMakesOneMemberPerExpression() throws {
        // `[(1,2), 3]` is a TWO-member array whose first member has
        // two items. Flattening that is the classic array bug, and
        // modelling members as sequences makes it unrepresentable.
        let ir = XPathIR.squareArray([.sequence([.integer(1), .integer(2)]), .integer(3)])
        XCTAssertEqual(try strings(arrayCallIR("size", ir)), ["2"])
        XCTAssertEqual(try strings(arrayCallIR("get", ir, .integer(1))), ["1", "2"])
    }

    func testCurlyArrayMakesOneMemberPerItem() throws {
        // `array { (1,2), 3 }` is a THREE-member array — the opposite
        // rule from `[...]`, and the reason both syntaxes exist.
        let ir = XPathIR.curlyArray(.sequence([.integer(1), .integer(2), .integer(3)]))
        XCTAssertEqual(try strings(arrayCallIR("size", ir)), ["3"])
    }

    private func arrayCallIR(_ name: String, _ args: XPathIR...) -> XPathIR {
        .call(MapArrayLibrary.arrayNamespace, name, args)
    }

    func testDuplicateKeysInAConstructorAreAnError() {
        let ir = XPathIR.mapConstructor([(key: .integer(1), value: .literal("a")),
                                         (key: .integer(1), value: .literal("b"))])
        XCTAssertThrowsError(try eval(ir)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XQDY0137)
        }
    }

    // MARK: - Key identity

    func testAnnotatedAndPlainKeysAreTheSameKey() throws {
        // xs:byte(1) and xs:integer(1) must hit the same entry: a type
        // annotation is not part of key identity.
        let byte = XPathIR.call(Constructors.namespaceURI, "byte", [.literal("1")])
        XCTAssertEqual(try strings(mapCall("get", sampleMap, byte)), ["a"])
    }

    func testNumericKeysMatchAcrossTypes() throws {
        // 1 and 1.0 compare equal, so they must also HASH together —
        // otherwise the map answers "absent" for a key it contains.
        XCTAssertEqual(try strings(mapCall("get", sampleMap, .number(1.0))), ["a"])
    }

    func testInfiniteKeysHashWithoutTrapping() throws {
        // INF and -INF are keys like any other double (QT3 same-key-005).
        // The hash went through Decimal, which cannot hold an infinity,
        // and trapped — taking the whole test process with it.
        let infinity = XPathIR.call(Constructors.namespaceURI, "double", [.literal("INF")])
        let map = XPathIR.mapConstructor([(key: infinity, value: .literal("i")),
                                          (key: .integer(1), value: .literal("one"))])
        XCTAssertEqual(try strings(mapCall("get", map, infinity)), ["i"])
        XCTAssertEqual(try strings(mapCall("get", map, .number(1.0))), ["one"])
    }

    // MARK: - map:

    func testMapFunctions() throws {
        XCTAssertEqual(try strings(mapCall("size", sampleMap)), ["2"])
        XCTAssertEqual(try strings(mapCall("get", sampleMap, .integer(2))), ["b"])
        XCTAssertEqual(try strings(mapCall("contains", sampleMap, .integer(1))), ["true"])
        XCTAssertEqual(try strings(mapCall("contains", sampleMap, .integer(9))), ["false"])
        XCTAssertEqual(try strings(mapCall("size", mapCall("put", sampleMap,
                                                           .integer(3), .literal("c")))),
                       ["3"])
        XCTAssertEqual(try strings(mapCall("size", mapCall("remove", sampleMap,
                                                           .integer(1)))),
                       ["1"])
        XCTAssertEqual(try strings(mapCall("size", mapCall("entry", .integer(1),
                                                           .literal("x")))),
                       ["1"])
    }

    func testAbsentKeyIsEmptyNotAnError() throws {
        // map:get is lenient where array:get is strict. The two look
        // symmetrical and are not.
        XCTAssertTrue(try eval(mapCall("get", sampleMap, .integer(99))).isEmpty)
    }

    func testMergeDuplicatePolicy() throws {
        let a = XPathIR.mapConstructor([(key: .integer(1), value: .literal("a"))])
        let b = XPathIR.mapConstructor([(key: .integer(1), value: .literal("b"))])
        let both = XPathIR.sequence([a, b])

        // Default is use-first.
        XCTAssertEqual(try strings(mapCall("get", mapCall("merge", both), .integer(1))),
                       ["a"])
        let useLast = XPathIR.mapConstructor([(key: .literal("duplicates"),
                                               value: .literal("use-last"))])
        XCTAssertEqual(try strings(mapCall("get", mapCall("merge", both, useLast),
                                           .integer(1))),
                       ["b"])
        let reject = XPathIR.mapConstructor([(key: .literal("duplicates"),
                                              value: .literal("reject"))])
        XCTAssertThrowsError(try eval(mapCall("merge", both, reject))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FOJS0003)
        }
    }

    // MARK: - array:

    func testArrayFunctions() throws {
        XCTAssertEqual(try strings(arrayCall("size", sampleArray)), ["3"])
        XCTAssertEqual(try strings(arrayCall("get", sampleArray, .integer(2))), ["20"])
        XCTAssertEqual(try strings(arrayCall("head", sampleArray)), ["10"])
        XCTAssertEqual(try strings(arrayCall("size", arrayCall("tail", sampleArray))), ["2"])
        XCTAssertEqual(try strings(arrayCall("get",
                                             arrayCall("reverse", sampleArray),
                                             .integer(1))),
                       ["30"])
        XCTAssertEqual(try strings(arrayCall("size",
                                             arrayCall("append", sampleArray, .integer(40)))),
                       ["4"])
        XCTAssertEqual(try strings(arrayCall("size",
                                             arrayCall("remove", sampleArray, .integer(1)))),
                       ["2"])
        XCTAssertEqual(try strings(arrayCall("size",
                                             arrayCall("subarray", sampleArray, .integer(2)))),
                       ["2"])
    }

    func testArrayIndexOutOfBoundsRaises() {
        // array:get is STRICT — unlike fn:subsequence, which clamps.
        for position in [0, 4] {
            XCTAssertThrowsError(
                try eval(arrayCall("get", sampleArray, .integer(Int64(position))))
            ) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FOAY0001)
            }
        }
    }

    func testFlattenIsRecursive() throws {
        // Nested arrays flatten too — that is what distinguishes
        // array:flatten from concatenating the members.
        let nested = XPathIR.squareArray([.integer(1),
                                          .squareArray([.integer(2), .integer(3)])])
        XCTAssertEqual(try strings(arrayCall("flatten", nested)), ["1", "2", "3"])
    }

    // MARK: - Lookup

    func testLookupOperatorOnMapsAndArrays() throws {
        XCTAssertEqual(try strings(.lookup(sampleMap, .position(1))), ["a"])
        XCTAssertEqual(try strings(.lookup(sampleArray, .position(2))), ["20"])
        // ?* returns every value / member.
        XCTAssertEqual(try strings(.lookup(sampleArray, .wildcard)).sorted(),
                       ["10", "20", "30"])
    }

    func testDynamicCallIsLookup() throws {
        // `[10,20,30](2)` is array lookup by position.
        XCTAssertEqual(try strings(.dynamicCall(sampleArray, [.integer(2)])), ["20"])
        XCTAssertEqual(try strings(.dynamicCall(sampleMap, [.integer(1)])), ["a"])
    }

    // MARK: - Maps and arrays are not atomic values

    func testMapsCannotBeAtomized() {
        XCTAssertThrowsError(try eval(.add(sampleMap, .integer(1)))) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FOTY0013)
        }
    }

    func testArraysAtomizeToTheirFlattenedMembers() throws {
        // Arrays ARE transparent to atomization; maps are not.
        XCTAssertEqual(try strings(.add(.squareArray([.integer(1)]), .integer(1))), ["2"])
    }

    func testNeitherIsAnAtomicTypeForInstanceOf() throws {
        let result = try XPathEvaluator.eval(
            .instanceOf(sampleMap, SequenceType(.atomic("anyAtomicType"))),
            XPathEnvironment())
        XCTAssertEqual(result.map(\.stringValue), ["false"])
    }
}
