import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: days/hours/minutes-from-duration through a whole-number
/// conversion that does not answer 0 past 18 digits, and
/// codepoints-to-string's Char rule (27 QT3 cases).
final class DurationComponentAndCodepointTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
    }

    func testDurationComponents() throws {
        XCTAssertEqual(try string("days-from-duration(xs:dayTimeDuration('P15DT11H59M59S'))"), "15")
        XCTAssertEqual(try string("days-from-duration(xs:dayTimeDuration('-P45678DT8H2M1.03S'))"), "-45678")
        XCTAssertEqual(try string("hours-from-duration(xs:dayTimeDuration('P3DT55H'))"), "7")
        XCTAssertEqual(try string("minutes-from-duration(xs:dayTimeDuration('PT1H23M2.34S'))"), "23")
    }

    func testCodepointsAreChars() {
        for bad in ["65534", "65535", "0", "1114112"] {
            XCTAssertThrowsError(try string("codepoints-to-string(\(bad))"), bad) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FOCH0001, bad)
            }
        }
        XCTAssertEqual(try? string("string-length(codepoints-to-string((65533, 65536)))"), "2")
    }
}
