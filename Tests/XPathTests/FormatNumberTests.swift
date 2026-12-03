import XCTest
import XDM
@testable import XPath

/// `fn:format-number` (F&O 3.1 §4.7.2) — the picture-string formatter.
///
/// Every expectation here is the spec's, and several are the ones an
/// implementation gets wrong by writing what looks reasonable: the
/// rounding is half-EVEN, a picture with no mandatory integer digit
/// really does produce ".5", and grouping distances are counted from
/// the decimal point rather than assumed to be three.
final class FormatNumberTests: XCTestCase {

    private func f(_ value: Double, _ picture: String,
                   _ format: DecimalFormat = DecimalFormat()) throws -> String {
        try FormatNumber.format(value, picture: picture, format)
    }

    func testDigitsAndGrouping() throws {
        XCTAssertEqual(try f(1234.5678, "#,##0.00"), "1,234.57")
        XCTAssertEqual(try f(1234.5678, "0.###"), "1234.568")
        XCTAssertEqual(try f(12, "0000"), "0012")
    }

    func testGroupingDistanceIsReadFromThePicture() throws {
        // `#,##,##0` is the Indian grouping: separators at 3 and 5, not
        // at every third digit.
        XCTAssertEqual(try f(1234567, "#,##,##0"), "12,34,567")
    }

    func testOptionalVersusMandatoryDigits() throws {
        XCTAssertEqual(try f(0.5, "#.##"), ".5")
        XCTAssertEqual(try f(0.5, "0.0"), "0.5")
        // F&O 3.1 §4.7.4: with no mandatory integer or fraction digit,
        // minimum-fractional-part-size becomes 1, and zero is the decimal
        // separator alone before padding — ".0" (QT3
        // cbcl-fn-format-number-041; plan-0019 S4). This asserted "0".
        XCTAssertEqual(try f(0, "#.##"), ".0")
    }

    func testRoundingIsHalfEven() throws {
        // Not half-up: 2.5 rounds DOWN to 2 because 2 is even. This is
        // the same rule as the rest of the engine's arithmetic.
        XCTAssertEqual(try f(2.5, "0"), "2")
        XCTAssertEqual(try f(3.5, "0"), "4")
    }

    func testNegativeUsesTheSecondSubPicture() throws {
        XCTAssertEqual(try f(-1234.5, "#,##0.00"), "-1,234.50")
        XCTAssertEqual(try f(-1234.5, "#,##0.00;(#,##0.00)"), "(1,234.50)")
    }

    func testPercentAndPerMilleScale() throws {
        XCTAssertEqual(try f(0.256, "#0.0%"), "25.6%")
        XCTAssertEqual(try f(0.256, "#0\u{2030}"), "256\u{2030}")
    }

    func testPrefixAndSuffixArePassive() throws {
        XCTAssertEqual(try f(1234.5678, "$#,##0.00"), "$1,234.57")
        XCTAssertEqual(try f(5, "0 items"), "5 items")
    }

    func testSpecialValues() throws {
        XCTAssertEqual(try f(.nan, "#,##0.00"), "NaN")
        XCTAssertEqual(try f(.infinity, "#,##0.00"), "Infinity")
        XCTAssertEqual(try f(-.infinity, "#,##0.00"), "-Infinity")
    }

    func testADecimalFormatChangesTheCharacters() throws {
        // And the PICTURE is written in those characters too — with
        // German separators `#,##0.00` means "group with commas,
        // decimal point at the dot" in the format's own alphabet, so
        // the picture must be spelled the German way as well. Writing
        // the English picture and expecting German output is the
        // mistake this test exists to record.
        var german = DecimalFormat()
        german.decimalSeparator = ","
        german.groupingSeparator = "."
        XCTAssertEqual(try f(1234.5, "#.##0,00", german), "1.234,50")
    }

    func testAnotherDigitFamily() throws {
        // zero-digit may be any Unicode digit zero; the other nine
        // follow it by codepoint, which is how the spec defines the
        // family rather than by a table of scripts.
        var devanagari = DecimalFormat()
        devanagari.zeroDigit = "\u{0966}"
        // The picture counts in that family too — ASCII "0000" is not
        // a digit sign here, which is the same rule as the separators
        // above and the reason this reads oddly at first.
        XCTAssertEqual(try f(2026, "\u{0966}\u{0966}\u{0966}\u{0966}", devanagari),
                       "\u{0968}\u{0966}\u{0968}\u{096C}")
    }

    func testAPictureWithNoDigitSignIsAnError() throws {
        XCTAssertThrowsError(try f(1, "abc")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODF1310)
        }
    }

    func testMoreThanOnePatternSeparatorIsAnError() throws {
        XCTAssertThrowsError(try f(1, "0;0;0")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FODF1310)
        }
    }
}
