import XCTest
@testable import XPath
@testable import XDM

/// The F&O 3.1 §4.8 math library. Expectations are the REC's own
/// examples, spelled as the port serialises a double; the -0 and
/// promotion cells were arbitrated against the CL engine.
final class MathTests: XCTestCase {

    private func string(_ expression: String) throws -> String {
        let ir = try XPathParser.parse("string(\(expression))")
        return try XPathEvaluator.eval(ir, XPathEnvironment()).map(\.stringValue).joined()
    }

    private func expectCode(_ code: String, _ expression: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try string(expression), file: file, line: line) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, code, file: file, line: line)
        }
    }

    func testTheConstantsAndTheExponentials() throws {
        XCTAssertEqual(try string("math:pi()"), "3.141592653589793")
        XCTAssertEqual(try string("math:exp(0)"), "1")
        XCTAssertEqual(try string("math:exp(1)"), "2.718281828459045")
        XCTAssertEqual(try string("math:exp10(0.5)"), "3.1622776601683795")
        XCTAssertEqual(try string("math:exp10(-1)"), "0.1")
        XCTAssertEqual(try string("math:exp10(xs:double('-INF'))"), "0")
    }

    func testLogarithms() throws {
        XCTAssertEqual(try string("math:log(0)"), "-INF")
        XCTAssertEqual(try string("math:log(-1)"), "NaN")
        XCTAssertEqual(try string("math:log(2)"), "0.6931471805599453")
        XCTAssertEqual(try string("math:log10(1.0e3)"), "3")
        XCTAssertEqual(try string("math:log10(1.0e-3)"), "-3")
        XCTAssertEqual(try string("math:log10(0)"), "-INF")
        // A downstream stylesheet's rule: a DECIMAL argument (a quotient) promotes,
        // and does not answer NaN.
        XCTAssertEqual(try string("math:log10(100 div 1)"), "2")
        XCTAssertEqual(try string("math:log10(2.5) instance of xs:double"), "true")
    }

    func testPowsSpecialCasesAreIEEEs() throws {
        for (expression, expected) in [
            ("math:pow(2, 3)", "8"), ("math:pow(-2, 3)", "-8"), ("math:pow(2, -3)", "0.125"),
            ("math:pow(2, 0)", "1"), ("math:pow(0, 0)", "1"),
            ("math:pow(xs:double('INF'), 0)", "1"), ("math:pow(xs:double('NaN'), 0)", "1"),
            ("math:pow(0e0, 3)", "0"), ("math:pow(-0e0, 3)", "-0"),
            ("math:pow(0e0, -3)", "INF"), ("math:pow(-0e0, -3)", "-INF"),
            ("math:pow(-0e0, -3.1e0)", "INF"), ("math:pow(-0e0, 3.1e0)", "0"),
            ("math:pow(16, 0.5e0)", "4"), ("math:pow(16, 0.25e0)", "2"),
            ("math:pow(-1, xs:double('INF'))", "1"), ("math:pow(1, xs:double('NaN'))", "1"),
            ("math:pow(-2.5e0, 2.0e0)", "6.25"), ("math:pow(-2.5e0, 2.00000001e0)", "NaN"),
            ("math:pow(10, 0.5)", "3.1622776601683795"),
        ] {
            XCTAssertEqual(try string(expression), expected, expression)
        }
        XCTAssertEqual(try string("count(math:pow((), 93.7))"), "0")
        expectCode("XPTY0004", "math:pow(2, ())")
    }

    func testRootsAndTrigonometry() throws {
        XCTAssertEqual(try string("math:sqrt(-0.0e0)"), "-0")
        XCTAssertEqual(try string("math:sqrt(1.0e6)"), "1000")
        XCTAssertEqual(try string("math:sqrt(2.0e0)"), "1.4142135623730951")
        XCTAssertEqual(try string("math:sqrt(-2.0e0)"), "NaN")
        XCTAssertEqual(try string("math:sin(0)"), "0")
        XCTAssertEqual(try string("math:cos(0)"), "1")
        XCTAssertEqual(try string("math:asin(2)"), "NaN")
        XCTAssertEqual(try string("math:atan(0)"), "0")
        XCTAssertEqual(try string("math:atan2(+0.0e0, -0.0e0)"), "3.141592653589793")
        XCTAssertEqual(try string("math:atan2(-0.0e0, -0.0e0)"), "-3.141592653589793")
        XCTAssertEqual(try string("math:atan2(-1, 0.0e0)"), "-1.5707963267948966")
        XCTAssertEqual(try string("math:atan2(-0.0e0, +1)"), "-0")
    }

    func testArgumentsAreDoublesOrNothing() throws {
        XCTAssertEqual(try string("count(math:sqrt(()))"), "0")
        XCTAssertEqual(try string("math:sqrt(xs:untypedAtomic('4'))"), "2")
        XCTAssertEqual(try string("math:sqrt(4) instance of xs:double"), "true")
        expectCode("XPTY0004", "math:sqrt('4')")
        expectCode("XPTY0004", "math:sqrt((1, 2))")
        expectCode("FORG0001", "math:sqrt(xs:untypedAtomic('four'))")
    }

    func testFormatNumberRoundsTheDecimalDigitsHalfToEven() throws {
        // Found by a downstream stylesheet: 13650 div 60000 printed 0.227 through
        // a binary double. F&O §4.7.5 rounds the DECIMAL, half-to-even;
        // Saxon HE 13 and the CL engine agree on every cell.
        XCTAssertEqual(try string("format-number(0.2275, '0.000')"), "0.228")
        XCTAssertEqual(try string("format-number(0.2265, '0.000')"), "0.226")
        XCTAssertEqual(try string("format-number(0.2285, '0.000')"), "0.228")
        XCTAssertEqual(try string("format-number(0.2275e0, '0.000')"), "0.228")
        XCTAssertEqual(try string("format-number(13650 div 60000, '0.000')"), "0.228")
        XCTAssertEqual(try string("format-number(2.5, '0')"), "2")
        XCTAssertEqual(try string("format-number(3.5, '0')"), "4")
        XCTAssertEqual(try string("format-number(-1234.5678, '#,##0.00')"), "-1,234.57")
        XCTAssertEqual(try string("format-number(0.5, '0%')"), "50%")
    }
}
