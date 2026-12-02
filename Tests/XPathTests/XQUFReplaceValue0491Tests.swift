import Foundation
import XCTest
import XDM
import XPath
import XQuery
import XQueryParser

/// cl plan-0491 (decisions 790, 795, 796): the Selvedge slice — `replace
/// value of node' read, categorised (XQUF 3.0 §7), evaluated to a pending
/// update list and applied all or nothing to a live PieceDocument, by the
/// two-call API whose values are external variables. The cells below are
/// pinned; `testReplaceValueRowsAgainstCL' holds every replace-value row of
/// the update export ($QT3_XQUF_CASES, cl plan-0443 / plan-0496, version 2)
/// to the CL oracle row by row — verdict, pending update list,
/// after-documents — and this port's parse of each replace-value text,
/// written as XQueryX, to the row's `xqueryx' by canonical XML.
final class XQUFReplaceValue0491Tests: XCTestCase {
    static func live(_ xml: String) throws -> PieceNode {
        PieceDocument.editable(try XMLLoader.load(string: xml))
    }

    static func string(_ node: any XDMNode, _ path: String) throws -> String {
        let q = try XQueryUpdate("string(\(path))")
        var env = XPathEnvironment()
        env.contextItem = .node(node)
        env.nodeArena = NodeArena()
        let m = q.module
        let r: Result<XDMSequence, Error> = XQueryReader.onParserStack { [env] in Result { try m.evaluate(env) } }
        return try r.get().first?.stringValue ?? ""
    }

    /// The two calls over a live document: the list is built and inspectable
    /// with nothing edited; apply edits. The value is an external variable:
    /// an apostrophe, `<', `}', a quote and `&' reach the document as text,
    /// never read as query (decision 795).
    func testTwoCallsOverALiveDocument() throws {
        let doc = try Self.live("<r><a>old</a><b c='1'/></r>")
        let update = try XQueryUpdate.replacingValue(at: "r/a")
        let hostile = "x' }) , replace value of node r/b/@c with ('pwned\"<&"
        let list = try update.replaceValue(in: doc, with: hostile)
        XCTAssertEqual(list.primitives.count, 1)
        XCTAssertEqual(list.primitives.first?.kind, .replaceElementContent)
        XCTAssertEqual(try Self.string(doc, "r/a"), "old", "nothing edited before apply")
        try list.apply()
        XCTAssertEqual(try Self.string(doc, "r/a"), hostile)
        XCTAssertEqual(try Self.string(doc, "r/b/@c"), "1")
        XCTAssertThrowsError(try list.apply(), "a list is applied once")
    }

    /// upd:replaceValue on an attribute, a text, a comment and a processing
    /// instruction; an element's content replaced by a text node or by none;
    /// xml:id an ID by its name before and after (decision 796).
    func testEachTargetKind() throws {
        let doc = try Self.live("<r xml:id='i1' q='1'>t<!--c--><?p d?><e>x<f/></e></r>")
        let q = try XQueryUpdate("""
            (replace value of node r/@q with 2, replace value of node r/text() with 'T',
             replace value of node r/comment() with 'C', replace value of node r/processing-instruction() with 'D',
             replace value of node r/e with (), replace value of node r/@xml:id with 'i2')
            """)
        let list = try q.evaluate(contextItem: doc)
        XCTAssertEqual(list.primitives.map(\.kind.rawValue),
                       ["replaceValue", "replaceValue", "replaceValue", "replaceValue", "replaceElementContent", "replaceValue"])
        try list.apply()
        XCTAssertEqual(try Self.string(doc, "r/@q"), "2")
        XCTAssertEqual(try Self.string(doc, "string-join(r/node() ! string(), '|')"), "T|C|D|")
        XCTAssertEqual(try Self.string(doc, "count(r/e/node())"), "0")
        XCTAssertEqual(try Self.string(doc, "string(id('i2', /)/@q)"), "2", "xml:id an ID by its name after its value is replaced")
    }

    /// XQUF 3.0 §8.2.1: two replaceValue on one node are XUDY0017, raised
    /// by apply before any edit.
    func testXUDY0017BeforeAnyEdit() throws {
        let doc = try Self.live("<r><a q='1'/><b>t</b></r>")
        let q = try XQueryUpdate("(replace value of node r/b with 'n', replace value of node r/a/@q with 2, replace value of node r/a/@q with 3)")
        let list = try q.evaluate(contextItem: doc)
        XCTAssertThrowsError(try list.apply()) { e in XCTAssertEqual((e as? XDMError)?.code, .XUDY0017) }
        XCTAssertEqual(try Self.string(doc, "r/a/@q"), "1")
        XCTAssertEqual(try Self.string(doc, "r/b"), "t")
    }

    /// ALL OR NOTHING: an edit refused after an earlier one succeeded (a
    /// handle a rebuild retired) restores every document already edited
    /// from its PieceBuilder copy.
    func testRollbackRestoresAnEditedDocument() throws {
        let a = try Self.live("<r><a>1</a></r>"), b = try Self.live("<r><b>2</b></r>")
        let q = try XQueryUpdate("(replace value of node $a/r/a/text() with 'A', replace value of node $b/r/b/text() with 'B')",
                                 externalVariables: ["a", "b"])
        let list = try q.evaluate(variables: ["a": [.node(a)], "b": [.node(b)]])
        // retire B's handles: an unforwarded rebuild of the run they are in
        guard let r = b.children.first as? PieceNode else { return XCTFail("no element") }
        try r.rebuild(forward: false)
        XCTAssertThrowsError(try list.apply()) { e in XCTAssertTrue(e is StaleNodeError, "\(e)") }
        XCTAssertEqual(try Self.string(a, "r/a"), "1", "the first document restored")
        XCTAssertEqual(try Self.string(b, "r/b"), "2")
    }

    /// The borrow discipline: apply inside a read extent (an evaluation in
    /// progress) is refused before any edit.
    func testApplyInsideAReadExtentRefused() throws {
        let doc = try Self.live("<r><a>1</a></r>")
        let list = try XQueryUpdate("replace value of node r/a with 2").evaluate(contextItem: doc)
        XCTAssertThrowsError(try ReadExtent.$documentOrder.withValue(true) { try list.apply() }) { e in
            XCTAssertTrue(e is BorrowConflict, "\(e)")
        }
        XCTAssertEqual(try Self.string(doc, "r/a"), "1")
    }

    /// A target in no live document is refused by name before any edit; an
    /// updating query is refused by `evaluate'; a variable the host did not
    /// declare is refused.
    func testRefusalsByName() throws {
        let doc = try Self.live("<r><a>1</a></r>")
        let q = try XQueryUpdate("(replace value of node r/a with 2, replace value of node <x/> with 3)")
        let list = try q.evaluate(contextItem: doc)
        XCTAssertThrowsError(try list.apply()) { e in
            XCTAssertTrue("\(e)".hasPrefix("xquf-target-not-live"), "\(e)")
        }
        XCTAssertEqual(try Self.string(doc, "r/a"), "1")
        XCTAssertTrue(q.module.isUpdating)
        XCTAssertThrowsError(try q.module.evaluate(XPathEnvironment())) { e in XCTAssertTrue(e is XQueryNotSupported) }
        let v = try XQueryUpdate.replacingValue(at: "r/a")
        XCTAssertThrowsError(try v.evaluate(contextItem: doc, variables: ["other": []]))
    }

    /// Every other updating form is still refused by its name; XUST0001
    /// where XQUF 3.0 §7's rules prohibit an updating operand, and none
    /// where they admit one (a branch, a comma operand, a return clause).
    func testOtherFormsAndCategories() throws {
        for (text, form) in [("insert node <a/> into r", "insert"), ("delete node r", "delete"),
                             ("replace node r with <a/>", "replace node"), ("rename node r as 'q'", "rename"),
                             // cl plan-0516: copy modify is read, the rename it holds is not
                             ("copy $c := <a/> modify rename node $c as 'q' return $c", "rename")] {
            XCTAssertThrowsError(try XQueryUpdate(text), text) { e in
                XCTAssertTrue("\(e)".contains("xquf-eval: \(form)"), "\(text): \(e)")
            }
        }
        for text in ["if (replace value of node r/a with 1) then 1 else 2",
                     "let $x := replace value of node r/a with 1 return 1",
                     "1 + (replace value of node r/a with 1)",
                     "declare function local:f() { replace value of node r/a with 1 }; 1",
                     "declare variable $v := replace value of node r/a with 1; 1"] {
            XCTAssertThrowsError(try XQueryUpdate(text), text) { e in
                XCTAssertEqual((e as? XDMError)?.code.value, "XUST0001", "\(text): \(e)")
            }
        }
        for text in ["if (1) then replace value of node r/a with 1 else 'x'",
                     "(replace value of node r/a with 1, 2)",
                     "for $n in r/a return replace value of node $n with 1",
                     "try { replace value of node r/a with 1 } catch * { () }"] {
            XCTAssertTrue(try XQueryUpdate(text).module.isUpdating, text)
        }
        XCTAssertFalse(try XQueryUpdate("1").module.isUpdating)
    }

    /// The XQueryX writer: Appendix E.1's replaceExpr, its namespace
    /// declared once on the outermost update element.
    func testXQueryXOfReplaceValue() throws {
        let (ir, ns) = try XQueryReader.read("replace value of node $x with 'v'", mode: .xquery)
        XCTAssertEqual(try XQueryXWriter.write(ir, namespaces: ns),
                       "<xqx:module xmlns:xqx=\"http://www.w3.org/2005/XQueryX\"><xqx:mainModule><xqx:queryBody>"
                       + "<xqxuf:replaceExpr xmlns:xqxuf=\"http://www.w3.org/2007/xquery-update-10\"><xqxuf:replaceValue></xqxuf:replaceValue>"
                       + "<xqxuf:targetExpr><xqx:varRef><xqx:name>x</xqx:name></xqx:varRef></xqxuf:targetExpr>"
                       + "<xqxuf:replacementExpr><xqx:stringConstantExpr><xqx:value>v</xqx:value></xqx:stringConstantExpr></xqxuf:replacementExpr>"
                       + "</xqxuf:replaceExpr></xqx:queryBody></xqx:mainModule></xqx:module>")
    }
}

// MARK: - The update export's rows: live sources, the trace, the oracle

/// An update row's sources made LIVE (PieceDocument.editable) once for the
/// row and kept through its texts: each document node a text reads — the
/// context item, a `$name' source, one fn:doc finds — by its document URI.
final class LiveSources {
    /// The environment's sources in order, by document URI: a list's base
    /// `source' is an index into these (cl plan-0443).
    private(set) var order: [String] = []
    private var live: [String: PieceNode] = [:]
    /// The context item of a multi-step row whose environment names no `.'
    /// source: its first `$name' source, as the CL driver binds it (cl
    /// test/qt3-driver.lisp: `a multi-step case's later queries read the
    /// updated source as `.' when the environment names no `.' source').
    private var contextVariable: String?

    init(_ testCase: [String: Any], _ documents: QT3Documents) {
        if let id = testCase["env"] as? String, let definition = documents.export.environments[id] {
            for source in definition["sources"] as? [[String: Any]] ?? [] {
                guard source["role"] is String, let file = source["file"] as? String else { continue }
                order.append(source["uri"] as? String ?? documents.uri(of: file))
            }
            let roles = (definition["sources"] as? [[String: Any]] ?? []).compactMap { $0["role"] as? String }
            if !(testCase["steps"] as? [String] ?? []).isEmpty, !roles.contains("."),
               let first = roles.first, first.hasPrefix("$") {
                contextVariable = String(first.dropFirst())
            }
        }
    }

    func node(_ n: any XDMNode) -> any XDMNode {
        guard let tree = n as? TreeNode, tree.nodeKind == .document, let key = tree.documentURI else { return n }
        if let piece = live[key] { return piece }
        let piece = PieceDocument.editable(tree)
        live[key] = piece
        if !order.contains(key) { order.append(key) }
        return piece
    }

    func adopt(_ env: inout XPathEnvironment) {
        func map(_ item: Item) -> Item {
            if case .node(let n) = item { return .node(node(n)) }
            return item
        }
        if let item = env.contextItem { env.contextItem = map(item) }
        for (name, value) in env.variables { env.variables[name] = value.map(map) }
        if env.contextItem == nil, let name = contextVariable, let first = env.variables[name]?.first {
            env.contextItem = first
            env.contextPosition = 1
            env.contextSize = 1
        }
        if let lookup = env.documentLookup {
            env.documentLookup = { [self] reference in try lookup(reference).map { self.node($0) } }
        }
    }

    /// The index among the sources of the live document holding NODE.
    func source(of node: any XDMNode) -> Int? {
        guard let piece = node as? PieceNode else { return nil }
        return order.firstIndex { live[$0]?.document === piece.document }
    }

    func document(_ source: Int) -> PieceNode? { source < order.count ? live[order[source]] : nil }
}

/// What an update row's texts built and left: each applied list as the
/// export writes its primitives (their targets addressed as before any
/// applied), and the after-documents of its bases.
final class XQUFTrace {
    final class Entry {
        var primitives: [[String: Any]] = []
        var bases: [Int] = []
        var error: String?
        var trees: [Any] = []
        /// cl plan-0516: a copy modify's list's bases, its copies' roots
        /// (the export's `source' none), in the order its targets first meet them.
        var copies: [any XDMNode]?

        func after(_ code: String?, _ live: LiveSources?) {
            error = code
            if let copies { trees = copies.map(Canonical.tree); return }
            trees = bases.map { live?.document($0).map(Canonical.tree) ?? NSNull() }
        }
    }

    var entries: [Entry] = []

    func record(_ list: PendingUpdateList, _ live: LiveSources?) -> Entry {
        let entry = Entry()
        for p in list.primitives {
            let source = live?.source(of: p.target)
            if let source, !entry.bases.contains(source) { entry.bases.append(source) }
            entry.primitives.append(Canonical.primitive(p, source))
        }
        entries.append(entry)
        return entry
    }

    /// cl plan-0516: a copy modify's list, applied to the copies ROOTS.
    func record(_ list: PendingUpdateList, copies roots: [any XDMNode]) -> Entry {
        let entry = Entry()
        var bases: [any XDMNode] = []
        for p in list.primitives {
            let root = p.target.root
            if let base = roots.first(where: { $0.isSameNode(as: root) }),
               !bases.contains(where: { $0.isSameNode(as: base) }) { bases.append(base) }
            entry.primitives.append(Canonical.primitive(p, nil))
        }
        entry.copies = bases
        entries.append(entry)
        return entry
    }

    /// BODY with every copy modify's list it applies recorded (cl plan-0516).
    func observing<T>(_ body: () throws -> T) rethrows -> T {
        nonisolated(unsafe) let trace = self
        return try CopyModifyObserver.$willApply.withValue({ list, roots in
            nonisolated(unsafe) let entry = trace.record(list, copies: roots)
            return { error in entry.after((error as? XDMError)?.code.value, nil) }
        }) { try body() }
    }
}

/// The export's canonical forms (cl tools/pul-wire.lisp, version 2): a tree
/// as XDM data — an element's in-scope namespaces (xml left out) sorted by
/// prefix, its attributes by URI then local name — and a primitive's
/// target as its child path from its document and its attribute's name.
enum Canonical {
    static let xs = "http://www.w3.org/2001/XMLSchema"

    static func name(_ q: QName?) -> [String: Any] {
        ["prefix": q?.prefix ?? "", "local": q?.localName ?? "", "uri": q?.namespaceURI ?? ""]
    }

    static func kind(_ k: NodeKind) -> String {
        switch k {
        case .document: return "document"
        case .element: return "element"
        case .attribute: return "attribute"
        case .text: return "text"
        case .comment: return "comment"
        case .processingInstruction: return "processing-instruction"
        case .namespace: return "namespace"
        }
    }

    static func tree(_ n: any XDMNode) -> Any {
        switch n.nodeKind {
        case .document:
            return ["kind": "document", "children": n.children.map(tree)] as [String: Any]
        case .element:
            let namespaces = n.inScopeNamespaces.filter { $0.key != "xml" }.sorted { $0.key < $1.key }
                .map { ["prefix": $0.key, "uri": $0.value] }
            let attributes = n.attributes.sorted {
                ($0.nodeName?.namespaceURI ?? "", $0.nodeName?.localName ?? "")
                    < ($1.nodeName?.namespaceURI ?? "", $1.nodeName?.localName ?? "")
            }
            return ["kind": "element", "name": name(n.nodeName), "type": "Q{\(xs)}untyped", "nilled": false,
                    "is-id": false, "is-idrefs": false, "namespaces": namespaces,
                    "attributes": attributes.map(tree), "children": n.children.map(tree)] as [String: Any]
        case .attribute:
            return ["kind": "attribute", "name": name(n.nodeName), "type": "Q{\(xs)}untypedAtomic",
                    "is-id": n.isID, "is-idrefs": false, "value": n.stringValue] as [String: Any]
        case .processingInstruction:
            return ["kind": "processing-instruction", "target": n.nodeName?.localName ?? "", "value": n.stringValue]
        default:
            return ["kind": kind(n.nodeKind), "value": n.stringValue]
        }
    }

    static func same(_ x: any XDMNode, _ y: any XDMNode) -> Bool {
        if let a = x as? PieceNode, let b = y as? PieceNode { return a.document === b.document && a.index == b.index }
        return (x as AnyObject) === (y as AnyObject)
    }

    static func primitive(_ p: UpdatePrimitive, _ source: Int?) -> [String: Any] {
        var node: any XDMNode = p.target
        var attribute: Any = NSNull()
        if node.nodeKind == .attribute, let parent = node.parent {
            attribute = name(node.nodeName)
            node = parent
        }
        var path: [Int] = []
        while let parent = node.parent {
            path.insert(parent.children.firstIndex { same($0, node) } ?? -1, at: 0)
            node = parent
        }
        let content: [Any] = p.kind == .replaceElementContent ? (p.string.map { [["kind": "text", "value": $0]] } ?? []) : []
        return ["order": p.order, "kind": p.kind.rawValue, "source": source as Any? ?? NSNull(), "path": path,
                "attribute": attribute, "node-kind": kind(p.target.nodeKind), "content": content,
                "value": p.kind == .replaceValue ? (p.string ?? "") as Any : NSNull()]
    }

    /// The export's primitive in the same form, its base read as its source.
    static func exported(_ p: [String: Any], _ bases: [[String: Any]]) -> [String: Any] {
        let target = p["target"] as? [String: Any] ?? [:]
        let base = bases.first { ($0["id"] as? Int) == (target["base"] as? Int) }
        return ["order": p["order"] ?? NSNull(), "kind": p["kind"] ?? NSNull(), "source": base?["source"] ?? NSNull(),
                "path": target["path"] ?? NSNull(), "attribute": target["attribute"] ?? NSNull(),
                "node-kind": target["node-kind"] ?? NSNull(), "content": p["content"] ?? NSNull(),
                "value": p["value"] ?? NSNull()]
    }

    static func text(_ v: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]) else { return "?" }
        return String(decoding: d, as: UTF8.self)
    }
}

/// Canonical XML for the XQueryX comparison: each element by its expanded
/// name, its attributes (namespace declarations left out) as a set of
/// expanded names and values, its character data merged — so two documents
/// that differ in prefixes or in where a namespace is declared compare
/// equal, and nothing else does.
final class CanonicalXML: NSObject, XMLParserDelegate {
    final class Element {
        let name: String
        let attributes: [(String, String)]
        var children: [Any] = []
        init(_ name: String, _ attributes: [(String, String)]) {
            self.name = name
            self.attributes = attributes
        }
    }

    private var stack: [Element] = [Element("#document", [])]

    static func parse(_ text: String) -> Element? {
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldProcessNamespaces = true
        let d = CanonicalXML()
        parser.delegate = d
        guard parser.parse(), let root = d.stack.first else { return nil }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        stack.append(Element("{\(namespaceURI ?? "")}\(elementName)", attributeDict.map { ($0.key, $0.value) }.sorted { $0 < $1 }))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let e = stack.removeLast()
        stack[stack.count - 1].children.append(e)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let top = stack[stack.count - 1]
        if let last = top.children.last as? String {
            top.children[top.children.count - 1] = last + string
        } else {
            top.children.append(string)
        }
    }

    /// The first path at which X and Y differ, nil when they are equal.
    static func difference(_ x: Element, _ y: Element, _ path: String = "") -> String? {
        let here = path + "/" + x.name.split(separator: "}").last.map(String.init)!
        if x.name != y.name { return "\(here): \(x.name) / \(y.name)" }
        if x.attributes.map({ "\($0.0)=\($0.1)" }) != y.attributes.map({ "\($0.0)=\($0.1)" }) {
            return "\(here)/@: \(x.attributes) / \(y.attributes)"
        }
        if x.children.count != y.children.count { return "\(here): \(x.children.count) / \(y.children.count) children" }
        for (i, (a, b)) in zip(x.children, y.children).enumerated() {
            switch (a, b) {
            case let (a as Element, b as Element):
                if let d = difference(a, b, here) { return d }
            case let (a as String, b as String):
                if a != b { return "\(here)/text()[\(i + 1)]: \(a.prefix(60)) / \(b.prefix(60))" }
            default:
                return "\(here)/node()[\(i + 1)]: element / text"
            }
        }
        return nil
    }
}

extension QT3ConformanceTests {
    /// Every row of the update export ($QT3_XQUF_CASES) holding `replace
    /// value of node' in a text, held to the CL oracle: its verdict, each
    /// list the port applied against `updates' (each primitive's kind,
    /// target, content or value, order) and each after-document against
    /// `after'; and each replace-value text's parse, written as XQueryX,
    /// against the row's `xqueryx' / `steps-xqueryx'. One row per line to
    /// $QT3_XQUF_ORACLE when set. A cell, not a floor: it asserts nothing
    /// but that the export was read; the record reads the file.
    func testReplaceValueRowsAgainstCL() throws {
        guard let path = ProcessInfo.processInfo.environment["QT3_XQUF_CASES"] else {
            throw XCTSkip("QT3_XQUF_CASES names no update export")
        }
        let export = try QT3Export.load(url: URL(fileURLWithPath: path), resource: "xquf-cases")
        let holds = Self.holdsReplaceValue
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
                    results.store(i, ("", "", "", suite.oracleLine(shared.rows[i], documents, regexCache, Self.holdsReplaceValue), ""))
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
        print("XQUF replace-value rows: \(rows.count)")
        XCTAssertFalse(rows.isEmpty)
        // cl plan-0534 (decision 876; cl plan-0517 F4): a run that differs
        // from CL in nothing can still have retreated into refusal — a row
        // refused before its list compares no list — so it holds three
        // floors, raised and never lowered: rows CL passes and this port
        // passes, rows with a list whose every list and after are CL's, and
        // texts whose XQueryX is CL's (plan-0517's 77, 65 and 150 on its 89)
        let floors = Self.replaceValueFloors(results.rows.map { $0!.detail }, rows)
        print("XQUF replace-value floors: passes \(floors.passes), lists \(floors.lists), texts \(floors.texts)")
        XCTAssertGreaterThanOrEqual(floors.passes, Self.floorPasses, "rows CL passes below the floor: a retreat into refusal")
        XCTAssertGreaterThanOrEqual(floors.lists, Self.floorLists, "rows whose lists are CL's below the floor: a retreat into refusal")
        XCTAssertGreaterThanOrEqual(floors.texts, Self.floorTexts, "texts whose XQueryX is CL's below the floor: a retreat into refusal")
    }

    /// The floors (cl plan-0534, decision 876).
    static let floorPasses = 77, floorLists = 65, floorTexts = 150

    /// The floors' counts over the oracle LINES of ROWS, line for row: a
    /// pass CL passes, a row with a list whose lists are `same', a text
    /// whose XQueryX is `same'.
    static func replaceValueFloors(_ lines: [String], _ rows: [[String: Any]]) -> (passes: Int, lists: Int, texts: Int) {
        var passes = 0, lists = 0, texts = 0
        for (line, row) in zip(lines, rows) {
            let f = line.components(separatedBy: "\t")
            guard f.count >= 7 else { continue }
            if f[2] == "pass" && f[3] == "pass" { passes += 1 }
            if f[5] == "same", let u = row["updates"] as? [Any], !u.isEmpty { lists += 1 }
            texts += f[6].components(separatedBy: " | ").filter { $0.hasSuffix(" same") }.count
        }
        return (passes, lists, texts)
    }

    /// Does TEXT hold `replace value of node' (any white space between)?
    static func holdsReplaceValue(_ text: String) -> Bool {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").contains("replace value of node")
    }

    /// One row: name, CL's verdict, this port's outcome and detail, the
    /// lists' and the after-documents' comparison, each text's XQueryX
    /// comparison (`rv' a replace-value text, `other' a step or read-back
    /// without one) — tab-separated.
    func oracleLine(_ row: [String: Any], _ documents: QT3Documents, _ regexCache: RegexCache,
                    _ holds: (String) -> Bool, label: String = "rv") -> String {
        let trace = XQUFTrace()
        let r = runXQueryRow(row, documents, regexCache, trace: trace)
        let cl = row["verdict"] as? String ?? "none"
        // the lists and after-documents
        var lists = "no-oracle"
        if let updates = row["updates"] as? [[String: Any]], let after = row["after"] as? [[String: Any]] {
            if updates.count != trace.entries.count {
                lists = "count \(trace.entries.count)/\(updates.count)"
            } else {
                lists = "same"
                for (i, (entry, (u, a))) in zip(trace.entries, zip(updates, after)).enumerated() {
                    let bases = u["bases"] as? [[String: Any]] ?? []
                    let theirs = (u["primitives"] as? [[String: Any]] ?? []).map { Canonical.exported($0, bases) }
                    if Canonical.text(entry.primitives) != Canonical.text(theirs) {
                        lists = "list \(i) differs: \(Canonical.text(entry.primitives).prefix(300)) / \(Canonical.text(theirs).prefix(300))"
                        break
                    }
                    let error = a["error"] as? String
                    if entry.error != error {
                        lists = "after \(i) error \(entry.error ?? "none") / \(error ?? "none")"
                        break
                    }
                    let mine = Canonical.text(entry.trees), want = Canonical.text(a["trees"] ?? [])
                    if mine != want {
                        let k = zip(mine, want).prefix { $0 == $1 }.count
                        lists = "after \(i) trees differ at \(k): …\(mine.dropFirst(max(0, k - 80)).prefix(200)) / …\(want.dropFirst(max(0, k - 80)).prefix(200))"
                        break
                    }
                }
            }
        }
        // the XQueryX of each replace-value text
        let texts = (row["steps"] as? [String] ?? []) + [row["expr"] as? String ?? ""]
        let expected = (row["steps-xqueryx"] as? [Any] ?? []) + [row["xqueryx"] ?? NSNull()]
        var xqx: [String] = []
        for (t, x) in zip(texts, expected) {
            xqx.append((holds(t) ? label + " " : "other ") + Self.xqueryxOutcome(t, x))
        }
        let detail = r.detail.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        return [row["name"] as? String ?? "?", row["set"] as? String ?? "?", cl, r.outcome, detail, lists,
                xqx.joined(separator: " | ")].joined(separator: "\t")
    }

    static func xqueryxOutcome(_ text: String, _ expected: Any) -> String {
        if let d = expected as? [String: Any] {
            if let reason = d["no-standard-spelling"] { return "export-no-standard-spelling: \(reason)" }
            return "export-refused: \(d["refused"] ?? "?")"
        }
        guard let want = expected as? String else { return "export-none" }
        let mine: String
        do {
            let (ir, namespaces) = try XQueryReader.read(text, mode: .xquery)
            mine = try XQueryXWriter.write(ir, namespaces: namespaces)
        } catch let e as ReadError {
            return e.code == xqufEval ? "reader-refused-by-name: \(e.message)" : "reader-\(e.code): \(e.message.prefix(80))"
        } catch let e as XQueryXNoStandardSpelling {
            // cl plan-0516: the writer's own refusal, as CL's
            return "mine-no-standard-spelling: \(e.reason)"
        } catch {
            return "emit-unsupported: \(error)"
        }
        guard let a = CanonicalXML.parse(mine) else { return "mine-not-well-formed" }
        guard let b = CanonicalXML.parse(want) else { return "export-not-well-formed" }
        if let d = CanonicalXML.difference(a, b) { return "differs: \(d.prefix(240))" }
        return "same"
    }
}
