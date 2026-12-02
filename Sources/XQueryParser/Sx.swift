/// The CL engine's IR as the actions build it, before the exporter writes
/// it: an s-expression. Only what the reader's IR holds is modelled.
///
/// The one CL identity to keep in mind: the empty list IS NIL, so a list
/// built empty is written as NIL is (`Sx.list`).
public indirect enum Sx: Equatable, Sendable {
    /// NIL, the empty list.
    case `nil`
    /// T.
    case t
    /// A keyword, by its lower-case name (`:sequence` is `.kw("sequence")`).
    case kw(String)
    /// The symbol CL:* (a wildcard).
    case star
    case str(String)
    /// An integer, as its decimal digits (no leading zeros).
    case int(String)
    /// An xs:decimal, as the exporter's RATIONAL->DECIMAL-STRING writes it.
    case dec(String)
    /// A double-float.
    case dbl(Double)
    /// A variable's name: a symbol in the namespace URI ("" for none).
    case variable(String, String)
    case list([Sx])
    /// A dotted pair.
    case pair(Sx, Sx)

    public static func == (x: Sx, y: Sx) -> Bool {
        switch (x, y) {
        case (.nil, .nil), (.t, .t), (.star, .star): return true
        case (.nil, .list(let v)), (.list(let v), .nil): return v.isEmpty
        case let (.kw(a), .kw(b)): return a == b
        case let (.str(a), .str(b)): return a.unicodeScalars.elementsEqual(b.unicodeScalars)
        case let (.int(a), .int(b)), let (.dec(a), .dec(b)): return a == b
        case let (.dbl(a), .dbl(b)): return a == b || (a.isNaN && b.isNaN)
        case let (.variable(u1, l1), .variable(u2, l2)): return u1 == u2 && l1 == l2
        case let (.list(a), .list(b)): return a == b
        case let (.pair(a1, b1), .pair(a2, b2)): return a1 == a2 && b1 == b2
        default: return false
        }
    }

    /// (KW . ARGS)
    public static func form(_ kw: String, _ args: [Sx] = []) -> Sx {
        .list([.kw(kw)] + args)
    }

    /// A list, NIL when empty.
    public static func listOrNil(_ v: [Sx]) -> Sx {
        v.isEmpty ? .nil : .list(v)
    }

    public var isNil: Bool {
        switch self {
        case .nil: return true
        case .list(let v): return v.isEmpty
        default: return false
        }
    }

    /// The items of a proper list (NIL's none).
    public var items: [Sx] {
        if case .list(let v) = self { return v }
        return []
    }

    /// The keyword this list is headed by.
    public var head: String? {
        if case .list(let v) = self, case .kw(let k)? = v.first { return k }
        return nil
    }

    public func isForm(_ kw: String) -> Bool { head == kw }

    /// GETF over the list's items after the first SKIP.
    public func getf(_ skip: Int, _ key: String) -> Sx? {
        let it = items
        var i = skip
        while i + 1 < it.count {
            if case .kw(let k) = it[i], k == key { return it[i + 1] }
            i += 2
        }
        return nil
    }

    public var string: String? {
        if case .str(let s) = self { return s }
        return nil
    }
}
