import XCTest
import XDM
@testable import XPath

/// plan-0026 S3, David's decision of 2026-10-28: a double or float past
/// 2^63 cast to xs:integer is its EXACT binary expansion, not the integer
/// of its shortest round-trip spelling. QT4's arbiters, row for row
/// (xs/double.xml xs-double-006/-007, xs/float.xml xs-float-005/-006).
final class ExactIntegerCastTests: XCTestCase {

    private func values(_ source: String) throws -> [String] {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue)
    }

    private let positive = #"("3.4028235E38", 123e20, 1.234e16, 99999999.9999e0, 456e0, 0.001e0, 1e-10, 1e-20, 0)"#
    private let negative = #"("-3.4028235E38", -123e20, -1.234e16, -99999999.9999e0, -456e0, -0.001e0, -1e-10, -1e-20, -0)"#

    func testDoubleToIntegerIsExact() throws {
        XCTAssertEqual(try values(positive + " ! xs:double(.) ! xs:integer(.)"),
                       ["340282349999999991754788743781432688640", "12300000000000001048576",
                        "12340000000000000", "99999999", "456", "0", "0", "0", "0"])
        XCTAssertEqual(try values(negative + " ! xs:double(.) ! xs:integer(.)"),
                       ["-340282349999999991754788743781432688640", "-12300000000000001048576",
                        "-12340000000000000", "-99999999", "-456", "0", "0", "0", "0"])
    }

    func testFloatToIntegerIsExact() throws {
        XCTAssertEqual(try values(positive + " ! xs:float(.) ! xs:integer(.)"),
                       ["340282346638528859811704183484516925440", "12300000492793395937280",
                        "12340000460898304", "100000000", "456", "0", "0", "0", "0"])
        XCTAssertEqual(try values(negative + " ! xs:float(.) ! xs:integer(.)"),
                       ["-340282346638528859811704183484516925440", "-12300000492793395937280",
                        "-12340000460898304", "-100000000", "-456", "0", "0", "0", "0"])
    }

    /// 2^63 itself, one past Int64: not wrapped, not clipped.
    func testTwoToTheSixtyThree() throws {
        XCTAssertEqual(try values("xs:integer(xs:double('9.223372036854775807E18'))"), ["9223372036854775808"])
        XCTAssertEqual(try values("xs:integer(xs:double('1e19')) instance of xs:integer"), ["true"])
    }
}
