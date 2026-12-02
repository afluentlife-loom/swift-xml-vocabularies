import XCTest
import XDM
import XPath
import CodeDOM
import SwiftSyntaxDOM   // NOT @testable

/// The laws of SwiftSyntaxEditor — CodeEditor's, over Swift.
final class SwiftSyntaxEditorTests: XCTestCase {
    struct State: Equatable {
        let text: String
        let revision: Int
        let ids: [NodeID]
        let ranges: [NodeID: Range<Int>]
    }

    func state(_ e: SwiftSyntaxEditor) throws -> State {
        let ids = try e.select("//*")
        var ranges: [NodeID: Range<Int>] = [:]
        for id in ids { ranges[id] = e.range(of: id) }
        return State(text: e.text, revision: e.revision, ids: ids, ranges: ranges)
    }

    /// 3. EDIT + UNDO: a structural edit is one lossless splice — every
    /// character outside it is the file's own — and undo restores the text
    /// byte for byte and every NodeID with it.
    func testEditIsLosslessAndUndoRestores() throws {
        let e = SwiftSyntaxEditor(text: Sample.text, path: "sample.swift")
        let before = try state(e)
        let main = try XCTUnwrap(e.first("//func[@name='main']"))
        let batch = try e.append("print(\"done\")", to: main)
        XCTAssertEqual(batch.splices.count, 1)
        let s = batch.splices[0]
        var expected = Array(Sample.text.unicodeScalars)
        expected.replaceSubrange(s.offset..<(s.offset + s.removed.unicodeScalars.count),
                                 with: Array(s.inserted.unicodeScalars))
        XCTAssertEqual(e.text, String(String.UnicodeScalarView(expected)))
        XCTAssertTrue(e.text.contains("    print(\"done\")\n}"))
        XCTAssertTrue(e.contains(main), "the function containing the edit keeps its ID")
        XCTAssertTrue(batch.changed.contains(main))
        XCTAssertEqual(batch.inserted.count, 1)
        XCTAssertEqual(e.tag(of: batch.inserted[0]), "item")
        XCTAssertTrue(batch.retired.isEmpty)
        // every node that was there is there, with its range shifted only past the edit
        for id in before.ids {
            let r = try XCTUnwrap(e.range(of: id)), old = before.ranges[id]!
            if old.lowerBound > s.offset + s.removed.unicodeScalars.count {
                XCTAssertEqual(r.lowerBound, old.lowerBound + s.inserted.unicodeScalars.count)
            }
        }
        try e.undo()
        XCTAssertEqual(e.text, Sample.text)
        XCTAssertEqual(try state(e).ids, before.ids)
        try e.redo()
        XCTAssertTrue(e.text.contains("print(\"done\")"))
    }

    /// Identity: a rename keeps every ID — the token, its function, the file.
    func testSetAtomKeepsIdentity() throws {
        let e = SwiftSyntaxEditor(text: Sample.text)
        let ids = try e.select("//*")
        let name = try XCTUnwrap(e.first("//func[@name='describe']/token[@kind='identifier']"))
        let batch = try e.setAtom(name, to: "summary")
        XCTAssertEqual(try e.select("//*"), ids)
        XCTAssertTrue(batch.created.isEmpty && batch.retired.isEmpty)
        XCTAssertEqual(e.attribute("name", of: try XCTUnwrap(e.parent(of: name))), "summary")
        XCTAssertEqual(e.source(of: name), "summary")
    }

    /// 4. REFUSAL: an edit that would leave missing or unexpected nodes is
    /// refused, and nothing changes — not the text, the revision or an ID.
    func testRefusalChangesNothing() throws {
        let e = SwiftSyntaxEditor(text: Sample.text)
        let before = try state(e)
        var fed = 0
        let watch = e.observe { _ in fed += 1 }
        let call = try XCTUnwrap(e.first("//func[@name='main']//call[1]"))
        XCTAssertThrowsError(try e.replace(call, with: "foo(")) {
            XCTAssertEqual(($0 as? CodeEditRefusal)?.reason, .damaged)
        }
        let name = try XCTUnwrap(e.first("//func[@name='main']/token[@kind='identifier']"))
        XCTAssertThrowsError(try e.setAtom(name, to: "if"))
        XCTAssertThrowsError(try e.setAtom(try XCTUnwrap(e.first("//func[@name='main']")), to: "x")) {
            XCTAssertEqual(($0 as? CodeEditRefusal)?.reason, .notAnAtom)
        }
        XCTAssertThrowsError(try e.replaceText(in: try XCTUnwrap(e.first("//enum")), "case", with: "x")) {
            XCTAssertEqual(($0 as? CodeEditRefusal)?.reason, .anchor)
        }
        XCTAssertEqual(try state(e), before)
        XCTAssertEqual(fed, 0)
        XCTAssertFalse(e.canUndo)
        watch.cancel()
    }

    /// A transaction is one batch on the feed and one undo step; a throw
    /// inside it undoes what it had done.
    func testTransaction() throws {
        let e = SwiftSyntaxEditor(text: Sample.text)
        var batches: [ChangeBatch] = []
        let watch = e.observe { batches.append($0) }
        let batch = try e.transaction { e in
            try e.setAtom(try XCTUnwrap(e.first("//struct/token[@kind='identifier']")), to: "Tally")
            try e.delete(try XCTUnwrap(e.first("//enum//case-element[@name='circle']")))
        }
        XCTAssertEqual(batch?.splices.count, 2)
        XCTAssertEqual(batches.count, 1)
        XCTAssertTrue(e.text.contains("struct Tally"))
        XCTAssertTrue(e.text.contains("    case square(side: Double)\n"))
        try e.undo()
        XCTAssertEqual(e.text, Sample.text)
        XCTAssertThrowsError(try e.transaction { e in
            try e.setAtom(try XCTUnwrap(e.first("//struct/token[@kind='identifier']")), to: "Tally")
            try e.replace(try XCTUnwrap(e.first("//func[@name='main']//call[1]")), with: "foo(")
        })
        XCTAssertEqual(e.text, Sample.text)
        XCTAssertEqual(batches.count, 2)
        watch.cancel()
    }

    /// 5. ONE SURFACE: the same generic code drives a Lisp and a Swift
    /// document through StructureEditor.
    func testStructureEditorDrivesBothLanguages() throws {
        // one function, both languages: set a string literal through its lens
        func greeting<E: StructureEditor>(_ e: E, _ xpath: String) throws -> String {
            let id = try XCTUnwrap(e.first(xpath))
            try e.setAtom(id, to: "say \"hello\"")
            let after = e.text
            try e.undo()
            return after
        }
        let lisp = try CodeEditor(text: "(defun greet (name)\n  (format t \"hi\" name))\n")
        XCTAssertEqual(try greeting(lisp, "//call[@name='FORMAT']/string"),
                       "(defun greet (name)\n  (format t \"say \\\"hello\\\"\" name))\n")
        let swift = SwiftSyntaxEditor(text: "func greet(name: String) {\n    print(\"hi\", name)\n}\n")
        XCTAssertEqual(try greeting(swift, "//call[@callee='print']//string"),
                       "func greet(name: String) {\n    print(\"say \\\"hello\\\"\", name)\n}\n")
        let editors: [any StructureEditor] = [lisp, swift]
        XCTAssertEqual(editors.map(\.revision), [2, 2])
    }

    /// UTF-16 at the boundary: AppKit's unit, from the scalar offsets.
    func testUTF16Offsets() throws {
        let e = SwiftSyntaxEditor(text: "let a = \"𝄞\"\nlet b = 1\n")
        let b = try XCTUnwrap(e.first("//var[@name='b']"))
        XCTAssertEqual(e.range(of: b), 12..<21)
        XCTAssertEqual(e.utf16Range(of: b), 13..<22)
        let o = TextOffsets(e.text)
        XCTAssertEqual(o.scalar(13), 12)
    }
}
