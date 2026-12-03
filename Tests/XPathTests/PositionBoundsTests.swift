import XCTest
@testable import XPath

/// cl plan-0333 (David's decision 530, cl plan-0320 R4): position arithmetic
/// at the Int64 bounds answers as the CL engine does, never traps. Until
/// then fn:insert-before computed Int.min - 1 (qt4 fn-insert-before-008
/// killed the test process, signal 5), XDMArray.subarray start + length
/// (array:subarray with a length near Int.max) and Functions40.slice -step
/// (fn:slice and array:slice with a step of Int.min); and fn:subsequence
/// added its integer bounds in doubles, losing the units past 2^53 (qt4
/// subsequence-40-011, -014: a wrong answer, not a trap). The cells of cl
/// docs/investigations/plan-0333/instruments/cells.tsv, each answer the CL
/// engine's at 0e6333c0 (EVALUATE-XPATH under 4.0); Int.min written as the
/// qt4tests write it.
final class PositionBoundsTests: XCTestCase {

    static let cells: [(id: String, query: String, answer: String)] = [
        ("C01-insert-before-min", "string-join(insert-before((\"a\",\"b\"), (-9223372036854775807 - 1), \"x\"), ' ')", "OK x a b"),
        ("C02-insert-before-min+1", "string-join(insert-before((\"a\",\"b\"), (-9223372036854775807 - 1) + 1, \"x\"), ' ')", "OK x a b"),
        ("C03-insert-before-max", "string-join(insert-before((\"a\",\"b\"), 9223372036854775807, \"x\"), ' ')", "OK a b x"),
        ("C04-insert-before-below-min", "string-join(insert-before((\"a\",\"b\"), (-9223372036854775807 - 1) - 1, \"x\"), ' ')", "OK x a b"),
        ("C05-insert-before-above-max", "string-join(insert-before((\"a\",\"b\"), 9223372036854775807 + 1, \"x\"), ' ')", "OK a b x"),
        ("C06-insert-before-0", "string-join(insert-before((\"a\",\"b\"), 0, \"x\"), ' ')", "OK x a b"),
        ("C07-remove-min", "string-join(remove((\"a\",\"b\"), (-9223372036854775807 - 1)), ' ')", "OK a b"),
        ("C08-remove-max", "string-join(remove((\"a\",\"b\"), 9223372036854775807), ' ')", "OK a b"),
        ("C09-remove-min-1-max", "string-join(remove((\"a\",\"b\"), ((-9223372036854775807 - 1), 1, 9223372036854775807)), ' ')", "OK b"),
        ("C10-subsequence-min", "string-join(subsequence((\"a\",\"b\"), (-9223372036854775807 - 1)), ' ')", "OK a b"),
        ("C11-subsequence-min-max", "string-join(subsequence((\"a\",\"b\"), (-9223372036854775807 - 1), 9223372036854775807), ' ')", "OK "),
        ("C12-subsequence-1-max", "string-join(subsequence((\"a\",\"b\"), 1, 9223372036854775807), ' ')", "OK a b"),
        ("C13-subsequence-max-max", "string-join(subsequence((\"a\",\"b\"), 9223372036854775807, 9223372036854775807), ' ')", "OK "),
        ("C14-slice-start-min", "string-join(slice((\"a\",\"b\",\"c\"), (-9223372036854775807 - 1)), ' ')", "OK a b c"),
        ("C15-slice-start-max", "string-join(slice((\"a\",\"b\",\"c\"), 9223372036854775807), ' ')", "OK c"),
        ("C16-slice-end-min", "string-join(slice((\"a\",\"b\",\"c\"), (), (-9223372036854775807 - 1)), ' ')", "OK a"),
        ("C17-slice-end-max", "string-join(slice((\"a\",\"b\",\"c\"), (), 9223372036854775807), ' ')", "OK a b c"),
        ("C18-slice-step-min", "string-join(slice((\"a\",\"b\",\"c\"), (), (), (-9223372036854775807 - 1)), ' ')", "OK c"),
        ("C19-slice-step-max", "string-join(slice((\"a\",\"b\",\"c\"), (), (), 9223372036854775807), ' ')", "OK a"),
        ("C20-slice-max-min-min", "string-join(slice((\"a\",\"b\",\"c\"), 9223372036854775807, (-9223372036854775807 - 1), (-9223372036854775807 - 1)), ' ')", "OK "),
        ("C21-slice-min-max-max", "string-join(slice((\"a\",\"b\",\"c\"), (-9223372036854775807 - 1), 9223372036854775807, 9223372036854775807), ' ')", "OK c"),
        ("C22-slice-step-min+1", "string-join(slice((\"a\",\"b\",\"c\"), (), (), (-9223372036854775807 - 1) + 1), ' ')", "OK c"),
        ("C23-items-at-min-max-1", "string-join(items-at((\"a\",\"b\"), ((-9223372036854775807 - 1), 9223372036854775807, 1)), ' ')", "OK a"),
        ("C24-subarray-1-max", "string-join(array:flatten(array:subarray([\"a\",\"b\"], 1, 9223372036854775807)), ' ')", "FOAY0001"),
        ("C25-subarray-3-max", "string-join(array:flatten(array:subarray([\"a\",\"b\"], 3, 9223372036854775807)), ' ')", "FOAY0001"),
        ("C26-subarray-2-max-1", "string-join(array:flatten(array:subarray([\"a\",\"b\"], 2, 9223372036854775807 - 1)), ' ')", "FOAY0001"),
        ("C27-subarray-min", "string-join(array:flatten(array:subarray([\"a\",\"b\"], (-9223372036854775807 - 1))), ' ')", "FOAY0001"),
        ("C28-subarray-max", "string-join(array:flatten(array:subarray([\"a\",\"b\"], 9223372036854775807)), ' ')", "FOAY0001"),
        ("C29-subarray-1-min", "string-join(array:flatten(array:subarray([\"a\",\"b\"], 1, (-9223372036854775807 - 1))), ' ')", "FOAY0002"),
        ("C30-array-remove-min", "string-join(array:flatten(array:remove([\"a\",\"b\"], (-9223372036854775807 - 1))), ' ')", "FOAY0001"),
        ("C31-array-remove-max", "string-join(array:flatten(array:remove([\"a\",\"b\"], 9223372036854775807)), ' ')", "FOAY0001"),
        ("C32-array-insert-before-min", "string-join(array:flatten(array:insert-before([\"a\",\"b\"], (-9223372036854775807 - 1), \"x\")), ' ')", "FOAY0001"),
        ("C33-array-insert-before-max", "string-join(array:flatten(array:insert-before([\"a\",\"b\"], 9223372036854775807, \"x\")), ' ')", "FOAY0001"),
        ("C34-array-get-min", "string-join(array:get([\"a\",\"b\"], (-9223372036854775807 - 1)), ' ')", "FOAY0001"),
        ("C35-array-get-max-default", "string-join(array:get([\"a\",\"b\"], 9223372036854775807, \"d\"), ' ')", "OK d"),
        ("C36-array-get-min-default", "string-join(array:get([\"a\",\"b\"], (-9223372036854775807 - 1), \"d\"), ' ')", "OK d"),
        ("C37-array-put-min", "string-join(array:flatten(array:put([\"a\",\"b\"], (-9223372036854775807 - 1), \"x\")), ' ')", "FOAY0001"),
        ("C38-array-slice-step-min", "string-join(array:flatten(array:slice([\"a\",\"b\",\"c\"], (), (), (-9223372036854775807 - 1))), ' ')", "OK c"),
        ("C39-array-slice-min-max", "string-join(array:flatten(array:slice([\"a\",\"b\",\"c\"], (-9223372036854775807 - 1), 9223372036854775807)), ' ')", "OK a b c"),
        ("C40-array-call-min", "string-join([\"a\",\"b\"]((-9223372036854775807 - 1)), ' ')", "FOAY0001"),
        ("C41-array-lookup-max", "string-join([\"a\",\"b\"]?(9223372036854775807), ' ')", "FOAY0001"),
        ("C42-predicate-min", "string-join((\"a\",\"b\")[(-9223372036854775807 - 1)], ' ')", "OK "),
        ("C43-substring-min-max", "substring(\"ab\", (-9223372036854775807 - 1), 9223372036854775807)", "OK "),
        // S2's additions: fn:subsequence's integer bounds, exact (qt4
        // subsequence-40-011, -013, -014), the decimal and double paths beside
        ("C44-subsequence-near-min-max", "string-join(subsequence((\"a\",\"b\",\"c\"), -9223372036854775805, 9223372036854775807), ' ')", "OK a"),
        ("C45-subsequence-past-int64", "string-join(subsequence((\"a\",\"b\",\"c\"), -18446744073709551615, 18446744073709551617), ' ')", "OK a"),
        ("C46-subsequence-start-past-int64", "string-join(subsequence((\"a\",\"b\",\"c\"), 18446744073709551617), ' ')", "OK "),
        ("C47-subsequence-2-min", "string-join(subsequence((\"a\",\"b\",\"c\"), 2, (-9223372036854775807 - 1)), ' ')", "OK "),
        ("C48-subsequence-max-max", "string-join(subsequence((\"a\",\"b\",\"c\"), 9223372036854775807 - 1, 9223372036854775807), ' ')", "OK "),
        ("C49-subsequence-decimal", "string-join(subsequence((\"a\",\"b\",\"c\"), 1.5, 1.4), ' ')", "OK b"),
        ("C50-subsequence-double-near", "string-join(subsequence((\"a\",\"b\",\"c\"), -9.223372036854775805e18, 9.223372036854775807e18), ' ')", "OK "),
    ]

    func testPositionsAtTheInt64BoundsAnswerAsTheEngine() {
        for cell in Self.cells {
            XCTAssertEqual(XPath40GapsTests.answer(cell.query, .xpath40), cell.answer, "\(cell.id) \(cell.query)")
        }
    }

    /// C51, an xs:integer start and an xs:double length: the sum is an
    /// xs:double (spec:xpath-40#construct_seq “Sequence Concatenation”, numeric type promotion), in which
    /// -9223372036854775805 + 9.223372036854775807e18 is 0, so nothing is
    /// selected. The CL engine at 0e6333c0 answers `a b' (the exact sum, 3);
    /// cl plan-0333 asks which is meant.
    func testAnIntegerStartWithADoubleLengthAddsInDoubles() {
        XCTAssertEqual(XPath40GapsTests.answer(
            "string-join(subsequence((\"a\",\"b\",\"c\"), -9223372036854775805, 9.223372036854775807e18), ' ')", .xpath40), "OK ")
    }
}
