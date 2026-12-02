import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: fn:format-number to F&O 3.1 §4.7.3–4.7.5 — exponents,
/// regular grouping, fractional grouping, the size adjustments, the
/// picture's FODF1310 rules, decimal formats by expanded name (QT3: 122
/// cases).
final class FormatNumberPictureTests: XCTestCase {

    private func format(_ value: String, _ picture: String, _ env: XPathEnvironment = XPathEnvironment()) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse("format-number(\(value), '\(picture)')"), env)
            .map(\.stringValue).joined()
    }

    func testExponents() throws {
        XCTAssertEqual(try format("12345.678", "9.9999e99"), "1.2346e04")
        XCTAssertEqual(try format("0.2", "#e0"), "0.2e0")
        XCTAssertEqual(try format("0.2", ".#e0"), ".2e0")
        XCTAssertEqual(try format("0.99999999", "0.0e0"), "10.0e-1")
        XCTAssertEqual(try format("0", "0.0e0"), "0.0e0")
    }

    func testGrouping() throws {
        XCTAssertEqual(try format("12345678.9", "9,999.99"), "12,345,678.90")
        XCTAssertEqual(try format("642120", "#,##"), "64,21,20")
        XCTAssertEqual(try format("3000000", ",##0"), "3,000,000")
        XCTAssertEqual(try format("123456789", "#,##,##,00"), "1,23,45,67,89")
        XCTAssertEqual(try format("12345.6789012345", "#.#,##,#"), "12345.6,78,9")
    }

    func testZeroNaNAndInfinity() throws {
        XCTAssertEqual(try format("0", "#.#"), ".0")
        XCTAssertEqual(try format("number('abc')", "PREFIX#SUFFIX"), "NaN")
        XCTAssertEqual(try format("xs:double('1e308')", "0%"), "Infinity%")
    }

    func testThePictureRules() {
        for picture in ["9.9999E999", "9.99e99e99", "9.9999e999%", "#,.##", "#,", "#,,###", "000.##0", ".e99"] {
            XCTAssertThrowsError(try format("1", picture), picture) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FODF1310, picture)
            }
        }
    }

    func testDecimalFormatsByExpandedName() throws {
        var env = XPathEnvironment()
        var fortran = DecimalFormat()
        fortran.exponentSeparator = "E"
        env.decimalFormats["Q{}fortran"] = fortran
        env.decimalFormats["Q{urn:x}f"] = fortran
        env.staticNamespaces["p"] = "urn:x"
        let eval = { (source: String) in
            try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined()
        }
        XCTAssertEqual(try eval("format-number(1234.5678, '00.000E0', 'fortran')"), "12.346E2")
        XCTAssertEqual(try eval("format-number(1234.5678, '00.000E0', ' p:f ')"), "12.346E2")
        XCTAssertEqual(try eval("format-number(1234.5678, '00.000E0', 'Q{urn:x}f')"), "12.346E2")
    }
}
