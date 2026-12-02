import Foundation
import XCTest
import XDM
import XPath
import XQuery
import XQueryParser

/// cl plan-0529 (decision 865; cl plan-0522 R1; Rust's pul_unreceived_0529):
/// a strict or lax list is NOT RECEIVED on the device, cell by cell. The
/// device has no channel to CL, so what such a list owes revalidation (XQUF
/// 3.0 §8.2.4) cannot be had done: `apply(handed:)', and `apply()' with it,
/// refuses a list whose own mode is strict or lax by one name,
/// `xquf-owed-unreceived', before any edit, whatever it is handed — until
/// the scene runtime's sync carries the handover and CL's answer. A skip
/// list applies as before; a skip list handed another mode, and a mode none
/// of XQUF 3.0 §3.1's three, keep their refusal. A copy modify's list is the
/// evaluation's own, not received: owing none it applies under strict.
final class XQUFUnreceived0529Tests: XCTestCase {
    static let edit = "replace value of node r/@a with 2"

    static func unreceived(_ mode: String) -> String {
        "xquf-owed-unreceived: a \(mode) list owes revalidation (XQUF 3.0 §8.2.4), and the device has no channel to CL"
    }

    func testAStrictOrLaxListIsNotReceivedOnTheDevice() throws {
        for mode in ["strict", "lax"] {
            for handed in [mode, "skip", mode == "strict" ? "lax" : "strict"] {
                let (list, doc) = try XQUFRevalidation0520Tests.list(Self.edit, mode)
                XCTAssertThrowsError(try list.apply(handed: handed)) { e in
                    XCTAssertEqual("\(e)", Self.unreceived(mode), "a \(mode) list handed \(handed)")
                }
                XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "1", "a \(mode) list handed \(handed): nothing edited")
                XCTAssertFalse(list.isApplied)
            }
            let (list, doc) = try XQUFRevalidation0520Tests.list(Self.edit, mode)
            XCTAssertThrowsError(try list.apply()) { e in
                XCTAssertEqual("\(e)", Self.unreceived(mode), "apply(), a \(mode) list")
            }
            XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "1")
        }
    }

    func testASkipListAppliesAndTheOtherRefusalsStand() throws {
        let (skip, doc) = try XQUFRevalidation0520Tests.list(Self.edit, "skip")
        XCTAssertTrue(try skip.apply(handed: "skip").owed.isEmpty)
        XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "2", "the edit applied")
        for (mode, handed) in [("skip", "strict"), ("skip", "lax"), ("bogus", "bogus")] {
            let (list, doc) = try XQUFRevalidation0520Tests.list(Self.edit, mode)
            XCTAssertThrowsError(try list.apply(handed: handed)) { e in
                XCTAssertEqual("\(e)", "xquf-revalidation: \(mode), handed \(handed)")
            }
            XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "1", "\(mode), handed \(handed)")
        }
    }

    func testACopyModifyOwingNothingStillAppliesUnderStrict() throws {
        let m = try XQueryUpdate("copy $c := <a><!--x--></a> modify replace value of node $c/comment() with 'y' return string($c/comment())",
                                 context: XQUFRevalidation0520Tests.context("strict")).module
        var env = XPathEnvironment()
        env.nodeArena = NodeArena()
        let r: Result<XDMSequence, Error> = XQueryReader.onParserStack { [env] in Result { try m.evaluate(env) } }
        XCTAssertEqual(try r.get().first?.stringValue, "y")
    }
}
