import Foundation
import XDM

/// XPath 4.0's paths over GNodes (plan-0053): where a path meets a JNode, or
/// a map or array it wraps, the XNode path machinery (XPathEvaluator+Path)
/// hands the rest of the path here. Reached only when `env.language` is
/// `.xpath40`: an XPath 3.1, XQuery 3.1 or XSLT 3.0 path keeps XPTY0019 for
/// a map left of `/' and XPTY0020 for a map as an axis step's context, and
/// never holds a JNode. Ported from the CL engine's EVAL-PATH arms
/// (src/eval/eval.lisp at 98ae45c8: IMPLICIT-JTREE, %GNODE-STEP-SELECTION,
/// %SELECTOR-INTERPRETATION, NAVIGATIONAL-STEP-IR-P).
extension XPathEvaluator {

    /// spec:fn-40#func-jtree “fn:jtree”: "if the left-hand operand of the /
    /// operator is a map or array, then the supplied map or array is
    /// implicitly wrapped in a root JNode. Similarly, if the context item
    /// for an axis step includes a map or array, this is implicitly
    /// wrapped". A fresh root on every wrapping, as fn:jtree's.
    static func implicitJTree(_ item: Item) -> Item {
        isJTreeContainer(item) ? .jnode(XDMJNode.root([item])) : item
    }

    /// The path's steps from S0, the value of E1: spec:xpath-40#id-path-operator “Path Operator (/)”:
    /// "Any maps or arrays in S0 are converted to JNodes by
    /// applying the fn:jtree function. Call the result S1. If any item in
    /// S1 is not a GNode, a type error is raised [err:XPTY0004]" (its change
    /// note: "Error code XPTY0019 is replaced by XPTY0004"). FROMEXPRESSION
    /// is false when S0 is the result of an axis step (GNodes already).
    static func evalGPath(_ steps: ArraySlice<XPathIR>, from start: XDMSequence,
                          fromExpression: Bool, _ env: XPathEnvironment) throws -> XDMSequence {
        var items = start
        var fromExpression = fromExpression
        for (offset, stepIR) in steps.enumerated() {
            if fromExpression { items = items.map(implicitJTree) }
            let isLast = offset == steps.count - 1
            if case .step(let axis, let test, let predicates) = stepIR {
                try refuseNonGNodes(items, axisStep: true)
                items = try gnodeStep(axis, test, predicates, items, env)
                fromExpression = false
                continue
            }
            // An expression step: E2 once per item of S1, with that item as
            // the focus — or, from a JNode, the selector interpretation.
            var out: XDMSequence = []
            var keys: [AtomicValue]?
            let navigational = isNavigational(stepIR)
            var stepEnv = env
            for (index, item) in items.enumerated() {
                if case .jnode(let j) = item, !navigational {
                    // spec:xpath-40#id-path-operator “Path Operator (/)”: "If N is a JNode and E2 is not a
                    // navigational expression, then the selector
                    // interpretation applies: E2 is interpreted as the
                    // DynamicNodeTest {E2} on the child axis … Expression E2
                    // is thus evaluated with an absent focus, and the result
                    // is those children of N whose ·jkey· property matches
                    // its value" — E2 evaluated once for the step
                    if keys == nil { keys = try dynamicNodeTestKeys(stepIR, env) }
                    let test = DynamicNodeTest(keys: keys!)
                    out += j.children.filter { test.matches($0) }.map { Item.jnode($0) }
                    continue
                }
                stepEnv.contextItem = item
                stepEnv.contextPosition = index + 1
                stepEnv.contextSize = items.count
                out.append(contentsOf: try eval(stepIR, stepEnv))
            }
            // E1's own refusal after E2's evaluation, so E2's errors come
            // first (the CL engine's %REFUSE-NON-NODE-E1 post-check)
            try refuseNonGNodes(items, axisStep: false)
            let gnodes = out.reduce(0) { $0 + (GNode.isGNode($1) ? 1 : 0) }
            if gnodes == out.count {
                // spec:xpath-40#id-path-operator “Path Operator (/)”: "If every evaluation of E2 returns a (possibly
                // empty) sequence of GNodes … duplicate GNodes are
                // eliminated based on GNode identity. The resulting GNode
                // sequence is returned in document order"
                items = out.gnodesInDocumentOrder()
            } else if gnodes > 0 {
                // "If the multiple evaluations of E2 return at least one
                // GNode and at least one non-GNode, a type error is raised
                // [err:XPTY0018]"
                throw XDMError(.XPTY0018, "a path step returned both GNodes and other items")
            } else if isLast {
                // "If every evaluation of E2 returns a (possibly empty)
                // sequence of non-GNodes, these sequences are concatenated,
                // in order, and returned"
                return out
            } else {
                items = out
            }
            fromExpression = true
        }
        return items
    }

    static func refuseNonGNodes(_ items: XDMSequence, axisStep: Bool) throws {
        guard items.contains(where: { !GNode.isGNode($0) }) else { return }
        if axisStep {
            // spec:xpath-40#id-axis-steps “Axis Steps”: "If, after this conversion, the
            // sequence contains a value that is not a GNode, a type error
            // is raised [err:XPTY0004]"
            throw XDMError(.XPTY0004, "the context value for an axis step contains an item that is not a GNode")
        }
        throw XDMError(.XPTY0004, "the left operand of `/' contains an item that is not a GNode")
    }

    /// One axis step from GNode origins: an XNode's selection by the XNode
    /// machinery, a JNode's by its axes and selectors; each origin's
    /// predicates applied to its own selection; the union in document order.
    static func gnodeStep(_ axis: Axis, _ test: NodeTest, _ predicates: [XPathIR],
                          _ origins: XDMSequence, _ env: XPathEnvironment) throws -> XDMSequence {
        var test = test
        if case .dynamic(let d) = test, let e = d.expression {
            // evaluated once per step evaluation, with an absent focus
            test = .dynamic(DynamicNodeTest(keys: try dynamicNodeTestKeys(e, env)))
        }
        var out: XDMSequence = []
        for origin in origins {
            switch origin {
            case .node(let n):
                out += try applyStep(axis, test, predicates, to: [n], env).map { Item.node($0) }
            case .jnode(let j):
                // spec:xpath-40#axes “Axes”: "If the attribute axis is applied
                // to a JNode, a type error [err:XPTY0004] is raised", and
                // the same sentence for the namespace axis
                if axis == .attribute || axis == .namespace {
                    throw XDMError(.XPTY0004, "the \(axis.rawValue) axis is applied to a JNode")
                }
                var selected = jnodeAxis(axis, j).filter { test.matches($0) }.map { Item.jnode($0) }
                for predicate in predicates {
                    selected = try applyPredicateToItems(predicate, selected, env)
                }
                out += selected
            default:
                throw XDMError(.XPTY0004, "the context value for an axis step contains an item that is not a GNode")
            }
        }
        return out.gnodesInDocumentOrder()
    }

    /// The JNodes on AXIS from J, in the axis's own order (a reverse axis
    /// nearest first, so a predicate's positions count from J). XPath 4.0
    /// spec:xpath-40#axes “Axes”: the child axis, "If the origin is a JNode, these are
    /// the JNodes returned by the j-children accessor"; the parent axis,
    /// "If the origin is a JNode, this is the value of the jparent property
    /// of the origin"; the others are defined from those two.
    static func jnodeAxis(_ axis: Axis, _ j: XDMJNode) -> [XDMJNode] {
        func descendants(_ n: XDMJNode, into out: inout [XDMJNode]) {
            for c in n.children {
                out.append(c)
                descendants(c, into: &out)
            }
        }
        func ancestors(_ n: XDMJNode) -> [XDMJNode] {
            var out: [XDMJNode] = []
            var up = n.parent
            while let p = up { out.append(p); up = p.parent }
            return out
        }
        func siblings(_ n: XDMJNode) -> (before: [XDMJNode], after: [XDMJNode]) {
            // the item axis's J is no child of its jparent, so it has no
            // siblings (the CL's AXIS-PRECEDING-SIBLING: "any node its
            // parent's children do not hold")
            guard let p = n.parent, let i = n.path.last, i >= 0 else { return ([], []) }
            let all = p.children
            return (Array(all[..<i]), Array(all[(i + 1)...]))
        }
        switch axis {
        case .child: return j.children
        case .item: return j.itemAxis
        case .descendant:
            var out: [XDMJNode] = []
            descendants(j, into: &out)
            return out
        case .descendantOrSelf:
            var out: [XDMJNode] = [j]
            descendants(j, into: &out)
            return out
        case .selfAxis: return [j]
        case .parent: return j.parent.map { [$0] } ?? []
        case .ancestor: return ancestors(j)
        case .ancestorOrSelf: return [j] + ancestors(j)
        case .followingSibling: return siblings(j).after
        case .precedingSibling: return siblings(j).before.reversed()
        case .following:
            // the CL's AXIS-FOLLOWING walk: the following siblings of J and
            // of each of its ancestors, each with its subtree — in a JTree of
            // children alone the JNodes after J in document order but its
            // descendants, and none past the item axis's J, which has no
            // siblings (until cl plan-0347 the document-order filter, which
            // took the origin's children as J's following)
            var out: [XDMJNode] = []
            var at: XDMJNode? = j
            while let n = at {
                for s in siblings(n).after {
                    out.append(s)
                    descendants(s, into: &out)
                }
                at = n.parent
            }
            return out
        case .preceding:
            // AXIS-PRECEDING the same way, nearest first
            var out: [XDMJNode] = []
            var at: XDMJNode? = j
            while let n = at {
                for s in siblings(n).before.reversed() {
                    var subtree = [s]
                    descendants(s, into: &subtree)
                    out += subtree.reversed()
                }
                at = n.parent
            }
            return out
        case .attribute, .namespace:
            return []
        }
    }

    /// A DynamicNodeTest's A (spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”, spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”): "the contained
    /// expression E is evaluated with an absent focus and coerced to the
    /// required type xs:anyAtomicType*; … If E depends on the focus, a type
    /// error is raised [err:XPDY0002]".
    static func dynamicNodeTestKeys(_ e: XPathIR, _ env: XPathEnvironment) throws -> [AtomicValue] {
        var absent = env
        absent.contextItem = nil
        return try eval(e, absent).atomized()
    }

    /// Is IR navigational? spec:xpath-40#id-path-operator “Path Operator (/)”, the
    /// definition: "A ContextValueRef (.). An AxisStep … An
    /// AbsolutePathExpr … A non-trivial UnionExpr or IntersectExceptExpr
    /// whose operands are all navigational expressions. A non-trivial
    /// RelativePathExpr whose operands are all navigational expressions. A
    /// non-trivial sequence expression (using the comma operator) whose
    /// operands are all navigational expressions. A FilterExpr whose
    /// PostfixExpr operand is a navigational expression. … A ForExpr or
    /// LetExpr whose return clause is a navigational expression. An IfExpr
    /// whose branches are all navigational … A ParenthesizedExpr whose body
    /// is a navigational expression" — read over this IR as the CL engine's
    /// %NAVIGATIONAL-IR-P reads its own (an `else ()' is no branch).
    static func isNavigational(_ ir: XPathIR) -> Bool {
        switch ir {
        case .contextItem, .step, .root: return true
        case .path(let steps):
            if case .root? = steps.first { return true }
            return !steps.isEmpty && steps.allSatisfy(isNavigational)
        case .union(let a, let b), .intersect(let a, let b), .except(let a, let b):
            return isNavigational(a) && isNavigational(b)
        case .sequence(let xs):
            return xs.count > 1 && xs.allSatisfy(isNavigational)
        case .filter(let base, _):
            return isNavigational(base)
        case .for(_, let body), .let(_, let body):
            return isNavigational(body)
        case .if(_, let a, let b):
            if case .emptySequence = b { return isNavigational(a) }
            return isNavigational(a) && isNavigational(b)
        case .withDefaultCollation(_, let e), .withStaticBase(_, let e), .withXPath10Compatibility(let e):
            return isNavigational(e)
        default:
            return false
        }
    }
}
