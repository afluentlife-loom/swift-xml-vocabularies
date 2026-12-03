import Foundation
import XDM
import XPath

/// A match pattern — `match="a"`, `match="/"`, `match="*"`.
///
/// A pattern is not an expression, but it is written in a subset of
/// the expression syntax, so it is PARSED as one and interpreted
/// here. That is deliberate reuse: the alternative — a second
/// hand-written matcher — is the failure mode this arc predicted for
/// itself in advance, and the one the CL engine avoids by having
/// `compile-node-test` delegate to `nav:node-test-matches-p`. Two
/// implementations of "does this node have this name" will not stay
/// in agreement, and the disagreement shows up as a template
/// mysteriously not firing.
public struct Pattern {
    /// The alternatives of a union pattern; one element for a simple
    /// pattern.
    ///
    /// `match="@*|node()"` is not an exotic shape — it is the identity
    /// template, which is how most real stylesheets are written. A
    /// pattern type that could not hold alternatives could not express
    /// it, so "copy everything but this one thing" was unsayable.
    let alternatives: [Alternative]

    /// The variables the pattern references (`XPathIR.freeVariables`),
    /// for the compiler's static check (`StaticVariables`).
    var variables: Set<String> = []

    struct Alternative {
        let test: Kind
        /// Source text, for the general matcher and for diagnostics.
        let source: String
    }

    enum Kind {
        /// `/` — the document node.
        case root
        /// A node test applied to the node: `a`, `*`, `text()` — with
        /// the AXIS it was written on.
        ///
        /// The axis is not decoration. `@*` and `*` differ only by it,
        /// and a compiler that kept the test and dropped the axis made
        /// `match="@*"` match elements: the identity template then
        /// copied an element's attributes as if they were children,
        /// and lost them.
        case nodeTest(NodeTest, axis: Axis)
        /// Anything else — `a/b`, `a[@x]`, `//c`. Matched by EVALUATING
        /// the pattern and asking whether the node is in the result.
        ///
        /// This is the spec's own definition rather than a shortcut:
        /// §5.5.3 says a node matches a pattern when it is a member of
        /// the result of evaluating that pattern as a path from some
        /// ancestor-or-self. Evaluating from the ROOT reaches every
        /// such node at once, so one evaluation answers it exactly.
        ///
        /// It costs a document walk per test. The single-step forms —
        /// which are the overwhelming majority in every stylesheet —
        /// never take this route.
        case general(XPathIR, MatchKey)
        /// A PREDICATE PATTERN (XSLT 3.0 §5.5.2): `.` or `.[p]…`. The one
        /// kind that matches ANY item — an atomic value, a map, an array —
        /// and not only nodes; every other kind is a selection pattern,
        /// whose equivalent expression can only select nodes. Matched by
        /// evaluating the pattern's own text with a singleton focus on the
        /// item (§5.5.3), which is the IR kept here.
        case predicate(XPathIR, empty: Bool)
    }

    /// XSLT 3.0 §6.5's default priorities.
    ///
    /// The numbers are the spec's, and the ORDER between them is what
    /// makes dispatch work: a name test (0) must beat `*` (-0.5), or
    /// a stylesheet's specific rules lose to its catch-all and every
    /// element gets the same treatment.
    ///
    /// For a UNION the spec says each alternative is a separate rule
    /// with its own priority. This engine keeps one rule and takes the
    /// HIGHEST — which agrees wherever the alternatives share a
    /// priority (the identity template's do) and differs only where a
    /// stylesheet writes a union whose halves are unequally specific
    /// AND another rule sits between them.
    public var defaultPriority: Double {
        alternatives.map(Self.priority(of:)).max() ?? 0.5
    }

    private static func priority(of alternative: Alternative) -> Double {
        switch alternative.test {
        case .root:
            return 0.5
        case .general:
            // XSLT 3.0 §6.5: a pattern with a predicate or more than one step.
            return 0.5
        case .predicate(_, let empty):
            // XSLT 3.0 §6.5: a PredicatePattern is 1, or −1 when its
            // predicate list is empty (`.`, which matches everything).
            return empty ? -1 : 1
        case .nodeTest(let nodeTest, _):
            switch nodeTest {
            case .name, .qname, .namedKind, .typed(_, .some, _):
                // XSLT 3.0 §6.5's table: `element(E)` is 0, "equivalent
                // to E", and `attribute(A)` is 0, "equivalent to @A" —
                // so a named kind test sits with the name tests and not
                // with `element()`, which the table gives −0.5 as
                // "equivalent to *". (`element(E,T)` would be 0.25;
                // this engine does not model the type argument.)
                return 0
            case .namespaceWildcard, .anyNamespaceName:
                return -0.25
            case .wildcard, .anyNode, .kind, .typed(_, nil, _):
                return -0.5
            case .jnodeType, .dynamic, .anyXNode:
                // XPath 4.0's JNode type test, {E} and xnode(): an XSLT 3.0
                // pattern never carries one (plan-0053; cl plan-0347);
                // priority as `*'
                return -0.5
            }
        }
    }

    /// Does NODE match?
    ///
    /// MEMO is the RUN's table for general patterns (`PatternMemo`).
    /// Optional, and omitting it costs only speed: a general pattern
    /// then re-evaluates per node instead of once per document. It is
    /// optional rather than required because a caller outside a
    /// transform — a test, a tool asking whether a pattern matches —
    /// has no run to take one from, and should not have to invent one.
    public func matches(_ node: any XDMNode, _ env: XPathEnvironment,
                        memo: PatternMemo? = nil) -> Bool {
        // XSLT 3.0 §25.3.1: the current output URI is absent in patterns
        var env = env
        env.currentOutputURI = nil
        return alternatives.contains { matches(node, $0, env, memo) }
    }

    /// Does ITEM match? A node goes through the node matcher; any other
    /// item can match only a predicate pattern (XSLT 3.0 §5.5.3), since a
    /// selection pattern's equivalent expression selects nodes alone.
    public func matches(_ item: Item, _ env: XPathEnvironment,
                        memo: PatternMemo? = nil) -> Bool {
        if case .node(let node) = item { return matches(node, env, memo: memo) }
        var env = env
        env.currentOutputURI = nil
        return alternatives.contains { alternative in
            guard case .predicate(let ir, _) = alternative.test else { return false }
            return Self.matchesPredicate(item, ir, env)
        }
    }

    /// §5.5.3: a predicate pattern matches J when the expression of the
    /// same form "returns a non-empty sequence when evaluated with a
    /// singleton focus based on J". A dynamic error is no match (§5.5.4).
    private static func matchesPredicate(_ item: Item, _ ir: XPathIR,
                                         _ env: XPathEnvironment) -> Bool {
        var focus = env
        focus.contextItem = item
        focus.contextPosition = 1
        focus.contextSize = 1
        guard let selected = try? XPathEvaluator.eval(ir, focus) else { return false }
        return !selected.isEmpty
    }

    private func matches(_ node: any XDMNode, _ alternative: Alternative,
                         _ env: XPathEnvironment, _ memo: PatternMemo?) -> Bool {
        switch alternative.test {
        case .predicate(let ir, _):
            return Self.matchesPredicate(.node(node), ir, env)
        case .root:
            return node.nodeKind == .document
        case .nodeTest(let nodeTest, let axis):
            // The axis decides the PRINCIPAL kind — an unprefixed name
            // matches elements on the child axis and attributes on the
            // attribute axis — and it also gates what may match at all:
            // an attribute is reachable only from the attribute axis,
            // so `node()` must not match one.
            switch axis {
            case .attribute:
                return node.nodeKind == .attribute && nodeTest.matches(node, on: .attribute)
            default:
                // XSLT 3.0 §5.5.3: a step written without an axis is on
                // the child-or-top axis, which reaches a node's children
                // and a parentless node that is NOT a document — so
                // `node()` never matches `/` (conflict-resolution-0101:
                // the root took the node() rule over the built-in one and
                // printed it instead of applying templates; plan-0028 S3).
                // A document-node() test names the document itself, and
                // matches it (root-0101, select-1501).
                if node.nodeKind == .document {
                    switch nodeTest {
                    case .kind(.document), .namedKind(.document, _):
                        return nodeTest.matches(node, on: .child)
                    default:
                        return false
                    }
                }
                return node.nodeKind != .attribute && node.nodeKind != .namespace
                    && nodeTest.matches(node, on: .child)
            }
        case .general(let ir, let key):
            return matchesByEvaluation(node, ir, key, memo, env)
        }
    }

    /// Is NODE among the nodes this pattern selects, evaluated from the
    /// root of NODE's own tree?
    ///
    /// A failure to evaluate is FALSE, not a thrown error: a pattern is
    /// tested against every node the processor considers, and a
    /// dynamic error at one of them (an unbound function in a
    /// predicate, say) would otherwise abort a transform that the
    /// spec says should simply not match here.
    private func matchesByEvaluation(_ node: any XDMNode, _ ir: XPathIR,
                                     _ key: MatchKey, _ memo: PatternMemo?,
                                     _ env: XPathEnvironment) -> Bool {
        // Finding the node's root dominated a profile of a real
        // transform: this runs per node per pattern, the walk goes
        // through a protocol witness per level, and `parent` is a WEAK
        // load each step (a strong parent would be a cycle). Two cuts,
        // neither changing what root is found:
        //   - walk the concrete class when the tree is ours, skipping
        //     the witness dispatch;
        //   - remember the last (parent -> root) pair on the run's
        //     memo. Dispatch tests siblings in runs, so the next
        //     node's parent is almost always the same object, and one
        //     weak load replaces the whole walk. The pair is a fact
        //     about the TREE, not about this pattern, so one slot per
        //     run serves every pattern — which is a wider hit than the
        //     per-pattern slot it replaced.
        let root: any XDMNode
        if let tree = node as? TreeNode {
            if let parent = tree.parentNode,
               let remembered = memo?.rootFor(parentID: ObjectIdentifier(parent)) {
                root = remembered
            } else {
                var walk: TreeNode = tree
                while let parent = walk.parentNode { walk = parent }
                root = walk
                if let parent = tree.parentNode {
                    memo?.rememberRoot(walk, forParentID: ObjectIdentifier(parent))
                }
            }
        } else {
            var walk: any XDMNode = node
            while let parent = walk.parent { walk = parent }
            root = walk
        }

        // MEMOISED per (pattern, document). The evaluation answers for
        // the WHOLE document at once and the old code threw all but
        // one answer away — so a pattern tested against every node
        // re-walked the document every time. Measured on the W3C
        // corpus: 74 seconds to 8. The table lives on the RUN, keyed
        // by this alternative's `MatchKey`, so it cannot be shared
        // between two stylesheets that happen to spell a pattern the
        // same way — and, unlike the per-pattern cache it replaced,
        // cannot be shared between two concurrent transforms of one
        // compiled stylesheet either.
        if let known = memo?.matched(for: root, key: key) {
            return known.contains(ObjectIdentifier(node))
        }
        var rootEnv = env
        rootEnv.contextItem = .node(root)
        rootEnv.contextPosition = 1
        rootEnv.contextSize = 1
        guard let selected = try? XPathEvaluator.eval(ir, rootEnv) else { return false }
        var identifiers: Set<ObjectIdentifier> = []
        for item in selected {
            if case .node(let candidate) = item { identifiers.insert(ObjectIdentifier(candidate)) }
        }
        memo?.store(identifiers, for: root, key: key)
        return identifiers.contains(ObjectIdentifier(node))
    }

    /// A general alternative's IDENTITY in the run's memo, plus the one
    /// static fact about it.
    ///
    /// Immutable and `Sendable`: it lives in the compiled stylesheet,
    /// which is meant to be compiled once and used by any number of
    /// transforms, possibly at the same time on different threads.
    /// Nothing here is written after compilation.
    ///
    /// A CLASS rather than a value, because its `ObjectIdentifier` is
    /// what keys the per-run table. A `Pattern` is a value copied
    /// freely into templates and focuses; a reference is what survives
    /// that copying as one identity, and it is what makes two
    /// alternatives that happen to spell the same source text stay
    /// distinct.
    public final class MatchKey: Sendable {
        /// Whether this pattern's answer depends only on the document.
        ///
        /// A pattern that mentions a VARIABLE does not: `number-0403`
        /// in the W3C suite writes `from="chapter[$v3]"` where $v3 is a
        /// template parameter computed per invocation, so the same
        /// pattern legitimately matches different nodes on successive
        /// calls. A memo keyed by document alone answered with
        /// whichever call came first — the case flipped from
        /// equivalent to failed, which is how this was found.
        ///
        /// The test is on the SOURCE TEXT and deliberately crude: a `$`
        /// inside a string literal disables caching for a pattern that
        /// would have been safe. It can only cost speed, never
        /// correctness, and the alternative — an exhaustive walk over
        /// forty IR cases — is a second place to keep in step with the
        /// IR.
        let dependsOnlyOnTheDocument: Bool

        init(source: String) {
            dependsOnlyOnTheDocument = !source.contains("$")
        }
    }

    /// Where a RUN remembers what its general patterns matched.
    ///
    /// One per transform, created by the `Transformer` and shared by
    /// everything in that run which tests a pattern — template
    /// dispatch, `xsl:number`'s count/from, `xsl:key`. Same reasoning
    /// as `KeyIndex`, and deliberately the same lifetime: one cache
    /// per run is one lifetime to reason about.
    ///
    /// PER RUN, not per compiled pattern — which is where this lived
    /// until 2026-08-16, and that was wrong twice over. A compiled
    /// stylesheet is meant to be compiled once and used many times.
    /// (1) Two transforms on two threads wrote one table: a data race
    /// that `-strict-concurrency=complete` cannot see, because
    /// `Pattern` never claims `Sendable`, and the reason it was found
    /// by reading rather than by the compiler. (2) Single-threaded it
    /// was still a leak: `entries` is never evicted and holds every
    /// root STRONGLY, so a long-lived compiled stylesheet pinned every
    /// document it had ever matched against. A per-run lifetime fixes
    /// both — the table dies with the transform, which is exactly as
    /// long as its answers are wanted.
    ///
    /// The document is held by STRONG REFERENCE, not by identifier.
    /// `ObjectIdentifier` is unique only among LIVE objects: a
    /// stylesheet document is freed once compiled, and a source
    /// document allocated afterwards can land at the same address —
    /// which is a cache that answers confidently for the wrong tree.
    /// Holding the root keeps the address meaningful for as long as
    /// the answer does. The list is scanned rather than hashed
    /// because a transform sees one or two documents, not hundreds.
    ///
    /// The technique: spec:doc-swift-template-rules#match-set (implements) “A long pattern is answered once for a document”.
    public final class PatternMemo {
        private var entries: [(key: ObjectIdentifier, root: any XDMNode,
                               matched: Set<ObjectIdentifier>)] = []

        public init() {}

        /// The last (parent object -> its document root) pair, so a
        /// run of siblings costs one weak load instead of a walk.
        /// Holding the ROOT strongly is what keeps the parent's
        /// identity meaningful — the same reason `entries` holds
        /// roots strongly.
        ///
        /// A fact about the TREE and not about any pattern, so it is
        /// shared by every pattern in the run.
        private var lastParentID: ObjectIdentifier?
        private var lastParentRoot: (any XDMNode)?

        func rootFor(parentID: ObjectIdentifier) -> (any XDMNode)? {
            parentID == lastParentID ? lastParentRoot : nil
        }

        func rememberRoot(_ root: any XDMNode, forParentID id: ObjectIdentifier) {
            lastParentID = id
            lastParentRoot = root
        }

        /// The last (pattern, root) LOOKED UP, by identity — `entries`
        /// is scanned with an `isSameNode` existential compare per
        /// element, and the same pair is asked about in runs of
        /// thousands.
        private var lastKey: ObjectIdentifier?
        private var lastRootID: ObjectIdentifier?
        private var lastMatched: Set<ObjectIdentifier>?

        func matched(for root: any XDMNode, key: MatchKey) -> Set<ObjectIdentifier>? {
            guard key.dependsOnlyOnTheDocument else { return nil }
            let keyID = ObjectIdentifier(key)
            if keyID == lastKey, ObjectIdentifier(root) == lastRootID { return lastMatched }
            let found = entries.first {
                $0.key == keyID && $0.root.isSameNode(as: root)
            }?.matched
            if let found {
                lastKey = keyID
                lastRootID = ObjectIdentifier(root)
                lastMatched = found
            }
            return found
        }

        func store(_ matched: Set<ObjectIdentifier>, for root: any XDMNode, key: MatchKey) {
            guard key.dependsOnlyOnTheDocument else { return }
            entries.append((ObjectIdentifier(key), root, matched))
        }
    }

    /// Compile pattern source, or throw.
    ///
    /// Nothing is silently narrowed. A pattern compiled to something
    /// smaller than it says would show up as a template that never
    /// fires, which is indistinguishable from a stylesheet bug and
    /// would be blamed on one.
    ///
    /// FUNCTIONS is the space a call in the pattern resolves against.
    /// Inside a stylesheet that is the stylesheet's own space, which the
    /// compiler passes through its one pattern door
    /// (`StylesheetCompiler.pattern(_:on:)`) — `match="w:p[f:level(.) = 1]"`
    /// is an ordinary pattern, and parsing it against the built-ins alone
    /// refused it with XPST0017 from the day resolution moved to parse
    /// time (f044ffc) until this parameter existed.
    public static func compile(_ source: String,
                               namespaces: [String: String] = [:],
                               defaultElementNamespace: String = "",
                               functions: FunctionSpace = .builtins) throws -> Pattern {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "/" { return documentRoot }

        // A PATTERN takes the default element namespace too — a
        // stylesheet over XHTML writes `match="div"`, and a pattern
        // that resolved it differently from the expression `//div`
        // would match different nodes than the selection that reached
        // them.
        let ir = try XPathParser.parse(trimmed, namespaces: namespaces,
                                       defaultElementNamespace: defaultElementNamespace,
                                       functions: functions)
        var pattern = Pattern(alternatives: alternatives(of: ir, trimmed))
        pattern.variables = ir.freeVariables
        return pattern
    }

    /// `match="/"` — the document node. Needs no static context.
    static var documentRoot: Pattern { Pattern(alternatives: [.init(test: .root, source: "/")]) }

    /// Flatten a union into its alternatives, compiling each.
    ///
    /// `a|b|c` parses as nested `union` nodes; the nesting carries no
    /// meaning for matching, so it is flattened rather than walked at
    /// every test.
    private static func alternatives(_ ir: XPathIR, _ source: String) -> [Alternative] {
        if case .union(let left, let right) = ir {
            return alternatives(of: left, source) + alternatives(of: right, source)
        }
        return [compileAlternative(ir, source)]
    }

    private static func alternatives(of ir: XPathIR, _ source: String) -> [Alternative] {
        alternatives(ir, source)
    }

    private static func compileAlternative(_ ir: XPathIR, _ source: String) -> Alternative {
        if let (axis, nodeTest) = singleStepNodeTest(ir) {
            return Alternative(test: .nodeTest(nodeTest, axis: axis), source: source)
        }
        var lone = ir
        if case .path(let steps) = ir, steps.count == 1 { lone = steps[0] }
        switch lone {
        case .contextItem:
            return Alternative(test: .predicate(lone, empty: true), source: source)
        case .filter(.contextItem, _):
            return Alternative(test: .predicate(lone, empty: false), source: source)
        default:
            break
        }
        // Everything else goes through the general matcher, which is
        // exact but walks the document. Refusing these was the biggest
        // single gap against the W3C suite; matching them slowly is a
        // trade this engine can revisit with an optimiser, and cannot
        // revisit with a refusal.
        return Alternative(test: .general(rootRelative(ir), MatchKey(source: source)),
                           source: source)
    }

    /// `a/b` as a pattern selects b-children of a-elements ANYWHERE, so
    /// as an expression from the root it is `//a/b`. An ABSOLUTE
    /// pattern (`/a/b`) already says where it starts and is left alone.
    private static func rootRelative(_ ir: XPathIR) -> XPathIR {
        if case .path(let steps) = ir, let first = steps.first {
            if case .root = first { return ir }
            if case .step(let axis, _, _) = first, axis == .descendantOrSelf { return ir }
        }
        return .path([.step(.descendantOrSelf, .anyNode, []), ir])
    }

    /// The node test of a pattern that is exactly one unpredicated
    /// step, or nil.
    private static func singleStepNodeTest(_ ir: XPathIR) -> (Axis, NodeTest)? {
        switch ir {
        case .step(let axis, let test, let predicates) where predicates.isEmpty:
            // Only the two axes a pattern's LAST step can be written on
            // take the fast path. `child::a` and `a` are the same
            // pattern; `ancestor::a` is not a pattern at all, and
            // anything else (`self::a` inside a longer path) is left to
            // the general matcher rather than reinterpreted here.
            switch axis {
            case .child, .attribute: return (axis, test)
            default: return nil
            }
        case .path(let steps) where steps.count == 1:
            return singleStepNodeTest(steps[0])
        default:
            return nil
        }
    }
}

public enum XSLTError: Error, CustomStringConvertible {
    case unsupportedPattern(String)
    case malformedAttributeValueTemplate(String)
    case noSuchTemplate(String)
    case unsupportedInstruction(String)
    case notAStylesheet(String)
    case missingAttribute(element: String, attribute: String)

    /// Template recursion past the depth limit.
    ///
    /// Not a spec error — the spec has nothing to say about a
    /// processor running out of stack. It is here so that a runaway
    /// stylesheet produces something a caller can catch and report,
    /// rather than the SIGSEGV it produced before.
    case recursionLimit(Int)

    /// A STATIC error with a spec code.
    ///
    /// Added because there was no way to report one: `XSLTError` had
    /// eight cases and none carried an `ErrorCode`, so the compiler
    /// could not say XTSE0740 even where the specification names it,
    /// and `errorCodeQName` answered `XTDE0000` for every static
    /// failure. Phases B and C both found this from the outside —
    /// B while trying to assert on codes rather than prose (finding
    /// B-2), C by reading the spec's §9 against the type.
    case staticError(ErrorCode, String)

    /// `xsl:message terminate="yes"` — XTMM9000. Not a defect but a
    /// stylesheet's own deliberate halt, which is why it carries the
    /// message text: that text is the whole reason the author wrote it.
    case terminated(String)

    /// The deep stack a transform runs on could not be had: the system
    /// refused the worker's thread (its stack did not fit the address
    /// space) and no worker was there to wait for. Not a spec error; here
    /// so that the caller is TOLD, where until cl plan-0387 it waited for
    /// a thread that did not exist.
    case deepStackUnavailable(String)

    public var description: String {
        switch self {
        case .staticError(let code, let message):
            return "\(code.value): \(message)"
        case .unsupportedPattern(let p):
            return "unsupported match pattern: \(p)"
        case .malformedAttributeValueTemplate(let source):
            return "malformed attribute value template: \(source)"
        case .noSuchTemplate(let name):
            return "no template named \(name)"
        case .unsupportedInstruction(let name):
            return "unsupported XSLT instruction: \(name)"
        case .notAStylesheet(let what):
            return "not a stylesheet: \(what)"
        case .missingAttribute(let element, let attribute):
            return "\(element) requires a \(attribute) attribute"
        case .recursionLimit(let limit):
            return "template recursion exceeded \(limit) levels — a stylesheet "
                + "that does not terminate, or one that needs a deeper stack"
        case .terminated(let text):
            return "XTMM9000: stylesheet terminated: \(text)"
        case .deepStackUnavailable(let why):
            return "no deep stack for the transform: \(why)"
        }
    }
}
