import Foundation
import XCTest
import XDM
import XPath
import XQuery
import XQueryParser

/// cl plan-0516 (decisions 846, 847): copy modify and transform with on
/// plan-0491's pending update list and apply — each copy clause's copy fresh
/// and parentless, the modify clause's own list applied to the copies only,
/// XUDY0014 for any other target, the return seeing the edits — and a live
/// PieceDocument's document URI. The cells below are pinned;
/// `testCopyModifyRowsAgainstCL' holds every row of the update export
/// ($QT3_XQUF_CASES) holding either form to the CL oracle row by row —
/// verdict, each list a copy modify applied, after-documents — and this
/// port's parse of each text, written as XQueryX, to the row's `xqueryx'.
final class XQUFCopyModify0516Tests: XCTestCase {
    static func value(_ text: String, _ context: (any XDMNode)? = nil) throws -> XDMSequence {
        let m = try XQueryModule.compile(text, XQueryStaticContext())
        var env = XPathEnvironment()
        if let context { env.contextItem = .node(context) }
        env.nodeArena = NodeArena()
        let r: Result<XDMSequence, Error> = XQueryReader.onParserStack { [env] in Result { try m.evaluate(env) } }
        return try r.get()
    }

    static func string(_ text: String, _ context: (any XDMNode)? = nil) throws -> String {
        try value(text, context).map(\.stringValue).joined(separator: " ")
    }

    static func live(_ xml: String) throws -> PieceNode {
        PieceDocument.editable(try XMLLoader.load(string: xml))
    }

    static func code(_ e: Error) -> String { (e as? XDMError)?.code.value ?? "\(e)" }

    /// 847: a document read from a URI answers fn:document-uri and
    /// fn:base-uri with it, as a tree and made live.
    func testALiveDocumentKeepsItsURI() throws {
        let tree = try XMLLoader.load(string: "<r/>")
        tree.documentURI = "file:///tmp/plan-0516/r.xml"
        XCTAssertEqual(try Self.string("document-uri(.)", tree), "file:///tmp/plan-0516/r.xml")
        XCTAssertEqual(try Self.string("base-uri(.)", tree), "file:///tmp/plan-0516/r.xml")
        let live = PieceDocument.editable(tree)
        XCTAssertEqual(try Self.string("document-uri(.)", live), "file:///tmp/plan-0516/r.xml")
        XCTAssertEqual(try Self.string("base-uri(r)", live), "file:///tmp/plan-0516/r.xml")
    }

    /// 847: the host sets the URI when it opens a document; a copy modify's
    /// copy of it carries none (a new document, XQUF 3.0 §5.6).
    func testTheHostSetsTheURIAndACopyHasNone() throws {
        let live = try Self.live("<r><a>1</a></r>")
        XCTAssertEqual(try Self.string("document-uri(.)", live), "")
        live.document.documentURI = "file:///tmp/plan-0516/opened.xml"
        XCTAssertEqual(try Self.string("document-uri(.)", live), "file:///tmp/plan-0516/opened.xml")
        XCTAssertEqual(try Self.string("base-uri(r/a)", live), "file:///tmp/plan-0516/opened.xml")
        XCTAssertEqual(try Self.string("count(document-uri(copy $c := . modify () return $c))", live), "0")
    }

    /// The modify clause's list is applied to the copy only: the live
    /// document it was copied from is untouched, and the return sees the
    /// edit.
    func testACopyModifyOverALiveDocument() throws {
        let doc = try Self.live("<r><a x='1'>old</a></r>")
        let q = "copy $c := r modify (replace value of node $c/a with 'new', replace value of node $c/a/@x with 2) return ($c/a/string(), $c/a/@x/string())"
        XCTAssertEqual(try Self.string(q, doc), "new 2")
        XCTAssertEqual(try Self.string("r/a/string(), r/a/@x/string()", doc), "old 1")
        XCTAssertFalse(doc.isEdited, "the source never edited")
    }

    /// Each kind copied PARENTLESS, a new identity (XQUF 3.0 §5.6 Step 1).
    func testEachKindIsCopiedParentlessAndNew() throws {
        let doc = try Self.live("<r a='1'>t<!--c--><?p d?><e/></r>")
        for path in ["root()", "r", "r/@a", "r/text()", "r/comment()", "r/processing-instruction()", "r/e"] {
            let q = "let $n := \(path) return copy $c := $n modify () return (empty($c/..), $c is $n, root($c) is $c, string($c) eq string($n))"
            XCTAssertEqual(try Self.string(q, doc), "true false true true", path)
        }
        XCTAssertEqual(try Self.string("let $n := namespace p { 'u' } return copy $c := $n modify () return ($c is $n, name($c), string($c))"),
                       "false p u")
        XCTAssertEqual(try Self.string("copy $c := <a b=''/>/@b modify replace value of node $c with 'x' return string($c)"), "x")
    }

    /// XUDY0014: a modify target that is no copy — a live document's node,
    /// a constructed node — before any edit; XUTY0013 for a source that is
    /// not one node.
    func testXUDY0014AndXUTY0013() throws {
        let doc = try Self.live("<r><a>1</a></r>")
        XCTAssertThrowsError(try Self.value("copy $c := r modify replace value of node /r/a with 2 return $c", doc)) {
            XCTAssertEqual(Self.code($0), "XUDY0014")
        }
        XCTAssertEqual(try Self.string("r/a", doc), "1")
        XCTAssertThrowsError(try Self.value("copy $c := <a/> modify replace value of node <b/> with 1 return $c")) {
            XCTAssertEqual(Self.code($0), "XUDY0014")
        }
        for q in ["copy $c := (<a/>, <b/>) modify () return $c", "copy $c := 1 modify () return $c",
                  "copy $c := () modify () return $c"] {
            XCTAssertThrowsError(try Self.value(q), q) { XCTAssertEqual(Self.code($0), "XUTY0013", q) }
        }
    }

    /// Transform with (XQUF 3.0 §5.7): the copy is the modify's focus.
    func testTransformWithFocus() throws {
        XCTAssertEqual(try Self.string("let $t := <a x='1'><b/></a> transform with { replace value of node @x with 2, replace value of node b with 'y' } return ($t/@x/string(), $t/b/string())"),
                       "2 y")
        XCTAssertEqual(try Self.string("let $a := <a>1</a> return ($a transform with { replace value of node . with 2 }, $a) ! string()"), "2 1")
        XCTAssertEqual(try Self.string("<a/> transform with { } is <a/>"), "false")
    }

    /// The carve-out: a copy modify inside an UPDATING query is evaluated
    /// under evaluateUpdating's read extent, and its copies are edited
    /// there; an edit of the live document inside the extent is still
    /// refused, and withEditsToFreshCopies refuses any document no copy
    /// modify made.
    func testTheCarveOutUnderAnUpdatingQuery() throws {
        let doc = try Self.live("<r><a>1</a><b>2</b></r>")
        let q = try XQueryUpdate("replace value of node r/a with (copy $c := r/b modify replace value of node $c with 'n' return string($c))")
        XCTAssertTrue(q.module.isUpdating)
        let list = try q.evaluate(contextItem: doc)
        XCTAssertEqual(list.primitives.count, 1, "the modify clause's list is its own")
        XCTAssertEqual(list.primitives.first?.string, "n")
        XCTAssertEqual(try Self.string("r/b", doc), "2")
        try list.apply()
        XCTAssertEqual(try Self.string("r/a", doc), "n")
        guard let a = doc.children.first?.children.first as? PieceNode else { return XCTFail("no element") }
        XCTAssertThrowsError(try ReadExtent.$documentOrder.withValue(true) { try a.setContent("x") }) {
            XCTAssertTrue($0 is BorrowConflict, "\($0)")
        }
        XCTAssertThrowsError(try withEditsToFreshCopies([doc.document]) { }) { XCTAssertTrue($0 is BorrowConflict, "\($0)") }
    }

    /// XUDY0017 in a modify clause's list, before any edit of the copy; a
    /// try clause's list checked inside the try, so a catch takes it (XQUF
    /// 3.0 §7.5).
    func testXUDY0017AndATryClause() throws {
        XCTAssertThrowsError(try Self.value("copy $c := <a/> modify (replace value of node $c with 'x', replace value of node $c with 'y') return $c")) {
            XCTAssertEqual(Self.code($0), "XUDY0017")
        }
        XCTAssertEqual(try Self.string("string(<a/> transform with { try { replace value of node . with 'x', replace value of node . with 'y' } catch err:XUDY0017 { replace value of node . with 'z' } })"),
                       "z")
    }

    /// The category rules (XQUF 3.0 §5.6, CL's static.lisp): the copy
    /// modify's category its copy and return clauses', its modify of either;
    /// XUST0001 still where XQUF 3.0 §7 prohibits an updating operand.
    func testCategories() throws {
        for (text, updating) in [("copy $c := <a/> modify replace value of node $c with 1 return $c", false),
                                 ("copy $c := <a/> modify () return replace value of node r/a with 1", true),
                                 ("copy $c := (replace value of node r/a with 1, <a/>) modify () return $c", true),
                                 ("<a/> transform with { replace value of node . with 1 }", false),
                                 ("1 + count(<a/> transform with { replace value of node . with 1 })", false)] {
            XCTAssertEqual(try XQueryUpdate(text).module.isUpdating, updating, text)
        }
        for text in ["let $x := copy $c := <a/> modify () return replace value of node r/a with 1 return $x",
                     "(copy $c := <a/> modify () return replace value of node r/a with 1) + 1",
                     "declare function local:f() { copy $c := <a/> modify () return replace value of node r/a with 1 }; 1"] {
            XCTAssertThrowsError(try XQueryUpdate(text), text) { XCTAssertEqual(Self.code($0), "XUST0001", text) }
        }
    }

    /// Every other updating form is still refused by its name, inside a
    /// modify clause as anywhere.
    func testOtherFormsRefusedByName() throws {
        for (text, form) in [("copy $c := <a/> modify insert node <b/> into $c return $c", "insert"),
                             ("copy $c := <a/> modify delete node $c/b return $c", "delete"),
                             ("<a/> transform with { rename node . as 'b' }", "rename"),
                             ("<a><b/></a> transform with { replace node b with <c/> }", "replace node")] {
            XCTAssertThrowsError(try XQueryUpdate(text), text) {
                XCTAssertTrue("\($0)".contains("xquf-eval: \(form)"), "\(text): \($0)")
            }
        }
    }

    /// The XQueryX writer: Appendix E.1's copyModifyExpr and
    /// transformWithExpr; a transform with whose modify is no one update
    /// expression refused no-standard-spelling, as CL refuses it.
    func testXQueryXOfCopyModifyAndTransformWith() throws {
        func xqx(_ q: String) throws -> String {
            let (ir, ns) = try XQueryReader.read(q, mode: .xquery)
            return try XQueryXWriter.write(ir, namespaces: ns)
        }
        XCTAssertEqual(try xqx("copy $c := <a/> modify () return $c"),
                       "<xqx:module xmlns:xqx=\"http://www.w3.org/2005/XQueryX\"><xqx:mainModule><xqx:queryBody>"
                       + "<xqxuf:copyModifyExpr xmlns:xqxuf=\"http://www.w3.org/2007/xquery-update-10\"><xqxuf:transformCopies><xqxuf:transformCopy>"
                       + "<xqx:varRef><xqx:name>c</xqx:name></xqx:varRef>"
                       + "<xqxuf:copySource><xqx:elementConstructor><xqx:tagName>a</xqx:tagName></xqx:elementConstructor></xqxuf:copySource>"
                       + "</xqxuf:transformCopy></xqxuf:transformCopies>"
                       + "<xqxuf:modifyExpr><xqx:sequenceExpr></xqx:sequenceExpr></xqxuf:modifyExpr>"
                       + "<xqxuf:returnExpr><xqx:varRef><xqx:name>c</xqx:name></xqx:varRef></xqxuf:returnExpr>"
                       + "</xqxuf:copyModifyExpr></xqx:queryBody></xqx:mainModule></xqx:module>")
        XCTAssertTrue(try xqx("<a/> transform with { replace value of node . with 1 }").contains("<xqxuf:transformWithExpr"))
        XCTAssertThrowsError(try xqx("<a/> transform with { () }")) { XCTAssertTrue($0 is XQueryXNoStandardSpelling, "\($0)") }
    }
}

extension QT3ConformanceTests {
    /// Every row of the update export ($QT3_XQUF_CASES) holding copy modify
    /// or transform with in a text, held to the CL oracle as the
    /// replace-value rows are (oracleLine): verdict, each list a copy modify
    /// applied and its after-documents, each text's XQueryX — `cm' a text
    /// holding the form. One row per line to $QT3_XQUF_ORACLE when set. A
    /// cell, not a floor: the record reads the file.
    func testCopyModifyRowsAgainstCL() throws {
        guard let path = ProcessInfo.processInfo.environment["QT3_XQUF_CASES"] else {
            throw XCTSkip("QT3_XQUF_CASES names no update export")
        }
        let export = try QT3Export.load(url: URL(fileURLWithPath: path), resource: "xquf-cases")
        let holds = Self.holdsCopyModify
        let rows = export.cases.filter { r in
            ((r["steps"] as? [String] ?? []) + [r["expr"] as? String ?? ""]).contains(where: holds)
        }
        let regexCache = RegexCache()
        nonisolated(unsafe) let suite = self, shared = (export: export, rows: rows)
        let results = XQueryRows(count: rows.count)
        let done = DispatchGroup()
        for _ in 0..<4 {
            done.enter()
            let worker = Thread {
                let documents = QT3Documents(shared.export)
                while let i = results.claim() {
                    results.store(i, ("", "", "", suite.oracleLine(shared.rows[i], documents, regexCache, Self.holdsCopyModify, label: "cm"), ""))
                }
                done.leave()
            }
            worker.stackSize = XQueryReader.stackSize
            worker.start()
        }
        done.wait()
        if let out = ProcessInfo.processInfo.environment["QT3_XQUF_ORACLE"] {
            try (results.rows.map { $0!.detail }.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
        print("XQUF copy-modify rows: \(rows.count)")
        XCTAssertFalse(rows.isEmpty)
    }

    /// Does TEXT hold copy modify (`copy $') or transform with?
    static func holdsCopyModify(_ text: String) -> Bool {
        text.range(of: #"\bcopy\s+\$|\btransform\s+with\b"#, options: .regularExpression) != nil
    }
}
