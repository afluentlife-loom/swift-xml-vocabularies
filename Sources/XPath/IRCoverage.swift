import XDMGenerated

/// What this implementation does with each head of the engine's core
/// IR vocabulary.
///
/// Hand-written on purpose. The vocabulary itself is generated (see
/// `XPathIRVocabulary.generated.swift`); this is the part a person has
/// to decide, and the test in `IRCoverageTests` asserts that the two
/// agree exactly. So a head added to the CL engine breaks the build
/// here until somebody says what it means in Swift — which is the
/// check whose absence let the July 2026 port fall five weeks behind
/// the engine while still compiling and passing its own tests.
///
/// `deferred` is a first-class answer. The point is not to implement
/// everything; it is that nothing goes UNCLASSIFIED.
public enum IRCoverage: Equatable, Sendable {
    case implemented
    case deferred(String)
}

public enum XPathIRCoverage {

    public static let table: [String: IRCoverage] = [
        // Primaries
        "literal": .implemented,
        "number": .implemented,
        "variable": .implemented,
        "context-item": .implemented,
        "sequence": .implemented,

        // Arithmetic
        "+": .implemented,
        "-": .implemented,
        "neg": .implemented,
        "*": .implemented,
        "div": .implemented,
        "idiv": .implemented,
        "mod": .implemented,

        // General comparisons
        "=": .implemented,
        "/=": .implemented,
        "<": .implemented,
        "<=": .implemented,
        ">": .implemented,
        ">=": .implemented,

        // Value comparisons
        "eq": .implemented,
        "ne": .implemented,
        "lt": .implemented,
        "le": .implemented,
        "gt": .implemented,
        "ge": .implemented,

        // Logical / conditional / range
        "and": .implemented,
        "or": .implemented,
        "if": .implemented,
        "to": .implemented,

        // Binding forms
        "for": .implemented,
        "let": .implemented,
        "some": .implemented,
        "every": .implemented,

        // Paths, steps and predicates — over TreeNode, the first
        // concrete backend behind the XDMNode protocol.
        "path": .implemented,
        "filter": .implemented,
        "attribute": .implemented,

        // Node comparisons: identity is reference identity, ordering
        // is the backend's declared documentPosition.
        "is": .implemented,
        "precedes": .implemented,
        "follows": .implemented,

        // All twelve axes.
        "child": .implemented,
        "descendant": .implemented,
        "descendant-or-self": .implemented,
        "parent": .implemented,
        "ancestor": .implemented,
        "ancestor-or-self": .implemented,
        "following-sibling": .implemented,
        "preceding-sibling": .implemented,
        "following": .implemented,
        "preceding": .implemented,
        "self": .implemented,

        // Set operators — document-ordered, deduplicated by identity.
        "union": .implemented,
        "intersect": .implemented,
        "except": .implemented,

        // --- Deferred, with the reason it is deferred --------------

        // The XSLT compiler's per-expression static context. This
        // implementation resolves name-test prefixes in the PARSER,
        // against the static context it is handed, so a stamp carried
        // to evaluation has nothing to tell it. It becomes real the
        // day this consumes XSLT-compiled IR rather than parsing its
        // own source — and then it must be honoured, not skipped: the
        // stamp is the only record of which namespaces the expression
        // was written under.
        "in-scope-namespaces":
            .deferred("prefixes resolve in the parser here, not at evaluation"),

        // The same shape, and deferred for the same reason: this
        // implementation takes the default element namespace as a
        // PARSER PARAMETER (`XPathParser.init(_:namespaces:defaultElementNamespace:)`)
        // and resolves unprefixed element tests while parsing, so a
        // stamp arriving at evaluation has nothing left to decide. It
        // becomes real on the same day `in-scope-namespaces` does —
        // when this consumes XSLT-compiled IR instead of parsing its
        // own source — and then it must be honoured rather than
        // skipped, because an XSLT-compiled expression ALWAYS carries
        // it (even as the empty string) while bare XPath never does.
        "default-element-namespace":
            .deferred("a parser parameter here, not a stamp at evaluation"),

        // Type operators. Deferred rows until plan-0019 S5 (plan-0014
        // R8), long after each evaluated: the QT3 universe proves them —
        // prod/CastExpr, CastableExpr, TreatExpr and InstanceofExpr pass
        // through XPathIR.castAs, castableAs, treatAs and instanceOf
        // (casts by value and by the casting table, plan-0014 S4 and
        // plan-0019 S2).
        "cast": .implemented,
        "castable": .implemented,
        "treat": .implemented,
        "instance-of": .implemented,

        // Defined in terms of the function library, so unblocked with it.
        "string-concat": .implemented,
        "simple-map": .implemented,

        // Higher-order, maps and arrays: function items, maps and arrays
        // are Item cases, and XPathIR.namedFunctionRef, mapConstructor,
        // squareArray and curlyArray evaluate them (prod/NamedFunctionRef,
        // MapConstructor, ArrayConstructor in the universe); these rows
        // were left deferred when they landed (plan-0014 R8, plan-0019 S5).
        "inline-fn": .implemented,
        "named-fn-ref": .implemented,
        "map-ctor": .implemented,
        "square-array": .implemented,
        "curly-array": .implemented,

        // Host-language stamp. The XSLT layer exists now; what does not
        // is an XPath 1.0 compatibility mode in the evaluator (QT3's
        // xpath-1.0-compatibility environment, 5 cases, unsupported).
        "xpath-1.0-compat": .deferred("no XPath 1.0 compatibility mode in the evaluator"),

        // The two heads regen faea4de (engine 107f347) added. This
        // row pair is the check working as designed — the package did
        // not BUILD between that regen and 2026-09-11, so the test
        // that asks for it could not run, and the memory of that
        // interval reads "the head was added, nothing failed".
        //
        // Unary plus — its own IR case since 2026-09-11. `parseUnary`
        // used to count signs and fold `+A` to A, so the engine's B.2
        // rule (numeric operands only; `+"a"` is XPTY0004) was not
        // applied here; `XPathIR.positive` now carries it to the
        // evaluator's arithmetic door.
        "pos": .implemented,

        // namespace:: — Axis.namespace over XDM's NamespaceNode
        // (NamespaceAxisTests; the universe's Axes cases); deferred here
        // until plan-0019 S5.
        "namespace": .implemented,

        // Added by the 2026-09-12 regen (engine 69aa90e). The port
        // had already built it before the engine's table named it:
        // `XPathIR.withDefaultCollation` since e08c92b, stamped by the
        // XSLT compiler from [xsl:]default-collation.
        "default-collation": .implemented,

        // Added by the 2026-10-14 regen (engine 41df38e0).
        //
        // Two heads the port already carried under its own names: the
        // engine's table now NAMES them, it did not newly grow them.
        // `call` is `XPathIR.functionCall` (resolved at parse) and
        // `placeholder` is `XPathIR.argumentPlaceholder` (partial
        // application, XPath 3.1 §3.1.5.1).
        "call": .implemented,
        "placeholder": .implemented,

        // The same shape as in-scope-namespaces: the static base URI
        // is an ENVIRONMENT parameter here (`XPathEnvironment`), read
        // by fn:static-base-uri at evaluation, so a stamp has nothing
        // to say until this consumes XSLT-compiled IR.
        "static-base-uri":
            .deferred("an environment parameter here, not a stamp at evaluation"),

        // XPath 4.0 syntax. The parser here is 3.1; these become real
        // with a 4.0 grammar, not one head at a time.
        "precedes-or-is": .deferred("XPath 4.0 operator; the parser here is 3.1"),
        "follows-or-is": .deferred("XPath 4.0 operator; the parser here is 3.1"),
        "is-not": .deferred("XPath 4.0 operator; the parser here is 3.1"),
        "pipeline": .deferred("XPath 4.0 operator; the parser here is 3.1"),
        "keyword-argument": .deferred("XPath 4.0 call syntax; the parser here is 3.1"),
        "qname-literal": .deferred("XPath 4.0 primary; the parser here is 3.1"),
        // the CL export at f6b127b7 (cl plan-0218): the 4.0 item:: axis and
        // the record update `but with' (cl plan-0209 S2)
        "item": .deferred("XPath 4.0 axis; the parser here is 3.1"),
        "but-with": .deferred("XPath 4.0 operator; the parser here is 3.1"),
    ]

    /// Heads carried by this implementation.
    public static var implemented: Set<String> {
        Set(table.filter { $0.value == .implemented }.keys)
    }

    /// Heads the engine has and this implementation does not, with
    /// the stated reason. This is the honest measure of how far the
    /// Swift side is from the engine — a number rather than an
    /// impression.
    public static var deferred: [String: String] {
        table.compactMapValues {
            if case .deferred(let reason) = $0 { return reason }
            return nil
        }
    }
}
