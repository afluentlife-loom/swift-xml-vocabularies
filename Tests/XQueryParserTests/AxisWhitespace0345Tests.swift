import XCTest
@testable import XQueryParser

/// cl plan-0345 (decision 553): whitespace or a comment may stand between
/// an axis name and `::' (XPath 3.1 §A.2.4.1 Default Whitespace Handling,
/// `::' a terminal of its own by XPath 3.1 §A.2.1 Terminal Symbols; XQuery
/// 3.1 §A.2.4.1 the same). The CL reader's AXIS-STEP named the axis by the
/// step node's text right-trimmed of `:' until cl plan-0345, and axisStep
/// with it, so `child :: a' was `unknown axis child ' (cl plan-0334 R2); it
/// names it by the node's first terminal now. Each cell reads as its
/// control in Mode.xpath, Mode.xpath40 and Mode.xquery.
final class AxisWhitespace0345Tests: XCTestCase {
    static let cells: [(String, String)] = [
        ("child :: a", "child::a"),
        ("child ::a", "child::a"),
        ("child\n::\ta", "child::a"),
        ("b/attribute (: c :) :: y", "b/attribute::y"),
        ("a[1]/c/ancestor-or-self(: c :)::*", "a[1]/c/ancestor-or-self::*"),
        ("a[2]/preceding-sibling (: a (: b :) c :)::*", "a[2]/preceding-sibling::*"),
        ("a[child :: c]", "a[child::c]"),
    ]

    func testWhitespaceBeforeTheAxisSeparatorReadsAsItsControl() throws {
        for mode in [Mode.xpath, Mode.xpath40, Mode.xquery] {
            for (text, control) in Self.cells {
                let want = try XQueryReader.read(control, mode: mode).0
                do {
                    let got = try XQueryReader.read(text, mode: mode).0
                    XCTAssertEqual("\(got)", "\(want)", "\(text) (\(mode))")
                } catch {
                    XCTFail("\(text) (\(mode)): \(error)")
                }
            }
        }
        // under 4.0 the item axis and the -or-self axes as well
        for (text, control) in [("item :: a", "item::a"),
                                ("a[1]/following-sibling-or-self :: *", "a[1]/following-sibling-or-self::*")] {
            XCTAssertEqual("\(try XQueryReader.read(text, mode: .xpath40).0)",
                           "\(try XQueryReader.read(control, mode: .xpath40).0)", text)
        }
    }

    func testASplitSeparatorIsStillASyntaxError() {
        XCTAssertThrowsError(try XQueryReader.read("child : : a", mode: .xpath)) { error in
            XCTAssertEqual((error as? ReadError)?.code, "XPST0003")
        }
    }
}
