import Foundation

/// A ZERO-COPY source document: token slices over the input buffer
/// instead of allocated nodes (the VTD-XML shape).
///
/// The parse scans the UTF-8 once and records, per node, a handful of
/// Int32s — kind, parent, sibling/child links, and byte slices for
/// name and content. Names, delimiters and clean text are NEVER
/// copied: they live in the source buffer, and a "node" is an index.
/// Measured on a 3.2MB OOXML document: 45.3MB of tree became 4.4MB of
/// arrays, and parse fell 10x.
///
/// THE ENTITY DESIGN IS THE DITAMAP MOVE (David's): text containing
/// entity references, CDATA pieces, or CR line endings is decoded AT
/// SCAN TIME into a small side buffer, and the token slices THAT
/// buffer instead — one flag bit records which. Every access is a
/// uniform slice of some buffer; nothing materialises later; the raw
/// form stays recoverable by offset. In practice almost everything is
/// clean: the map references, the buffers own.
///
/// SOURCE-SIDE ONLY, by design: a transform never mutates its source.
/// Result trees and stylesheets stay on `TreeNode`. The evaluator
/// reaches these nodes through `XDMNode` like any other backend —
/// this is the navigator seam doing the job it exists for.
///
/// The technique: spec:doc-swift-document-tree#slice-scaffold (implements) “A parsed document is offsets into its bytes”.
public final class ScaffoldDocument {

    /// This document's elements' namespace nodes, kept so each keeps its
    /// identity — see `NamespaceAxis`, which decides what they are.
    public let namespaceNodeStore = NamespaceNodeStore()

    // MARK: Storage — the whole tree, as flat arrays

    /// The document exactly as given.
    public let source: [UInt8]
    /// Decoded text and normalised attribute values — the side buffer.
    var decoded: [UInt8] = []

    var kind: [UInt8] = []            // NodeKind, packed
    var flags: [UInt8] = []           // bit0: content in decode buffer
    var parentIndex: [Int32] = []
    var nextSibling: [Int32] = []     // among children; -1 = none
    var firstChild: [Int32] = []      // -1 = none
    var attrCount: [Int32] = []       // attrs are the records right after their element
    // Name slices (elements, attributes, PI targets) — always source.
    var prefixOffset: [Int32] = []; var prefixLength: [Int32] = []
    var localOffset: [Int32] = [];  var localLength: [Int32] = []
    // URI slice (resolved at scan; source or decode per flags bit1).
    var uriOffset: [Int32] = [];    var uriLength: [Int32] = []
    // Content slice (text, comments, PIs, attribute values).
    var contentOffset: [Int32] = []; var contentLength: [Int32] = []

    /// INTERNED NAMES — the same shape `PieceDocument` has always had,
    /// brought to the scaffold on 2026-08-16.
    ///
    /// One entry per DISTINCT (prefix, local, uri); `nameIds[record]`
    /// selects it, and id 0 is the "no name" sentinel that text,
    /// comment and document records keep. The bet is the same one the
    /// type column makes and the same one OOXML rewards: a document has
    /// tens of thousands of elements and a handful of NAMES — a 3.3 MB OOXML manual is
    /// 160k records and six qnames.
    ///
    /// Interned AT SCAN, by byte comparison, so the scan still never
    /// builds a String for a name (the scaffold's whole premise); the
    /// `QName`s are materialised once, at the end, one per distinct
    /// name.
    ///
    /// This replaced a `lazy var nodeName` on the wrapper. That cache
    /// was per NODE — 160k of them for six answers — and, being written
    /// on first read, it was one of the two things making a document
    /// unsafe to read from two threads. A table that is complete before
    /// the document is handed out is safe by construction.
    var nameIds: [Int32] = []
    var qnames: [QName?] = [nil]

    /// xmlns declarations, only for the elements that make them.
    var namespaceDeclarations: [Int32: [(prefix: String, uri: String)]] = [:]

    /// Lazy node wrappers, cached so identity is index identity.
    ///
    /// The document OWNS these, and that is load-bearing: `is`,
    /// `generate-id`, the pattern memo and every set operation compare
    /// nodes by object identity, which is only a stable identity for a
    /// RECORD while the wrapper for that record stays alive. A weak or
    /// unowned cache would hand out a different object for the same
    /// record after a lull and quietly break all of them.
    ///
    /// The counterpart is that a wrapper must NOT own the document
    /// back — that was a reference cycle, and it leaked every document
    /// ever parsed (13 MB per 3.2 MB file, measured 2026-08-16, and
    /// invisible to every test until `LifetimeProbe`). See
    /// `SliceNode.document`.
    var wrappers: [SliceNode?] = []

    /// The TYPE-ANNOTATION column (schema-aware slice 1). Nil until a
    /// validator first annotates — unvalidated documents pay nothing;
    /// the accessor answers the XDM defaults. When present: one Int32
    /// per record into `typeNames`, id 0 the untyped sentinel. The
    /// interned table beside the name table — the same low-entropy
    /// bet: thousands of nodes, a handful of distinct types.
    var typeIds: [Int32]?
    var typeNames: [QName?] = [nil]
    var typeNameIds: [QName: Int32] = [:]

    /// dm:is-id and dm:is-idrefs, by attribute record — only the records a
    /// DTD's ATTLIST marks (`DTDAttributeTypes`). Set by `markAttributes`
    /// before the document is handed out, so it is read-only after.
    var attributeMarkings: [Int32: DTDAttributeTypes.Marking] = [:]

    public var count: Int { kind.count }

    init(source: [UInt8]) { self.source = source }

    /// A record's name AS WRITTEN (`prefix:local`), which is what an ATTLIST
    /// declares.
    func writtenName(of index: Int) -> String {
        let local = string(offset: localOffset[index], length: localLength[index], fromDecoded: false)
        guard prefixLength[index] > 0 else { return local }
        return string(offset: prefixOffset[index], length: prefixLength[index], fromDecoded: false)
            + ":" + local
    }

    /// Mark the attributes the internal subset declares as ID, IDREF or
    /// IDREFS — read from the source once, and only when it has a DOCTYPE
    /// with an ATTLIST, so a document without one pays a prefix search.
    func markAttributes() {
        // the internal subset is read from the first MiB, as the tree loader's is
        let markings = DTDAttributeTypes.markings(in: Data(source.prefix(1 << 20)))
        guard !markings.isEmpty else { return }
        for element in 0..<count where kind[element] == 1 && attrCount[element] > 0 {
            let owner = writtenName(of: element)
            for attribute in element + 1...element + Int(attrCount[element]) {
                if let marking = markings["\(owner) \(writtenName(of: attribute))"] {
                    attributeMarkings[Int32(attribute)] = marking
                }
            }
        }
    }

    // MARK: Slices back to strings

    func string(offset: Int32, length: Int32, fromDecoded: Bool) -> String {
        if length == 0 { return "" }
        let buffer = fromDecoded ? decoded : source
        let start = Int(offset)
        return String(decoding: buffer[start..<start + Int(length)], as: UTF8.self)
    }

    /// A record's name — a table lookup, interned at scan.
    func name(of index: Int) -> QName? {
        let id = nameIds[index]
        return id == 0 ? nil : qnames[Int(id)]
    }

    func content(of index: Int) -> String {
        string(offset: contentOffset[index], length: contentLength[index],
               fromDecoded: flags[index] & 1 != 0)
    }

    /// The wrapper for a record, created once — `is` is index identity.
    public func node(at index: Int) -> SliceNode {
        if let existing = wrappers[index] { return existing }
        let created = SliceNode(document: self, index: index)
        wrappers[index] = created
        return created
    }

    public var root: SliceNode { node(at: 0) }

    // MARK: - Sharing a document between threads

    /// Make this document safe to READ from several threads at once,
    /// and hand back the proof.
    ///
    /// A scaffold is immutable after the scan except for ONE thing: the
    /// wrapper cache, which `node(at:)` fills on first touch so that
    /// `is` can be index identity. That single write on a read is what
    /// makes two concurrent readers unsafe. Sealing does the filling up
    /// front, so afterwards every `node(at:)` takes the branch it
    /// already takes on a second visit, and nothing writes.
    ///
    /// OPT-IN, deliberately. The alternative designs each cost
    /// something on every read — a lock on the hottest function in the
    /// engine, or handles that no longer memoise — and the common case
    /// is a document one thread reads. This costs the sharer, and only
    /// the sharer: `node(at:)` is not changed at all, so an unsealed
    /// document runs exactly as it did.
    ///
    /// The price is one wrapper per record, paid at once instead of
    /// on demand — which is what a full traversal was going to
    /// allocate anyway. Measured on a 3.3 MB OOXML document (196k records).
    ///
    /// Anything that WRITES the document must happen first: schema
    /// annotation fills the type columns, and sealing does not stop it
    /// — it seals the caches a READ would otherwise write, which is
    /// the only hazard reading has.
    public func seal() -> SealedScaffold {
        for index in 0..<wrappers.count where wrappers[index] == nil {
            wrappers[index] = SliceNode(document: self, index: index)
        }
        return SealedScaffold(self)
    }
}

/// A scaffold document that has been sealed for concurrent reading —
/// and the evidence that it was.
///
/// `@unchecked Sendable` states a fact the compiler cannot: a value of
/// this type can only be made by `ScaffoldDocument.seal()`, and a
/// sealed document performs no writes on any read path. That is why
/// the exemption is on THIS type and not on `ScaffoldDocument`, which
/// is genuinely unsafe to share before sealing — putting it there
/// would be the same over-claim that `XDMFunction.apply` was making
/// with `@Sendable` (see `swift-concurrency-2026-08`).
///
/// (One exception, locked: the namespace axis keeps its nodes in the
/// document's `NamespaceNodeStore` so they keep their identity.)
///
/// The NODES it vends are not `Sendable` and do not need to be: each
/// thread asks for its own root and reads through it. Nothing crosses
/// a thread boundary except this value.
public struct SealedScaffold: @unchecked Sendable {
    private let document: ScaffoldDocument

    fileprivate init(_ document: ScaffoldDocument) { self.document = document }

    /// A root to read from, on whatever thread is asking.
    public var root: SliceNode { document.root }
}

/// One node of a scaffold document — an INDEX wearing the protocol.
public final class SliceNode: XDMNode {
    /// UNOWNED, so the document's wrapper cache and its wrappers do not
    /// form a cycle. The document is the owner: hold it for as long as
    /// you hold any node from it, which is what `ScaffoldLoader.load`
    /// returning a DOCUMENT is there to make natural.
    ///
    /// `unowned` rather than `unowned(unsafe)`: dropping the document
    /// while keeping a node is a caller error, and it should say so
    /// rather than read freed memory.
    unowned let document: ScaffoldDocument
    let index: Int

    init(document: ScaffoldDocument, index: Int) {
        self.document = document
        self.index = index
    }

    public var nodeKind: NodeKind {
        switch document.kind[index] {
        case 0: return .document
        case 1: return .element
        case 2: return .attribute
        case 3: return .text
        case 4: return .comment
        default: return .processingInstruction
        }
    }

    /// A lookup in the document's interned table, not a per-node cache.
    /// It was `lazy var` until 2026-08-16 — one memo per NODE for a
    /// handful of distinct answers, and a write on first read, which is
    /// what made a document unsafe to read from two threads at once.
    public var nodeName: QName? { document.name(of: index) }

    public var stringValue: String {
        switch document.kind[index] {
        case 1, 0:
            // Descendants are a CONTIGUOUS record range: from just past
            // this element's attributes to its next sibling (or the
            // next of the nearest ancestor that has one). One pass, no
            // recursion — the flat layout's gift.
            let end = subtreeEnd()
            var out = ""
            var i = index + 1
            while i < end {
                if document.kind[i] == 3 {
                    out += document.content(of: i)
                }
                i += 1
            }
            return out
        default:
            return document.content(of: index)
        }
    }

    func subtreeEnd() -> Int {
        var probe = index
        while probe != -1 {
            let next = document.nextSibling[Int(probe)]
            if next != -1 { return Int(next) }
            probe = Int(document.parentIndex[Int(probe)])
        }
        return document.count
    }

    public var parent: (any XDMNode)? {
        let p = document.parentIndex[index]
        return p == -1 ? nil : document.node(at: Int(p))
    }

    public var children: [any XDMNode] {
        var out: [any XDMNode] = []
        var child = document.firstChild[index]
        while child != -1 {
            out.append(document.node(at: Int(child)))
            child = document.nextSibling[Int(child)]
        }
        return out
    }

    public var attributes: [any XDMNode] {
        let n = Int(document.attrCount[index])
        guard n > 0 else { return [] }
        return (index + 1...index + n).map { document.node(at: $0) }
    }

    /// Seal this node.s DOCUMENT for concurrent reading, and return
    /// the proof — see `ScaffoldDocument.seal()`.
    ///
    /// On the node because a node is what a caller holds:
    /// `ScaffoldLoader.load` hands back a root, not a document.
    public func sealDocument() -> SealedScaffold { document.seal() }

    /// Token order IS document order — the scan appended in preorder.
    public var documentPosition: Int { index }

    /// dm:is-id: an xml:id, or an attribute the DTD declares ID.
    public var isID: Bool { isXMLID || document.attributeMarkings[Int32(index)] == .id }

    /// dm:is-idrefs: an attribute the DTD declares IDREF or IDREFS.
    public var isIDREFS: Bool { document.attributeMarkings[Int32(index)] == .idrefs }

    public var namespaceNodeStore: NamespaceNodeStore? { document.namespaceNodeStore }

    /// xmlns declarations in scope here — the same walk TreeNode does.
    public var inScopeNamespaces: [String: String] {
        var bindings: [String: String] = [:]
        var probe = index
        while probe != -1 {
            if let declared = document.namespaceDeclarations[Int32(probe)] {
                for (prefix, uri) in declared where bindings[prefix] == nil {
                    bindings[prefix] = uri
                }
            }
            probe = Int(document.parentIndex[probe])
        }
        return bindings
    }
}

// MARK: - Fast paths: the evaluator learning the layout

extension ScaffoldDocument {
    /// Does record INDEX carry exactly this (uri, local) name?
    /// Byte comparison against the buffers — no QName, no String.
    @inline(__always)
    func nameMatches(_ index: Int, uriBytes: [UInt8], localBytes: [UInt8]) -> Bool {
        guard Int(localLength[index]) == localBytes.count,
              Int(uriLength[index]) == uriBytes.count else { return false }
        let lo = Int(localOffset[index])
        for k in 0..<localBytes.count where source[lo + k] != localBytes[k] { return false }
        let uo = Int(uriOffset[index])
        if flags[index] & 2 != 0 {
            for k in 0..<uriBytes.count where decoded[uo + k] != uriBytes[k] { return false }
        } else {
            for k in 0..<uriBytes.count where source[uo + k] != uriBytes[k] { return false }
        }
        return true
    }
}

extension SliceNode {
    /// Element children with exactly this name — wrappers created only
    /// for matches. The general path materialises a wrapper and a
    /// QName for every child so a String compare can reject it.
    public func appendMatchingChildren(uriBytes: [UInt8], localBytes: [UInt8],
                                       into out: inout [any XDMNode]) {
        var child = document.firstChild[index]
        while child != -1 {
            let c = Int(child)
            if document.kind[c] == 1,
               document.nameMatches(c, uriBytes: uriBytes, localBytes: localBytes) {
                out.append(document.node(at: c))
            }
            child = document.nextSibling[c]
        }
    }

    /// The POSITIONth matching child, or nil — the no-allocation form
    /// for a step whose first predicate folded to a literal position.
    public func nthMatchingChild(uriBytes: [UInt8], localBytes: [UInt8],
                                 position: Int) -> SliceNode? {
        guard position >= 1 else { return nil }
        var remaining = position
        var child = document.firstChild[index]
        while child != -1 {
            let c = Int(child)
            if document.kind[c] == 1,
               document.nameMatches(c, uriBytes: uriBytes, localBytes: localBytes) {
                remaining -= 1
                if remaining == 0 { return document.node(at: c) }
            }
            child = document.nextSibling[c]
        }
        return nil
    }

    /// Attributes with exactly this name. Attr records sit contiguously
    /// after their element; misses cost a byte compare and nothing else.
    public func appendMatchingAttributes(uriBytes: [UInt8], localBytes: [UInt8],
                                         into out: inout [any XDMNode]) {
        let n = Int(document.attrCount[index])
        guard n > 0 else { return }
        for a in index + 1...index + n
        where document.nameMatches(a, uriBytes: uriBytes, localBytes: localBytes) {
            out.append(document.node(at: a))
        }
    }

    /// Every DESCENDANT element with exactly this name — the layout's
    /// gift: descendants are the contiguous record range from past the
    /// attributes to the subtree end, so `//name` is a linear scan of
    /// flat arrays. This is the shape the proof-of-floor measured at
    /// 140x, now behind the real evaluator.
    public func appendMatchingDescendants(uriBytes: [UInt8], localBytes: [UInt8],
                                          into out: inout [any XDMNode]) {
        let end = subtreeEnd()
        var i = index + 1 + Int(document.attrCount[index])
        while i < end {
            if document.kind[i] == 1,
               document.nameMatches(i, uriBytes: uriBytes, localBytes: localBytes) {
                out.append(document.node(at: i))
            }
            i += 1
        }
    }
}

extension TreeNode {
    /// The tree-side descendant walk, so the `//name` fold helps both
    /// backends. Recursive where the scaffold scans — the layouts
    /// differ, the contract does not.
    public func appendMatchingDescendants(namespaceURI: String, localName: String,
                                          into out: inout [any XDMNode]) {
        for child in childNodes {
            if child.nodeKind == .element {
                if let name = child.nodeName, name.localName == localName,
                   name.namespaceURI == namespaceURI {
                    out.append(child)
                }
                child.appendMatchingDescendants(namespaceURI: namespaceURI,
                                                localName: localName, into: &out)
            }
        }
    }
}
