/// The canonical piece document, version 1: one XDM document tree as bytes
/// the CL, Swift and Rust engines all write alike from the same XML, and
/// all read (cl-xml-vocabularies `docs/canonical-piece-document.xhtml`,
/// the size-contracts item's parity matrix, 2026-10-22).
///
/// This port keeps its own layouts (the scaffold, `PieceDocument`) and maps
/// to and from the format here. The WRITER walks `any XDMNode`, so it
/// writes either store, and the bytes say what the store holds: two text
/// siblings it failed to merge are written as two, and a reader refuses
/// them. The READER verifies everything before it builds anything, then
/// builds through `PieceBuilder`.
///
/// Names and prefixes are compared as UTF-8 OCTETS throughout: Swift's
/// `String` equality and ordering are canonical-equivalence based, and the
/// format orders and deduplicates by octets.
public enum CanonicalPiece {
    public static let magic: [UInt8] = [0x89, 0x58, 0x50, 0x44, 0x0D, 0x0A, 0x1A, 0x0A]
    public static let version: UInt32 = 1
    public static let convention = "xdm-nodes/1"
    static let none: UInt32 = .max
    static let xmlNamespace = "http://www.w3.org/XML/1998/namespace"

    /// A reader's refusal: one of the format's reason words (section 6), the same
    /// in every engine, and what it saw.
    public struct Refusal: Error, CustomStringConvertible {
        public let reason: String
        public let detail: String
        public var description: String { "\(reason) (\(detail))" }
    }

    typealias Octets = [UInt8]
    typealias Scope = [(prefix: Octets, uri: Octets)]

    struct NameKey: Hashable {
        let prefix: Octets
        let uri: Octets
        let local: Octets
    }

    static func precedes(_ a: Octets, _ b: Octets) -> Bool {
        a.lexicographicallyPrecedes(b)
    }

    /// NODE's in-scope namespaces (XDM 3.1 §6.2.4), the xml prefix and
    /// unbound prefixes left out, sorted by prefix octets.
    static func scope(of node: any XDMNode) -> Scope {
        node.inScopeNamespaces
            .filter { $0.key != "xml" && !$0.value.isEmpty }
            .map { (prefix: Octets($0.key.utf8), uri: Octets($0.value.utf8)) }
            .sorted { precedes($0.prefix, $1.prefix) }
    }

    /// The namespace table's entries for an element (section 5): each binding in
    /// SCOPE not bound the same in PARENT, and each prefix PARENT binds
    /// that SCOPE does not, with the empty URI.
    static func difference(_ parent: Scope, _ scope: Scope) -> Scope {
        var out: Scope = scope.filter { binding in
            parent.first(where: { $0.prefix == binding.prefix })?.uri != binding.uri
        }
        for binding in parent where !scope.contains(where: { $0.prefix == binding.prefix }) {
            out.append((prefix: binding.prefix, uri: []))
        }
        return out.sorted { precedes($0.prefix, $1.prefix) }
    }

    final class Writer {
        var records: [UInt32] = []
        var names: [NameKey] = []
        var nameIds: [NameKey: UInt32] = [:]
        var namespaces: [(element: UInt32, prefix: Octets, uri: Octets)] = []
        var content: Octets = []

        func nameId(_ prefix: String, _ uri: String, _ local: String) -> UInt32 {
            let key = NameKey(prefix: Octets(prefix.utf8), uri: Octets(uri.utf8), local: Octets(local.utf8))
            if let id = nameIds[key] { return id }
            let id = UInt32(names.count)
            names.append(key)
            nameIds[key] = id
            return id
        }

        @discardableResult
        func record(_ kind: UInt32, _ parent: UInt32, _ name: UInt32, _ value: String?) -> UInt32 {
            let index = UInt32(records.count / 5)
            let offset = UInt32(content.count)
            let bytes = Octets((value ?? "").utf8)
            content.append(contentsOf: bytes)
            records.append(contentsOf: [kind, parent, name, offset, UInt32(bytes.count)])
            return index
        }

        func node(_ n: any XDMNode, parent: UInt32, parentScope: Scope) {
            switch n.nodeKind {
            case .element:
                let name = n.nodeName!
                let index = record(1, parent, nameId(name.prefix, name.namespaceURI, name.localName), nil)
                let scope = CanonicalPiece.scope(of: n)
                for binding in CanonicalPiece.difference(parentScope, scope) {
                    namespaces.append((element: index, prefix: binding.prefix, uri: binding.uri))
                }
                for a in n.attributes {
                    let an = a.nodeName!
                    record(2, index, nameId(an.prefix, an.namespaceURI, an.localName), a.stringValue)
                }
                for c in n.children {
                    node(c, parent: index, parentScope: scope)
                }
            case .text:
                record(3, parent, CanonicalPiece.none, n.stringValue)
            case .comment:
                record(8, parent, CanonicalPiece.none, n.stringValue)
            case .processingInstruction:
                record(7, parent, nameId("", "", n.nodeName?.localName ?? ""), n.stringValue)
            case .document, .attribute, .namespace:
                break
            }
        }
    }

    static func put(_ n: UInt32, _ out: inout Octets) {
        out.append(contentsOf: [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF),
                                UInt8((n >> 16) & 0xFF), UInt8(n >> 24)])
    }

    static func put(_ s: Octets, _ out: inout Octets) {
        put(UInt32(s.count), &out)
        out.append(contentsOf: s)
    }

    /// DOCUMENT, a document node of any store, as a canonical piece document.
    public static func write(_ document: any XDMNode) -> [UInt8] {
        precondition(document.nodeKind == .document, "write takes a document node")
        let w = Writer()
        w.record(9, none, none, nil)
        for c in document.children {
            w.node(c, parent: 0, parentScope: [])
        }
        var out: Octets = []
        out.reserveCapacity(64 + w.records.count * 4 + w.content.count)
        out.append(contentsOf: magic)
        put(version, &out)
        put(Octets(convention.utf8), &out)
        put(UInt32(w.records.count / 5), &out)
        put(UInt32(w.names.count), &out)
        put(UInt32(w.namespaces.count), &out)
        put(UInt32(w.content.count), &out)
        for name in w.names {
            put(name.prefix, &out)
            put(name.uri, &out)
            put(name.local, &out)
        }
        for v in w.records { put(v, &out) }
        for ns in w.namespaces {
            put(ns.element, &out)
            put(ns.prefix, &out)
            put(ns.uri, &out)
        }
        out.append(contentsOf: w.content)
        return out
    }

    struct Cursor {
        let bytes: Octets
        var pos = 0

        func need(_ n: Int, _ what: String) throws {
            if n > bytes.count - pos {
                throw Refusal(reason: "truncated",
                              detail: "\(what) needs \(n) octets at \(pos), \(bytes.count - pos) remain")
            }
        }

        mutating func u32(_ what: String) throws -> UInt32 {
            try need(4, what)
            let v = UInt32(bytes[pos]) | UInt32(bytes[pos + 1]) << 8
                | UInt32(bytes[pos + 2]) << 16 | UInt32(bytes[pos + 3]) << 24
            pos += 4
            return v
        }

        mutating func octets(_ what: String) throws -> Octets {
            let n = Int(try u32(what))
            try need(n, what)
            let s = Array(bytes[pos ..< pos + n])
            pos += n
            _ = try CanonicalPiece.string(s, what)
            return s
        }
    }

    static func string(_ octets: some Collection<UInt8>, _ what: String) throws -> String {
        // Decoding repairs ill-formed input with U+FFFD, so the octets
        // survive a round trip exactly when they were well-formed UTF-8
        // (`String(validating:as:)` needs macOS 15; this package targets 13).
        let s = String(decoding: octets, as: UTF8.self)
        guard s.utf8.elementsEqual(octets) else {
            throw Refusal(reason: "bad-utf8", detail: what)
        }
        return s
    }

    /// A verified canonical piece document.
    public struct Decoded {
        public let names: [(prefix: String, uri: String, local: String)]
        /// (kind, parent, name, content) per record.
        public let records: [(kind: UInt32, parent: UInt32, name: UInt32, content: String)]
        /// Each element's namespace difference, by record.
        public let deltas: [[(prefix: String, uri: String)]]
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    /// BYTES verified as a canonical piece document (section 6), or the refusal.
    public static func decode(_ bytes: [UInt8]) throws -> Decoded {
        func refuse(_ reason: String, _ detail: String) -> Refusal {
            Refusal(reason: reason, detail: detail)
        }
        var c = Cursor(bytes: bytes)
        try c.need(8, "magic")
        guard Array(bytes[0 ..< 8]) == magic else { throw refuse("bad-magic", "\(Array(bytes[0 ..< 8]))") }
        c.pos = 8
        let v = try c.u32("version")
        guard v == version else { throw refuse("bad-version", "version \(v)") }
        let conv = try string(try c.octets("convention"), "convention")
        guard conv == convention else { throw refuse("bad-convention", conv) }
        let n = Int(try c.u32("node count")), m = Int(try c.u32("name count"))
        let k = Int(try c.u32("namespace count")), total = Int(try c.u32("content length"))
        // The smallest the four tables can be, before anything is reserved.
        try c.need(12 * m + 20 * n + 12 * k + total, "the four tables")
        var nameKeys: [NameKey] = []
        var names: [(prefix: String, uri: String, local: String)] = []
        nameKeys.reserveCapacity(m)
        for _ in 0 ..< m {
            let p = try c.octets("name prefix"), u = try c.octets("name URI"), l = try c.octets("local name")
            nameKeys.append(NameKey(prefix: p, uri: u, local: l))
            names.append((prefix: try string(p, ""), uri: try string(u, ""), local: try string(l, "")))
        }
        var raw: [[UInt32]] = []
        raw.reserveCapacity(n)
        for _ in 0 ..< n {
            raw.append([try c.u32("node kind"), try c.u32("parent"), try c.u32("name"),
                        try c.u32("offset"), try c.u32("length")])
        }
        var namespaces: [(element: Int, prefix: Octets, uri: Octets)] = []
        for _ in 0 ..< k {
            namespaces.append((element: Int(try c.u32("namespace element")),
                               prefix: try c.octets("namespace prefix"), uri: try c.octets("namespace URI")))
        }
        try c.need(total, "content")
        let start = c.pos
        if start + total < bytes.count {
            throw refuse("trailing-octets", "\(bytes.count - start - total) octets after the content")
        }

        // Content: offsets are the running total (section 4).
        var records: [(kind: UInt32, parent: UInt32, name: UInt32, content: String)] = []
        records.reserveCapacity(n)
        var running = 0
        for (i, r) in raw.enumerated() {
            let kind = r[0], off = Int(r[3]), len = Int(r[4])
            if off != running || off + len > total || ((kind == 9 || kind == 1) && len > 0) {
                throw refuse("content-offset",
                             "record \(i) (kind \(kind)): offset \(off) length \(len), running \(running) of \(total)")
            }
            if kind == 3 && len == 0 { throw refuse("empty-text", "record \(i)") }
            let text = try string(bytes[start + off ..< start + off + len], "record \(i)'s content")
            records.append((kind: kind, parent: r[1], name: r[2], content: text))
            running += len
        }
        if running != total { throw refuse("content-offset", "records claim \(running) octets, the header \(total)") }

        // Names (section 5).
        var seen = Set<NameKey>()
        for key in nameKeys where !seen.insert(key).inserted {
            throw refuse("name-order", "duplicate name")
        }
        var next = 0
        for (i, r) in records.enumerated() {
            if r.kind == 1 || r.kind == 2 || r.kind == 7 {
                let id = Int(r.name)
                guard r.name != none, id < m else { throw refuse("bad-name", "record \(i): name \(r.name) of \(m)") }
                if nameKeys[id].local.isEmpty { throw refuse("bad-name", "record \(i): empty local name") }
                if r.kind == 7 && (!nameKeys[id].prefix.isEmpty || !nameKeys[id].uri.isEmpty) {
                    throw refuse("bad-name", "record \(i): a PI target with a namespace")
                }
                if id == next { next += 1 } else if id > next {
                    throw refuse("name-order", "record \(i) uses name \(id) before \(next)")
                }
            } else if r.name != none {
                throw refuse("bad-name", "record \(i) (kind \(r.kind)) has a name")
            }
        }
        if next != m { throw refuse("name-order", "\(next) of \(m) names are used") }

        // The tree (section 4).
        guard n > 0 else { throw refuse("bad-kind", "no document node") }
        guard records[0].kind == 9, records[0].parent == none else {
            throw refuse("bad-kind", "record 0 is not the document node")
        }
        var stack = [0]
        var host: Int? = nil
        var attributeNames: [(Octets, Octets)] = []
        for i in 1 ..< n {
            let kind = records[i].kind
            guard [1, 2, 3, 7, 8].contains(kind) else { throw refuse("bad-kind", "record \(i) has kind \(kind)") }
            guard records[i].parent < UInt32(i) else { throw refuse("bad-parent", "record \(i)'s parent \(records[i].parent)") }
            let parent = Int(records[i].parent)
            if kind == 2 {
                guard host == parent else { throw refuse("attribute-out-of-place", "record \(i) (parent \(parent))") }
                let key = nameKeys[Int(records[i].name)]
                if attributeNames.contains(where: { $0.0 == key.uri && $0.1 == key.local }) {
                    throw refuse("duplicate-attribute", "record \(i)")
                }
                attributeNames.append((key.uri, key.local))
            } else {
                host = nil
                attributeNames.removeAll()
                while let top = stack.last, top != parent { stack.removeLast() }
                if stack.isEmpty { throw refuse("bad-parent", "record \(i)'s parent \(parent) is not open") }
                if kind == 3 && records[i - 1].kind == 3 && Int(records[i - 1].parent) == parent {
                    throw refuse("adjacent-text", "records \(i - 1) and \(i)")
                }
                if kind == 1 {
                    stack.append(i)
                    host = i
                }
            }
        }

        // Namespaces (section 5).
        var deltas = [Scope](repeating: [], count: n)
        var previous: (element: Int, prefix: Octets)? = nil
        for entry in namespaces {
            guard entry.element < n, records[entry.element].kind == 1 else {
                throw refuse("namespace-owner", "element \(entry.element)")
            }
            if let p = previous, entry.element < p.element
                || (entry.element == p.element && !precedes(p.prefix, entry.prefix)) {
                throw refuse("namespace-order", "element \(entry.element)")
            }
            if entry.prefix == Octets("xml".utf8) || entry.prefix == Octets("xmlns".utf8) {
                throw refuse("bad-namespace", "element \(entry.element)")
            }
            deltas[entry.element].append((prefix: entry.prefix, uri: entry.uri))
            previous = (entry.element, entry.prefix)
        }
        let xmlPrefix = Octets("xml".utf8), xmlURI = Octets(xmlNamespace.utf8)
        func bound(_ scope: Scope, _ prefix: Octets) -> Octets {
            if prefix == xmlPrefix { return xmlURI }
            return scope.first(where: { $0.prefix == prefix })?.uri ?? []
        }
        var scopes = [Scope](repeating: [], count: n)
        for i in 0 ..< n where records[i].kind == 1 || records[i].kind == 2 {
            let parent = Int(records[i].parent)
            let owner = records[i].kind == 1 ? i : parent
            if records[i].kind == 1 {
                let parentScope = scopes[parent]
                var scope = parentScope
                for d in deltas[i] {
                    if bound(parentScope, d.prefix) == d.uri {
                        throw refuse("bad-namespace", "record \(i) rebinds a prefix as its parent does")
                    }
                    scope.removeAll { $0.prefix == d.prefix }
                    if !d.uri.isEmpty { scope.append(d) }
                }
                scopes[i] = scope
            }
            let key = nameKeys[Int(records[i].name)]
            let ok = records[i].kind == 2 && key.prefix.isEmpty
                ? key.uri.isEmpty
                : bound(scopes[owner], key.prefix) == key.uri && (key.prefix.isEmpty || !key.uri.isEmpty)
            if !ok { throw refuse("unbound-prefix", "record \(i)") }
        }
        let named = try deltas.map { delta in
            try delta.map { (prefix: try string($0.prefix, ""), uri: try string($0.uri, "")) }
        }
        return Decoded(names: names, records: records, deltas: named)
    }

    /// BYTES as a piece document, its document node: verified first, built
    /// through `PieceBuilder` second.
    public static func read(_ bytes: [UInt8]) throws -> PieceNode {
        let d = try decode(bytes)
        let b = PieceBuilder()
        var open = [0]
        for i in 1 ..< d.records.count {
            let r = d.records[i]
            let parent = Int(r.parent)
            if r.kind != 2 {
                while open.last! != parent {
                    b.endElement()
                    open.removeLast()
                }
            }
            switch r.kind {
            case 1:
                let name = d.names[Int(r.name)]
                b.startElement(QName(namespaceURI: name.uri, localName: name.local, prefix: name.prefix))
                for binding in d.deltas[i] { b.declareNamespace(binding.prefix, binding.uri) }
                open.append(i)
            case 2:
                let name = d.names[Int(r.name)]
                b.addAttribute(QName(namespaceURI: name.uri, localName: name.local, prefix: name.prefix), r.content)
            case 3: b.appendText(r.content)
            case 8: b.appendComment(r.content)
            default: b.appendProcessingInstruction(d.names[Int(r.name)].local, r.content)
            }
        }
        while open.last! != 0 {
            b.endElement()
            open.removeLast()
        }
        return b.rootNode
    }
}
