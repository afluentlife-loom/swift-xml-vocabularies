// StructureEditor.swift — ONE editing surface over source files of any
// language the package reads: CodeEditor (Common Lisp, here) and
// SwiftSyntaxEditor (Swift, in SwiftSyntaxDOM) both conform, so a consumer —
// an MCP tool surface, an editor view — treats a .lisp and a .swift document
// the same way: select by XPath, read a node's source and range, edit through
// the node, undo, observe the change feed.
//
// The shared vocabulary is CodeEditor's: NodeID, TextSplice, ChangeBatch,
// CodeEditRefusal, CodeEditorObservation. The guarantees are the same three
// in both: LOSSLESS (only an edit's characters are new), IDENTITY (untouched
// nodes keep their IDs), REFUSE RATHER THAN CORRUPT (a refused edit changes
// nothing).
//
// OFFSETS. Every offset an editor reports — `range(of:)`, a TextSplice's
// `offset` — counts Unicode SCALARS, the code DOM's unit. AppKit text views
// count UTF-16 code units; `TextOffsets` converts at that boundary, and is
// the one place that does.

import Foundation
import XDM

public protocol StructureEditor: AnyObject {
    /// The path given at creation: the file element's @path / @name.
    var path: String? { get }
    /// The file's text as it now stands.
    var text: String { get }
    /// Bumped by every applied batch (edit, undo, redo).
    var revision: Int { get }
    func write(to url: URL) throws

    // Identity and selection
    func id(of node: any XDMNode) -> NodeID?
    func node(_ id: NodeID) -> (any XDMNode)?
    func contains(_ id: NodeID) -> Bool
    func select(_ xpath: String) throws -> [NodeID]
    func first(_ xpath: String) throws -> NodeID?
    func parent(of id: NodeID) -> NodeID?
    func children(of id: NodeID) -> [NodeID]
    func source(of id: NodeID) -> String?
    func range(of id: NodeID) -> Range<Int>?
    func tag(of id: NodeID) -> String?
    func attribute(_ name: String, of id: NodeID) -> String?

    // Edits: each returns its batch, or throws CodeEditRefusal with nothing changed
    @discardableResult func setAtom(_ id: NodeID, to value: String) throws -> ChangeBatch
    @discardableResult func replace(_ id: NodeID, with source: String,
                                    allowRestructure: Bool) throws -> ChangeBatch
    @discardableResult func replaceText(in id: NodeID, _ old: String, with new: String,
                                        allowRestructure: Bool) throws -> ChangeBatch
    @discardableResult func insert(_ source: String, before id: NodeID) throws -> ChangeBatch
    @discardableResult func insert(_ source: String, after id: NodeID) throws -> ChangeBatch
    @discardableResult func append(_ source: String, to id: NodeID) throws -> ChangeBatch
    @discardableResult func delete(_ id: NodeID) throws -> ChangeBatch
    /// The language's key/value: a Lisp plist's `:key value`, a Swift call's
    /// `key: value` argument.
    @discardableResult func setProperty(_ key: String, to source: String,
                                        in form: NodeID) throws -> ChangeBatch

    // Transactions, history, the feed
    @discardableResult func transaction(_ body: (Self) throws -> Void) throws -> ChangeBatch?
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    @discardableResult func undo() throws -> ChangeBatch?
    @discardableResult func redo() throws -> ChangeBatch?
    func observe(_ handler: @escaping (ChangeBatch) -> Void) -> CodeEditorObservation
}

extension StructureEditor {
    @_disfavoredOverload @discardableResult
    public func replace(_ id: NodeID, with source: String) throws -> ChangeBatch {
        try replace(id, with: source, allowRestructure: false)
    }

    @_disfavoredOverload @discardableResult
    public func replaceText(in id: NodeID, _ old: String, with new: String) throws -> ChangeBatch {
        try replaceText(in: id, old, with: new, allowRestructure: false)
    }

    /// The node's range in UTF-16 code units: what an NSTextView selects.
    public func utf16Range(of id: NodeID) -> Range<Int>? {
        guard let r = range(of: id) else { return nil }
        let offsets = TextOffsets(text)
        return offsets.utf16(r.lowerBound)..<offsets.utf16(r.upperBound)
    }
}

/// Unicode-scalar offsets ↔ UTF-16 offsets, for one text: the boundary
/// between the code DOM's unit and AppKit's.
public struct TextOffsets: Sendable {
    /// utf16Before[k] = the UTF-16 offset of scalar k (count + 1 entries).
    private let utf16Before: [Int]

    public init(_ text: String) {
        var table: [Int] = []
        table.reserveCapacity(text.unicodeScalars.count + 1)
        var u = 0
        for s in text.unicodeScalars {
            table.append(u)
            u += s.utf16.count
        }
        table.append(u)
        utf16Before = table
    }

    /// The UTF-16 offset of scalar offset SCALAR.
    public func utf16(_ scalar: Int) -> Int { utf16Before[scalar] }

    /// The scalar offset at UTF-16 offset UTF16 (rounded down inside a pair).
    public func scalar(_ utf16: Int) -> Int {
        var lo = 0, hi = utf16Before.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if utf16Before[mid] <= utf16 { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// A splice's place in UTF-16, against the text it was made against:
    /// the NSRange to replace and the string to put there.
    public func utf16(_ splice: TextSplice) -> (location: Int, length: Int, replacement: String) {
        let start = utf16(splice.offset)
        return (start, splice.removed.utf16.count, splice.inserted)
    }
}
