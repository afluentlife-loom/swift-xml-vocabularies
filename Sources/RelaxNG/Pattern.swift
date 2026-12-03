// The SIMPLE RELAX NG pattern algebra: the CL engine's patterns.lisp.
//
// Patterns are INTERNED (hash-consed) except ELEMENT patterns, which are
// unique per define and filled in after construction — the one place the
// graph cycles. Interning makes the smart constructors' identity tests
// (choice of a pattern with itself) pointer tests, and keeps the derivative
// patterns validation builds from multiplying.

final class Pattern: @unchecked Sendable {
    // @unchecked: every field is immutable once the schema is compiled; the
    // one `var` (an element's content) is written exactly once, by the
    // compiler, before the schema is returned.

    enum Kind {
        case empty, notAllowed, text
        case choice(Pattern, Pattern)
        case group(Pattern, Pattern)
        case interleave(Pattern, Pattern)
        case after(Pattern, Pattern)
        case oneOrMore(Pattern)
        case list(Pattern)
        case attribute(NameClass, Pattern)
        case data(any RelaxNGDatatype)
        case dataExcept(any RelaxNGDatatype, Pattern)
        case value(any RelaxNGDatatype, String, SchemaNamespaceContext)
        case element(NameClass)
    }

    let id: Int
    let kind: Kind
    /// Computed once, at construction: every derivative step asks it.
    let nullable: Bool
    /// An element pattern's content, set once by the compiler.
    fileprivate(set) var content: Pattern?

    init(id: Int, kind: Kind) {
        self.id = id
        self.kind = kind
        switch kind {
        case .empty, .text: nullable = true
        case .choice(let a, let b): nullable = a.nullable || b.nullable
        case .group(let a, let b), .interleave(let a, let b): nullable = a.nullable && b.nullable
        case .oneOrMore(let a): nullable = a.nullable
        default: nullable = false
        }
    }
}

/// The structural key a pattern is interned by.
struct PatternKey: Hashable {
    let tag: UInt8
    let a: Int
    let b: Int
}

/// Builds patterns through Clark's smart constructors, interning them.
///
/// The compiler owns one while building a schema; each validation run owns
/// one LAYERED on the schema's frozen table, so the compiled schema is never
/// written to and may be shared between threads.
///
/// The technique: spec:doc-swift-validation#shared-patterns (implements) “Equal patterns are one object”.
final class PatternBuilder {
    private var table: [PatternKey: Pattern] = [:]
    private let frozen: [PatternKey: Pattern]
    private var nextID: Int
    let empty: Pattern
    let notAllowed: Pattern
    let text: Pattern

    /// A builder for compiling a schema.
    init() {
        frozen = [:]
        nextID = 0
        let e = Pattern(id: 1, kind: .empty), n = Pattern(id: 2, kind: .notAllowed), t = Pattern(id: 3, kind: .text)
        empty = e; notAllowed = n; text = t
        nextID = 3
    }

    /// A builder for one validation run against a compiled schema.
    init(over schema: FrozenPatterns) {
        frozen = schema.table
        nextID = schema.nextID
        empty = schema.empty; notAllowed = schema.notAllowed; text = schema.text
    }

    /// The table, for a compiled schema to keep.
    func freeze() -> FrozenPatterns {
        FrozenPatterns(table: table, nextID: nextID, empty: empty, notAllowed: notAllowed, text: text)
    }

    private func fresh(_ kind: Pattern.Kind) -> Pattern {
        nextID += 1
        return Pattern(id: nextID, kind: kind)
    }

    private func intern(_ tag: UInt8, _ a: Pattern, _ b: Pattern?, _ make: () -> Pattern.Kind) -> Pattern {
        let key = PatternKey(tag: tag, a: a.id, b: b?.id ?? 0)
        if let p = table[key] ?? frozen[key] { return p }
        let p = fresh(make())
        table[key] = p
        return p
    }

    // SMART CONSTRUCTORS — Clark's identities: notAllowed annihilates a
    // group, is the unit of a choice; empty is the unit of a group and an
    // interleave.

    func choice(_ p1: Pattern, _ p2: Pattern) -> Pattern {
        if p1 === notAllowed { return p2 }
        if p2 === notAllowed { return p1 }
        if p1 === p2 { return p1 }
        // one level of deduplication: choice(a, choice(a, b)) is choice(a, b)
        if case .choice(let a, let b) = p2.kind, a === p1 || b === p1 { return p2 }
        if case .choice(let a, let b) = p1.kind, a === p2 || b === p2 { return p1 }
        return intern(1, p1, p2) { .choice(p1, p2) }
    }

    func group(_ p1: Pattern, _ p2: Pattern) -> Pattern {
        if p1 === notAllowed || p2 === notAllowed { return notAllowed }
        if p1 === empty { return p2 }
        if p2 === empty { return p1 }
        return intern(2, p1, p2) { .group(p1, p2) }
    }

    func interleave(_ p1: Pattern, _ p2: Pattern) -> Pattern {
        if p1 === notAllowed || p2 === notAllowed { return notAllowed }
        if p1 === empty { return p2 }
        if p2 === empty { return p1 }
        return intern(3, p1, p2) { .interleave(p1, p2) }
    }

    func after(_ p1: Pattern, _ p2: Pattern) -> Pattern {
        if p1 === notAllowed || p2 === notAllowed { return notAllowed }
        return intern(4, p1, p2) { .after(p1, p2) }
    }

    func oneOrMore(_ p: Pattern) -> Pattern {
        p === notAllowed ? notAllowed : intern(5, p, nil) { .oneOrMore(p) }
    }

    func list(_ p: Pattern) -> Pattern {
        p === notAllowed ? notAllowed : intern(6, p, nil) { .list(p) }
    }

    // Leaves carrying a name class or a datatype are made fresh: they are
    // built only by the compiler, once per occurrence in the schema.

    func attribute(_ nc: NameClass, _ p: Pattern) -> Pattern { fresh(.attribute(nc, p)) }
    func data(_ dt: any RelaxNGDatatype) -> Pattern { fresh(.data(dt)) }
    func dataExcept(_ dt: any RelaxNGDatatype, _ except: Pattern) -> Pattern { fresh(.dataExcept(dt, except)) }
    func value(_ dt: any RelaxNGDatatype, _ v: String, _ cx: SchemaNamespaceContext) -> Pattern {
        fresh(.value(dt, v, cx))
    }

    /// A fresh ELEMENT pattern; its content is set by `setContent`. Not
    /// interned: an element pattern is identified by the define it came from.
    func element(_ nc: NameClass) -> Pattern { fresh(.element(nc)) }
    func setContent(_ element: Pattern, _ content: Pattern) { element.content = content }
}

/// A compiled schema's intern table, read-only from then on.
struct FrozenPatterns: @unchecked Sendable {
    // @unchecked: never mutated after the compile that made it.
    let table: [PatternKey: Pattern]
    let nextID: Int
    let empty: Pattern
    let notAllowed: Pattern
    let text: Pattern
}
