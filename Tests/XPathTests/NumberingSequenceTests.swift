import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: the numbering sequences beyond F&O 3.1 §4.6.1's five, the
/// CL engine's table (format-integer-046 to -050, -052).
final class NumberingSequenceTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    private func run(_ token: String, _ numbers: String = "1 to 5") throws -> String {
        try string("string-join(for $i in (\(numbers)) return format-integer($i, '\(token)'), '|')")
    }

    func testCircledParenthesisedAndFullStopDigits() throws {
        XCTAssertEqual(try run("①"), "①|②|③|④|⑤")
        XCTAssertEqual(try run("①", "0, 20, 21, 35, 36, 50, 51"), "⓪|⑳|㉑|㉟|㊱|㊿|51")
        XCTAssertEqual(try run("⑴"), "⑴|⑵|⑶|⑷|⑸")
        XCTAssertEqual(try run("⒈", "1, 20, 21"), "⒈|⒛|21")
    }

    func testGreekAlphabetsSkipTheFinalSigma() throws {
        XCTAssertEqual(try run("Α"), "Α|Β|Γ|Δ|Ε")
        XCTAssertEqual(try run("α", "17, 18, 24, 25"), "ρ|σ|ω|αα")
    }

    func testJapaneseNumerals() throws {
        XCTAssertEqual(try run("一", "1, 10, 11, 20, 151, 302, 469, 2025, 10000"),
                       "一|十|十一|二十|百五十一|三百二|四百六十九|二千二十五|10000")
    }
}
