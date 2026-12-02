import XCTest
import XDM
@testable import XPath

/// plan-0026 S5: the limits, decided. A comparison against a range is
/// decided by its bounds (nothing materialised); an xs:integer is
/// format-number'ed from its own digits; a decimal literal past Decimal's
/// 38 digits is FOAR0002, not rounded; [s] reads long seconds exactly; and
/// the bridge reads an integer past 38 digits exactly.
final class LimitsTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testARangeComparisonIsDecidedByItsBounds() throws {
        let big = "xs:integer('1000000000000000000000') to xs:integer('1000000000000500000003')"
        XCTAssertEqual(try string("xs:integer('1000000000000000020001') < (\(big))"), "true")
        XCTAssertEqual(try string("xs:integer('1000000000000000020001') = (\(big))"), "true")
        XCTAssertEqual(try string("(\(big)) > xs:integer('1000000000000500000003')"), "false")
        XCTAssertEqual(try string("(\(big)) != xs:integer('1000000000000000000000')"), "true")
        XCTAssertEqual(try string("5 = (5 to 5)"), "true")
        XCTAssertEqual(try string("5 != (5 to 5)"), "false")
        XCTAssertEqual(try string("2.5 = (1 to 3)"), "false")   // not an integer: the general path
        XCTAssertEqual(try string("3 = (4 to 1)"), "false")     // empty range
    }

    func testAnIntegerIsFormattedFromItsOwnDigits() throws {
        XCTAssertEqual(try string("format-number(xs:integer('123456789012345678901234567890123456789012345678900000'), '#0')"),
                       "123456789012345678901234567890123456789012345678900000")
    }

    func testADecimalLiteralPastDecimalsDigitsIsFOAR0002() {
        XCTAssertThrowsError(try XPathParser.parse("123456789012345678901234567890.1234567890123456789")) {
            XCTAssertEqual(($0 as? ParseDiagnostic)?.code ?? ($0 as? XDMError)?.code, .FOAR0002)
        }
        XCTAssertEqual(try string("123456789012345678901234567890123456789012345678900000 + 1"),
                       "123456789012345678901234567890123456789012345678900001")
        XCTAssertNoThrow(try XPathParser.parse("0000123456789012345678901234567890.12345678000000"))
    }

    func testSecondsWithAManyDigitFractionFormat() throws {
        XCTAssertEqual(try string("format-dateTime(xs:dateTime('2026-01-01T00:00:23.3241338729858399232'), '[s01]')"), "23")
    }

    func testTheBridgeReadsALongIntegerExactly() throws {
        let data = Data(#"{"h": "integer", "a": [123456789012345678901234567890123456789012345678900000]}"#.utf8)
        let node = try JSONSerialization.jsonObject(with: QT3Export.exactIntegers(data))
        let value = try XPathEvaluator.eval(try QT3ConformanceTests().decode(node), XPathEnvironment())
        XCTAssertEqual(value.map(\.stringValue), ["123456789012345678901234567890123456789012345678900000"])
    }
}
