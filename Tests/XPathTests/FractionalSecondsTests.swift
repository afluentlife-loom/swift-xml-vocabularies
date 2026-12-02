import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: [f] by F&O 3.1 §9.8.4.5's algorithm — the pattern
/// reversed, the reversed digits formatted by format-integer, the result
/// reversed and truncated (QT3 millisecs-*, format-time-023u).
final class FractionalSecondsTests: XCTestCase {

    private func format(_ time: String, _ picture: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse("format-time(xs:time('\(time)'), \"\(picture)\")"),
                                XPathEnvironment()).map(\.stringValue).joined()
    }

    func testOptionalSignsAfterMandatoryOnesReadReversed() throws {
        XCTAssertEqual(try format("12:01:01.123", "[f99#]"), "123")
        XCTAssertEqual(try format("12:01:01.12", "[f99#]"), "12")
        XCTAssertEqual(try format("12:01:01.1", "[f1###,3-3]"), "100")
        XCTAssertEqual(try format("12:01:01.5", "[f1###,2-3]"), "50")
        XCTAssertEqual(try format("12:01:01.189", "[f٠#,3-3]"), "١٨٩")
    }

    func testGroupingSeparatorsSurvive() throws {
        XCTAssertEqual(try format("12:01:01.135", "[f0'0'0]"), "1'3'5")
        XCTAssertEqual(try format("12:01:01.135", "[f00'0]"), "13'5")
        XCTAssertEqual(try format("12:01:01.123", "[f٠~٠~٠]"), "١~٢~٣")
    }

    func testWidthsAndTrailingZeros() throws {
        XCTAssertEqual(try format("12:01:01.006", "[f,*-2]"), "0")
        XCTAssertEqual(try format("12:01:01.456", "[f,*-2]"), "45")
        XCTAssertEqual(try format("12:01:01.456", "[f,1-*]"), "456")
        XCTAssertEqual(try format("12:01:01.456", "[f1]"), "456")
        XCTAssertEqual(try format("12:01:01", "[f001]"), "000")
    }

    func testAPatternWhoseReverseIsInvalidIsFOFD1340() {
        XCTAssertThrowsError(try format("12:01:01.123", "[f#99]")) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FOFD1340)
        }
    }
}
