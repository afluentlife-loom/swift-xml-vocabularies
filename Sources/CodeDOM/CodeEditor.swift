// CodeEditor.swift — editing a Common Lisp source file THROUGH its code
// DOM, losslessly: an edit is a splice of the file's text (CodeSpans), the
// result is re-read, and the edit stands only when the re-read tree is the
// edited one (docs/backlog/xforms-compiler.xhtml §6, Q7; the CL side's
// src/code-dom/splice.lisp and tools/lossless-edit.lisp).
//
// THE GUARANTEES, each a law in Tests/CodeDOMTests/CodeEditorTests:
//   - LOSSLESS. Only the characters an edit makes are new; every other
//     character of the file is its own, byte for byte. An edit then its
//     undo is the original text.
//   - IDENTITY. Every element has a NodeID. A node an edit does not touch
//     keeps its ID across the edit; so does every node that contains the
//     edit, and the node `setAtom` / `replace` changes in place. Only the
//     nodes an edit makes get new IDs, and only the nodes it removes are
//     retired. IDs are never reused.
//   - THE RE-READ CHECK. After every splice the text is read again, and the
//     edit is REFUSED — nothing changes — unless every node outside it is
//     found again with its parent (the same element sequence and the same
//     nesting outside the edit: lossless-edit's damage and nesting checks
//     in one), the parse is no more damaged than before, and nothing new
//     appeared outside the inserted text.
//   - ONE BATCH PER TRANSACTION on the change feed, and one undo step.
//
// Offsets in a TextSplice count Unicode scalars, as the reader does.
//
// An .asd, edited:
//
//     let editor = try CodeEditor(contentsOf: url)
//     let system = try editor.first("//call[@name='DEFSYSTEM'][string[1]/@value='tally']")!
//     try editor.setProperty("version", to: "\"0.4.0\"", in: system)
//     let deps = try editor.first(
//         "//call[@name='DEFSYSTEM'][string[1]/@value='tally']/keyword[@name='DEPENDS-ON']/following-sibling::*[1]")!
//     try editor.append("\"alexandria\"", to: deps)
//     let comps = try editor.first(".../keyword[@name='COMPONENTS']/following-sibling::*[1]")!
//     let added = try editor.append("(:file \"writer\")", to: comps).inserted   // its NodeID
//     try editor.write(to: url)
//
// Hold NodeIDs, not nodes: `editor.node(id)` is the node in the current
// revision, and `observe` reports what each transaction created, retired
// and changed.

import Foundation
import XDM
import XPath

/// A node's identity in a CodeEditor, stable across edits that do not
/// remove it (the XForms design's NodeRef / ItemRef).
public struct NodeID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public var description: String { "#\(rawValue)" }
}

/// One splice of the text: at OFFSET (in Unicode scalars), REMOVED
/// became INSERTED.
public struct TextSplice: Sendable, Equatable {
    public let offset: Int
    public let removed: String
    public let inserted: String
    public init(offset: Int, removed: String, inserted: String) {
        self.offset = offset; self.removed = removed; self.inserted = inserted
    }
}

/// What one transaction did: the change feed's unit, and what every edit
/// returns.
public struct ChangeBatch: Sendable {
    public enum Reason: Sendable, Equatable { case edit, undo, redo }
    public let reason: Reason
    /// The editor's revision after the batch.
    public let revision: Int
    /// In the order applied, each against the text as it then stood.
    public let splices: [TextSplice]
    /// The roots of the subtrees the batch made, in document order — what
    /// an insert returns as the new item's ref.
    public let inserted: [NodeID]
    /// Every node the batch made, and every node it removed.
    public let created: [NodeID]
    public let retired: [NodeID]
    /// Nodes that kept their identity but whose text changed: the ones
    /// containing an edit, and the ones changed in place.
    public let changed: [NodeID]
    public init(reason: Reason, revision: Int, splices: [TextSplice], inserted: [NodeID],
                created: [NodeID], retired: [NodeID], changed: [NodeID]) {
        self.reason = reason; self.revision = revision; self.splices = splices
        self.inserted = inserted; self.created = created; self.retired = retired
        self.changed = changed
    }
}

/// Why an edit was refused. A refused edit changes nothing.
public struct CodeEditRefusal: Error, CustomStringConvertible {
    public enum Reason: Sendable, Equatable {
        /// The node is not in the editor's current revision.
        case unknownNode
        /// setAtom on a node that is not an atom, or a value its kind
        /// cannot hold.
        case notAnAtom
        /// append into a node that is not a list or a call.
        case notAList
        /// The edit has no place in the text (a node with no span).
        case noSpan
        /// The result reads worse than the original: an unbalanced
        /// delimiter, an unfinished string or comment.
        case damaged
        /// The re-read tree is not the edited one: a node outside the
        /// edit moved, vanished or changed, or the content did not read
        /// as what it was put in for.
        case structureChanged
        /// replaceText's anchor is absent, or occurs more than once.
        case anchor
        /// The re-read text could not be loaded.
        case unreadable
    }
    public let reason: Reason
    public let message: String
    public init(reason: Reason, message: String) { self.reason = reason; self.message = message }
    public var description: String { "code-edit refused (\(reason)): \(message)" }
}

/// A registration on the change feed; `cancel()` or dropping it ends it.
public final class CodeEditorObservation {
    fileprivate var cancelAction: (() -> Void)?
    /// An observation that runs CANCEL once, when cancelled or dropped — for
    /// any `StructureEditor`'s feed.
    public init(_ cancel: @escaping () -> Void) { cancelAction = cancel }
    public func cancel() { cancelAction?(); cancelAction = nil }
    deinit { cancel() }
}

/// The technique: spec:doc-swift-code-editing#one-splice (implements) “An edit is one splice, read again”.
public final class CodeEditor: StructureEditor {
    /// The path given at creation: the file element's @path / @name.
    public let path: String?

    private var snapshot: CodeSnapshot
    /// NodeID per element index of `snapshot`.
    private var ids: [NodeID]
    private var indexOf: [NodeID: Int]
    private var nextID = 1
    public private(set) var revision = 0

    private struct Entry {
        var splices: [Splice]          // as applied, each with what it removed
        var removed: [[Unicode.Scalar]]
        var idsBefore: [NodeID]
        var idsAfter: [NodeID]
        var inserted: [NodeID]
        var changed: [NodeID]
    }
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []

    private struct Pending {
        var depth = 0
        var start: (CodeSnapshot, [NodeID], [NodeID: Int], Int, Int)
        var entry: Entry
    }
    private var pending: Pending?

    private var observers: [Int: (ChangeBatch) -> Void] = [:]
    private var nextObserver = 0

    // MARK: - Opening and writing

    public init(text: String, path: String? = nil) throws {
        self.path = path
        snapshot = try CodeSnapshot(scalars: Array(text.unicodeScalars), path: path)
        ids = []
        indexOf = [:]
        ids = snapshot.elements.indices.map { _ in mint() }
        reindex()
    }

    /// Open the file at URL (UTF-8, as CodeDocument reads it).
    public convenience init(contentsOf url: URL, path: String? = nil) throws {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw XDMError(.FODC0006, "code-dom: \(url.path) is not UTF-8")
        }
        try self.init(text: text, path: path ?? url.lastPathComponent)
    }

    /// The file's text as it now stands.
    public var text: String { snapshot.text }

    /// The current revision's code DOM. Its nodes are this revision's: after
    /// an edit, look a node up again by its NodeID.
    public var code: CodeDocument { snapshot.document }

    public func write(to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // MARK: - Identity

    /// The ID of NODE, an element of the CURRENT revision's document.
    public func id(of node: any XDMNode) -> NodeID? {
        snapshot.index(of: node).map { ids[$0] }
    }

    /// The node ID names in the current revision, or nil once it is retired.
    public func node(_ id: NodeID) -> (any XDMNode)? {
        indexOf[id].map { snapshot.xdm[$0] }
    }

    public func contains(_ id: NodeID) -> Bool { indexOf[id] != nil }

    /// The elements an XPath over the current document selects.
    public func select(_ xpath: String) throws -> [NodeID] {
        try code.document.query(xpath).compactMap { $0.node.flatMap(id(of:)) }
    }

    public func first(_ xpath: String) throws -> NodeID? { try select(xpath).first }

    public func parent(of id: NodeID) -> NodeID? {
        guard let i = indexOf[id], snapshot.elements[i].parent >= 0 else { return nil }
        return ids[snapshot.elements[i].parent]
    }

    /// The element children, in order.
    public func children(of id: NodeID) -> [NodeID] {
        guard let i = indexOf[id] else { return [] }
        return snapshot.children(of: i).map { ids[$0] }
    }

    /// The node's own source text: its tokens, without the comments it owns.
    public func source(of id: NodeID) -> String? {
        guard let i = indexOf[id], let r = snapshot.elements[i].raw else { return nil }
        return snapshot.slice(r.start, r.end)
    }

    /// Where the node's own tokens are in `text`, in Unicode scalars: what
    /// an editor view highlights.
    public func range(of id: NodeID) -> Range<Int>? {
        guard let i = indexOf[id], let r = snapshot.elements[i].raw else { return nil }
        return r.start..<r.end
    }

    /// The node's tag (`call`, `string`, `keyword`, …) and an attribute.
    public func tag(of id: NodeID) -> String? { indexOf[id].map { snapshot.elements[$0].tag } }

    public func attribute(_ name: String, of id: NodeID) -> String? {
        indexOf[id].flatMap { i in snapshot.elements[i].attributes.first { $0.name == name }?.value }
    }

    // MARK: - Edits

    /// Set an atom's value through its LENS — the token is re-rendered from
    /// VALUE as its kind writes it, in its own raw span, so the comments
    /// and whitespace around it stay and its identity is kept: a string is
    /// quoted and escaped, a keyword gains its colon, a symbol or number is
    /// written as given, a character as `#\` VALUE.
    @discardableResult
    public func setAtom(_ id: NodeID, to value: String) throws -> ChangeBatch {
        let i = try index(id)
        let tag = snapshot.elements[i].tag
        let rendered: String
        switch tag {
        case "string", "docstring":
            rendered = "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case "keyword":
            rendered = value.hasPrefix(":") ? value : ":" + value
        case "symbol", "integer", "float", "ratio", "number":
            rendered = value
        case "character":
            rendered = "#\\" + value
        default:
            throw CodeEditRefusal(reason: .notAnAtom, message: "a \(tag) is not an atom")
        }
        return try edit(.replace, i, rendered, keep: true, keepTag: tag, nesting: true)
    }

    /// Replace the node's tokens with SOURCE, in place: the comments it owns
    /// stay, and so does its identity (the outermost node SOURCE reads as).
    /// Refused when it moves existing code to another list, unless
    /// ALLOW-RESTRUCTURE.
    @discardableResult
    public func replace(_ id: NodeID, with source: String,
                        allowRestructure: Bool = false) throws -> ChangeBatch {
        try edit(.replace, try index(id), source, keep: true, nesting: !allowRestructure)
    }

    /// Replace OLD — exactly once inside the node and the comments it owns —
    /// with NEW (lossless-edit's :replace-in).
    /// Refused when it moves existing code to another list, unless
    /// ALLOW-RESTRUCTURE (lossless-edit's motivating case: an `incf` taken
    /// out of its `loop` by moving one paren).
    @discardableResult
    public func replaceText(in id: NodeID, _ old: String, with new: String,
                            allowRestructure: Bool = false) throws -> ChangeBatch {
        let i = try index(id)
        guard let span = snapshot.elements[i].span else {
            throw CodeEditRefusal(reason: .noSpan, message: "the node has no span")
        }
        let o = Array(old.unicodeScalars)
        let hits = occurrences(o, in: span.start..<span.end)
        guard hits.count == 1, let at = hits.first else {
            throw CodeEditRefusal(reason: .anchor, message: hits.isEmpty
                ? "old text not found in the node: \(old)"
                : "old text occurs \(hits.count) times in the node: \(old)")
        }
        return try apply(Splice(from: at, to: at + o.count, insert: Array(new.unicodeScalars)),
                         nesting: !allowRestructure)
    }

    /// Insert SOURCE (one or more forms) before the node, as a sibling.
    @discardableResult
    public func insert(_ source: String, before id: NodeID) throws -> ChangeBatch {
        try edit(.insertBefore, try index(id), source)
    }

    /// Insert SOURCE (one or more forms) after the node, as a sibling.
    @discardableResult
    public func insert(_ source: String, after id: NodeID) throws -> ChangeBatch {
        try edit(.insertAfter, try index(id), source)
    }

    /// Append SOURCE (one or more forms) as the last element of a list or
    /// call: after its last child, lined up with it, or inside the parens
    /// of an empty one.
    @discardableResult
    public func append(_ source: String, to id: NodeID) throws -> ChangeBatch {
        let i = try index(id)
        let tag = snapshot.elements[i].tag
        if let r = snapshot.elements[i].raw,
           snapshot.scalars[r.start..<r.end].filter({ !SourceParser.isWhitespace($0) })
               .elementsEqual(["(", ")"]) {
            // `()` reads as NIL, an atom: it BECOMES the list, in place
            return try edit(.replace, i, "(" + source + ")", keep: true)
        }
        if let last = snapshot.children(of: i).last {
            return try edit(.insertAfter, last, source)
        }
        guard let r = snapshot.elements[i].raw, r.end - r.start >= 2,
              snapshot.scalars[r.end - 1] == ")" else {
            throw CodeEditRefusal(reason: .notAList, message: "a \(tag) has no list to append to")
        }
        return try apply(Splice(from: r.end - 1, to: r.end - 1, insert: Array(source.unicodeScalars)))
    }

    /// Delete the node, and the line it stands alone on or the space beside
    /// it; a top-level form takes the comments it owns.
    @discardableResult
    public func delete(_ id: NodeID) throws -> ChangeBatch {
        try edit(.delete, try index(id), "")
    }

    /// In a property list (`(defsystem "x" :version "1" …)`), make KEY's
    /// value SOURCE: the value after `:key` is replaced in place, or
    /// `:key SOURCE` is appended when the key is absent. KEY is the
    /// keyword's name, with or without its colon, in any case.
    @discardableResult
    public func setProperty(_ key: String, to source: String, in form: NodeID) throws -> ChangeBatch {
        let name = (key.hasPrefix(":") ? String(key.dropFirst()) : key).uppercased()
        let kids = children(of: form)
        if let k = kids.firstIndex(where: { tag(of: $0) == "keyword" && attribute("name", of: $0) == name }),
           k + 1 < kids.count {
            return try replace(kids[k + 1], with: source)
        }
        return try append(":" + name.lowercased() + " " + source, to: form)
    }

    // MARK: - Transactions, undo, the feed

    /// Run BODY's edits as ONE transaction: one batch on the feed and one
    /// undo step. A throw undoes every edit BODY made, and is rethrown.
    /// Returns the batch (nil when BODY changed nothing).
    @discardableResult
    public func transaction(_ body: (CodeEditor) throws -> Void) throws -> ChangeBatch? {
        if pending != nil {
            pending!.depth += 1
            defer { pending!.depth -= 1 }
            try body(self)
            return nil
        }
        pending = Pending(start: (snapshot, ids, indexOf, revision, nextID),
                          entry: Entry(splices: [], removed: [], idsBefore: ids, idsAfter: ids,
                                       inserted: [], changed: []))
        do {
            try body(self)
        } catch {
            let (s, i, x, r, n) = pending!.start
            snapshot = s; ids = i; indexOf = x; revision = r; nextID = n
            pending = nil
            throw error
        }
        var entry = pending!.entry
        pending = nil
        guard !entry.splices.isEmpty else { return nil }
        entry.idsAfter = ids
        let live = Set(ids)
        entry.inserted = entry.inserted.filter(live.contains)
        entry.changed = entry.changed.filter(live.contains)
        undoStack.append(entry)
        redoStack.removeAll()
        let batch = makeBatch(.edit, entry, forward: true)
        publish(batch)
        return batch
    }

    public var canUndo: Bool { pending == nil && !undoStack.isEmpty }
    public var canRedo: Bool { pending == nil && !redoStack.isEmpty }

    /// Undo the last transaction: its inverse splices, in reverse, and the
    /// IDs as they were before it — retired nodes come back as themselves.
    @discardableResult
    public func undo() throws -> ChangeBatch? {
        guard canUndo, let entry = undoStack.popLast() else { return nil }
        var scalars = snapshot.scalars
        for (s, removed) in zip(entry.splices, entry.removed).reversed() {
            scalars.replaceSubrange(s.from..<(s.from + s.insert.count), with: removed)
        }
        try restore(scalars, entry.idsBefore)
        redoStack.append(entry)
        let batch = makeBatch(.undo, entry, forward: false)
        publish(batch)
        return batch
    }

    @discardableResult
    public func redo() throws -> ChangeBatch? {
        guard canRedo, let entry = redoStack.popLast() else { return nil }
        var scalars = snapshot.scalars
        for s in entry.splices { scalars.replaceSubrange(s.from..<s.to, with: s.insert) }
        try restore(scalars, entry.idsAfter)
        undoStack.append(entry)
        let batch = makeBatch(.redo, entry, forward: true)
        publish(batch)
        return batch
    }

    /// Register HANDLER for every batch, after it is applied.
    public func observe(_ handler: @escaping (ChangeBatch) -> Void) -> CodeEditorObservation {
        let key = nextObserver
        nextObserver += 1
        observers[key] = handler
        return CodeEditorObservation { [weak self] in self?.observers[key] = nil }
    }

    // MARK: - The machinery

    private func mint() -> NodeID {
        defer { nextID += 1 }
        return NodeID(rawValue: nextID)
    }

    private func reindex() {
        indexOf = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
    }

    private func index(_ id: NodeID) throws -> Int {
        guard let i = indexOf[id] else {
            throw CodeEditRefusal(reason: .unknownNode, message: "\(id) is not in revision \(revision)")
        }
        return i
    }

    private func occurrences(_ needle: [Unicode.Scalar], in range: Range<Int>) -> [Int] {
        guard !needle.isEmpty, range.count >= needle.count else { return [] }
        let s = snapshot.scalars
        return (range.lowerBound...(range.upperBound - needle.count)).filter {
            s[$0..<($0 + needle.count)].elementsEqual(needle)
        }
    }

    private func edit(_ op: SpanOp, _ i: Int, _ content: String, keep: Bool = false,
                      keepTag: String? = nil, nesting: Bool = false) throws -> ChangeBatch {
        let scalars = Array(content.unicodeScalars)
        if op != .delete {
            // the content alone must read, undamaged, as forms
            let parsed = SourceParser.parse(scalars)
            let forms = parsed.forms.filter { !$0.isComment }
            var damaged = parsed.recoveredP
            func walk(_ p: PNode) { if p.kind == .error || p.incompleteP { damaged = true }; p.children.forEach(walk) }
            parsed.forms.forEach(walk)
            guard !damaged, !forms.isEmpty, op != .replace || forms.count == 1 else {
                throw CodeEditRefusal(reason: keepTag != nil && !damaged ? .notAnAtom : .damaged,
                                      message: forms.isEmpty
                    ? "the content reads as no form: \(content)"
                    : damaged ? "the content does not read cleanly: \(content)"
                              : "a replacement must read as ONE form: \(content)")
            }
        }
        guard let splice = snapshot.spanSplice(op, i, scalars) else {
            throw CodeEditRefusal(reason: .noSpan, message: "the node has no span in the text")
        }
        return try apply(splice, keep: keep ? i : nil, keepTag: keepTag, nesting: nesting)
    }

    /// Apply SPLICE: re-read, check, commit — or refuse with nothing changed.
    @discardableResult
    private func apply(_ splice: Splice, keep: Int? = nil, keepTag: String? = nil,
                       nesting: Bool = false) throws -> ChangeBatch {
        let old = snapshot
        var scalars = old.scalars
        let removed = Array(scalars[splice.from..<splice.to])
        scalars.replaceSubrange(splice.from..<splice.to, with: splice.insert)
        let new: CodeSnapshot
        do {
            new = try CodeSnapshot(scalars: scalars, path: path)
        } catch {
            throw CodeEditRefusal(reason: .unreadable, message: "\(error)")
        }
        guard new.damage <= old.damage else {
            throw CodeEditRefusal(reason: .damaged, message:
                "the edit leaves the text damaged — an unbalanced delimiter or an unfinished string or comment")
        }
        if nesting { try checkNesting(old, new, splice) }
        let m = try match(old, new, splice, keep: keep, keepTag: keepTag)

        // commit
        let before = ids
        var newIDs = [NodeID?](repeating: nil, count: new.elements.count)
        for (o, n) in m.map { newIDs[n] = before[o] }
        var created: [NodeID] = []
        var made = Set<Int>()
        var inserted: [NodeID] = []
        for k in newIDs.indices where newIDs[k] == nil {
            let id = mint()
            newIDs[k] = id
            created.append(id)
            made.insert(k)
            // preorder: a parent is numbered first, so a root of what the
            // edit made is a new node whose parent is not new
            let p = new.elements[k].parent
            if p >= 0, !made.contains(p) { inserted.append(id) }
        }
        snapshot = new
        ids = newIDs.map { $0! }
        reindex()
        revision += 1
        let mapped = Set(m.keys)
        let retired = before.indices.filter { !mapped.contains($0) }.map { before[$0] }
        var changed = [before[0]] + m.containing.map { before[$0] }   // the file contains every edit
        if let keep, m[keep] != nil { changed.append(before[keep]) }

        let piece = Splice(from: splice.from, to: splice.to, insert: splice.insert)
        if pending != nil {
            pending!.entry.splices.append(piece)
            pending!.entry.removed.append(removed)
            pending!.entry.inserted += inserted
            pending!.entry.changed += changed.filter { !pending!.entry.changed.contains($0) }
            pending!.entry.idsAfter = ids
            return ChangeBatch(reason: .edit, revision: revision,
                               splices: [TextSplice(offset: splice.from, removed: string(removed),
                                                    inserted: string(splice.insert))],
                               inserted: inserted, created: created, retired: retired, changed: changed)
        }
        let entry = Entry(splices: [piece], removed: [removed], idsBefore: before, idsAfter: ids,
                          inserted: inserted, changed: changed)
        undoStack.append(entry)
        redoStack.removeAll()
        let batch = makeBatch(.edit, entry, forward: true)
        publish(batch)
        return batch
    }

    private struct Match {
        var map: [Int: Int] = [:]          // old element index -> new
        var containing: [Int] = []         // old indices that contain the edit
        subscript(_ o: Int) -> Int? { map[o] }
        var keys: Dictionary<Int, Int>.Keys { map.keys }
    }

    /// The re-read check, and identity: find every old node outside the
    /// splice in the new tree by its raw span (shifted past the splice),
    /// tag and attributes, and every node containing it by its start, its
    /// shifted end and its tag; then require each found node's parent to
    /// be its old parent's counterpart, and every unfound new node to lie
    /// inside the inserted text.
    private func match(_ old: CodeSnapshot, _ new: CodeSnapshot, _ s: Splice,
                       keep: Int?, keepTag: String?) throws -> Match {
        let delta = s.insert.count - (s.to - s.from)
        struct Key: Hashable { let start: Int, end: Int, tag: String }
        var byKey: [Key: [Int]] = [:]
        for (k, e) in new.elements.enumerated() {
            guard let r = e.raw else { continue }
            byKey[Key(start: r.start, end: r.end, tag: e.tag), default: []].append(k)
        }
        var used = Set<Int>()
        func take(_ key: Key, _ accept: (Int) -> Bool = { _ in true }) -> Int? {
            guard let k = byKey[key]?.first(where: { !used.contains($0) && accept($0) }) else { return nil }
            used.insert(k)
            return k
        }
        func refuse(_ why: String) -> CodeEditRefusal {
            CodeEditRefusal(reason: .structureChanged, message: why)
        }
        func describe(_ e: CodeSnapshot.Element, _ snap: CodeSnapshot) -> String {
            let name = e.attributes.first { $0.name == "name" || $0.name == "value" }?.value
            let text = e.raw.map { snap.slice($0.start, min($0.end, $0.start + 40)) } ?? ""
            return "\(e.tag)\(name.map { "[\($0)]" } ?? "") «\(text)»"
        }

        let lo = s.from, hi = s.from + s.insert.count
        func boundaryWrapper(_ e: CodeSnapshot.Element, _ rs: Int, _ re: Int) -> Int? {
            new.elements.indices.first { k in
                guard !used.contains(k), new.elements[k].tag == e.tag,
                      let r = new.elements[k].raw else { return false }
                return (r.start == rs || r.start == lo) && (r.end == re || r.end == hi)
                    && (r.start, r.end) != (rs, re)
            }.map { used.insert($0); return $0 }
        }

        var m = Match()
        // a wrapper (body, params, slots) whose children the edit removed
        // is still there, with no span: its parent's spanless child of
        // its tag
        func emptiedWrapper(_ e: CodeSnapshot.Element) -> Int? {
            guard let np = m.map[e.parent] else { return nil }
            return new.elements.indices.first {
                !used.contains($0) && new.elements[$0].raw == nil
                    && new.elements[$0].parent == np && new.elements[$0].tag == e.tag
            }.map { used.insert($0); return $0 }
        }
        m.map[0] = 0
        used.insert(0)
        for (o, e) in old.elements.enumerated() where o > 0 {
            if o == keep { continue }
            guard let (rs, re) = e.raw else { continue }    // spanless: no text to find it by
            let before = re <= s.from
            let after = !before && rs >= s.to
            if before || after {
                let key = after ? Key(start: rs + delta, end: re + delta, tag: e.tag)
                                : Key(start: rs, end: re, tag: e.tag)
                if let k = take(key, { new.elements[$0].attributes.elementsEqual(e.attributes, by: ==) }) {
                    m.map[o] = k
                } else if re == s.from || rs == s.to,
                          let k = boundaryWrapper(e, before ? rs : rs + delta, before ? re : re + delta) {
                    // a WRAPPER (body, params) spans its children, so one
                    // beside the edit grows over what was inserted there
                    m.map[o] = k
                    m.containing.append(o)
                } else {
                    throw refuse("\(describe(e, old)) outside the edit is not found again")
                }
            } else if rs <= s.from && re >= s.to && (rs < s.from || re > s.to) {
                if let k = take(Key(start: rs, end: re + delta, tag: e.tag)) ?? emptiedWrapper(e) {
                    m.map[o] = k
                    m.containing.append(o)
                } else {
                    throw refuse("\(describe(e, old)), which contains the edit, is not found again")
                }
            }
            // else inside the splice: retired
        }
        // a node with no span has no text to be found by: it is its parent's
        // child of that tag, in order
        for (o, e) in old.elements.enumerated() where e.raw == nil && o > 0 && o != keep {
            guard let np = m.map[e.parent] else { continue }
            if let k = new.elements.indices.first(where: {
                !used.contains($0) && new.elements[$0].raw == nil
                    && new.elements[$0].parent == np && new.elements[$0].tag == e.tag
            }) {
                used.insert(k)
                m.map[o] = k
            }
        }
        if let keep {
            // in place: the outermost new node over exactly the new tokens
            var k = new.elements.indices.first { k in
                !used.contains(k) && new.elements[k].raw.map { $0.start == lo && $0.end == hi } == true
            }
            if let keepTag, let found = k, new.elements[found].tag != keepTag { k = nil }
            guard let k else {
                throw CodeEditRefusal(reason: keepTag != nil ? .notAnAtom : .structureChanged, message:
                    "the new text does not read as one \(keepTag ?? "node") in the node's place")
            }
            used.insert(k)
            m.map[keep] = k
        }
        // the same nesting outside the edit
        for (o, k) in m.map where o > 0 {
            let op = old.elements[o].parent, np = new.elements[k].parent
            guard let want = m.map[op], want == np else {
                throw refuse("\(describe(old.elements[o], old)) is no longer where it was: the edit changes the nesting of existing code")
            }
        }
        // nothing new outside the inserted text
        for k in new.elements.indices where !used.contains(k) {
            if new.elements[k].raw == nil {
                if !used.contains(new.elements[k].parent) { continue }   // inside a new subtree
                // a wrapper the edit emptied by deleting it whole
                let np = new.elements[k].parent
                if let op = m.map.first(where: { $0.value == np })?.key,
                   old.elements.indices.contains(where: {
                       m.map[$0] == nil && old.elements[$0].parent == op
                           && old.elements[$0].tag == new.elements[k].tag
                   }) { continue }
                throw refuse("\(describe(new.elements[k], new)) reads as a node with no span (a top-level atom has none): it cannot be found in the text")
            }
            guard let r = new.elements[k].raw, r.start >= lo, r.end <= hi else {
                throw refuse("\(describe(new.elements[k], new)) appeared outside the inserted text")
            }
        }
        return m
    }

    /// The nesting check over the top-level form the splice lies in, from
    /// the comments it owns to its last token, before and after.
    private func checkNesting(_ old: CodeSnapshot, _ new: CodeSnapshot, _ s: Splice) throws {
        let delta = s.insert.count - (s.to - s.from)
        guard let top = old.children(of: 0).first(where: { k in
            old.elements[k].raw.map { $0.start <= s.from && s.to <= $0.end } == true
        }), let raw = old.elements[top].raw else { return }
        let ts = min(old.ownedStart(top), raw.start), te = raw.end
        let before = Array(old.scalars[ts..<te]), after = Array(new.scalars[ts..<(te + delta)])
        guard let moved = CodeNesting.changes(before: before, after: after) else {
            throw CodeEditRefusal(reason: .structureChanged, message:
                "the edited region is too large to align; nesting not compared")
        }
        if !moved.isEmpty {
            throw CodeEditRefusal(reason: .structureChanged, message:
                "the edit changes the NESTING of existing code — \(moved.prefix(5).joined(separator: ", ")) moved; pass allowRestructure if it is deliberate")
        }
    }

    private func restore(_ scalars: [Unicode.Scalar], _ restoredIDs: [NodeID]) throws {
        let new = try CodeSnapshot(scalars: scalars, path: path)
        guard new.elements.count == restoredIDs.count else {
            throw CodeEditRefusal(reason: .structureChanged, message:
                "the restored text reads as \(new.elements.count) nodes, not \(restoredIDs.count)")
        }
        snapshot = new
        ids = restoredIDs
        reindex()
        revision += 1
    }

    private func makeBatch(_ reason: ChangeBatch.Reason, _ e: Entry, forward: Bool) -> ChangeBatch {
        let before = Set(e.idsBefore), after = Set(e.idsAfter)
        let made = e.idsAfter.filter { !before.contains($0) }
        let gone = e.idsBefore.filter { !after.contains($0) }
        let splices: [TextSplice]
        if forward {
            splices = zip(e.splices, e.removed).map {
                TextSplice(offset: $0.from, removed: string($1), inserted: string($0.insert))
            }
        } else {
            splices = zip(e.splices, e.removed).reversed().map {
                TextSplice(offset: $0.from, removed: string($0.insert), inserted: string($1))
            }
        }
        let inserted: [NodeID]
        if forward {
            inserted = e.inserted
        } else {
            // the roots of what comes back: retired nodes whose parent stayed
            let back = Set(gone)
            inserted = e.idsBefore.enumerated().compactMap { k, id in
                guard back.contains(id) else { return nil }
                let p = snapshot.elements[k].parent
                return p >= 0 && !back.contains(ids[p]) ? id : nil
            }
        }
        return ChangeBatch(reason: reason, revision: revision, splices: splices, inserted: inserted,
                           created: forward ? made : gone, retired: forward ? gone : made,
                           changed: e.changed)
    }

    private func publish(_ batch: ChangeBatch) {
        for key in observers.keys.sorted() { observers[key]?(batch) }
    }

    private func string(_ s: [Unicode.Scalar]) -> String {
        String(String.UnicodeScalarView(s))
    }
}
