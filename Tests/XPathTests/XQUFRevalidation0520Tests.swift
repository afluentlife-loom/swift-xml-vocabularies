import Foundation
import XCTest
import XDM
import XPath
@testable import XQuery
import XQueryParser

/// cl plan-0520 (decision 861; Rust's pul_modes_0500, cl plan-0500 decision
/// 813): the receiver's revalidation modes, cell by cell. A list is made in
/// its module's revalidation mode (XQUF 3.0 §3.1, XQueryStaticContext's,
/// skip unless the host states another); `apply(handed:)' refuses a list
/// whose own mode is not the one handed, or is none of the three, before
/// any edit; a strict or lax list then applies as a skip list does, NOT
/// revalidated, and names the roots owed revalidation (XQUF 3.0 §8.2.5's
/// marks, §8.2.4's upd:revalidate the host's to have done). `apply()' is
/// handed skip. A copy modify's list owing revalidation is refused by name.
/// cl plan-0529 (decision 865): on the device `apply(handed:)' holds a strict
/// or lax list not received (XQUFUnreceived0529Tests); these rules are the
/// edit's own door's, `applyNotRevalidated(handed:)', the copy modify's.
final class XQUFRevalidation0520Tests: XCTestCase {
    static let xml = "<r a='1'>t<!--c--><e>x</e></r>"

    static func context(_ mode: String) -> XQueryStaticContext {
        var c = XQueryStaticContext()
        c.revalidation = mode
        return c
    }

    /// TEXT's list over a fresh live copy of XML, made in MODE.
    static func list(_ text: String, _ mode: String, xml: String = xml) throws -> (PendingUpdateList, PieceNode) {
        let doc = try XQUFReplaceValue0491Tests.live(xml)
        return (try XQueryUpdate(text, context: context(mode)).evaluate(contextItem: doc), doc)
    }

    static func tree(_ n: any XDMNode) -> String { Canonical.text(Canonical.tree(n)) }

    func testASkipListOwesNothing() throws {
        let (list, doc) = try Self.list("replace value of node r/@a with 2", "skip")
        XCTAssertEqual(list.revalidation, "skip", "the host stated no mode")
        let applied = try list.apply(handed: "skip")
        XCTAssertEqual(applied.mode, "skip")
        XCTAssertTrue(applied.owed.isEmpty)
        XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "2", "the edit applied")
    }

    func testStrictAndLaxListsApplyWhenHandedTheirModeAndOweRevalidation() throws {
        let (skip, skipped) = try Self.list("replace value of node r/@a with 2", "skip")
        try skip.apply()
        for mode in ["strict", "lax"] {
            let (list, doc) = try Self.list("replace value of node r/@a with 2", mode)
            XCTAssertEqual(list.revalidation, mode)
            let applied = try list.applyNotRevalidated(handed: mode)
            XCTAssertEqual(applied.mode, mode)
            // the attribute's removeType marks its topmost ancestor, the
            // document (XQUF 3.0 §8.2.5): owed revalidation in MODE
            XCTAssertEqual(applied.owed.count, 1, mode)
            XCTAssertTrue(applied.owed.first?.isSameNode(as: doc) ?? false, mode)
            // not revalidated here: the after-document is the skip list's
            XCTAssertEqual(Self.tree(doc), Self.tree(skipped), mode)
        }
    }

    func testAListWhoseModeIsNotTheOneHandedIsRefusedBeforeAnyEdit() throws {
        for (mode, handed) in [("strict", "skip"), ("lax", "skip"), ("skip", "strict"), ("strict", "lax"),
                               ("lax", "strict"), ("bogus", "bogus")] {
            let (list, doc) = try Self.list("replace value of node r/@a with 2", mode)
            let before = Self.tree(doc)
            XCTAssertThrowsError(try list.applyNotRevalidated(handed: handed)) { e in
                XCTAssertEqual("\(e)", "xquf-revalidation: \(mode), handed \(handed)")
            }
            XCTAssertEqual(Self.tree(doc), before, "\(mode), handed \(handed): nothing edited")
        }
        // the host that states nothing hands skip: a strict list is refused,
        // not received on the device (cl plan-0529)
        let (strict, doc) = try Self.list("replace value of node r/@a with 2", "strict")
        XCTAssertThrowsError(try strict.apply()) { XCTAssertTrue($0 is UpdateOwedNotReceived, "\($0)") }
        XCTAssertEqual(try XQUFReplaceValue0491Tests.string(doc, "r/@a"), "1")
    }

    /// XQUF 3.0 §8.1.9 and §8.1.10: an attribute's new value, a parented
    /// text's and an element's content mark the root; a comment's does not;
    /// one root once, two documents each in the order the list meets them.
    func testWhatIsOwedIsWhatRemoveTypeMarks() throws {
        for (text, owes) in [("replace value of node r/@a with 2", true), ("replace value of node r/text() with 'T'", true),
                             ("replace value of node r/e with 'y'", true), ("replace value of node r/comment() with 'C'", false),
                             ("(replace value of node r/@a with 2, replace value of node r/e with 'y')", true)] {
            let (list, doc) = try Self.list(text, "strict")
            let owed = try list.applyNotRevalidated(handed: "strict").owed
            XCTAssertEqual(owed.count, owes ? 1 : 0, text)
            if owes { XCTAssertTrue(owed.first?.isSameNode(as: doc) ?? false, text) }
        }
        let a = try XQUFReplaceValue0491Tests.live("<r><a>1</a></r>"), b = try XQUFReplaceValue0491Tests.live("<r><b>2</b></r>")
        let q = try XQueryUpdate("(replace value of node $b/r/b with 'B', replace value of node $a/r/a with 'A')",
                                 externalVariables: ["a", "b"], context: Self.context("lax"))
        let owed = try q.evaluate(variables: ["a": [.node(a)], "b": [.node(b)]]).applyNotRevalidated(handed: "lax").owed
        XCTAssertEqual(owed.count, 2)
        XCTAssertTrue(owed.count == 2 && owed[0].isSameNode(as: b) && owed[1].isSameNode(as: a), "in the order the list meets them")
    }

    /// A copy modify's list is made in the module's mode: owing its copies
    /// revalidation it is refused by name before its apply; owing none, or
    /// under skip, it applies.
    func testACopyModifyOwingRevalidationIsRefusedByName() throws {
        func run(_ text: String, _ mode: String) throws -> String {
            let m = try XQueryUpdate(text, context: Self.context(mode)).module
            var env = XPathEnvironment()
            env.nodeArena = NodeArena()
            let r: Result<XDMSequence, Error> = XQueryReader.onParserStack { [env] in Result { try m.evaluate(env) } }
            return try r.get().first?.stringValue ?? ""
        }
        let attribute = "copy $c := <a b='1'/> modify replace value of node $c/@b with 2 return string($c/@b)"
        XCTAssertEqual(try run(attribute, "skip"), "2")
        for mode in ["strict", "lax"] {
            XCTAssertThrowsError(try run(attribute, mode)) { e in
                XCTAssertTrue(e is XQueryNotSupported && "\(e)".contains("xquf-revalidation: a copy modify's list in \(mode) mode"), "\(e)")
            }
        }
        let comment = "copy $c := <a><!--x--></a> modify replace value of node $c/comment() with 'y' return string($c/comment())"
        XCTAssertEqual(try run(comment, "strict"), "y", "a list owing nothing applies")
    }
}
