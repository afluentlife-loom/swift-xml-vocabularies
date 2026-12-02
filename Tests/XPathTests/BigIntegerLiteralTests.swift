import XCTest
import XDM
@testable import XPath

/// plan-0019 S2: integers past Int64 — the bridge's literals, the range
/// operator's endpoints, a function reference's arity. The bridge read
/// every exported integer with `NSNumber.int64Value`, which WRAPS, so
/// 9223372036854775808 arrived as Int64.min, and 14 range cases passed
/// only because their expected IR wrapped the same way.
final class BigIntegerLiteralTests: XCTestCase {

    private func evalIR(_ json: String) throws -> [Item] {
        let node = try JSONSerialization.jsonObject(with: json.data(using: .utf8)!)
        return try XPathEvaluator.eval(try QT3ConformanceTests().decode(node), XPathEnvironment())
    }

    func testTheBridgeKeepsAnIntegerLiteralPastInt64Exact() throws {
        XCTAssertEqual(try evalIR(#"{"h": "integer", "a": [9223372036854775808]}"#).map(\.stringValue),
                       ["9223372036854775808"])
        XCTAssertEqual(try evalIR(#"{"h": "integer", "a": [-9223372036854775809]}"#).map(\.stringValue),
                       ["-9223372036854775809"])
        XCTAssertEqual(try evalIR(#"{"h": "integer", "a": [12]}"#).map(\.stringValue), ["12"])
    }

    func testARangeMayLieFarFromZero() throws {
        let range = try XPathEvaluator.eval(
            try XPathParser.parse("xs:integer('1000000000000000000000') to xs:integer('1000000000000000000003')"),
            XPathEnvironment())
        XCTAssertEqual(range.map(\.stringValue), ["1000000000000000000000", "1000000000000000000001",
                                                  "1000000000000000000002", "1000000000000000000003"])
        XCTAssertThrowsError(try XPathEvaluator.eval(
            try XPathParser.parse("xs:integer('1000000000000000000000') to xs:integer('2000000000000000000000')"),
            XPathEnvironment())) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPDY0130)
        }
    }

    func testAnArityPastIntIsTheDeclaredLimitNotAWrappedArity() throws {
        let ref = #"{"h": "named-fn-ref", "ns": "fn", "uri": "http://www.w3.org/2005/xpath-functions", "name": "concat", "a": [{"h": "literal", "a": ["concat"]}, {"h": "integer", "a": [340282366920938463463374607431768211456]}]}"#
        XCTAssertThrowsError(try evalIR(ref)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FOAR0002)
        }
    }
}
