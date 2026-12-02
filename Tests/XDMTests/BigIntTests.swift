import XCTest
@testable import XDM

/// The bignum substrate, checked the same two ways as the calendar:
/// an ORACLE where one exists, and LAWS where none does.
///
/// The oracle here is `Int64` itself — over the range where both are
/// valid, machine arithmetic is an independent implementation that
/// knows nothing about limbs. Beyond it, only the algebra can speak:
/// round-trips, the division identity, associativity, and the
/// boundaries where the fast path hands over to the slow one.
///
/// Those handover boundaries are where this kind of code actually
/// breaks — `Int64.min` has no positive counterpart, and a value that
/// is one bit too wide must promote, then demote again when it
/// shrinks, or equality sees two shapes of one number.
final class BigIntTests: XCTestCase {

    /// A deterministic spread — no RNG, so a failure is reproducible
    /// and the same every run.
    private let samples: [Int64] = [
        0, 1, -1, 2, -2, 7, -7, 10, 255, 256, 65535, 65536,
        1_000_000_007, -1_000_000_007,
        Int64(Int32.max), Int64(Int32.min),
        4294967295, 4294967296, -4294967295, -4294967296,
        Int64.max, Int64.min, Int64.max - 1, Int64.min + 1,
        123456789012345678, -123456789012345678,
    ]

    // MARK: - Oracle: agree with Int64 wherever Int64 is valid

    func testAdditionAgreesWithInt64() {
        for a in samples {
            for b in samples {
                let (expected, overflow) = a.addingReportingOverflow(b)
                guard !overflow else { continue }
                XCTAssertEqual((BigInt(a) + BigInt(b)).int64Value, expected, "\(a) + \(b)")
            }
        }
    }

    func testSubtractionAgreesWithInt64() {
        for a in samples {
            for b in samples {
                let (expected, overflow) = a.subtractingReportingOverflow(b)
                guard !overflow else { continue }
                XCTAssertEqual((BigInt(a) - BigInt(b)).int64Value, expected, "\(a) - \(b)")
            }
        }
    }

    func testMultiplicationAgreesWithInt64() {
        for a in samples {
            for b in samples {
                let (expected, overflow) = a.multipliedReportingOverflow(by: b)
                guard !overflow else { continue }
                XCTAssertEqual((BigInt(a) * BigInt(b)).int64Value, expected, "\(a) * \(b)")
            }
        }
    }

    func testDivisionAgreesWithInt64() {
        for a in samples {
            for b in samples where b != 0 {
                // Int64.min / -1 overflows in machine arithmetic and is
                // a perfectly ordinary bignum, so it has no oracle.
                guard !(a == Int64.min && b == -1) else { continue }
                let (quotient, remainder) = BigInt(a).quotientAndRemainder(dividingBy: BigInt(b))
                XCTAssertEqual(quotient.int64Value, a / b, "\(a) idiv \(b)")
                XCTAssertEqual(remainder.int64Value, a % b, "\(a) mod \(b)")
            }
        }
    }

    func testComparisonAgreesWithInt64() {
        for a in samples {
            for b in samples {
                XCTAssertEqual(BigInt(a) < BigInt(b), a < b, "\(a) < \(b)")
                XCTAssertEqual(BigInt(a) == BigInt(b), a == b, "\(a) == \(b)")
            }
        }
    }

    func testDescriptionAgreesWithInt64() {
        for a in samples {
            XCTAssertEqual(BigInt(a).description, String(a))
        }
    }

    // MARK: - Laws, beyond the oracle's reach

    /// The one that matters: `9223372036854775807 + 1` is a NUMBER.
    func testTheValueThatUsedToRaiseFOAR0002() {
        let sum = BigInt(Int64.max) + BigInt(1)
        XCTAssertEqual(sum.description, "9223372036854775808")
        XCTAssertNil(sum.int64Value, "it must not claim to fit in Int64")
        XCTAssertEqual((sum - BigInt(1)).int64Value, Int64.max, "and it must come back")
    }

    func testDivisionIdentityHoldsForLargeValues() {
        let big = BigInt(decimal: "123456789012345678901234567890")!
        for divisorText in ["7", "-7", "1000000007", "123456789012345678901",
                            "999999999999999999999999999999"] {
            let divisor = BigInt(decimal: divisorText)!
            let (quotient, remainder) = big.quotientAndRemainder(dividingBy: divisor)
            XCTAssertEqual(quotient * divisor + remainder, big,
                           "(a idiv b) * b + (a mod b) = a, for b = \(divisorText)")
            XCTAssertTrue(remainder.magnitude < divisor.magnitude,
                          "remainder must be smaller than the divisor")
        }
    }

    func testRemainderTakesTheDividendsSign() {
        // op:numeric-mod: the remainder has the sign of the DIVIDEND,
        // which is what distinguishes truncating from flooring
        // division, and the two disagree for exactly the mixed signs.
        let pairs = [("7", "3", "1"), ("-7", "3", "-1"),
                     ("7", "-3", "1"), ("-7", "-3", "-1")]
        for (a, b, expected) in pairs {
            XCTAssertEqual((BigInt(decimal: a)! % BigInt(decimal: b)!).description,
                           expected, "\(a) mod \(b)")
        }
    }

    func testStringRoundTrip() {
        let texts = ["0", "1", "-1", "9223372036854775808", "-9223372036854775809",
                     "123456789012345678901234567890",
                     "-123456789012345678901234567890",
                     String(repeating: "9", count: 100),
                     "1" + String(repeating: "0", count: 60)]
        for text in texts {
            XCTAssertEqual(BigInt(decimal: text)?.description, text, "round-trip \(text)")
        }
        // Zero-padded chunks are the classic rendering bug: a middle
        // chunk of 000000123 is not 123.
        XCTAssertEqual(BigInt(decimal: "1000000000000000000")?.description,
                       "1000000000000000000")
        XCTAssertEqual(BigInt(decimal: "1000000000000000001")?.description,
                       "1000000000000000001")
    }

    func testRejectsNonIntegerText() {
        for text in ["", "-", "+", " 1", "1 ", "1.0", "1e5", "abc", "1_000"] {
            XCTAssertNil(BigInt(decimal: text), "\(text) is not an xs:integer")
        }
    }

    /// Promotion must be invisible: one value, one shape, whichever
    /// route produced it.
    func testPromotionAndDemotionAreInvisible() {
        let viaAddition = BigInt(Int64.max) + BigInt(1) - BigInt(1)
        let direct = BigInt(Int64.max)
        XCTAssertEqual(viaAddition, direct)
        XCTAssertEqual(viaAddition.hashValue, direct.hashValue,
                       "two shapes of one value would break every hash table")
        XCTAssertEqual(viaAddition.int64Value, Int64.max, "it demoted back")

        let viaMultiplication = (BigInt(decimal: "10000000000000000000")!
                                 / BigInt(decimal: "10000000000000000000")!)
        XCTAssertEqual(viaMultiplication, BigInt(1))
        XCTAssertEqual(viaMultiplication.int64Value, 1)
    }

    func testInt64MinHasNoPositiveCounterpart() {
        // The boundary that breaks naive sign-magnitude code.
        let minimum = BigInt(Int64.min)
        XCTAssertEqual(minimum.description, "-9223372036854775808")
        let negated = -minimum
        XCTAssertEqual(negated.description, "9223372036854775808")
        XCTAssertNil(negated.int64Value)
        XCTAssertEqual((-negated).int64Value, Int64.min)
        XCTAssertEqual(minimum.magnitude.description, "9223372036854775808")
    }

    func testAssociativityAndDistributivityAcrossTheBoundary() {
        let values = [BigInt(Int64.max), BigInt(decimal: "123456789012345678901")!,
                      BigInt(-3), BigInt(0), BigInt(decimal: "-98765432109876543210")!]
        for a in values {
            for b in values {
                for c in values {
                    XCTAssertEqual((a + b) + c, a + (b + c), "associativity")
                    XCTAssertEqual(a * (b + c), a * b + a * c, "distributivity")
                }
            }
        }
    }

    func testDoubleConversion() {
        XCTAssertEqual(BigInt(0).doubleValue, 0)
        XCTAssertEqual(BigInt(-42).doubleValue, -42)
        // 2^64 exactly.
        XCTAssertEqual(BigInt(decimal: "18446744073709551616")!.doubleValue,
                       18446744073709551616.0)
        XCTAssertEqual(BigInt(decimal: "-18446744073709551616")!.doubleValue,
                       -18446744073709551616.0)
    }

    func testExactDecimalRefusesRatherThanRounds() {
        XCTAssertEqual(BigInt(12345).exactDecimal, Decimal(12345))
        // 38 digits fit; 39 do not, and Decimal would round silently.
        XCTAssertNotNil(BigInt(decimal: String(repeating: "9", count: 38))!.exactDecimal)
        XCTAssertNil(BigInt(decimal: String(repeating: "9", count: 39))!.exactDecimal)
    }
}
