// §7 restrictions, on the simplified IR: the CL engine's simplify.lisp, §7.

struct Restrictions {
    let elementDefines: [String: ElementDefine?]

    /// What an ancestor contributes to a pattern's context.
    enum Flag: Hashable {
        case start, attribute, oneOrMore, list, except
        /// A group or interleave under oneOrMore: what §7.1.2 names.
        case oneOrMoreGroup
    }

    /// A pattern's kind, as §7.1 names it.
    enum Kind: Hashable {
        case attribute, ref, list, text, interleave, data, value, group, oneOrMore, empty, other
    }

    /// §7.1 PROHIBITED PATHS, as the spec states them: a pattern of kind K
    /// may not have an ancestor of kind A. Data, not code — the spec's own
    /// form is a table, so the code's is too.
    static let prohibitedPaths: [(section: String, ancestor: Flag, kinds: Set<Kind>)] = [
        // §7.1.1 attribute//ref, attribute//attribute
        ("7.1.1", .attribute, [.ref, .attribute]),
        // §7.1.2 oneOrMore//group//attribute, oneOrMore//interleave//attribute
        ("7.1.2", .oneOrMoreGroup, [.attribute]),
        // §7.1.3 list//list, list//ref, list//attribute, list//text, list//interleave
        ("7.1.3", .list, [.list, .ref, .attribute, .text, .interleave]),
        // §7.1.4 data/except//attribute, ref, text, list, group, interleave, oneOrMore, empty
        ("7.1.4", .except, [.attribute, .ref, .text, .list, .group, .interleave, .oneOrMore, .empty]),
        // §7.1.5 start//attribute, data, value, text, list, group, interleave, oneOrMore, empty
        ("7.1.5", .start, [.attribute, .data, .value, .text, .list, .group, .interleave, .oneOrMore, .empty]),
    ]

    static func kind(_ p: IR) -> Kind {
        switch p {
        case .attribute: return .attribute
        case .ref: return .ref
        case .list: return .list
        case .text: return .text
        case .interleave: return .interleave
        case .data: return .data
        case .value: return .value
        case .group: return .group
        case .oneOrMore: return .oneOrMore
        case .empty: return .empty
        default: return .other
        }
    }

    /// The sub-patterns of P, with the context flag each one adds (nil: none).
    private static func children(_ p: IR) -> [(IR, ChildFlag)] {
        switch p {
        case .attribute(_, let c): return [(c, .flag(.attribute))]
        case .oneOrMore(let c): return [(c, .flag(.oneOrMore))]
        case .list(let c): return [(c, .flag(.list))]
        case .group(let a, let b), .interleave(let a, let b): return [(a, .group), (b, .group)]
        case .choice(let a, let b): return [(a, .none), (b, .none)]
        case .data(_, _, let except?): return [(except, .flag(.except))]
        default: return []
        }
    }

    private enum ChildFlag { case none, group, flag(Flag) }

    /// The context of a child reached through FLAG: a group/interleave under
    /// oneOrMore is what §7.1.2 names.
    private static func childContext(_ flag: ChildFlag, _ ctx: Set<Flag>) -> Set<Flag> {
        switch flag {
        case .none: return ctx
        case .group: return ctx.contains(.oneOrMore) ? ctx.union([.oneOrMoreGroup]) : ctx
        case .flag(let f): return ctx.union([f])
        }
    }

    /// §7.1 over P, whose ancestors are described by CTX; and §7.3's rule
    /// that an attribute with an infinite name class sits under oneOrMore.
    func restrict(_ p: IR, _ ctx: Set<Flag>) throws {
        let k = Self.kind(p)
        for row in Self.prohibitedPaths where ctx.contains(row.ancestor) && row.kinds.contains(k) {
            throw fail(row.section, "\(k) is not allowed below \(row.ancestor)")
        }
        if case .attribute(let nc, _) = p, nc.isInfinite, !ctx.contains(.oneOrMore) {
            throw fail("7.3", "an attribute with an infinite name class outside oneOrMore")
        }
        for (child, flag) in Self.children(p) { try restrict(child, Self.childContext(flag, ctx)) }
    }

    // MARK: §7.2 string sequences

    enum ContentType: Int { case empty = 0, complex = 1, simple = 2 }

    /// One of empty, complex, simple — or nil when P's content is not groupable.
    static func contentType(_ p: IR) -> ContentType? {
        switch p {
        case .value, .data, .list: return .simple
        case .text, .ref: return .complex
        case .empty, .notAllowed: return .empty
        case .attribute(_, let c): return contentType(c) == nil ? nil : .empty
        case .oneOrMore(let c):
            guard let t = contentType(c), groupable(t, t) else { return nil }
            return t
        case .choice(let a, let b):
            guard let x = contentType(a), let y = contentType(b) else { return nil }
            return max(x, y)
        case .group(let a, let b), .interleave(let a, let b):
            guard let x = contentType(a), let y = contentType(b), groupable(x, y) else { return nil }
            return max(x, y)
        default:
            preconditionFailure("no element, grammar or parentRef survives simplification")
        }
    }

    private static func groupable(_ a: ContentType, _ b: ContentType) -> Bool {
        a == .empty || b == .empty || (a == .complex && b == .complex)
    }

    private static func max(_ a: ContentType, _ b: ContentType) -> ContentType { a.rawValue > b.rawValue ? a : b }

    // MARK: §7.3 / §7.4 overlaps

    private static func attributeClasses(_ p: IR) -> [NameClass] {
        switch p {
        case .attribute(let nc, _): return [nc]
        case .group(let a, let b), .interleave(let a, let b), .choice(let a, let b):
            return attributeClasses(a) + attributeClasses(b)
        case .oneOrMore(let a): return attributeClasses(a)
        default: return []
        }
    }

    private func elementClasses(_ p: IR) -> [NameClass] {
        switch p {
        case .ref(let name): return (elementDefines[name] ?? nil).map { [$0.nameClass] } ?? []
        case .group(let a, let b), .interleave(let a, let b), .choice(let a, let b):
            return elementClasses(a) + elementClasses(b)
        case .oneOrMore(let a): return elementClasses(a)
        default: return []
        }
    }

    private static func hasText(_ p: IR) -> Bool {
        switch p {
        case .text: return true
        case .group(let a, let b), .interleave(let a, let b), .choice(let a, let b): return hasText(a) || hasText(b)
        case .oneOrMore(let a): return hasText(a)
        default: return false
        }
    }

    func checkOverlaps(_ p: IR) throws {
        switch p {
        case .group(let a, let b), .interleave(let a, let b):
            for x in Self.attributeClasses(a) {
                for y in Self.attributeClasses(b) where NameClass.overlap(x, y) {
                    throw fail("7.3", "duplicate attribute")
                }
            }
            if case .interleave = p {
                for x in elementClasses(a) {
                    for y in elementClasses(b) where NameClass.overlap(x, y) {
                        throw fail("7.4", "an element on both sides of interleave")
                    }
                }
                if Self.hasText(a) && Self.hasText(b) { throw fail("7.4", "text on both sides of interleave") }
            }
            try checkOverlaps(a)
            try checkOverlaps(b)
        case .choice(let a, let b):
            try checkOverlaps(a)
            try checkOverlaps(b)
        case .oneOrMore(let a), .list(let a), .attribute(_, let a):
            try checkOverlaps(a)
        default:
            break
        }
    }
}
