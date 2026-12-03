import Foundation
import XDM

/// Path expressions, steps, predicates, node comparisons and the set
/// operators — everything that needed a tree to exist first.
extension XPathEvaluator {

    // MARK: - Paths

    static func evalPath(_ steps: [XPathIR],
                         _ env: XPathEnvironment) throws -> XDMSequence {
        var remaining = steps[...]
        var nodes: [any XDMNode]

        // Seeding, in the same three cases the CL evaluator handles.
        switch remaining.first {
        case .some(.root):
            if env.language == .xpath40, let item = env.contextItem, !isXNode(item) {
                // spec:xpath-40#id-absolute-single-slash “Absolute Path Expressions: Single Slash”: "If N is a
                // JNode: Let R be the root of the JTree containing N … If N
                // is a map or array: Let R be the value of jtree(N)"
                let root: Item
                if case .jnode(let j) = item { root = .jnode(j.root) } else { root = implicitJTree(item) }
                return try evalGPath(remaining.dropFirst(), from: [root], fromExpression: false, env)
            }
            guard let item = env.contextItem, case .node(let n) = item else {
                throw XDMError(.XPDY0002, "absolute path with no context node")
            }
            // XPath 3.1 §3.3.1.1: `/' is root() treated as a document
            // node; a parentless element's tree has none (XPDY0050, QT3
            // K2-NodeTest-28; plan-0038 S2)
            guard n.root.nodeKind == .document else {
                throw XDMError(.XPDY0050, "the root of the context node's tree is not a document node")
            }
            nodes = [n.root]
            remaining = remaining.dropFirst()

        case .some(.contextItem) where env.contextItem == nil && env.contextValue != nil:
            // XPath 4.0: `.' is the whole context value (a pipeline's), so the
            // path is `E1/E2' over its items
            if env.language == .xpath40, env.contextValue!.contains(where: { !isXNode($0) }) {
                return try evalGPath(remaining.dropFirst(), from: env.contextValue!, fromExpression: true, env)
            }
            nodes = try env.contextValue!.map { item in
                guard case .node(let n) = item else {
                    throw XDMError(.XPTY0019, "path step applied to a non-node")
                }
                return n
            }
            remaining = remaining.dropFirst()

        case .some(.contextItem):
            // `./x`: `.` is the E1 of `E1/E2`, a postfix expression and not
            // an axis step, so a non-node there is XPTY0019 (XPath 3.1
            // §3.3.2), where a leading AXIS step's is XPTY0020 (§3.3.1.1).
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "path from `.` with no context item")
            }
            guard case .node(let n) = item else {
                if remaining.count == 1 { return [item] }
                if env.language == .xpath40 {
                    // spec:xpath-40#id-path-operator “Path Operator (/)”: S0 is `.', its map or array wrapped,
                    // a JNode kept, anything else XPTY0004
                    return try evalGPath(remaining.dropFirst(), from: [item], fromExpression: true, env)
                }
                throw XDMError(.XPTY0019, "path step applied to a non-node")
            }
            nodes = [n]
            remaining = remaining.dropFirst()

        case .some(.step) where env.contextItem == nil && env.contextValue != nil:
            // XPath 4.0: a relative path from a context value of several
            // items starts from each
            if env.language == .xpath40, env.contextValue!.contains(where: { !isXNode($0) }) {
                return try evalGPath(remaining, from: env.contextValue!, fromExpression: true, env)
            }
            nodes = try env.contextValue!.map { item in
                guard case .node(let n) = item else {
                    throw XDMError(.XPTY0020, "context item for a path step is not a node")
                }
                return n
            }

        case .some(.step):
            // A relative path starts from the context item.
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "relative path with no context item")
            }
            guard case .node(let n) = item else {
                if env.language == .xpath40 {
                    // spec:xpath-40#id-axis-steps “Axis Steps”: "If the context value for
                    // an axis step includes a map or array, this is
                    // implicitly converted to a JNode as if by applying the
                    // fn:jtree function"; anything else that is no GNode is
                    // XPTY0004
                    return try evalGPath(remaining, from: [item], fromExpression: true, env)
                }
                throw XDMError(.XPTY0020, "context item for a path step is not a node")
            }
            nodes = [n]

        case .some(let seed):
            // `$var/foo`, `(expr)/foo` — evaluate the head to seed the
            // node set without needing a context item at all.
            let s0 = try eval(seed, env)
            if env.language == .xpath40, s0.contains(where: { !isXNode($0) }) {
                return try evalGPath(remaining.dropFirst(), from: s0, fromExpression: true, env)
            }
            nodes = try s0.map { item in
                guard case .node(let n) = item else {
                    throw XDMError(.XPTY0019, "path step applied to a non-node")
                }
                return n
            }
            remaining = remaining.dropFirst()

        case .none:
            return []
        }

        // Every step but the last must yield nodes, because the next
        // step needs somewhere to stand. The LAST may yield anything —
        // `//book/title/string()` is an ordinary path whose final step
        // is a function call (XPath 3.1 §3.3.2: StepExpr ::= PostfixExpr |
        // AxisStep). Refusing it rejected the most idiomatic form
        // there is: five of the fifteen queries in the first
        // end-to-end probe of this package were that shape.
        var skipNext = false
        for (offset, stepIR) in remaining.enumerated() {
            if skipNext { skipNext = false; continue }
            if case .step(let axis, let test, let predicates) = stepIR {
                // THE DESCENDANT FOLD. `//name` desugars to
                // descendant-or-self::node()/child::name; when BOTH
                // steps are bare, the pair IS descendant::name — one
                // walk instead of materialising every node in the
                // document as an intermediate. With predicates the
                // fold is WRONG (`child::X[1]` is first-per-parent,
                // `descendant::X[1]` first-overall), so it applies
                // only to the bare pair, which is also the common one.
                if axis == .descendantOrSelf, case .anyNode = test, predicates.isEmpty,
                   offset + 1 < remaining.count,
                   case .step(.child, let childTest, let childPredicates)
                       = remaining[remaining.startIndex + offset + 1],
                   childPredicates.isEmpty,
                   let (uri, local) = namedElementTest(childTest) {
                    nodes = applyDescendantNameStep(uri, local, to: nodes)
                    skipNext = true
                    continue
                }
                nodes = try applyStep(axis, test, predicates, to: nodes, env)
                continue
            }
            // A non-axis step: evaluate it ONCE PER context item, with
            // the focus set, and concatenate — which is what an axis
            // step does too, seen from far enough away.
            var items: [Item] = []
            var stepEnv = env          // one copy, refocused per item
            for (index, node) in nodes.enumerated() {
                stepEnv.contextItem = .node(node)
                stepEnv.contextPosition = index + 1
                stepEnv.contextSize = nodes.count
                items.append(contentsOf: try eval(stepIR, stepEnv))
            }
            let isLast = offset == remaining.count - 1
            let allNodes = items.allSatisfy { if case .node = $0 { return true }
                                              else { return false } }
            if !allNodes, env.language == .xpath40 {
                // spec:xpath-40#id-path-operator “Path Operator (/)”: E2's GNodes combined and E1 of the
                // next step, its maps and arrays wrapped; GNodes beside
                // other items XPTY0018
                let gnodes = items.reduce(0) { $0 + (GNode.isGNode($1) ? 1 : 0) }
                if gnodes > 0 && gnodes < items.count {
                    throw XDMError(.XPTY0018, "a path step returned both GNodes and other items")
                }
                if gnodes == 0 && isLast { return items }
                let next = gnodes == items.count ? items.gnodesInDocumentOrder() : items
                return try evalGPath(remaining.dropFirst(offset + 1), from: next, fromExpression: true, env)
            }
            if allNodes {
                // XPath 3.1 §3.3.1.1: E1/E2's nodes, duplicates eliminated by
                // identity, in document order (QT3 K2-Steps-15; plan-0038 S3)
                nodes = items.compactMap { if case .node(let n) = $0 { return n }
                                           else { return nil } }.inDocumentOrder()
                continue
            }
            guard isLast else {
                throw XDMError(.XPTY0019,
                               "a path step that is not the last produced a non-node")
            }
            // XPath 3.1 §3.3.1.1: the last step may produce nodes or non-nodes but
            // not both — a sequence that mixes them has no meaningful
            // document order to impose.
            let anyNode = items.contains { if case .node = $0 { return true }
                                           else { return false } }
            if anyNode {
                throw XDMError(.XPTY0018,
                               "the last step of a path produced both nodes and non-nodes")
            }
            return items
        }
        return nodes.map { Item.node($0) }
    }

    /// `descendant::name` over ORIGINS, each backend by its own
    /// geometry: a scaffold scans its contiguous subtree range, a tree
    /// walks recursively, anything else takes the unfolded two-step
    /// path via the general machinery.
    static func applyDescendantNameStep(_ uri: String, _ local: String,
                                        to origins: [any XDMNode]) -> [any XDMNode] {
        var out: [any XDMNode] = []
        let uriBytes = Array(uri.utf8), localBytes = Array(local.utf8)
        for origin in origins {
            if let slice = origin as? SliceNode {
                slice.appendMatchingDescendants(uriBytes: uriBytes, localBytes: localBytes,
                                                into: &out)
            } else if let tree = origin as? TreeNode {
                tree.appendMatchingDescendants(namespaceURI: uri, localName: local,
                                               into: &out)
            } else {
                for child in origin.children where child.nodeKind == .element {
                    if child.nodeName?.localName == local,
                       child.nodeName?.namespaceURI == uri {
                        out.append(child)
                    }
                    out.append(contentsOf: applyDescendantNameStep(uri, local, to: [child]))
                }
            }
        }
        // Overlapping origins (a node and its ancestor) produce
        // duplicates; wrappers are cached per index, so identity-based
        // dedup works for slices exactly as for trees.
        return out.inDocumentOrder()
    }

    /// One location step over a node set.
    ///
    /// Order matters twice and differently: the axis supplies its own
    /// order (reverse axes nearest-first) and PREDICATES see that
    /// order, so `preceding-sibling::x[1]` is the nearest one. Only
    /// afterwards does the result sort into document order, which is
    /// what the next step composes with (XPath 3.1 §3.3.1.1).
    static func applyStep(_ axis: Axis,
                          _ test: NodeTest,
                          _ predicates: [XPathIR],
                          to origins: [any XDMNode],
                          _ env: XPathEnvironment) throws -> [any XDMNode] {
        if case .dynamic(let d) = test, let e = d.expression {
            // spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”: {E} "evaluated with an absent focus" once
            // per step evaluation, then matched by name or local name
            let evaluated = NodeTest.dynamic(DynamicNodeTest(keys: try dynamicNodeTestKeys(e, env)))
            return try applyStep(axis, evaluated, predicates, to: origins, env)
        }
        return try applyStep(axis, test, axis == .child || axis == .attribute ? StepName(test) : nil,
                      predicates, to: origins, env,
                      position: literalPosition(of:), evaluate: eval)
    }

    /// A name test's name, encoded once per step rather than once per
    /// origin node — and once per COMPILE by the closure compiler.
    struct StepName {
        let uri: String, local: String
        let uriBytes: [UInt8], localBytes: [UInt8]
        init?(_ test: NodeTest) {
            guard let (uri, local) = XPathEvaluator.namedElementTest(test) else { return nil }
            self.uri = uri
            self.local = local
            self.uriBytes = Array(uri.utf8)
            self.localBytes = Array(local.utf8)
        }
    }

    /// The step itself, over predicates of any representation: the IR
    /// (the interpreter) or compiled closures (`XPathCompiler`). ONE
    /// copy of the fast paths below, so the two engines cannot drift
    /// in which nodes a step selects or in what order predicates see
    /// them.
    ///
    /// `position` is the predicate's literal position when it has one
    /// (`literalPosition(of:)` on the IR it came from); `evaluate`
    /// runs it in a focus.
    static func applyStep<P>(_ axis: Axis,
                             _ test: NodeTest,
                             _ name: StepName?,
                             _ predicates: [P],
                             to origins: [any XDMNode],
                             _ env: XPathEnvironment,
                             position: (P) -> Int?,
                             evaluate: (P, XPathEnvironment) throws -> XDMSequence)
        throws -> [any XDMNode] {
        // spec:xpath-40#axes “Axes”: "If the item axis is applied to an
        // XNode, a type error [err:XPTY0004] is raised" (the CL engine's
        // TRAVERSE-AXIS :item arm; cl plan-0347)
        if axis == .item, !origins.isEmpty {
            throw XDMError(.XPTY0004, "the item axis is applied to an XNode")
        }
        var out: [any XDMNode] = []
        for origin in origins {
            // The child axis with a name test — the overwhelmingly
            // common step — runs CONCRETELY when the tree is this
            // package's own: the general path boxes every child into
            // an existential (`children` rebuilds [any XDMNode] per
            // access) and then filters, which on a 4,648-child body
            // inside a per-paragraph predicate was ~43M boxes for one
            // real query. The concrete walk tests first and boxes
            // only matches.
            var selected: [any XDMNode]
            var predicates = predicates[...]
            if axis == .child, let slice = origin as? SliceNode, let name {
                // The scaffold's own child walk: sibling links and
                // byte compares, wrappers only for matches — plus the
                // folded-positional variant, mirroring the TreeNode
                // pair below.
                if let first = predicates.first,
                   let n = position(first) {
                    selected = slice.nthMatchingChild(
                        uriBytes: name.uriBytes, localBytes: name.localBytes,
                        position: n).map { [$0] } ?? []
                    predicates = predicates.dropFirst()
                } else {
                    selected = []
                    slice.appendMatchingChildren(uriBytes: name.uriBytes,
                                                 localBytes: name.localBytes,
                                                 into: &selected)
                }
            } else if axis == .attribute, let slice = origin as? SliceNode, let name {
                selected = []
                slice.appendMatchingAttributes(uriBytes: name.uriBytes,
                                               localBytes: name.localBytes,
                                               into: &selected)
            } else if axis == .child, let tree = origin as? TreeNode, let name {
                // And when the FIRST predicate is a literal position,
                // the walk stops at the nth match and boxes only that:
                // collecting 4,647 matches so an index could pick one
                // was most of a real document's remaining time.
                if let first = predicates.first,
                   let n = position(first) {
                    selected = tree.nthMatchingChild(
                        namespaceURI: name.uri, localName: name.local,
                        position: n).map { [$0] } ?? []
                    predicates = predicates.dropFirst()
                } else {
                    selected = []
                    tree.appendMatchingChildren(namespaceURI: name.uri, localName: name.local,
                                                into: &selected)
                }
            } else {
                selected = AxisTraversal.nodes(on: axis, from: origin)
                    .filter { test.matches($0, on: axis) }
            }
            for predicate in predicates {
                // A LITERAL integer predicate is positional by
                // definition and needs nothing evaluated: `[4646]` is
                // the 4646th item, full stop. The general path below
                // COPIES the environment and evaluates the predicate
                // once per candidate — for `w:p[4646]` on a 4,648-item
                // sibling list inside a per-paragraph predicate, that
                // was 21.6M environment copies for a real document.
                // Saxon does this same fold; measured here it is the
                // difference between 7.9s and under a second.
                if let n = position(predicate) {
                    selected = n >= 1 && n <= selected.count
                        ? [selected[n - 1]] : []
                    continue
                }
                selected = try applyPredicate(to: selected, env) { try evaluate(predicate, $0) }
            }
            out.append(contentsOf: selected)
        }
        return out.inDocumentOrder()
    }

    /// The (uri, local) of a name test that selects ELEMENTS by exact
    /// name on the child axis, or nil for every other test — those
    /// take the general path.
    static func namedElementTest(_ test: NodeTest) -> (String, String)? {
        switch test {
        case .qname(let uri, let local): return (uri, local)
        case .name(let local): return ("", local)
        default: return nil
        }
    }

    /// The position a LITERAL numeric predicate selects, or nil when
    /// the predicate is anything else.
    ///
    /// Only literals: `[position() = 4646]`, `[$n]` and friends still
    /// take the general path, because their value can vary — a
    /// literal's cannot, which is what makes the fold sound. A
    /// non-integral literal (`[2.5]`) selects nothing, which the
    /// general path answers too; it is folded to the empty selection
    /// rather than left to be discovered per candidate.
    static func literalPosition(of predicate: XPathIR) -> Int? {
        switch predicate {
        case .integer(let value):
            return Int(exactly: value)
        case .number(let value):
            guard value.isFinite, value.rounded() == value,
                  let exact = Int(exactly: value.rounded()) else { return 0 }
            return exact
        case .decimal(let value):
            guard let whole = value.wholePartAsInt,
                  Decimal(whole) == value else { return 0 }
            return whole
        default:
            return nil
        }
    }

    /// A predicate over an ordered node list.
    ///
    /// XPath 3.1 §3.3.3: a predicate whose value is a single number
    /// is POSITIONAL — it selects the item at that position — and any
    /// other value is taken as an effective boolean. The CL engine
    /// funnels both through one chokepoint (`predicate-value-selects-p`)
    /// after finding the two rules re-derived at several sites; this
    /// is the same single decision point.
    static func applyPredicate(_ predicate: XPathIR,
                               to nodes: [any XDMNode],
                               _ env: XPathEnvironment) throws -> [any XDMNode] {
        try applyPredicate(to: nodes, env) { try eval(predicate, $0) }
    }

    static func applyPredicate(to nodes: [any XDMNode],
                               _ env: XPathEnvironment,
                               _ predicate: (XPathEnvironment) throws -> XDMSequence)
        throws -> [any XDMNode] {
        var kept: [any XDMNode] = []
        // ONE copy of the environment, refocused per candidate. The
        // copy was inside the loop, and copying this struct retains
        // its three dictionaries and two closures — per candidate,
        // per predicate. Rewriting the focus fields on a single copy
        // touches only those fields.
        var scope = env
        for (index, node) in nodes.enumerated() {
            scope.contextItem = .node(node)
            scope.contextPosition = index + 1
            scope.contextSize = nodes.count

            let value = try predicate(scope)
            if try predicateSelects(value, at: index + 1, language40: env.language == .xpath40) {
                kept.append(node)
            }
        }
        return kept
    }

    static func predicateSelects(_ value: XDMSequence,
                                 at position: Int, language40: Bool = false) throws -> Bool {
        // spec:xpath-40#id-filter-expression “Filter Expressions”: "The predicate truth value of a
        // value $V is the result of the expression if ($V instance of
        // xs:numeric+) then ($V = position()) else fn:boolean($V)"; "If the
        // value V of the predicate expression is a sequence whose first item
        // is an instance of the type xs:numeric, then: V must be an instance
        // of the type xs:numeric+ … A type error [err:FORG0006] is raised if
        // this is not the case" — under the 4.0 language only (plan-0053)
        if language40, value.count > 1, case .atomic(let a) = value[0], case .number = a.primitive {
            var selected = false
            for item in value {
                guard case .atomic(let atom) = item, case .number(let n) = atom.primitive else {
                    throw XDMError(.FORG0006, "a predicate value that starts with a number is not all numbers")
                }
                if XSDNumber.compare(n, .integer(BigInt(position))) == .orderedSame { selected = true }
            }
            return selected
        }
        // Exactly one numeric item => positional; a value of a type
        // derived from a numeric one too (an xs:positiveInteger, QT3
        // currencysvg; plan-0038 S6).
        if value.count == 1, case .atomic(let atom) = value[0],
           case .number(let n) = atom.primitive {
            guard let ordering = XSDNumber.compare(n, .integer(BigInt(position))) else {
                return false   // NaN selects nothing
            }
            return ordering == .orderedSame
        }
        return try value.effectiveBooleanValue()
    }

    // MARK: - Node comparisons (XPath 3.1 §3.7.3)

    /// All three are strict in presence: an empty operand gives the
    /// empty sequence, never false.
    static func evalNodeComparison(_ op: XPathIR,
                                   _ a: XPathIR,
                                   _ b: XPathIR,
                                   _ env: XPathEnvironment) throws -> XDMSequence {
        // spec:xpath-40#id-node-comparisons “GNode Comparisons” Node Comparisons over GNodes: `is' by GNode
        // identity, `<<' and `>>' by document order (spec:xdm-40#document-order “Document Order”, spec:xdm-40#id-JNodes “JNodes”; only a
        // 4.0 evaluation holds a JNode). The operands are judged in the order
        // the XNode comparison judges them: an empty or refused left operand
        // before the right one is evaluated.
        let leftValue = try eval(a, env)
        guard let l = try singletonGNode(leftValue) else { return [] }
        if case .x(let left) = l {
            let rightValue = try eval(b, env)
            if JNodeCoercion.holdsJNode(rightValue) {
                guard let r = try singletonGNode(rightValue) else { return [] }
                return gnodeComparison(op, l, r)
            }
            guard let right = try singletonNode(rightValue) else { return [] }
            return compareNodes(nodeComparison(op), left, right)
        }
        guard let r = try singletonGNode(try eval(b, env)) else { return [] }
        return gnodeComparison(op, l, r)
    }

    static func gnodeComparison(_ op: XPathIR, _ l: GNode, _ r: GNode) -> XDMSequence {
        switch op {
        case .nodeIs: return [.atomic(.boolean(l.isSame(as: r)))]
        case .nodePrecedes: return [.atomic(.boolean(l.precedes(r)))]
        default: return [.atomic(.boolean(r.precedes(l)))]
        }
    }

    static func nodeComparison(_ op: XPathIR) -> NodeComparison {
        switch op {
        case .nodeIs: return .is
        case .nodePrecedes: return .precedes
        default: return .follows
        }
    }

    enum NodeComparison { case `is`, precedes, follows }

    /// Two present operands compared — both engines call this.
    static func compareNodes(_ comparison: NodeComparison,
                             _ left: any XDMNode,
                             _ right: any XDMNode) -> XDMSequence {
        let result: Bool
        switch comparison {
        case .is: result = left.isSameNode(as: right)
        case .precedes: result = left.documentPosition < right.documentPosition
        case .follows: result = left.documentPosition > right.documentPosition
        }
        return [.atomic(.boolean(result))]
    }

    static func singletonGNode(_ sequence: XDMSequence) throws -> GNode? {
        guard let first = sequence.first else { return nil }
        guard sequence.count == 1 else {
            throw XDMError(.XPTY0004, "node comparison requires singleton operands")
        }
        guard let g = GNode(first) else {
            throw XDMError(.XPTY0004, "node comparison operand is not a node")
        }
        return g
    }

    static func singletonNode(_ sequence: XDMSequence) throws -> (any XDMNode)? {
        switch sequence.count {
        case 0: return nil
        case 1:
            guard case .node(let n) = sequence[0] else {
                throw XDMError(.XPTY0004, "node comparison operand is not a node")
            }
            return n
        default:
            throw XDMError(.XPTY0004, "node comparison requires singleton operands")
        }
    }

    // MARK: - Set operators (XPath 3.1 §3.4.2)

    static func evalSetOperator(_ op: XPathIR,
                                _ a: XPathIR,
                                _ b: XPathIR,
                                _ env: XPathEnvironment) throws -> XDMSequence {
        // spec:xpath-40#id-recursive-path-operator “Recursive Path Operator (//)” Combining GNode Sequences: union, intersect and
        // except over GNodes, by GNode identity, in document order (only a
        // 4.0 evaluation holds a JNode). The left operand is refused, as
        // before, before the right one is evaluated.
        let leftValue = try eval(a, env)
        if !JNodeCoercion.holdsJNode(leftValue) { _ = try nodesOnly(leftValue) }
        let rightValue = try eval(b, env)
        if JNodeCoercion.holdsJNode(leftValue) || JNodeCoercion.holdsJNode(rightValue) {
            for item in leftValue + rightValue where !GNode.isGNode(item) {
                throw XDMError(.XPTY0004, "set operator operand contains a non-node")
            }
            let rightKeys = Set(rightValue.compactMap { GNode($0)?.key })
            switch op {
            case .union: return (leftValue + rightValue).gnodesInDocumentOrder()
            case .intersect: return leftValue.filter { rightKeys.contains(GNode($0)!.key) }.gnodesInDocumentOrder()
            default: return leftValue.filter { !rightKeys.contains(GNode($0)!.key) }.gnodesInDocumentOrder()
            }
        }
        let left = try nodesOnly(leftValue)
        let right = try nodesOnly(rightValue)
        let set: SetOperator
        switch op {
        case .union: set = .union
        case .intersect: set = .intersect
        case .except: set = .except
        default:
            throw XDMError(.XPTY0004, "not a set operator")
        }
        return combine(set, left, right)
    }

    enum SetOperator { case union, intersect, except }

    /// Two node operands combined — both engines call this.
    static func combine(_ set: SetOperator,
                        _ left: [any XDMNode],
                        _ right: [any XDMNode]) -> XDMSequence {
        let result: [any XDMNode]
        switch set {
        case .union:
            result = (left + right).inDocumentOrder()
        case .intersect:
            let keep = Set(right.map(ObjectIdentifier.init))
            result = left.filter { keep.contains(ObjectIdentifier($0)) }.inDocumentOrder()
        case .except:
            let drop = Set(right.map(ObjectIdentifier.init))
            result = left.filter { !drop.contains(ObjectIdentifier($0)) }.inDocumentOrder()
        }
        return result.map { Item.node($0) }
    }

    static func nodesOnly(_ sequence: XDMSequence) throws -> [any XDMNode] {
        try sequence.map { item in
            guard case .node(let n) = item else {
                throw XDMError(.XPTY0004, "set operator operand contains a non-node")
            }
            return n
        }
    }

    static func isXNode(_ item: Item) -> Bool {
        if case .node = item { return true }
        return false
    }
}
