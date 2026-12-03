import Foundation

/// A RESULT document as a piece table: records over byte slices, the
/// output twin of `ScaffoldDocument` (which is parse-side and
/// read-only where this is built incrementally).
///
/// Three properties are the point, all from the slice-scaffold design:
///
///  - NAMES ARE INTERNED ONCE. A document has thousands of nodes and a
///    few dozen distinct names; each record carries an Int32 into one
///    QName table. Low entropy made cheap.
///  - CONTENT IS SLICES over registered buffers. Freshly computed text
///    goes to an append-only buffer; a subtree copied from a scaffold
///    source is a run of records whose slices point at the SCAFFOLD'S
///    buffers — the structural blit: xsl:copy-of without copying a
///    byte of content.
///  - TYPED VALUES ARE RETAINED (sparse). When the engine constructs a
///    node from a single atomic it KNOWS the type at that moment;
///    a side table keeps it, in CACHE MODE: semantics everywhere stay
///    exactly as if only the lexical form existed, and the retained
///    value answers only where the answer is identical by the
///    fidelity rule (the value WROTE the lexical form) — casts to the
///    same type skip the parse, nothing else changes.
///
/// And the pipeline property that falls out: this IS the map shape the
/// engine reads, so stage B consumes stage A's output with no
/// serialise and no reparse between them.
///
/// The technique: spec:doc-swift-document-tree#piece-result (implements) “A result refers to what it copied”.
public final class PieceDocument {

    /// This document's elements' namespace nodes, kept so each keeps its
    /// identity — see `NamespaceAxis`, which decides what they are.
    public let namespaceNodeStore = NamespaceNodeStore()

    /// Buffer 0 is the fresh-bytes buffer; others are registered from
    /// scaffold sources at first blit.
    var buffers: [[UInt8]] = [[]]
    private var registered: [ObjectIdentifier: (source: Int32, decoded: Int32)] = [:]

    /// One entry per DISTINCT name in the document — distinct as WRITTEN:
    /// prefix, URI and local part. A node's name is a QName with its
    /// prefix (XDM 3.1 §3.3.3: "the value space for qualified names
    /// contains a local-name, an optional namespace URI, and an optional
    /// prefix"; the prefix is what a lexical form is written with), and two
    /// elements of one expanded name written with two prefixes keep theirs.
    /// Keyed
    /// by `QName` alone, whose equality ignores the prefix, the second
    /// spelling took the first's (`xsd:schema` for `xs:schema`).
    var qnames: [QName?] = [nil]
    private var qnameIds: [WrittenName: Int32] = [:]

    /// A name's identity in the intern table: the triple.
    struct WrittenName: Hashable {
        let namespaceURI: String, localName: String, prefix: String
        init(_ name: QName) {
            namespaceURI = name.namespaceURI; localName = name.localName; prefix = name.prefix
        }
    }

    var kinds: [UInt8] = []
    var parents: [Int32] = []
    var nextSiblings: [Int32] = []
    var firstChildren: [Int32] = []
    var attrCounts: [Int32] = []
    var nameIds: [Int32] = []
    var contentBuffers: [Int32] = []
    var contentOffsets: [Int32] = []
    var contentLengths: [Int32] = []

    public internal(set) var namespaceDeclarations: [Int32: [(prefix: String, uri: String)]] = [:]

    /// Element records whose children do not inherit their namespaces
    /// (`XDMNode.childrenInheritNamespaces`). Sparse: inherit-namespaces="no".
    public internal(set) var namespaceBarriers: Set<Int32> = []

    /// The typed side table — sparse, cache-mode.
    var retained: [Int32: AtomicValue] = [:]

    /// Attributes that arrived AFTER the element's children — records
    /// that cannot sit in the contiguous run. XSLT calls this
    /// XTDE0410, but both engines RECOVER 1.0-style (the oracle's
    /// answer for attribute-0803 is the late attribute winning), and
    /// the mode differential holds this builder to the tree sink's
    /// bytes, not to the spec's error. Sparse: the table exists only
    /// for the recovery path.
    var lateAttributes: [Int32: [Int32]] = [:]

    var wrappers: [PieceNode?] = []

    /// The TYPE-ANNOTATION column (schema-aware slice 1) — the same
    /// lazy shape as the scaffold's. Unlike the scaffold, records
    /// here GROW after the column exists; the writer extends and the
    /// reader bounds-checks.
    var typeIds: [Int32]?
    var typeNames: [QName?] = [nil]
    var typeNameIds: [QName: Int32] = [:]

    // MARK: the edit layer (PieceDocument+Mutation.swift; mutation spec §4.3)

    /// RUN-END column: one past the last record of each record's run
    /// (§4.1). NIL until the document enters edit mode — a document
    /// that is only ever BUILT derives its ends from pristine links, as
    /// it always has, and pays nothing for the column.
    var runEnds: [Int32]?
    /// The NURSERY boundary: the record count when the document entered
    /// edit mode or was last root-rebuilt.
    var nurseryStart = 0
    /// The CARD TABLE: sorted, deduplicated parents whose child list
    /// changed.
    var cards: [Int32] = []
    /// Live kind-6 (tombstoned attribute) records — a count, so
    /// `isEdited` is exact (§14bis.2).
    var tombstones = 0
    /// Where the live records of the DOCUMENT run start: 1, until a root
    /// rebuild leaves its old block as unreachable garbage at
    /// [1, base) — the document record's index scan starts past it.
    var liveStart = 1
    /// Structural document order for an EDITED document, where index
    /// order stopped being it (§6.8); NIL until asked, dropped by every
    /// edit.
    var orderRanks: [Int32]?

    /// cl plan-0516 (decision 847): the document URI (XDM 3.1 §6.1.2's
    /// document-uri property) the HOST sets when it opens the document —
    /// `editable(_:)' keeps a tree document's — read by fn:document-uri
    /// and, as the base URI's fallback, fn:base-uri at the document node.
    public var documentURI: String?

    /// cl plan-0516: a document made as an XQuery Update copy
    /// (`freshCopy(of:)'), born inside the evaluation's read extent, which
    /// that extent's borrow does not cover (`withEditsToFreshCopies').
    public internal(set) var isFreshCopy = false

    public var count: Int { kinds.count }

    // MARK: interning and buffers

    func internName(_ name: QName?) -> Int32 {
        guard let name else { return 0 }
        let key = WrittenName(name)
        if let known = qnameIds[key] { return known }
        qnames.append(name)
        let id = Int32(qnames.count - 1)
        qnameIds[key] = id
        return id
    }

    /// The buffer ids for a scaffold's two buffers, registering on
    /// first use. Registration COPIES nothing: the arrays are shared
    /// (CoW), and the scaffold never mutates after its scan.
    func register(_ scaffold: ScaffoldDocument) -> (source: Int32, decoded: Int32) {
        let key = ObjectIdentifier(scaffold)
        if let known = registered[key] { return known }
        buffers.append(scaffold.source)
        let source = Int32(buffers.count - 1)
        buffers.append(Array(scaffold.decoded))
        let decoded = Int32(buffers.count - 1)
        let pair = (source, decoded)
        registered[key] = pair
        return pair
    }

    func appendFresh(_ text: String) -> (Int32, Int32, Int32) {
        let offset = Int32(buffers[0].count)
        buffers[0].append(contentsOf: text.utf8)
        return (0, offset, Int32(buffers[0].count) - offset)
    }

    // MARK: records

    func addRecord(kind: UInt8, parent: Int32, nameId: Int32 = 0,
                   content: (Int32, Int32, Int32) = (0, 0, 0)) -> Int32 {
        kinds.append(kind)
        parents.append(parent)
        nextSiblings.append(-1)
        firstChildren.append(-1)
        attrCounts.append(0)
        nameIds.append(nameId)
        contentBuffers.append(content.0)
        contentOffsets.append(content.1)
        contentLengths.append(content.2)
        wrappers.append(nil)
        // A fresh record's run is itself; a block written in edit mode
        // has its real ends filled when it is complete (fillRunEnds).
        runEnds?.append(Int32(kinds.count))
        return Int32(kinds.count - 1)
    }

    public func node(at index: Int) -> PieceNode {
        if let existing = wrappers[index] { return existing }
        let created = PieceNode(document: self, index: index)
        wrappers[index] = created
        return created
    }

    public var root: PieceNode { node(at: 0) }

    func content(of index: Int) -> String {
        let length = Int(contentLengths[index])
        guard length > 0 else { return "" }
        let buffer = buffers[Int(contentBuffers[index])]
        let start = Int(contentOffsets[index])
        return String(decoding: buffer[start..<start + length], as: UTF8.self)
    }
}

/// One node of a piece document — an index wearing the protocol,
/// exactly as `SliceNode` does for parsed documents. The next
/// pipeline stage cannot tell which kind it was handed, which is the
/// point.
public final class PieceNode: XDMNode {
    public let document: PieceDocument
    /// Writable for FORWARDING (mutation spec §4.7): a rebuild repoints
    /// a live wrapper at its new record, or marks it -1 — stale — when
    /// forwarding was not asked for.
    public internal(set) var index: Int

    init(document: PieceDocument, index: Int) {
        self.document = document
        self.index = index
    }

    /// The record this handle addresses — or a trap NAMING the cause
    /// when an unforwarded rebuild (or an attribute removal) retired it.
    /// The protocol's accessors cannot throw, so this is the Swift form
    /// of §14bis.7's `stale-node` signal on a READ; every edit op throws
    /// `StaleNodeError` instead (`checkedIndex`).
    @inline(__always) var live: Int {
        precondition(index >= 0, "stale PieceNode: the record it addressed was retired by an unforwarded rebuild or an attribute removal (mutation spec §14bis.7)")
        return index
    }

    public var nodeKind: NodeKind {
        switch document.kinds[live] {
        case 0: return .document
        case 1: return .element
        case 2: return .attribute
        case 3: return .text
        case 4: return .comment
        case 6: preconditionFailure("a tombstoned attribute record was read (mutation spec §4.9: kind 6 has no node kind)")
        default: return .processingInstruction
        }
    }

    public var nodeName: QName? {
        let id = document.nameIds[live]
        return id == 0 ? nil : document.qnames[Int(id)]
    }

    public var stringValue: String {
        let index = live
        switch document.kinds[index] {
        case 0, 1:
            // The index scan is valid exactly while the run is
            // contiguous; a run the card table calls dirty link-walks
            // instead — the fast path degrades PER SUBTREE (spec §4.3).
            var out = ""
            if document.isRunDirty(index) {
                document.appendTextByLinks(of: index, into: &out)
                return out
            }
            let end = subtreeEnd()
            var i = index == 0 ? document.liveStart : index + 1
            while i < end {
                if document.kinds[i] == 3 { out += document.content(of: i) }
                i += 1
            }
            return out
        default:
            return document.content(of: index)
        }
    }

    func subtreeEnd() -> Int {
        // In edit mode the end is the COLUMN: derived from links it
        // would swallow a clean sibling's inserted neighbour (§4.4).
        if document.runEnds != nil { return document.runEnd(index) }
        var probe = index
        while probe != -1 {
            let next = document.nextSiblings[Int(probe)]
            if next != -1 { return Int(next) }
            probe = Int(document.parents[Int(probe)])
        }
        return document.count
    }

    public var parent: (any XDMNode)? {
        let p = document.parents[live]
        return p == -1 ? nil : document.node(at: Int(p))
    }

    public var children: [any XDMNode] {
        var out: [any XDMNode] = []
        var child = document.firstChildren[live]
        while child != -1 {
            out.append(document.node(at: Int(child)))
            child = document.nextSiblings[Int(child)]
        }
        return out
    }

    public var attributes: [any XDMNode] {
        let index = live
        let n = Int(document.attrCounts[index])
        let late = document.lateAttributes[Int32(index)]
        guard n > 0 || late != nil else { return [] }
        if document.tombstones == 0 {
            var out = (index + 1..<index + 1 + n).map { document.node(at: $0) as any XDMNode }
            for record in late ?? [] { out.append(document.node(at: Int(record))) }
            return out
        }
        // Only a document holding tombstones pays the kind test (§4.9,
        // measured in the CL engine: the guard keeps the shipped path).
        var out: [any XDMNode] = []
        for a in index + 1..<index + 1 + n where document.kinds[a] != 6 {
            out.append(document.node(at: a))
        }
        for record in late ?? [] where document.kinds[Int(record)] != 6 {
            out.append(document.node(at: Int(record)))
        }
        return out
    }

    /// The record index while index order IS document order — an
    /// un-edited document — and the structural rank once an edit broke
    /// that (§6.8's guard is the GLOBAL flag, since order is global).
    public var documentPosition: Int {
        let index = live
        return document.isEdited ? document.orderRank(index) : index
    }

    public var namespaceNodeStore: NamespaceNodeStore? { document.namespaceNodeStore }

    public var childrenInheritNamespaces: Bool {
        !document.namespaceBarriers.contains(Int32(index))
    }

    public var inScopeNamespaces: [String: String] {
        var bindings: [String: String] = [:]
        var probe = live
        while probe != -1 {
            if let declared = document.namespaceDeclarations[Int32(probe)] {
                for (prefix, uri) in declared where bindings[prefix] == nil {
                    bindings[prefix] = uri
                }
            }
            probe = Int(document.parents[probe])
            if probe != -1, document.namespaceBarriers.contains(Int32(probe)) { break }
        }
        return bindings
    }

    /// The retained typed value behind this node, when construction
    /// knew one: a text or attribute record's own, or — for the common
    /// `xs:date(elem)` shape — the single text child's.
    public var retainedAtomic: AtomicValue? {
        if let own = document.retained[Int32(index)] { return own }
        if document.kinds[index] == 1 {
            let first = document.firstChildren[index]
            if first != -1, document.nextSiblings[Int(first)] == -1,
               document.kinds[Int(first)] == 3 {
                return document.retained[first]
            }
        }
        return nil
    }
}

/// The incremental writer — the piece-table twin of the tree sink.
///
/// Attributes MUST arrive before children (the records sit
/// contiguously after their element), which is also the XSLT rule
/// (XTDE0410); text runs merge as they append, which is the XDM rule
/// the tree sink never enforced (its serialiser hid the difference,
/// and the mode differential holds this builder to the same BYTES).
public final class PieceBuilder {
    public let document: PieceDocument
    /// (record, lastChild) per open element, document node at bottom.
    private var stack: [(record: Int32, lastChild: Int32)] = []
    private var lastWasText = false

    public init() {
        document = PieceDocument()
        _ = document.addRecord(kind: 0, parent: -1)
        stack = [(0, -1)]
    }

    /// A builder that appends into an EXISTING document under HOLDER,
    /// a scratch record — the nursery path of the mutation API, which
    /// must not write the real parent's links before the splice decides
    /// where the block belongs.
    init(appendingTo document: PieceDocument, under holder: Int32) {
        self.document = document
        stack = [(holder, -1)]
    }

    /// The last record appended under the open element — how the edit
    /// layer discovers which records a copy created (two adjacent texts
    /// merge into one, so node-to-record is not one-to-one).
    var openLastChild: Int32 { stack[stack.count - 1].lastChild }

    public var rootNode: PieceNode { document.root }

    private func appendChild(_ record: Int32) {
        let top = stack.count - 1
        if stack[top].lastChild == -1 {
            document.firstChildren[Int(stack[top].record)] = record
        } else {
            document.nextSiblings[Int(stack[top].lastChild)] = record
        }
        stack[top].lastChild = record
    }

    public func startElement(_ name: QName) {
        let record = document.addRecord(kind: 1, parent: stack.last!.record,
                                        nameId: document.internName(name))
        appendChild(record)
        stack.append((record, -1))
        lastWasText = false
    }

    public func endElement() {
        precondition(stack.count > 1)
        stack.removeLast()
        lastWasText = false
    }

    /// inherit-namespaces="no" on the element being built: its children
    /// do not inherit its namespaces.
    public func refuseNamespaceInheritance() {
        document.namespaceBarriers.insert(stack.last!.record)
    }

    public func declareNamespace(_ prefix: String, _ uri: String) {
        // LAST WINS, as the tree sink's dictionary assignment does —
        // masked-namespace stylesheets re-declare a prefix and expect
        // the re-declaration.
        let record = stack.last!.record
        var declared = document.namespaceDeclarations[record] ?? []
        if let existing = declared.firstIndex(where: { $0.prefix == prefix }) {
            declared[existing] = (prefix, uri)
        } else {
            declared.append((prefix, uri))
        }
        document.namespaceDeclarations[record] = declared
    }

    public func addAttribute(_ name: QName, _ value: String,
                             retaining atomic: AtomicValue? = nil) {
        let element = Int(stack.last!.record)
        let nameId = document.internName(name)
        // Replace one of the same name, as the tree sink does — in the
        // contiguous run and among any late arrivals.
        let count = Int(document.attrCounts[element])
        // `..<` not `...`: with no attributes yet the closed range's
        // bounds invert, which traps before any `where` could filter.
        var candidates = Array((element + 1)..<(element + 1 + count))
        candidates.append(contentsOf: (document.lateAttributes[Int32(element)] ?? []).map(Int.init))
        for a in candidates where document.nameIds[a] == nameId {
            let slice = document.appendFresh(value)
            document.contentBuffers[a] = slice.0
            document.contentOffsets[a] = slice.1
            document.contentLengths[a] = slice.2
            document.retained[Int32(a)] = atomic
            return
        }
        let record = document.addRecord(kind: 2, parent: Int32(element),
                                        nameId: nameId,
                                        content: document.appendFresh(value))
        if let atomic { document.retained[record] = atomic }
        if document.firstChildren[element] == -1 {
            document.attrCounts[element] += 1
        } else {
            // After children: XTDE0410 by the book, but both engines
            // recover — see `lateAttributes`. The record cannot join
            // the contiguous run, so it rides the side table.
            document.lateAttributes[Int32(element), default: []].append(record)
        }
    }

    public func appendText(_ string: String, retaining atomic: AtomicValue? = nil) {
        guard !string.isEmpty else { return }
        let top = stack.count - 1
        if lastWasText {
            // Merge the run in place: the previous text record's slice
            // extends when it TAILS the fresh buffer, else the bytes
            // are re-appended and the slice moves. Either way, one
            // text node per run — and a merged run has no single
            // retained value.
            let previous = Int(stack[top].lastChild)
            let slice = document.appendFresh(string)
            if document.contentBuffers[previous] == 0,
               document.contentOffsets[previous] + document.contentLengths[previous]
                 == slice.1 {
                document.contentLengths[previous] += slice.2
            } else {
                let combined = document.content(of: previous) + string
                let moved = document.appendFresh(combined)
                document.contentBuffers[previous] = moved.0
                document.contentOffsets[previous] = moved.1
                document.contentLengths[previous] = moved.2
            }
            document.retained[Int32(previous)] = nil
            return
        }
        let record = document.addRecord(kind: 3, parent: stack[top].record,
                                        content: document.appendFresh(string))
        if let atomic { document.retained[record] = atomic }
        appendChild(record)
        lastWasText = true
    }

    public func appendComment(_ string: String) {
        let record = document.addRecord(kind: 4, parent: stack.last!.record,
                                        content: document.appendFresh(string))
        appendChild(record)
        lastWasText = false
    }

    public func appendProcessingInstruction(_ target: String, _ data: String) {
        let record = document.addRecord(kind: 5, parent: stack.last!.record,
                                        nameId: document.internName(QName(localName: target)),
                                        content: document.appendFresh(data))
        appendChild(record)
        lastWasText = false
    }

    /// Copy a subtree in. A SliceNode subtree is THE BLIT: its records
    /// are appended referencing the scaffold's own buffers — no
    /// content byte is copied, and a 10,000-node copy costs 10,000
    /// small records, not 10,000 nodes and their strings. Everything
    /// else walks — as does a copy with copy-namespaces="no", which the
    /// blit (carrying the scaffold's own declarations) does not express.
    public func appendCopy(of node: any XDMNode, preservingNamespaces: Bool = true) {
        appendCopy(of: node, inheriting: [:], preserving: preservingNamespaces)
    }

    /// INHERITED is what the copy's parent copy has in scope — empty at
    /// the root of a copy — so `NamespaceCopy` declares each binding once.
    private func appendCopy(of node: any XDMNode, inheriting inherited: [String: String],
                            preserving: Bool) {
        switch node.nodeKind {
        case .document:
            for child in node.children {
                appendCopy(of: child, inheriting: inherited, preserving: preserving)
            }
        case .attribute:
            addAttribute(node.nodeName ?? QName(localName: ""), node.stringValue)
        case .text:
            if let slice = node as? SliceNode {
                appendSliceText(slice)
            } else {
                appendText(node.stringValue)
            }
        case .comment:
            appendComment(node.stringValue)
        case .processingInstruction:
            appendProcessingInstruction(node.nodeName?.localName ?? "", node.stringValue)
        case .element:
            // `inherited.isEmpty` alone is not "the root of a copy": under
            // copy-namespaces="no" an element in no namespace inherits an
            // empty scope too.
            if let slice = node as? SliceNode, inherited.isEmpty, preserving {
                blit(slice)
            } else {
                startElement(node.nodeName ?? QName(localName: ""))
                let namespaces = NamespaceCopy.declarations(of: node, inheriting: inherited,
                                                            preserving: preserving)
                for (prefix, uri) in namespaces.declare { declareNamespace(prefix, uri) }
                if !node.childrenInheritNamespaces { refuseNamespaceInheritance() }
                for attribute in node.attributes {
                    addAttribute(attribute.nodeName ?? QName(localName: ""),
                                 attribute.stringValue)
                }
                let inherited = NamespaceCopy.inheritedByChildren(of: node, scope: namespaces.scope)
                for child in node.children {
                    appendCopy(of: child, inheriting: inherited, preserving: preserving)
                }
                endElement()
            }
        case .namespace:
            break
        }
    }

    func appendSliceText(_ slice: SliceNode) {
        // Text from a scaffold: reference its buffer, no copy — unless
        // a run is open, in which case the merge materialises.
        if lastWasText {
            appendText(slice.stringValue)
            return
        }
        let scaffold = slice.document
        let (sourceId, decodedId) = document.register(scaffold)
        let inDecode = scaffold.flags[slice.index] & 1 != 0
        let record = document.addRecord(
            kind: 3, parent: stack.last!.record,
            content: (inDecode ? decodedId : sourceId,
                      scaffold.contentOffset[slice.index],
                      scaffold.contentLength[slice.index]))
        appendChild(record)
        lastWasText = true
    }

    /// The record-run blit for an element subtree from a scaffold.
    private func blit(_ slice: SliceNode) {
        let scaffold = slice.document
        let (sourceId, decodedId) = document.register(scaffold)
        let start = slice.index
        let end = slice.subtreeEnd()
        // First pass: append records, remembering the index mapping.
        var map = [Int32](repeating: -1, count: end - start)
        var pendingText = false
        for i in start..<end {
            let kind = scaffold.kind[i]
            let flags = scaffold.flags[i]
            let contentBuffer = flags & 1 != 0 ? decodedId : sourceId
            let record: Int32
            switch kind {
            case 1:
                let name = scaffold.name(of: i) ?? QName(localName: "")
                record = document.addRecord(kind: 1, parent: -1,
                                            nameId: document.internName(name))
                document.attrCounts[Int(record)] = scaffold.attrCount[i]
                // Namespaces ARE carried (XSLT 3.0 §11.9.2). The root of the blit
                // takes everything in scope where it stood, from
                // `NamespaceCopy`; an element inside it differs from its
                // parent in the copy exactly as it did in the source —
                // by its own declarations — so those are carried as they
                // are. (This once carried nothing, to match a tree copy
                // that carried nothing: two copies agreeing, both wrong.)
                let declared: [(prefix: String, uri: String)]
                if i == start {
                    declared = NamespaceCopy.declarations(of: slice).declare
                } else {
                    declared = (scaffold.namespaceDeclarations[Int32(i)] ?? [])
                        .filter { $0.prefix != "xml" }
                }
                if !declared.isEmpty { document.namespaceDeclarations[record] = declared }
                pendingText = false
            case 2:
                let name = scaffold.name(of: i) ?? QName(localName: "")
                record = document.addRecord(
                    kind: 2, parent: -1, nameId: document.internName(name),
                    content: (contentBuffer, scaffold.contentOffset[i],
                              scaffold.contentLength[i]))
                pendingText = false
            default:
                record = document.addRecord(
                    kind: kind == 5 ? 5 : kind,
                    parent: -1,
                    nameId: kind == 5
                        ? document.internName(QName(localName:
                            scaffold.string(offset: scaffold.localOffset[i],
                                            length: scaffold.localLength[i],
                                            fromDecoded: false)))
                        : 0,
                    content: (contentBuffer, scaffold.contentOffset[i],
                              scaffold.contentLength[i]))
                pendingText = false
            }
            map[i - start] = record
        }
        _ = pendingText
        // Second pass: rewrite the structure links inside the run.
        for i in start..<end {
            let record = Int(map[i - start])
            let parent = Int(scaffold.parentIndex[i])
            document.parents[record] =
                (parent >= start && parent < end) ? map[parent - start] : -1
            let next = Int(scaffold.nextSibling[i])
            document.nextSiblings[record] =
                (next >= start && next < end) ? map[next - start] : -1
            let first = Int(scaffold.firstChild[i])
            document.firstChildren[record] =
                (first >= start && first < end) ? map[first - start] : -1
        }
        // Splice the run's root into the tree being built.
        let rootRecord = map[0]
        document.parents[Int(rootRecord)] = stack.last!.record
        document.nextSiblings[Int(rootRecord)] = -1
        appendChild(rootRecord)
        lastWasText = false
    }

}
