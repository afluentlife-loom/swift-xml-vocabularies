import XCTest
import XDM
import XPath
import CodeDOM   // NOT @testable: the editor's public API must be enough

/// The laws of CodeEditor (docs/backlog/xforms-compiler.xhtml §6, Q7): an
/// edit of Lisp source through its code DOM is lossless, keeps identity,
/// is re-read and refused unless the tree is the edited one, and undoes to
/// the byte.
final class CodeEditorTests: XCTestCase {

    // MARK: helpers

    static let tally: String = {
        let url = Sample.root.appendingPathComponent("library/tally.asd")
        return try! String(contentsOf: url, encoding: .utf8)
    }()

    /// Every sample file, both trees: enumerate before quantifying.
    func corpus() throws -> [(String, String)] {
        let files = try Sample.files("library") + Sample.files("synthetic")
        XCTAssertEqual(files.count, 14)
        return try files.map { dir, path in
            (path, try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8))
        }
    }

    /// Everything observable about an editor's state, to compare across a
    /// refused edit or an undo.
    struct State: Equatable {
        let text: String
        let revision: Int
        let ids: [NodeID]
        let sources: [NodeID: String]
        let ranges: [NodeID: Range<Int>]
    }

    func state(_ e: CodeEditor) throws -> State {
        let ids = try e.select("//*")
        var sources: [NodeID: String] = [:], ranges: [NodeID: Range<Int>] = [:]
        for id in ids {
            sources[id] = e.source(of: id) ?? ""
            ranges[id] = e.range(of: id)
        }
        return State(text: e.text, revision: e.revision, ids: ids, sources: sources, ranges: ranges)
    }

    /// THE PROJECTION LAW over the editor's current document: its text and
    /// comment nodes concatenate to the text.
    func projectionText(_ e: CodeEditor) -> String {
        var out = ""
        func walk(_ n: any XDMNode) {
            switch n.nodeKind {
            case .text, .comment: out += n.stringValue
            default: n.children.forEach(walk)
            }
        }
        walk(e.code.document.root)
        return out
    }

    func lineEnds(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The laws one accepted batch must keep against the state BEFORE it.
    func checkBatch(_ batch: ChangeBatch, before: State, _ e: CodeEditor,
                    file: StaticString = #filePath, line: UInt = #line) throws {
        // LOSSLESS: the new text is the old with exactly the splices made
        var text = Array(before.text.unicodeScalars)
        for s in batch.splices {
            let removed = Array(s.removed.unicodeScalars)
            XCTAssertTrue(text[s.offset..<(s.offset + removed.count)].elementsEqual(removed),
                          "a splice removed text that was not there", file: file, line: line)
            text.replaceSubrange(s.offset..<(s.offset + removed.count), with: s.inserted.unicodeScalars)
        }
        XCTAssertEqual(String(String.UnicodeScalarView(text)), e.text, "not lossless", file: file, line: line)
        // the editor's tree is what a cold read of its text gives
        XCTAssertEqual(try CodeDocument.read(lisp: e.text, path: e.path).xml, e.code.xml,
                       "the editor's document is not a cold read of its text", file: file, line: line)
        // (a CR inside a Lisp comment is written verbatim into an XML
        // comment, where the XML parser's line-end normalisation makes it LF:
        // the XDM view of a CRLF file is the file up to line ends — a
        // property of the code DOM's XML, not of the editor, which splices
        // the text itself)
        XCTAssertEqual(lineEnds(projectionText(e)), lineEnds(e.text), "projection law", file: file, line: line)
        // IDENTITY: every node not retired is still there; untouched, it
        // reads as it did; retired ones are gone; made ones are new
        let after = try state(e)
        let retired = Set(batch.retired), changed = Set(batch.changed)
        // IDENTITY, measured independently: a node whose tokens lie wholly
        // outside the splice is not retired, and sits where the splice put it
        if batch.splices.count == 1, let s = batch.splices.first {
            let lo = s.offset, hi = s.offset + s.removed.unicodeScalars.count
            let delta = s.inserted.unicodeScalars.count - (hi - lo)
            for (id, r) in before.ranges where r.upperBound <= lo || r.lowerBound >= hi {
                if r.upperBound == lo && r.lowerBound == lo { continue }
                XCTAssertFalse(retired.contains(id), "\(id) outside the splice was retired", file: file, line: line)
                let want = r.lowerBound >= hi ? (r.lowerBound + delta)..<(r.upperBound + delta) : r
                if !changed.contains(id) {
                    XCTAssertEqual(e.range(of: id), want, "\(id) is not where the splice put it", file: file, line: line)
                }
            }
        }
        let old = Set(before.ids), now = Set(after.ids)
        for id in before.ids where !retired.contains(id) {
            XCTAssertTrue(now.contains(id), "\(id) vanished without being retired", file: file, line: line)
            if !changed.contains(id), now.contains(id) {
                XCTAssertEqual(after.sources[id], before.sources[id],
                               "\(id) changed without being reported", file: file, line: line)
            }
        }
        for id in batch.retired { XCTAssertFalse(e.contains(id), file: file, line: line) }
        for id in batch.created {
            XCTAssertTrue(e.contains(id), file: file, line: line)
            XCTAssertFalse(old.contains(id), "a created ID was reused", file: file, line: line)
        }
        XCTAssertEqual(now, old.subtracting(retired).union(batch.created), file: file, line: line)
    }

    // MARK: the .asd editor's three edits, golden

    func testAsdEditsAreLosslessAndKeepIdentity() throws {
        let e = try CodeEditor(text: Self.tally, path: "tally.asd")
        let original = try state(e)
        let core = try XCTUnwrap(e.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally/core']"))
        let records = try XCTUnwrap(e.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally/records']"))
        let version = try XCTUnwrap(e.first(
            "//call[@name='DEFSYSTEM'][string[1]/@value='tally']/keyword[@name='VERSION']/following-sibling::*[1]"))

        // 1. set :version — the token re-rendered, the node kept
        var s = try state(e)
        var b = try e.setAtom(version, to: "0.4.0")
        try checkBatch(b, before: s, e)
        XCTAssertEqual(b.splices.map { [$0.removed, $0.inserted] }, [["\"0.3.1\"", "\"0.4.0\""]])
        XCTAssertEqual(e.attribute("value", of: version), "0.4.0")
        XCTAssertTrue(b.created.isEmpty && b.retired.isEmpty)
        XCTAssertTrue(b.changed.contains(version))

        // 2. add a dependency
        s = try state(e)
        let deps = try XCTUnwrap(e.first(
            "//call[@name='DEFSYSTEM'][string[1]/@value='tally/records']/keyword[@name='DEPENDS-ON']/following-sibling::*[1]"))
        b = try e.append("\"tally/extra\"", to: deps)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains(":depends-on (\"tally/core\" \"tally/extra\")"))
        XCTAssertEqual(b.inserted.count, 1)
        XCTAssertEqual(b.inserted.first.flatMap { e.attribute("value", of: $0) }, "tally/extra")
        XCTAssertTrue(b.changed.contains(deps) && b.changed.contains(records))

        // 3. add a component, lined up with its siblings on its own line
        s = try state(e)
        let comps = try XCTUnwrap(e.first(
            "//call[@name='DEFSYSTEM'][string[1]/@value='tally/core']/keyword[@name='COMPONENTS']/following-sibling::*[1]"))
        b = try e.append("(:file \"writer\" :depends-on (\"package\"))", to: comps)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains(
            "               (:file \"numbers\" :depends-on (\"package\"))\n" +
            "               (:file \"writer\" :depends-on (\"package\"))))\n"), e.text)
        XCTAssertEqual(e.parent(of: try XCTUnwrap(b.inserted.first)), comps)

        // a property absent from the form is appended; one present is replaced
        s = try state(e)
        b = try e.setProperty("version", to: "\"1.0\"", in: records)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains(":components ((:file \"records\")) :version \"1.0\")"), e.text)
        s = try state(e)
        b = try e.setProperty(":VERSION", to: "\"1.1\"", in: records)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains(":version \"1.1\")"))

        // delete a component line, and a top-level form with the comment it owns
        s = try state(e)
        let numbers = try XCTUnwrap(e.first("//call[@name='FILE'][string/@value='numbers']"))
        b = try e.delete(numbers)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains("(:file \"reader\" :depends-on (\"package\"))\n"))
        XCTAssertFalse(e.text.contains("\"numbers\""))
        s = try state(e)
        let fast = try XCTUnwrap(e.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally/fast-io']"))
        b = try e.delete(fast)
        try checkBatch(b, before: s, e)
        XCTAssertFalse(e.text.contains(";;; Optional back ends"), "an owned comment stays behind its form:\n\(e.text)")
        XCTAssertFalse(e.text.contains("tally/fast-io\""))

        // a new top-level form, a blank line apart
        s = try state(e)
        let last = try XCTUnwrap(e.select("/file/call").last)
        b = try e.insert("(defsystem \"tally/extra\")", after: last)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.hasSuffix("\"tally/docs\"))\n\n(defsystem \"tally/extra\")\n"), e.text.suffix(200).debugDescription)

        // the original's own nodes kept their identity throughout
        XCTAssertTrue(e.contains(core) && e.contains(records) && e.contains(version))

        // UNDO to the byte, and the IDs as they were
        while e.canUndo { try e.undo() }
        let back = try state(e)
        XCTAssertEqual(back.text, original.text)
        XCTAssertEqual(back.ids, original.ids)
        XCTAssertEqual(back.sources, original.sources)
        // REDO to the edited text
        while e.canRedo { try e.redo() }
        XCTAssertTrue(e.text.hasSuffix("(defsystem \"tally/extra\")\n"))
    }

    // MARK: random edits over the whole sample

    struct RNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33 ^ state
        }
    }

    func testRandomEditsAreLosslessKeepIdentityAndUndoToTheByte() throws {
        var accepted: [String: Int] = [:], refused: [String: Int] = [:]
        for (path, text) in try corpus() {
            var rng = RNG(state: UInt64(abs(path.hashValue % 1_000_003)) &+ 17)
            rng = RNG(state: UInt64(path.unicodeScalars.reduce(7) { $0 &* 31 &+ UInt64($1.value) }))
            let e = try CodeEditor(text: text, path: path)
            let original = try state(e)
            var afterTexts: [String] = []
            var log: [String] = []
            for step in 0..<30 {
                let kind = ["setAtom", "insertAfter", "insertBefore", "delete", "append"]
                    .randomElement(using: &rng)!
                // any element but the file; append into lists and calls
                let all = try e.select(kind == "append" ? "//list | //call" : "//*").dropFirst()   // the file element is first
                guard let target = all.randomElement(using: &rng) else { break }
                let before = try state(e)
                do {
                    let b: ChangeBatch
                    switch kind {
                    case "setAtom":
                        let atoms = try e.select("//string | //symbol | //keyword")
                        guard let a = atoms.randomElement(using: &rng) else { continue }
                        let value = e.tag(of: a) == "string" ? "v\(step) \"q\" \\" :
                                    e.tag(of: a) == "keyword" ? "k\(step)" : "s\(step)"
                        b = try e.setAtom(a, to: value)
                    case "insertAfter": b = try e.insert("(:new \(step))", after: target)
                    case "insertBefore": b = try e.insert("\"n\(step)\"", before: target)
                    case "delete": b = try e.delete(target)
                    default: b = try e.append("x\(step)", to: target)
                    }
                    try checkBatch(b, before: before, e)
                    accepted[kind, default: 0] += 1
                    afterTexts.append(e.text)
                    log.append("\(kind) \(b.splices.map { "@\($0.offset) -\($0.removed.debugDescription) +\($0.inserted.debugDescription)" })")
                } catch let r as CodeEditRefusal {
                    // a REFUSED edit changes nothing
                    XCTAssertEqual(try state(e), before, "\(path): a refusal (\(r)) changed the editor")
                    refused[kind, default: 0] += 1
                }
            }
            // undo every step to the byte, each intermediate text on the way
            var k = afterTexts.count - 1
            while e.canUndo {
                if e.text != afterTexts[k] {
                    XCTFail("\(path): undo passed a text it never had at \(k):\n\(log.joined(separator: "\n"))\nGOT \(e.text.debugDescription)\nWANT \(afterTexts[k].debugDescription)")
                    break
                }
                try e.undo()
                k -= 1
            }
            XCTAssertEqual(try state(e).text, original.text, "\(path): undo is not lossless")
            XCTAssertEqual(try state(e).ids, original.ids, "\(path): undo did not restore identity")
            XCTAssertEqual(try state(e).sources, original.sources)
            while e.canRedo { try e.redo() }
            XCTAssertEqual(e.text, afterTexts.last ?? original.text, "\(path): redo")
        }
        // the harness reached every operation, and accepted most of them
        print("CodeEditor random laws: accepted \(accepted), refused \(refused)")
        for kind in ["setAtom", "insertAfter", "insertBefore", "delete", "append"] {
            XCTAssertGreaterThan(accepted[kind, default: 0], 10, "\(kind) was hardly exercised")
        }
        let total = accepted.values.reduce(0, +), no = refused.values.reduce(0, +)
        XCTAssertGreaterThan(total, 3 * no, "most random edits should stand: \(accepted) vs \(refused)")
    }

    // MARK: refusals — each changes nothing

    func refuses(_ e: CodeEditor, _ reason: CodeEditRefusal.Reason, _ edit: () throws -> Void,
                 file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try state(e)
        do {
            try edit()
            XCTFail("expected a \(reason) refusal", file: file, line: line)
        } catch let r as CodeEditRefusal {
            XCTAssertEqual(r.reason, reason, "\(r)", file: file, line: line)
        }
        XCTAssertEqual(try state(e), before, "a refusal changed the editor", file: file, line: line)
    }

    func testRefusals() throws {
        let e = try CodeEditor(text: "(defun f (a)\n  (let ((b 1))\n    (loop (incf a))))\n")
        let call = try XCTUnwrap(e.first("//call[@name='INCF']"))
        let a = try XCTUnwrap(e.first("//call[@name='INCF']/symbol"))
        // content that does not read cleanly, or as one form for a replace
        try refuses(e, .damaged) { try e.insert("(oops", after: call) }
        try refuses(e, .damaged) { try e.replace(call, with: "(a) (b)") }
        try refuses(e, .damaged) { try e.insert("", after: call) }
        // a balanced edit that moves existing code: the NESTING check
        // (lossless-edit's motivating case, incf out of the loop)
        let let_ = try XCTUnwrap(e.first("//let"))
        try refuses(e, .structureChanged) {
            try e.replaceText(in: let_, "(loop (incf a)))", with: "(loop) (incf a))")
        }
        // an edit that leaves the file damaged
        try refuses(e, .damaged) { try e.replaceText(in: let_, "(incf a)", with: "(incf a") }
        // a move at the SAME depth: (incf a) from one loop into its sibling
        let f = try CodeEditor(text: "(progn (loop (incf a)) (loop))\n")
        let progn = try XCTUnwrap(f.first("/file/*[1]"))
        try refuses(f, .structureChanged) {
            try f.replaceText(in: progn, "(loop (incf a)) (loop)", with: "(loop) (loop (incf a))")
        }
        // an outside node captured by a new prefix: `b` becomes `'b`, so it
        // is found again but under a new quote — no list moved, so only the
        // re-read check (its parent; nothing new outside) can see it
        let g = try CodeEditor(text: "(f a b)\n")
        let fcall = try XCTUnwrap(g.first("/file/*[1]"))
        try refuses(g, .structureChanged) { try g.replaceText(in: fcall, "a ", with: "a '") }
        // the lens: not an atom; a value its kind cannot hold
        try refuses(e, .notAnAtom) { try e.setAtom(call, to: "x") }
        try refuses(e, .notAnAtom) { try e.setAtom(a, to: "two symbols") }
        // anchors
        try refuses(e, .anchor) { try e.replaceText(in: let_, "zzz", with: "y") }
        try refuses(e, .anchor) { try e.replaceText(in: let_, "(", with: "[") }
        // append into an atom
        try refuses(e, .notAList) { try e.append("x", to: a) }
        // a node from an earlier revision
        try e.delete(call)
        try refuses(e, .unknownNode) { try e.setAtom(a, to: "z") }
        XCTAssertNil(e.node(call))
        XCTAssertEqual(e.text, "(defun f (a)\n  (let ((b 1))\n    (loop)))\n")
    }

    func testTopLevelInsertGoesAboveTheCommentsAFormOwns() throws {
        let e = try CodeEditor(text: Self.tally, path: "tally.asd")
        let fast = try XCTUnwrap(e.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally/fast-io']"))
        let s = try state(e)
        let b = try e.insert("(defsystem \"tally/pre\")", before: fast)
        try checkBatch(b, before: s, e)
        XCTAssertTrue(e.text.contains(
            "(:file \"csv\")))))\n\n(defsystem \"tally/pre\")\n\n;;; Optional back ends."), e.text)
    }

    func testTheStringLensRoundTripsQuotesAndBackslashes() throws {
        let e = try CodeEditor(text: Self.tally, path: "tally.asd")
        let description = try XCTUnwrap(e.first(
            "//call[@name='DEFSYSTEM'][string[1]/@value='tally/core']/keyword[@name='DESCRIPTION']/following-sibling::*[1]"))
        let value = #"He said "hi" \ ok"#
        let s = try state(e)
        let b = try e.setAtom(description, to: value)
        try checkBatch(b, before: s, e)
        XCTAssertEqual(e.attribute("value", of: description), value)
        XCTAssertTrue(e.text.contains(#":description "He said \"hi\" \\ ok""#), e.text)
    }

    func testRestructureIsAllowedWhenAskedFor() throws {
        let e = try CodeEditor(text: "(let ((b 1))\n  (loop (incf b)))\n")
        let let_ = try XCTUnwrap(e.first("//let"))
        let s = try state(e)
        let b = try e.replaceText(in: let_, "(loop (incf b)))", with: "(loop) (incf b))", allowRestructure: true)
        try checkBatch(b, before: s, e)
        XCTAssertEqual(e.text, "(let ((b 1))\n  (loop) (incf b))\n")
    }

    func testACRLFFileStaysCRLF() throws {
        let e = try CodeEditor(text: "(a 1)\r\n(b\r\n  x\r\n  y)\r\n")
        let s = try state(e)
        let a = try XCTUnwrap(e.first("/file/call[@name='A']"))
        try checkBatch(try e.insert("(c)", after: a), before: s, e)
        let y = try XCTUnwrap(e.first("//call[@name='B']/symbol[@name='Y']"))
        let s2 = try state(e)
        try checkBatch(try e.insert("z", after: y), before: s2, e)
        XCTAssertEqual(e.text, "(a 1)\r\n\r\n(c)\r\n(b\r\n  x\r\n  y\r\n  z)\r\n")
        let x = try XCTUnwrap(e.first("//call[@name='B']/symbol[@name='X']"))
        let s3 = try state(e)
        try checkBatch(try e.delete(x), before: s3, e)
        XCTAssertEqual(e.text, "(a 1)\r\n\r\n(c)\r\n(b\r\n  y\r\n  z)\r\n")
    }

    func testAppendIntoAnEmptyListKeepsItsIdentity() throws {
        let e = try CodeEditor(text: "(defsystem \"x\" :depends-on ())")
        let deps = try XCTUnwrap(e.first("//keyword[@name='DEPENDS-ON']/following-sibling::*[1]"))
        let s = try state(e)
        let b = try e.append("\"alexandria\"", to: deps)
        try checkBatch(b, before: s, e)
        XCTAssertEqual(e.text, "(defsystem \"x\" :depends-on (\"alexandria\"))")
        XCTAssertTrue(e.contains(deps))
        XCTAssertEqual(e.tag(of: deps), "list")
    }

    // MARK: transactions and the feed

    func testTransactionIsOneBatchAndOneUndoStep() throws {
        let e = try CodeEditor(text: Self.tally, path: "tally.asd")
        var batches: [ChangeBatch] = []
        let token = e.observe { batches.append($0) }
        let records = try XCTUnwrap(e.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally/records']"))
        let original = e.text
        let batch = try e.transaction { e in
            try e.setProperty("version", to: "\"2.0\"", in: records)
            try e.setProperty("license", to: "\"BSD-2-Clause\"", in: records)
        }
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(batch?.splices.count, 2)
        XCTAssertTrue(e.text.contains(":license \"BSD-2-Clause\""))
        XCTAssertTrue(e.text.contains(":version \"2.0\""))
        try e.undo()
        XCTAssertEqual(e.text, original)
        XCTAssertEqual(batches.count, 2)
        XCTAssertEqual(batches.last?.reason, .undo)
        XCTAssertFalse(e.canUndo)

        // a throw inside rolls every edit back, and nothing is published
        let before = try state(e)
        XCTAssertThrowsError(try e.transaction { e in
            try e.setProperty("version", to: "\"3.0\"", in: records)
            try e.insert("(broken", after: records)
        })
        XCTAssertEqual(try state(e), before)
        XCTAssertEqual(batches.count, 2)

        token.cancel()
        try e.setProperty("version", to: "\"4.0\"", in: records)
        XCTAssertEqual(batches.count, 2, "a cancelled observation still hears")
    }

    func testUndoBringsRetiredNodesBackAsThemselves() throws {
        let e = try CodeEditor(text: Self.tally, path: "tally.asd")
        let reader = try XCTUnwrap(e.first("//call[@name='FILE'][string/@value='reader']"))
        let inner = e.children(of: reader)
        var seen: ChangeBatch?
        let token = e.observe { seen = $0 }
        let b = try e.delete(reader)
        XCTAssertTrue(Set(b.retired).isSuperset(of: [reader] + inner))
        try e.undo()
        XCTAssertEqual(seen?.reason, .undo)
        XCTAssertEqual(seen?.inserted, [reader])
        XCTAssertTrue(e.contains(reader))
        XCTAssertEqual(e.children(of: reader), inner)
        _ = token
    }
}
