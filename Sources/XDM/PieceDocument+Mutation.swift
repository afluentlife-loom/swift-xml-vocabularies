import Foundation

// The edit layer over the record/buffer substrate — the Swift port of
// the CL engine's src/dom/mutation.lisp, which implements
// docs/scaffold-mutation-spec.md §4–§8 there.
//
// The scaffold stays read-only and source-side; the MUTABLE document is
// a piece document, which already had every mechanism a mutable
// document needs (a buffer vector, a fresh-bytes buffer, growable
// columns, and a side table for records that cannot join a run). A
// scaffold enters edit mode through one whole-document blit
// (`PieceDocument.editable(_:)`).
//
// Three things ride beside the base columns (§4.3):
//
//  - NURSERY. New records are appended past the base count;
//    `nurseryStart` marks the boundary.
//  - CARD TABLE. A sorted vector of "parent whose child list changed";
//    `isRunDirty` is one binary search over it against `runEnds`.
//  - TOMBSTONES. Attribute removal marks the record kind 6; `attributes`
//    skips it and attrCounts keep counting slots, so the run stays
//    contiguous and no index scan is misled.
//
// Structural edits write parents / nextSiblings / firstChildren IN
// PLACE: the mutable document is private (the blit copies structure
// and shares only bytes), so there is nothing to shadow.

// MARK: - Refusals (§14bis.6, §14bis.7)

/// The one refusal an edit meets from the borrow discipline (§4.6.1
/// rule 1): its cover intersects a live borrow. ONE type with ONE
/// subtype distinction, as §14bis.6 has it — `editInsideReadExtent` is
/// the ROOT case, a live `ReadExtent.documentOrder` extent.
public struct BorrowConflict: Error, CustomStringConvertible {
    public enum Kind: Sendable, Equatable {
        /// The general form: a `withReadExtent` borrow is live.
        case conflictingBorrow
        /// The root-case subtype: a transform or evaluation is in
        /// progress, and nothing may move inside it.
        case editInsideReadExtent
    }
    public let kind: Kind
    public let operation: String

    public var description: String {
        switch kind {
        case .conflictingBorrow:
            return "\(operation) refused: a conflicting read borrow is live"
        case .editInsideReadExtent:
            return "\(operation) refused: a document-order read extent is live — "
                + "a transform or evaluation is in progress and nothing may move inside it"
        }
    }
}

/// An edit was handed a handle an unforwarded rebuild retired (§4.7
/// step 4, §14bis.7: `index == -1` AND a signal). Reads of such a
/// handle trap with the same explanation; see `PieceNode.live`.
public struct StaleNodeError: Error, CustomStringConvertible {
    public let operation: String
    public var description: String {
        "\(operation): the handle is stale — the run it addressed was rebuilt without forwarding"
    }
}

// MARK: - The borrow discipline (§4.6, §4.6.1, §14bis.5)

/// Read extents — SHARED borrows; every edit is an EXCLUSIVE one.
///
/// The CL engine's root read borrow is `*document-order-index*`, a
/// special variable bound for a transform or an XPath evaluation. A
/// task-local is the Swift form of a dynamically scoped binding, so
/// both kinds of borrow live here.
public enum ReadExtent {
    /// The ROOT case: bound for the extent of a transform or an
    /// evaluation, it covers every document and conflicts with every
    /// edit (`BorrowConflict.Kind.editInsideReadExtent`).
    @TaskLocal public static var documentOrder = false

    /// How many `withReadExtent` borrows are live. At `.root`
    /// granularity any live borrow conflicts with any edit, so the
    /// count is all v1 needs to know.
    @TaskLocal static var borrows = 0

    /// cl plan-0516: the fresh copies an edit inside a read extent may
    /// still touch, for the extent of `withEditsToFreshCopies'.
    @TaskLocal static var freshCopies: Set<ObjectIdentifier> = []
}

/// cl plan-0516, THE CARVE-OUT (XQUF 3.0 §5.6 Step 2): BODY may edit
/// DOCUMENTS inside a live read extent. Each must be a fresh copy
/// (`PieceDocument.freshCopy(of:)'), born inside the extent: no borrow
/// taken before it existed can cover it, and the copy modify expression
/// that made it is the only reader that holds it while its modify
/// clause's list is applied. Any other document is still refused.
public func withEditsToFreshCopies<T>(_ documents: [PieceDocument], _ body: () throws -> T) throws -> T {
    for d in documents where !d.isFreshCopy {
        throw BorrowConflict(kind: .editInsideReadExtent, operation: "an edit of a document no copy modify made")
    }
    let fresh = ReadExtent.freshCopies.union(documents.map(ObjectIdentifier.init))
    return try ReadExtent.$freshCopies.withValue(fresh) { try body() }
}

/// Which granularity of §4.6.1 rule 4 this build implements. DECLARED,
/// not inferred (§14bis.5): both values are correct, and a law cannot
/// otherwise tell a permitted choice from a defect.
public enum BorrowGranularity: Sendable, Equatable { case root, run }

/// Take a read borrow of NODE's logical subtree for the extent of BODY
/// (§4.6.1). Edits whose cover intersects it throw `BorrowConflict`; at
/// `.root` granularity that is every edit.
public func withReadExtent<T>(_ node: PieceNode, _ body: () throws -> T) rethrows -> T {
    try ReadExtent.$borrows.withValue(ReadExtent.borrows + 1) { try body() }
}

extension PieceDocument {
    /// v1 answers `.root` — "an evaluator that knows its scope is one
    /// subtree may borrow that subtree instead; nothing in v1 does".
    public static var borrowGranularity: BorrowGranularity { .root }

    /// The exclusive-borrow check every edit op takes, checked at run
    /// time rather than hoped for.
    static func checkEdit(_ operation: String, _ document: PieceDocument) throws {
        if ReadExtent.freshCopies.contains(ObjectIdentifier(document)) { return }
        if ReadExtent.documentOrder {
            throw BorrowConflict(kind: .editInsideReadExtent, operation: operation)
        }
        if ReadExtent.borrows > 0 {
            throw BorrowConflict(kind: .conflictingBorrow, operation: operation)
        }
    }
}

extension PieceNode {
    /// The live record index, or `StaleNodeError` — the throwing door
    /// every edit op goes through.
    func checkedIndex(_ operation: String) throws -> Int {
        guard index >= 0 else { throw StaleNodeError(operation: operation) }
        return index
    }
}

// MARK: - Edit mode, run ends, the card table, the two flags

extension PieceDocument {
    /// Enter edit mode: the run-ends column, filled from the links of a
    /// document that has so far only been built — whose records are in
    /// pre-order, late attributes included (they arrive while their
    /// element is still open). Everything present is BASE.
    func enterEditMode() {
        guard runEnds == nil else { return }
        runEnds = [Int32](repeating: 0, count: kinds.count)
        fillRunEnds(0, kinds.count)
        nurseryStart = kinds.count
    }

    /// One past the last record of I's run. The DOCUMENT record's run is
    /// always [0, count) — answered, never stored.
    func runEnd(_ i: Int) -> Int {
        kinds[i] == 0 ? kinds.count : Int(runEnds![i])
    }

    /// Fill run ends for the pre-order block [START, END) whose parent
    /// links are written: a record's run ends where the first record
    /// that is not its descendant begins.
    func fillRunEnds(_ start: Int, _ end: Int) {
        var stack: [Int] = []
        for k in start..<end {
            while let top = stack.last, Int(parents[k]) != top {
                runEnds![top] = Int32(k)
                stack.removeLast()
            }
            stack.append(k)
        }
        for top in stack { runEnds![top] = Int32(end) }
    }

    /// Lower bound: the position of the first card entry >= INDEX.
    private func cardPosition(_ index: Int) -> Int {
        var lo = 0, hi = cards.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Int(cards[mid]) < index { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Record INDEX as a parent whose child list changed — sorted and
    /// deduplicated.
    func noteCard(_ index: Int) {
        let pos = cardPosition(index)
        if pos < cards.count, Int(cards[pos]) == index { return }
        cards.insert(Int32(index), at: pos)
    }

    /// Does any recorded edit fall inside record I's run? NIL-cost when
    /// the table is empty, one binary search otherwise.
    func isRunDirty(_ i: Int) -> Bool {
        guard !cards.isEmpty else { return false }
        let pos = cardPosition(i)
        return pos < cards.count && Int(cards[pos]) < runEnd(i)
    }

    /// Has this document any edit layer at all? EXACT, not sticky
    /// (§14bis.2): three O(1) terms, recomputed — so reviving the last
    /// tombstone on an otherwise-unedited document returns it to false,
    /// and §6.8's order-by-index guard is RECOVERABLE.
    public var isEdited: Bool {
        runEnds != nil && (!cards.isEmpty || kinds.count > nurseryStart || tombstones > 0)
    }

    /// Text of I's subtree by child links — the fallback for a run the
    /// card table says is no longer contiguous.
    func appendTextByLinks(of i: Int, into out: inout String) {
        var child = firstChildren[i]
        while child != -1 {
            let c = Int(child)
            switch kinds[c] {
            case 3: out += content(of: c)
            case 1: appendTextByLinks(of: c, into: &out)
            default: break
            }
            child = nextSiblings[c]
        }
    }

    /// Structural document order for an edited document: element, its
    /// live attributes, then its children. Records the walk from the
    /// root does not reach — detached subtrees, which §4.8 keeps
    /// readable — are ranked after it, each detached root in index
    /// order; garbage last.
    func orderRank(_ i: Int) -> Int {
        if orderRanks == nil {
            var ranks = [Int32](repeating: -1, count: kinds.count)
            var next: Int32 = 0
            func walk(_ r: Int) {
                ranks[r] = next; next += 1
                if kinds[r] == 1 {
                    for a in liveAttributeRecords(r) { ranks[a] = next; next += 1 }
                }
                var child = firstChildren[r]
                while child != -1 { walk(Int(child)); child = nextSiblings[Int(child)] }
            }
            walk(0)
            for r in 1..<kinds.count where ranks[r] == -1 && parents[r] == -1 { walk(r) }
            for r in 0..<kinds.count where ranks[r] == -1 { ranks[r] = next; next += 1 }
            orderRanks = ranks
        }
        return Int(orderRanks![i])
    }

    /// An element's attribute records, contiguous block then late
    /// arrivals, tombstones included.
    func attributeRecords(_ element: Int) -> [Int] {
        var out = Array(element + 1..<element + 1 + Int(attrCounts[element]))
        out.append(contentsOf: (lateAttributes[Int32(element)] ?? []).map(Int.init))
        return out
    }

    func liveAttributeRecords(_ element: Int) -> [Int] {
        attributeRecords(element).filter { kinds[$0] != 6 }
    }

    /// Every edit drops the order cache; content repoints included,
    /// which is cheaper to state than to except.
    func edited() { orderRanks = nil }
}

// MARK: - Link primitives

extension PieceDocument {
    func childRecords(_ parent: Int) -> [Int] {
        var out: [Int] = []
        var child = firstChildren[parent]
        while child != -1 { out.append(Int(child)); child = nextSiblings[Int(child)] }
        return out
    }

    /// Rebuild PARENT's child chain from a list — the simplest splice,
    /// and the one that cannot leave a half-written chain behind.
    func setChildren(_ parent: Int, _ children: [Int]) {
        firstChildren[parent] = children.first.map(Int32.init) ?? -1
        for (k, c) in children.enumerated() {
            parents[c] = Int32(parent)
            nextSiblings[c] = k + 1 < children.count ? Int32(children[k + 1]) : -1
        }
    }

    /// Unlink a record. A subtree deletion is NOT a tombstone (§4.3):
    /// the records stay physically inside the parent's run, which is
    /// exactly why that run is now dirty.
    func detach(_ i: Int) {
        parents[i] = -1
        nextSiblings[i] = -1
    }
}

// MARK: - Namespace carriage on insert (§4.9 + §14bis.4)
//
// The builder's copy paths carry the source's in-scope bindings at the
// top of a copy, which is right for the serialiser; the NAVIGATOR reads
// declarations only, so an insert also needs §14bis.4's undeclaration
// arm, and whatever the destination's scope does not already provide.

extension PieceDocument {
    /// Declare on RECORD every in-scope binding of SOURCE that
    /// PARENT's scope does not already provide, first declaration
    /// winning, plus the undeclaration arm.
    func carryNamespaces(into record: Int, from source: any XDMNode, under parent: PieceNode) {
        guard kinds[record] == 1, source.nodeKind == .element else { return }
        let inScope = source.inScopeNamespaces.filter { $0.key != "xml" }
        let atParent = parent.inScopeNamespaces
        var declared = namespaceDeclarations[Int32(record)] ?? []
        func push(_ prefix: String, _ uri: String) {
            if !declared.contains(where: { $0.prefix == prefix }) { declared.append((prefix, uri)) }
        }
        for (prefix, uri) in inScope.sorted(by: { $0.key < $1.key })
        where (atParent[prefix] ?? "") != uri {
            push(prefix, uri)
        }
        // §14bis.4: a fragment in NO namespace, inserted under a parent
        // carrying a default, must UNDECLARE — §4.9's rule declares
        // nothing here, because the source has no default to carry.
        if (inScope[""] ?? "").isEmpty, !(atParent[""] ?? "").isEmpty { push("", "") }
        if !declared.isEmpty { namespaceDeclarations[Int32(record)] = declared }
    }
}

// MARK: - Copying a fragment in

extension PieceDocument {
    /// The nodes WITH denotes: a document node stands for its children
    /// (§5). Nodes from any backend are accepted — slice nodes take the
    /// blit path, everything else walk-copies (§14bis.10).
    static func fragmentNodes(_ with: [any XDMNode]) -> [any XDMNode] {
        with.flatMap { $0.nodeKind == .document ? $0.children : [$0] }
    }

    /// Copy NODES in as a fresh nursery block; return the top-level
    /// records created, in order, with carriage fixed on each element
    /// top against PARENT's scope.
    ///
    /// A scratch HOLDER record gives the builder somewhere to write the
    /// chain: writing under the parent directly would clobber its real
    /// first-child link before the splice decides where the block
    /// belongs. The holder is unlinked afterwards — garbage a rebuild
    /// reclaims, like any other retired record.
    func buildFragment(_ nodes: [any XDMNode], under parent: PieceNode) -> [Int] {
        guard !nodes.isEmpty else { return [] }
        let base = kinds.count
        let holder = addRecord(kind: 1, parent: -1)
        let builder = PieceBuilder(appendingTo: self, under: holder)
        var tops: [Int] = []
        for node in nodes {
            let before = builder.openLastChild
            builder.appendCopy(of: node)
            let after = builder.openLastChild
            if after != before {
                tops.append(Int(after))
                carryNamespaces(into: Int(after), from: node, under: parent)
            }
        }
        fillRunEnds(base, kinds.count)
        firstChildren[Int(holder)] = -1
        return tops
    }
}

// MARK: - Text merging at the seams (mutation spec §4.9, XQUF §2.4.4)

extension PieceDocument {
    /// Fold FROM's content onto INTO's — the earlier record wins. A
    /// merged run has no single retained value.
    private func mergeText(into: Int, from: Int) {
        let slice = appendFresh(content(of: into) + content(of: from))
        contentBuffers[into] = slice.0
        contentOffsets[into] = slice.1
        contentLengths[into] = slice.2
        retained[Int32(into)] = nil
    }

    /// Merge adjacent text siblings under PARENT into the earlier record
    /// and drop empty text records. Returns INSERTED with every dissolved
    /// record replaced by its SURVIVOR and duplicates collapsed —
    /// §14bis.3's contract: one handle per surviving inserted node,
    /// addressing CONTENT rather than the record it first landed in.
    func normaliseText(under parent: Int, inserted: [Int]) -> [Int] {
        var survivor: [Int: Int] = [:]
        var kept: [Int] = []
        var dropped = Set<Int>()
        var previous = -1
        for child in childRecords(parent) {
            if previous != -1, kinds[previous] == 3, kinds[child] == 3 {
                mergeText(into: previous, from: child)
                survivor[child] = previous
                dropped.insert(child)
            } else {
                kept.append(child)
                previous = child
            }
        }
        for child in kept where kinds[child] == 3 && contentLengths[child] == 0 {
            dropped.insert(child)
        }
        if !dropped.isEmpty {
            kept.removeAll { dropped.contains($0) }
            setChildren(parent, kept)
            for d in dropped { detach(d) }
        }
        func final(_ i: Int) -> Int { survivor[i].map(final) ?? i }
        let live = Set(kept)
        var seen = Set<Int>()
        var out: [Int] = []
        for i in inserted.map(final) where live.contains(i) && seen.insert(i).inserted {
            out.append(i)
        }
        return out
    }
}

// MARK: - The one structural primitive, and the forms derived from it

extension PieceNode {
    /// Replace COUNT of this node's children from position START with
    /// copies of WITH. Every structural edit funnels here, so the borrow
    /// check, the card entry and the text normalisation are stated once.
    func splice(_ with: [any XDMNode], start: Int, count: Int,
                _ operation: String) throws -> [PieceNode] {
        try PieceDocument.checkEdit(operation, document)
        let parent = try checkedIndex(operation)
        document.enterEditMode()
        let children = document.childRecords(parent)
        let start = max(0, min(start, children.count))
        let count = max(0, min(count, children.count - start))
        let doomed = children[start..<start + count]
        let inserted = document.buildFragment(PieceDocument.fragmentNodes(with), under: self)
        document.setChildren(parent, Array(children[..<start]) + inserted
                                + Array(children[(start + count)...]))
        for d in doomed { document.detach(d) }
        // §4.3: one entry per PARENT whose child list changed.
        document.noteCard(parent)
        document.edited()
        return document.normaliseText(under: parent, inserted: inserted)
            .map { document.node(at: $0) }
    }

    private func position(among parent: Int, _ operation: String) throws -> Int? {
        let me = try checkedIndex(operation)
        return document.childRecords(parent).firstIndex(of: me)
    }

    /// THE primitive (§5). Replace this node's children in the
    /// inclusive range [FROM, TO] — child nodes, nil meaning an open
    /// end, both nil meaning all — with the nodes of WITH. Returns the
    /// inserted nodes as handles of THIS document, in document order:
    /// copies, never the WITH nodes moved (§4.8).
    @discardableResult
    public func replaceChildren(from: PieceNode? = nil, to: PieceNode? = nil,
                                with nodes: [any XDMNode]) throws -> [PieceNode] {
        let operation = "replaceChildren"
        try PieceDocument.checkEdit(operation, document)
        let parent = try checkedIndex(operation)
        let children = document.childRecords(parent)
        let start = try from.map { try $0.position(among: parent, operation) ?? 0 } ?? 0
        let end = try to.map { try $0.position(among: parent, operation) ?? children.count - 1 }
            ?? children.count - 1
        return try splice(nodes, start: start, count: max(0, end - start + 1), operation)
    }

    /// replaceChildren(parent, self, self, []) — §5.
    public func delete() throws {
        let operation = "delete"
        try PieceDocument.checkEdit(operation, document)
        let me = try checkedIndex(operation)
        let p = Int(document.parents[me])
        guard p != -1 else { return }
        let parent = document.node(at: p)
        _ = try parent.splice([], start: try position(among: p, operation) ?? 0, count: 1,
                              operation)
    }

    @discardableResult
    public func insertBefore(_ nodes: [any XDMNode]) throws -> [PieceNode] {
        let operation = "insertBefore"
        try PieceDocument.checkEdit(operation, document)
        let me = try checkedIndex(operation)
        let p = Int(document.parents[me])
        guard p != -1 else { return [] }
        return try document.node(at: p).splice(
            nodes, start: try position(among: p, operation) ?? 0, count: 0, operation)
    }

    @discardableResult
    public func insertAfter(_ nodes: [any XDMNode]) throws -> [PieceNode] {
        let operation = "insertAfter"
        try PieceDocument.checkEdit(operation, document)
        let me = try checkedIndex(operation)
        let p = Int(document.parents[me])
        guard p != -1 else { return [] }
        return try document.node(at: p).splice(
            nodes, start: (try position(among: p, operation) ?? -1) + 1, count: 0, operation)
    }

    @discardableResult
    public func appendChild(_ nodes: [any XDMNode]) throws -> [PieceNode] {
        let operation = "appendChild"
        try PieceDocument.checkEdit(operation, document)
        let me = try checkedIndex(operation)
        return try splice(nodes, start: document.childRecords(me).count, count: 0, operation)
    }
}

// MARK: - Attributes (§4.9, measured in the CL engine: replace IN PLACE
// with a kind-6 revive arm — 38x the write throughput of
// append-and-clobber, and no dead-record growth)

extension PieceNode {
    /// Replace the same (uri, local) IN PLACE, reviving it if
    /// tombstoned — position preserved, handle identity preserved, no
    /// card entry; else append a record to the late attributes, with a
    /// card entry for this element. Never creates a duplicate: the
    /// clobber happens at WRITE time, so no reader pays for uniqueness.
    @discardableResult
    public func setAttribute(_ name: QName, _ value: String) throws -> PieceNode {
        let operation = "setAttribute"
        try PieceDocument.checkEdit(operation, document)
        let element = try checkedIndex(operation)
        document.enterEditMode()
        document.edited()
        let nameId = document.internName(name)
        let hit = document.attributeRecords(element).first { record in
            guard let known = document.qnames[Int(document.nameIds[record])] else { return false }
            return known.localName == name.localName && known.namespaceURI == name.namespaceURI
        }
        let slice = document.appendFresh(value)
        if let hit {
            // The revive arm IS the entire fix for tombstone revival: the
            // scan matches through the name, which a tombstone still
            // carries.
            if document.kinds[hit] == 6 {
                document.kinds[hit] = 2
                document.tombstones -= 1
            }
            // …and the handle comes back with it: removal stales the
            // wrapper IN ITS SLOT precisely so a revive keeps identity —
            // the one observable difference from a fresh append.
            if let w = document.wrappers[hit], w.index < 0 { w.index = hit }
            document.nameIds[hit] = nameId
            document.contentBuffers[hit] = slice.0
            document.contentOffsets[hit] = slice.1
            document.contentLengths[hit] = slice.2
            document.retained[Int32(hit)] = nil
            // No card entry: no new record and no structural change.
            return document.node(at: hit)
        }
        let record = document.addRecord(kind: 2, parent: Int32(element),
                                        nameId: nameId, content: slice)
        document.lateAttributes[Int32(element), default: []].append(record)
        document.noteCard(element)
        return document.node(at: Int(record))
    }

    /// Tombstone (kind 6). No card entry — the run stays contiguous, and
    /// every index scan that could meet the record tests for a kind it
    /// no longer has. The wrapper is marked stale IN ITS SLOT, so a read
    /// of the removed attribute traps (§4.8's stale-handle case) and a
    /// revive can restore it.
    public func removeAttribute(_ attribute: PieceNode) throws {
        let operation = "removeAttribute"
        try PieceDocument.checkEdit(operation, document)
        _ = try checkedIndex(operation)
        let a = try attribute.checkedIndex(operation)
        document.enterEditMode()
        document.edited()
        guard document.kinds[a] == 2 else { return }
        document.kinds[a] = 6
        document.tombstones += 1
        document.wrappers[a]?.index = -1
        attribute.index = -1
    }
}

// MARK: - Content repoint (§4.9, §14bis.9)

extension PieceNode {
    /// Write STRING to the fresh buffer and repoint this record's
    /// (buffer, offset, length). No structure changes and no card entry
    /// — the cheapest edit there is. Empty content deletes a TEXT node,
    /// and only text: `<!---->` is well-formed, so a comment, a PI's
    /// data and an attribute's value may all be empty (§14bis.9).
    /// Returns this node, or nil when the edit deleted it.
    @discardableResult
    public func setContent(_ string: String) throws -> PieceNode? {
        let operation = "setContent"
        try PieceDocument.checkEdit(operation, document)
        let i = try checkedIndex(operation)
        document.enterEditMode()
        if document.kinds[i] == 3, string.isEmpty {
            let p = Int(document.parents[i])
            if p != -1 {
                _ = try document.node(at: p).splice(
                    [], start: document.childRecords(p).firstIndex(of: i) ?? 0, count: 1,
                    operation)
            }
            return nil
        }
        let slice = document.appendFresh(string)
        document.contentBuffers[i] = slice.0
        document.contentOffsets[i] = slice.1
        document.contentLengths[i] = slice.2
        // The retained value wrote the OLD lexical form; it answers for
        // nothing now (the fidelity rule).
        document.retained[Int32(i)] = nil
        return self
    }

    /// Does any recorded edit fall inside this node's record run? False
    /// means the run is contiguous and blittable at full speed. Any node
    /// is accepted, the document node included (§14bis.8).
    public var isRunDirty: Bool { document.isRunDirty(live) }

    /// Has this node's document any edit layer at all (§14bis.2)?
    public var isEdited: Bool { document.isEdited }
}

// MARK: - Entering edit mode (§4.2)

extension PieceDocument {
    /// Enter edit mode: one whole-document blit of a scaffold (or any
    /// backend) into a fresh piece document whose columns are PRIVATE —
    /// O(records), no content copied, a scaffold's buffers adopted
    /// rather than duplicated. A piece node is already editable and is
    /// returned unchanged. Returns the document node. A tree document's
    /// document URI is kept (cl plan-0516, decision 847); the host may
    /// set another on `document.documentURI'.
    public static func editable(_ node: any XDMNode) -> PieceNode {
        if let piece = node as? PieceNode {
            piece.document.enterEditMode()
            return piece
        }
        let builder = PieceBuilder()
        let root = builder.rootNode
        if node.nodeKind == .document { builder.document.documentURI = (node as? TreeNode)?.documentURI }
        let nodes = node.nodeKind == .document ? node.children : [node]
        for source in nodes {
            let before = builder.openLastChild
            builder.appendCopy(of: source)
            let after = builder.openLastChild
            if after != before {
                builder.document.carryNamespaces(into: Int(after), from: source, under: root)
            }
        }
        // Everything blitted is BASE; the nursery starts here.
        builder.document.enterEditMode()
        return root
    }
}

// MARK: - Regional collection (§4.7)
//
// The layout is FRACTAL — a run is document-shaped — so collection acts
// on a run, not on the pool. A rebuild blits ONE run by LINKS into a
// fresh contiguous block at the end of the columns and splices it in;
// that run is clean again while its ancestors stay dirty until they are
// rebuilt in turn. §14bis.1: the block is appended to the SAME
// document, root case included.

extension PieceDocument {
    /// Move the index-keyed side tables a rebuild carries (§6.4). Late
    /// attributes are deliberately absent: the new block is index-clean,
    /// so they DISSOLVE into the contiguous attribute range.
    private func rekey(_ old: Int, _ new: Int) {
        if let ns = namespaceDeclarations[Int32(old)] { namespaceDeclarations[Int32(new)] = ns }
        if let kept = retained[Int32(old)] { retained[Int32(new)] = kept }
        if let ids = typeIds, old < ids.count, ids[old] > 0 {
            if typeIds!.count < kinds.count {
                typeIds!.append(contentsOf: [Int32](repeating: 0, count: kinds.count - typeIds!.count))
            }
            typeIds![new] = ids[old]
        }
    }

    private func copyRecord(_ old: Int, parent: Int32 = -1) -> Int {
        let new = Int(addRecord(kind: kinds[old], parent: parent, nameId: nameIds[old],
                                content: (contentBuffers[old], contentOffsets[old],
                                          contentLengths[old])))
        rekey(old, new)
        return new
    }

    private func tombstoneCount(_ element: Int) -> Int {
        attributeRecords(element).filter { kinds[$0] == 6 }.count
    }

    /// Copy OLD's LOGICAL subtree into fresh records in pre-order —
    /// element, its LIVE attributes, then its children — so the block
    /// is index-clean. Returns the new index and the tombstones dropped.
    fileprivate func rebuildCopy(_ old: Int, _ map: inout [Int: Int]) -> (Int, Int) {
        let new = copyRecord(old)
        map[old] = new
        var dropped = 0
        if kinds[old] == 1 {
            let live = liveAttributeRecords(old)
            dropped += tombstoneCount(old)
            attrCounts[new] = Int32(live.count)
            for a in live { map[a] = copyRecord(a, parent: Int32(new)) }
        }
        var previous = -1
        for child in childRecords(old) {
            let (nc, d) = rebuildCopy(child, &map)
            dropped += d
            parents[nc] = Int32(new)
            if previous == -1 { firstChildren[new] = Int32(nc) }
            else { nextSiblings[previous] = Int32(nc) }
            previous = nc
        }
        return (new, dropped)
    }

    /// Visit the old block's wrappers — ALWAYS (§4.7 step 4). Forwarding
    /// repoints a live wrapper and places it at its new index (identity
    /// preserved); otherwise it is marked -1 (§14bis.7). The wrapper's
    /// document is never touched (§14bis.1).
    fileprivate func retireWrappers(_ retired: [Int], _ map: [Int: Int], forward: Bool) {
        for i in retired {
            guard let w = wrappers[i] else { continue }
            wrappers[i] = nil
            if forward, let new = map[i] {
                w.index = new
                wrappers[new] = w
            } else {
                w.index = -1
            }
        }
    }
}

extension PieceNode {
    /// Regional collection of ONE run into a fresh contiguous block,
    /// spliced in. Returns the run's node and the old→new map — a
    /// FUNCTION total on the rebuilt run's logical subtree and nil
    /// outside it — so a caller that declined forwarding can remap the
    /// handles it cares about itself. The whole-document case is
    /// `root.rebuild(forward: true)`; there is deliberately no separate
    /// "flatten".
    @discardableResult
    public func rebuild(forward: Bool = false) throws
        -> (node: PieceNode, map: @Sendable (Int) -> Int?) {
        let operation = "rebuild"
        try PieceDocument.checkEdit(operation, document)
        let old = try checkedIndex(operation)
        let doc = document
        doc.enterEditMode()
        doc.edited()
        let rootCase = doc.kinds[old] == 0
        let base = doc.count
        var map: [Int: Int] = [:]
        var dropped = 0
        var newTop = -1
        if rootCase {
            // The document RECORD stays at index 0 — the handle the
            // caller holds addresses it there — so only its children are
            // re-blitted.
            map[0] = 0
            var previous = -1
            for child in doc.childRecords(0) {
                let (nc, d) = doc.rebuildCopy(child, &map)
                dropped += d
                doc.parents[nc] = 0
                if previous == -1 { doc.firstChildren[0] = Int32(nc) }
                else { doc.nextSiblings[previous] = Int32(nc) }
                previous = nc
            }
            if previous == -1 { doc.firstChildren[0] = -1 }
        } else {
            (newTop, dropped) = doc.rebuildCopy(old, &map)
        }
        // The block was laid down in pre-order, so its run ends are known.
        if doc.count > base { doc.fillRunEnds(base, doc.count) }
        if !rootCase {
            // The splice is DIRECTIONAL: it writes the parent's
            // first-child link, or the previous sibling's next-link.
            let parent = Int(doc.parents[old])
            if parent == -1 {
                doc.parents[newTop] = -1
            } else {
                doc.setChildren(parent, doc.childRecords(parent).map { $0 == old ? newTop : $0 })
                doc.noteCard(parent)
            }
        }
        // Drop card entries by LOGICAL subtree membership — the map's
        // domain — not by the physical interval, which does not contain
        // a nursery descendant's index (§4.7's correction).
        doc.cards.removeAll { map[Int($0)] != nil }
        if rootCase {
            // Every live record is freshly built: no cards, no
            // tombstones, and the nursery starts over. Index order is
            // document order again (§6.8); the old block is garbage
            // before liveStart.
            doc.cards.removeAll()
            doc.tombstones = 0
            doc.nurseryStart = doc.count
            doc.liveStart = base
        } else {
            doc.tombstones = max(0, doc.tombstones - dropped)
        }
        doc.retireWrappers(rootCase ? Array(1..<base) : Array(map.keys), map, forward: forward)
        let frozen = map
        return (doc.node(at: rootCase ? 0 : newTop), { frozen[$0] })
    }
}

// MARK: - The first consumer: a filtered blit (§8.1)

extension PieceBuilder {
    /// The blit with a per-node keep decision and an attribute rewrite
    /// hook — the shape the XSLT static pass needs (§8.1).
    ///
    /// KEEP is called for ELEMENTS and TEXT; false omits the node — a
    /// whole run for an element (neither hook is ever called below it),
    /// one record for text. ATTRIBUTE (element, attribute) answers the
    /// name and value to write, or nil to drop the attribute; it runs
    /// per attribute of every kept element, in source order.
    ///
    /// §5's correction: a REWRITTEN name (one whose local name or URI
    /// differs from the source attribute's) beats a pass-through of the
    /// same (uri, local) on the same element IN EITHER ORDER. The
    /// builder's attribute rule is last-wins, so pass-throughs are
    /// written before rewrites rather than in arrival order.
    public func filteredBlit(_ node: any XDMNode,
                             keep: ((any XDMNode) -> Bool)? = nil,
                             attribute: ((any XDMNode, any XDMNode) -> (name: QName, value: String)?)? = nil) {
        filteredNode(node, keep, attribute, inherited: [:])
    }

    private func filteredNode(_ node: any XDMNode,
                              _ keep: ((any XDMNode) -> Bool)?,
                              _ attributeFn: ((any XDMNode, any XDMNode) -> (name: QName, value: String)?)?,
                              inherited: [String: String]) {
        switch node.nodeKind {
        case .document:
            for child in node.children {
                filteredNode(child, keep, attributeFn, inherited: inherited)
            }
        case .element:
            guard keep?(node) ?? true else { return }
            startElement(node.nodeName ?? QName(localName: ""))
            let scope = declareCarriage(node, inherited: inherited)
            var pass: [(QName, String)] = [], rewritten: [(QName, String)] = []
            for a in node.attributes {
                let result: (name: QName, value: String)?
                if let attributeFn { result = attributeFn(node, a) }
                else { result = (a.nodeName ?? QName(localName: ""), a.stringValue) }
                guard let (name, value) = result else { continue }
                if name.localName == a.nodeName?.localName,
                   name.namespaceURI == a.nodeName?.namespaceURI {
                    pass.append((name, value))
                } else {
                    rewritten.append((name, value))
                }
            }
            for (name, value) in pass + rewritten { addAttribute(name, value) }
            for child in node.children {
                filteredNode(child, keep, attributeFn, inherited: scope)
            }
            endElement()
        case .text:
            guard keep?(node) ?? true else { return }
            // Text inside a kept run references the source's buffer, as
            // the blit does, rather than materialising the string.
            if let slice = node as? SliceNode { appendSliceText(slice) }
            else { appendText(node.stringValue) }
        case .comment:
            appendComment(node.stringValue)
        case .processingInstruction:
            appendProcessingInstruction(node.nodeName?.localName ?? "", node.stringValue)
        case .attribute, .namespace:
            break
        }
    }

    /// Declare on the OPEN element every in-scope binding of SOURCE that
    /// INHERITED does not already provide — own prefix included — plus
    /// §14bis.4's undeclaration arm. Returns the scope now in force.
    private func declareCarriage(_ source: any XDMNode,
                                 inherited: [String: String]) -> [String: String] {
        var inScope = source.inScopeNamespaces.filter { $0.key != "xml" }
        for (prefix, uri) in inScope.sorted(by: { $0.key < $1.key })
        where inherited[prefix] != uri {
            declareNamespace(prefix, uri)
        }
        if (inScope[""] ?? "").isEmpty, !(inherited[""] ?? "").isEmpty {
            declareNamespace("", "")
            inScope[""] = ""
        }
        return inScope
    }
}
