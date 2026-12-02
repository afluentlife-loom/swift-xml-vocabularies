import XCTest
@testable import XDM

/// `NSDecimalNumber.intValue` loses high-precision Decimals, and three
/// places relied on it.
///
/// Found by a PROFILE, not a test: `mach_absolute_time` and
/// `NSDecimal._multiply` appeared inside an identity transform, which
/// does no arithmetic and asks for no clock. The differential corpus
/// could never have caught it — a conformance case cannot assert on
/// the current time.
final class DecimalWholePartTests: XCTestCase {

    func testIntValueLosesPrecisionWhereWholePartDoesNot() throws {
        // The characterisation, kept as a test so the workaround is
        // not "cleaned up" back into intValue by someone who checks
        // only the short cases.
        let long = Decimal(string: "23.3241338729858399232")!
        XCTAssertEqual((long as NSDecimalNumber).intValue, 0, "if this ever passes, Foundation changed")
        XCTAssertEqual(long.wholePart, 23)
        XCTAssertEqual(long.wholePartAsInt, 23)
    }

    func testWholePartAcrossPrecisions() throws {
        for (text, expected) in [("23", 23), ("23.5", 23),
                                 ("23.324133872985839", 23),
                                 ("23.3241338729858399232", 23),
                                 ("0.3241338729858399232", 0)] {
            XCTAssertEqual(Decimal(string: text)!.wholePartAsInt, expected, text)
        }
    }

    func testSecondsSerialiseWithOneDecimalPoint() throws {
        // `13:29:00.23.324…` — the whole part read as 0, so the entire
        // value was printed as the fraction.
        let value = XSDDateTime(year: 2026, month: 8, day: 13, hour: 13, minute: 29,
                                second: Decimal(string: "23.3241338729858399232")!,
                                timezone: 0)
        XCTAssertEqual(value.lexicalForm, "2026-08-13T13:29:23.3241338729858399232Z")
        XCTAssertEqual(value.lexicalForm.filter { $0 == "." }.count, 1)
    }

    func testNowSerialisesCorrectly() throws {
        // now() feeds Decimal(Double) into seconds, which is how the
        // 19-digit case arises in practice rather than in principle.
        let text = XSDDateTime.now(timezone: 0).lexicalForm
        XCTAssertEqual(text.filter { $0 == "." }.count, 1, text)
        XCTAssertNotNil(DateTimeLexer.parseDateTime(text), "did not round-trip: \(text)")
    }

    func testArithmeticSurvivesHighPrecisionSeconds() throws {
        // `13:45:00 + 1.324133872985839s` gave `T-1:-37:-18…`.
        let base = XSDDateTime(year: 2026, month: 8, day: 13, hour: 13, minute: 45,
                               second: 0, timezone: 0)
        for text in ["1.5", "1.324133872985839", "1.3241338729858399232"] {
            let sum = try DateTimeArithmetic.addingSeconds(Decimal(string: text)!, to: base)
            XCTAssertEqual(sum.hour, 13, text)
            XCTAssertEqual(sum.minute, 45, text)
            XCTAssertEqual(sum.lexicalForm, "2026-08-13T13:45:0\(text)Z", text)
        }
    }
}
