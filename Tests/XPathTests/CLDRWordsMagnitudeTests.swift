import XCTest
@testable import XPath
import XDM
import XQuery

/// plan-0071 S3: FunctionLibrary.cldrWords takes the words of |value|. It
/// read `value.magnitude.int64Value', which swiftc 6.2.3 -O miscompiles
/// (plan-0068 F1); it now reads `value.int64Value' and the Int64's own
/// magnitude. The two agree on every BigInt: a value that is not an Int64
/// has no Int64 magnitude, and Int64.min's magnitude (2^63) is no Int.
/// These are the answers the old form gave (5f1d39c, debug), held here
/// for the cases where the forms could part: the sign, zero, the Int64
/// edges and a value past them.
final class CLDRWordsMagnitudeTests: XCTestCase {
    static let cases: [(String, String)] = [
        ("format-integer(0, 'w', 'de')", "null"),
        ("format-integer(123, 'w', 'de')", "ein\u{AD}hundert\u{AD}drei\u{AD}und\u{AD}zwanzig"),
        ("format-integer(-123, 'w', 'de')", "-ein\u{AD}hundert\u{AD}drei\u{AD}und\u{AD}zwanzig"),
        ("format-integer(-1, 'Ww', 'it')", "-Uno"),
        ("format-integer(21, 'W', 'fr')", "VINGT-ET-UN"),
        ("format-integer(-21, 'w;o', 'es')", "-vig\u{E9}sima primera"),
        ("format-integer(9223372036854775807, 'w', 'de')", "9.223.372.036.854.775.807"),
        ("format-integer(-9223372036854775807, 'w', 'de')", "-9.223.372.036.854.775.807"),
        ("format-integer(-9223372036854775808, 'w', 'de')", "-9223372036854775808"),
        ("format-integer(9223372036854775808, 'w', 'de')", "9223372036854775808"),
        ("format-integer(-9223372036854775809, 'w', 'de')", "-9223372036854775809"),
        ("format-integer(-5, 'w', 'en')", "-five"),
        ("format-integer(-5, 'w', 'en-x-som')", "-five"),
    ]

    func testTheSignAndTheEdges() throws {
        let env = XPathEnvironment()
        var got: [(String, String)] = []
        for (expression, _) in Self.cases {
            got.append((expression, try XPathExpression.compile(expression).evaluate(env).map(\.stringValue).joined()))
        }
        for (g, (expression, want)) in zip(got, Self.cases) {
            XCTAssertEqual(g.1, want, expression)
        }
    }

    /// The function itself, below format-integer's fallback: nil exactly
    /// where |value| is not an Int.
    func testNilExactlyWhereTheMagnitudeIsNoInt() throws {
        let picture = try IntegerPicture.parse("w")
        for (value, words) in Self.direct {
            XCTAssertEqual(FunctionLibrary.cldrWords(value, picture, .lower, "de"), words, "\(value)")
        }
    }
    static let direct: [(BigInt, String?)] = [
        (BigInt(decimal: "0")!, "null"),
        (BigInt(decimal: "-123")!, "-ein\u{AD}hundert\u{AD}drei\u{AD}und\u{AD}zwanzig"),
        (BigInt(decimal: "9223372036854775807")!, "9.223.372.036.854.775.807"),
        (BigInt(decimal: "-9223372036854775807")!, "-9.223.372.036.854.775.807"),
        (BigInt(decimal: "-9223372036854775808")!, nil),
        (BigInt(decimal: "9223372036854775808")!, nil),
        (BigInt(decimal: "-9223372036854775809")!, nil),
    ]
}
