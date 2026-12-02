// SwiftSyntaxEditor.swift — editing a Swift file THROUGH its code DOM,
// losslessly: CodeEditor's surface (the StructureEditor protocol) over
// swift-syntax. The port of the CL reference, src/swift-dom/editor.lisp in
// cl-xml-vocabularies; Tests/SwiftSyntaxDOMTests/EditorDifferentialTests
// holds the two to the same splices, NodeIDs and refusals over an edit
// script.
//
// THE GUARANTEES:
//   - LOSSLESS. An edit is a splice; only the characters it makes are new.
//     An edit then its undo is the original text.
//   - IDENTITY. Every element has a NodeID, never reused. A node outside an
//     edit keeps its ID; so does every node containing the edit, and the
//     node setAtom / replace changes in place. swift-syntax trees are
//     immutable, so this is a matching of the re-read tree to the old one,
//     not a property of the tree: hold NodeIDs, never nodes.
//   - THE RE-READ CHECK. After every splice the text is parsed again and the
//     edit is REFUSED — nothing changes — unless the parse is no more
//     damaged (no new missing tokens, no new unexpected nodes — swift-syntax
//     is lossless by construction, so damage, not re-read equality, is the
//     integrity question), every node outside the edit is found again under
//     its old parent's counterpart, and nothing new appears outside the
//     inserted text.
//   - ONE BATCH PER TRANSACTION on the change feed, and one undo step.
//
// Offsets count Unicode scalars (TextOffsets converts to UTF-16).
//
//     let editor = try SwiftSyntaxEditor(contentsOf: url)
//     let f = try editor.first("//func[@name='describe']/token[@kind='identifier']")!
//     try editor.setAtom(f, to: "summary")
//     let main = try editor.first("//func[@name='main']")!
//     try editor.append("print(\"done\")", to: main)
//     try editor.write(to: url)

import Foundation
import XDM
import XPath
import CodeDOM

public final class SwiftSyntaxEditor: StructureEditor {
    public let path: String?

    private var snapshot: SwiftSnapshot
    private var ids: [NodeID]
    private var indexOf: [NodeID: Int] = [:]
    private var nextID = 1
    public private(set) var revision = 0

    private struct Entry {
        var splices: [Splice] = []
        var removed: [[Unicode.Scalar]] = []
        var idsBefore: [NodeID]
        var idsAfter: [NodeID]
        var inserted: [NodeID] = []
        var changed: [NodeID] = []
    }
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []

    private struct Pending {
        var depth = 0
        var start: (SwiftSnapshot, [NodeID], [NodeID: Int], Int, Int)
        var entry: Entry
    }
    private var pending: Pending?

    private var observers: [Int: (ChangeBatch) -> Void] = [:]
    private var nextObserver = 0

    // MARK: - Opening and writing

    public init(text: String, path: String? = nil) {
        self.path = path
        snapshot = SwiftSnapshot(text: text, path: path)
        ids = []
        ids = snapshot.elements.indices.map { _ in mint() }
        reindex()
    }

    public convenience init(contentsOf url: URL, path: String? = nil) throws {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw XDMError(.FODC0006, "swift-dom: \(url.path) is not UTF-8")
        }
        self.init(text: text, path: path ?? url.lastPathComponent)
    }

    public var text: String { snapshot.text }

    /// The current revision's code DOM. Its nodes are this revision's.
    public var code: SwiftDocument { snapshot.document }

    public func write(to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // MARK: - Identity

    public func id(of node: any XDMNode) -> NodeID? {
        guard let n = node as? SyntaxDOMNode, n.elementIndex >= 0,
              n.elementIndex < snapshot.count, snapshot.elements[n.elementIndex].node === n
        else { return nil }
        return ids[n.elementIndex]
    }

    public func node(_ id: NodeID) -> (any XDMNode)? {
        indexOf[id].map { snapshot.elements[$0].node }
    }

    public func contains(_ id: NodeID) -> Bool { indexOf[id] != nil }

    public func select(_ xpath: String) throws -> [NodeID] {
        try code.document.query(xpath).compactMap { $0.node.flatMap(id(of:)) }
    }

    public func first(_ xpath: String) throws -> NodeID? { try select(xpath).first }

    public func parent(of id: NodeID) -> NodeID? {
        guard let i = indexOf[id], snapshot.elements[i].parent >= 0 else { return nil }
        return ids[snapshot.elements[i].parent]
    }

    public func children(of id: NodeID) -> [NodeID] {
        guard let i = indexOf[id] else { return [] }
        return snapshot.elements[i].children.map { ids[$0] }
    }

    public func source(of id: NodeID) -> String? {
        guard let i = indexOf[id] else { return nil }
        return snapshot.slice(snapshot.elements[i].start, snapshot.elements[i].end)
    }

    public func range(of id: NodeID) -> Range<Int>? {
        guard let i = indexOf[id] else { return nil }
        return snapshot.elements[i].start..<snapshot.elements[i].end
    }

    public func tag(of id: NodeID) -> String? { indexOf[id].map { snapshot.elements[$0].tag } }

    public func attribute(_ name: String, of id: NodeID) -> String? {
        guard let i = indexOf[id] else { return nil }
        if name == "start" { return String(snapshot.elements[i].start) }
        if name == "end" { return String(snapshot.elements[i].end) }
        return snapshot.attr(i, name)
    }

    // MARK: - Edits

    private static func escape(_ value: String) -> String {
        var out = ""
        for c in value.unicodeScalars {
            switch c {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    /// Set an atom's value, its identity kept: a token's text (it must stay
    /// a token of its kind), a plain string literal's content (quoted and
    /// escaped), a number's, a boolean's.
    @discardableResult
    public func setAtom(_ id: NodeID, to value: String) throws -> ChangeBatch {
        let i = try index(id)
        let tag = snapshot.elements[i].tag
        switch tag {
        case "token":
            return try edit(.replace, i, value, keep: true, keepTag: tag)
        case "string":
            let open = snapshot.elements[i].children.first { snapshot.isToken($0) }
            guard let open, snapshot.attr(open, "text") == "\"" else {
                throw CodeEditRefusal(reason: .notAnAtom,
                                      message: "only a plain \"…\" string literal takes a value")
            }
            return try edit(.replace, i, "\"" + Self.escape(value) + "\"", keep: true, keepTag: tag)
        case "integer", "float", "boolean", "nil":
            return try edit(.replace, i, value, keep: true, keepTag: tag)
        default:
            throw CodeEditRefusal(reason: .notAnAtom, message: "a \(tag) is not an atom")
        }
    }

    /// Replace the node's tokens with SOURCE, in place, its identity kept.
    /// Refused when existing code would change parents, unless
    /// ALLOW-RESTRUCTURE.
    @discardableResult
    public func replace(_ id: NodeID, with source: String,
                        allowRestructure: Bool = false) throws -> ChangeBatch {
        guard !source.isEmpty else {
            throw CodeEditRefusal(reason: .damaged, message: "a replacement must not be empty: delete the node")
        }
        return try edit(.replace, try index(id), source, keep: true, allowRestructure: allowRestructure)
    }

    /// Replace OLD — exactly once inside the node — with NEW.
    @discardableResult
    public func replaceText(in id: NodeID, _ old: String, with new: String,
                            allowRestructure: Bool = false) throws -> ChangeBatch {
        let i = try index(id)
        let o = Array(old.unicodeScalars)
        let hits = occurrences(o, in: snapshot.elements[i].start..<snapshot.elements[i].end)
        guard hits.count == 1, let at = hits.first else {
            throw CodeEditRefusal(reason: .anchor, message: hits.isEmpty
                ? "old text not found in the node: \(old)"
                : "old text occurs \(hits.count) times in the node: \(old)")
        }
        return try apply(Splice(from: at, to: at + o.count, insert: Array(new.unicodeScalars)),
                         allowRestructure: allowRestructure)
    }

    @discardableResult
    public func insert(_ source: String, before id: NodeID) throws -> ChangeBatch {
        try edit(.insertBefore, snapshot.siblingOf(try index(id)), source)
    }

    @discardableResult
    public func insert(_ source: String, after id: NodeID) throws -> ChangeBatch {
        try edit(.insertAfter, snapshot.siblingOf(try index(id)), source)
    }

    @discardableResult
    public func delete(_ id: NodeID) throws -> ChangeBatch {
        try edit(.delete, snapshot.siblingOf(try index(id)), "")
    }

    /// Append SOURCE as the last element of the node's collection: after its
    /// last element, or into an empty one.
    @discardableResult
    public func append(_ source: String, to id: NodeID) throws -> ChangeBatch {
        let i = try index(id)
        guard let list = snapshot.resolveList(i) else {
            throw CodeEditRefusal(reason: .notAList,
                                  message: "a \(snapshot.elements[i].tag) has no collection to append to")
        }
        if let last = snapshot.syntaxChildren(list).last {
            return try edit(.insertAfter, last, source)
        }
        guard let splice = snapshot.appendSplice(list, Array(source.unicodeScalars)) else {
            throw CodeEditRefusal(reason: .notAList,
                                  message: "no place to append in the empty \(snapshot.elements[list].kind)")
        }
        return try apply(splice)
    }

    /// In a call (or anything whose collection is an argument list), make the
    /// argument labelled KEY's value SOURCE: replaced in place, or
    /// `KEY: SOURCE` appended when there is none.
    @discardableResult
    public func setProperty(_ key: String, to source: String, in form: NodeID) throws -> ChangeBatch {
        let i = try index(form)
        guard let list = snapshot.resolveList(i), snapshot.elements[list].kind == "labeledExprList" else {
            throw CodeEditRefusal(reason: .notAList,
                                  message: "a \(snapshot.elements[i].tag) has no argument list")
        }
        if let arg = snapshot.syntaxChildren(list).first(where: { snapshot.attr($0, "label") == key }) {
            return try replace(ids[snapshot.syntaxChildren(arg)[0]], with: source)
        }
        return try append(key + ": " + source, to: ids[list])
    }

    // MARK: - Transactions, undo, the feed

    @discardableResult
    public func transaction(_ body: (SwiftSyntaxEditor) throws -> Void) throws -> ChangeBatch? {
        if pending != nil {
            pending!.depth += 1
            defer { pending!.depth -= 1 }
            try body(self)
            return nil
        }
        pending = Pending(start: (snapshot, ids, indexOf, revision, nextID),
                          entry: Entry(idsBefore: ids, idsAfter: ids))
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
        entry.inserted = entry.inserted.filter { indexOf[$0] != nil }
        entry.changed = entry.changed.filter { indexOf[$0] != nil }
        undoStack.append(entry)
        redoStack.removeAll()
        let batch = makeBatch(.edit, entry, forward: true)
        publish(batch)
        return batch
    }

    public var canUndo: Bool { pending == nil && !undoStack.isEmpty }
    public var canRedo: Bool { pending == nil && !redoStack.isEmpty }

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
                      keepTag: String? = nil, allowRestructure: Bool = false) throws -> ChangeBatch {
        try apply(snapshot.spanSplice(op, i, Array(content.unicodeScalars)),
                  keep: keep ? i : nil, keepTag: keepTag, allowRestructure: allowRestructure)
    }

    private static func string(_ s: [Unicode.Scalar]) -> String {
        var out = ""
        out.unicodeScalars.append(contentsOf: s)
        return out
    }

    /// Apply SPLICE: re-read, check, commit — or refuse with nothing changed.
    private func apply(_ splice: Splice, keep: Int? = nil, keepTag: String? = nil,
                       allowRestructure: Bool = false) throws -> ChangeBatch {
        let old = snapshot
        var scalars = old.scalars
        let removed = Array(scalars[splice.from..<splice.to])
        scalars.replaceSubrange(splice.from..<splice.to, with: splice.insert)
        let new = SwiftSnapshot(text: Self.string(scalars), path: path)
        guard new.missing <= old.missing, new.unexpected <= old.unexpected else {
            throw CodeEditRefusal(reason: .damaged, message:
                "the edit leaves the text damaged: \(new.missing) missing token(s), \(new.unexpected) unexpected (before: \(old.missing), \(old.unexpected))")
        }
        let (map, containing) = try SwiftMatch.match(old, new, splice, keep: keep, keepTag: keepTag,
                                                     allowRestructure: allowRestructure)

        // commit
        let before = ids
        var newIDs = [NodeID?](repeating: nil, count: new.count)
        for (o, k) in map { newIDs[k] = before[o] }
        var made = Set<Int>()
        var created: [NodeID] = [], inserted: [NodeID] = []
        for k in newIDs.indices where newIDs[k] == nil {
            let id = mint()
            newIDs[k] = id
            made.insert(k)
            created.append(id)
            let p = new.elements[k].parent
            if p >= 0, !made.contains(p) { inserted.append(id) }
        }
        snapshot = new
        ids = newIDs.map { $0! }
        reindex()
        revision += 1
        let retired = before.indices.filter { map[$0] == nil }.map { before[$0] }
        var changed: [NodeID] = []
        for id in [before[0]] + containing.map({ before[$0] })
            + (keep.flatMap { map[$0] != nil ? [before[$0]] : nil } ?? [])
        where !changed.contains(id) { changed.append(id) }

        if pending != nil {
            pending!.entry.splices.append(splice)
            pending!.entry.removed.append(removed)
            pending!.entry.inserted += inserted
            pending!.entry.changed += changed.filter { !pending!.entry.changed.contains($0) }
            pending!.entry.idsAfter = ids
            return ChangeBatch(reason: .edit, revision: revision,
                               splices: [TextSplice(offset: splice.from, removed: Self.string(removed),
                                                    inserted: Self.string(splice.insert))],
                               inserted: inserted, created: created, retired: retired, changed: changed)
        }
        let entry = Entry(splices: [splice], removed: [removed], idsBefore: before, idsAfter: ids,
                          inserted: inserted, changed: changed)
        undoStack.append(entry)
        redoStack.removeAll()
        let batch = makeBatch(.edit, entry, forward: true)
        publish(batch)
        return batch
    }

    private func restore(_ scalars: [Unicode.Scalar], _ restoredIDs: [NodeID]) throws {
        let new = SwiftSnapshot(text: Self.string(scalars), path: path)
        guard new.count == restoredIDs.count else {
            throw CodeEditRefusal(reason: .structureChanged, message:
                "the restored text reads as \(new.count) nodes, not \(restoredIDs.count)")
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
                TextSplice(offset: $0.from, removed: Self.string($1), inserted: Self.string($0.insert))
            }
        } else {
            splices = zip(e.splices, e.removed).reversed().map {
                TextSplice(offset: $0.from, removed: Self.string($0.insert), inserted: Self.string($1))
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
}
