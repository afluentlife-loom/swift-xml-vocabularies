import XDM

/// The axes of a location step (XPath 3.1 §3.3.2.1).
public enum Axis: String, Sendable, Hashable, CaseIterable {
    case child
    case descendant
    case descendantOrSelf
    case parent
    case ancestor
    case ancestorOrSelf
    case followingSibling
    case precedingSibling
    case following
    case preceding
    case selfAxis
    case attribute
    /// Deprecated as of XPath 2.0 and IMPLEMENTATION-DEFINED outside
    /// 1.0 compatibility mode (XPath 3.1 §3.3.2.1) — an engine that declines it
    /// must raise err:XPST0010 rather than parse it and return
    /// nothing. This engine supports it: XSLT needs it, and 180 suite
    /// stylesheets refuse to compile without it.
    case namespace
    /// XPath 4.0's item axis (spec:xpath-40#axes “Axes”), a JNode's alone:
    /// a Sequence JNode's children, nothing for an empty jvalue, else the one
    /// JNode J that wraps the origin's jvalue (XDMJNode.itemAxis); from an
    /// XNode a type error, XPTY0004 (applyStep). Read under 4.0 only (cl
    /// plan-0334's reader; evaluated since cl plan-0347).
    case item

    /// Reverse axes deliver nodes nearest-first, and — this is the
    /// part that is easy to get wrong — their PREDICATES see that
    /// order. `preceding-sibling::x[1]` is the nearest preceding `x`,
    /// not the first in document order. Only after predicates are
    /// applied does the step sort into document order.
    public var isReverse: Bool {
        switch self {
        case .parent, .ancestor, .ancestorOrSelf, .precedingSibling, .preceding:
            return true
        default:
            return false
        }
    }

    /// The node kind an unqualified name test selects on this axis
    /// (XPath 3.1 §3.3.2.1). Only the attribute axis differs.
    public var principalNodeKind: NodeKind {
        switch self {
        case .attribute: return .attribute
        case .namespace: return .namespace
        default: return .element
        }
    }
}

/// A node test (XPath 3.1 §3.3.2.2), in the same shape the CL engine's IR
/// uses so the two remain comparable.
public indirect enum NodeTest: Equatable {
    /// `node()` — any node at all.
    case anyNode
    /// `*` — any node of the axis's principal kind.
    case wildcard
    /// An unprefixed name test.
    ///
    /// Matches the principal kind, the given local name, AND no
    /// namespace — because an unprefixed name test is resolved
    /// against the default element namespace, which is absent here.
    ///
    /// This is the well-known gotcha where `/root/item` selects
    /// nothing from a document with `xmlns="urn:x"`, and being right
    /// about it matters: the first draft of this matched on local
    /// name alone, which is the very gap flagged on the CL side
    /// (`node-test-matches-p`'s ignored prefix) an hour earlier.
    /// Criticising it there and writing it here is a good argument
    /// for tests over intentions.
    case name(String)
    /// A namespace-qualified name test.
    ///
    /// Takes a namespace URI rather than a prefix, so matching is a
    /// comparison and an unbound prefix is caught where it is a
    /// static error — at the parse, not at the node. The CL engine
    /// resolves the same way now; it used to ignore the prefix
    /// entirely, which this deliberately did not mirror.
    case qname(namespaceURI: String, localName: String)
    /// `ns:*` — any node in a namespace. Carries the resolved URI.
    case namespaceWildcard(String)
    /// `*:local` — that local name in ANY namespace.
    ///
    /// Its own case because it is the dual of `namespaceWildcard`,
    /// not an instance of it: one fixes the namespace and frees the
    /// name, the other frees the namespace and fixes the name. The
    /// parser used to encode `*:local` AS `namespaceWildcard(local)`,
    /// feeding a local name into a URI comparison — a test that could
    /// only match a node whose namespace URI happened to be spelled
    /// like its own name.
    case anyNamespaceName(String)
    /// A kind test: `text()`, `comment()`, `element()`, …
    case kind(NodeKind)
    /// A kind test that also names: `element(b)`, `attribute(x)`.
    ///
    /// The step parser skipped a kind test's arguments wholesale and
    /// said so in a comment — "the IR has no place for them yet, and
    /// pretending otherwise would lose them silently". It did lose
    /// them: `child::element(b)` selected every element child. The
    /// SEQUENCE TYPE parser had the identical hole, fixed in the same
    /// arc; one rule, two doors, both re-deriving it.
    ///
    /// Names compare EXPANDED; a processing-instruction target is a
    /// name in no namespace (plan-0026 S4).
    case namedKind(NodeKind, QName)

    /// `element(N, T)` / `attribute(N, T)` (XPath 3.1 §2.5.5.3–4), N nil
    /// for `*`: the kind and name as `namedKind`, and a type annotation
    /// that is T or derived from it. Without schema validation an element
    /// is annotated xs:untyped and an attribute xs:untypedAtomic, so T is
    /// satisfied only by those and their ancestors (plan-0028 S3: the
    /// argument was skipped, and `attribute(*, xs:ID)` selected every
    /// attribute once a step on it took the attribute axis).
    case typed(NodeKind, QName?, type: QName)
    /// spec:xpath-40#id-type-tests “Type Tests”: a JNodeType as a step's test
    /// (`jnode(K, T)', spec:xpath-40#id-jnode-types “JNode Types”), which matches JNodes only (plan-0053).
    case jnodeType(JNodeKey, SequenceType?)
    /// XPath 4.0's DynamicNodeTest `{E}' (spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”, spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”), evaluated
    /// once per step evaluation (plan-0053).
    case dynamic(DynamicNodeTest)
    /// XPath 4.0's AnyXNodeType `xnode()' as a step's node test
    /// (spec:xpath-40#id-generalized-node-types “Generalized Node Types”):
    /// every XNode, of any kind and on any axis, and no JNode — the CL
    /// engine's (:kind-test :xnode) (cl plan-0347).
    case anyXNode

    public func matches(_ node: any XDMNode, on axis: Axis) -> Bool {
        switch self {
        case .jnodeType:
            // a JNodeType matches no XNode (spec:xpath-40#id-jnode-types “JNode Types”: "A
            // JNodeType matches a JNode")
            return false
        case .dynamic(let test):
            return test.matches(node, on: axis)
        case .anyNode, .anyXNode:
            return true
        case .wildcard:
            return node.nodeKind == axis.principalNodeKind
        case .name(let local):
            return node.nodeKind == axis.principalNodeKind
                && node.nodeName?.localName == local
                && node.nodeName?.namespaceURI == ""
        case .qname(let uri, let local):
            return node.nodeKind == axis.principalNodeKind
                && node.nodeName?.localName == local
                && node.nodeName?.namespaceURI == uri
        case .namespaceWildcard(let uri):
            return node.nodeKind == axis.principalNodeKind
                && node.nodeName?.namespaceURI == uri
        case .anyNamespaceName(let local):
            return node.nodeKind == axis.principalNodeKind
                && node.nodeName?.localName == local
        case .kind(let kind):
            return node.nodeKind == kind
        case .namedKind(let kind, let name):
            return node.nodeKind == kind
                && node.nodeName?.localName == name.localName
                && (node.nodeName?.namespaceURI ?? "") == name.namespaceURI
        case .typed(let kind, let name, let type):
            guard node.nodeKind == kind else { return false }
            if let name, node.nodeName?.localName != name.localName
                || (node.nodeName?.namespaceURI ?? "") != name.namespaceURI { return false }
            let xs = "http://www.w3.org/2001/XMLSchema"
            guard type.namespaceURI == xs else { return node.typeAnnotation == type }
            let annotation = node.typeAnnotation?.localName
                ?? (kind == .attribute ? "untypedAtomic" : "untyped")
            if annotation == type.localName { return true }
            // the untyped annotations' supertypes (XDM 3.1 §2.6)
            switch (annotation, type.localName) {
            case ("untyped", "anyType"), ("untypedAtomic", "anyAtomicType"),
                 ("untypedAtomic", "anySimpleType"), ("untypedAtomic", "anyType"):
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - Traversal

public enum AxisTraversal {

    /// Nodes on AXIS from ORIGIN, in the axis's own order (reverse
    /// axes nearest-first).
    public static func nodes(on axis: Axis,
                             from origin: any XDMNode) -> [any XDMNode] {
        switch axis {
        case .selfAxis:
            return [origin]

        case .item:
            // an XNode has no item axis: applyStep refuses it first
            return []

        case .child:
            return origin.children

        case .attribute:
            return origin.attributes

        case .namespace:
            // The in-scope rule, the order and the node identity are
            // NamespaceAxis's, for every backend — never decided here.
            return NamespaceAxis.nodes(of: origin)

        case .descendant:
            var out: [any XDMNode] = []
            collectDescendants(of: origin, into: &out)
            return out

        case .descendantOrSelf:
            var out: [any XDMNode] = [origin]
            collectDescendants(of: origin, into: &out)
            return out

        case .parent:
            return origin.parent.map { [$0] } ?? []

        case .ancestor:
            return ancestors(of: origin)

        case .ancestorOrSelf:
            return [origin] + ancestors(of: origin)

        case .followingSibling:
            return siblings(of: origin, following: true)

        case .precedingSibling:
            return siblings(of: origin, following: false).reversed()

        case .following:
            // Everything after ORIGIN in document order, minus its
            // own descendants (§3.3.2: following excludes them). Over
            // `allNodes`, which holds no attribute: XPath 3.1 §3.3.2.1, "all
            // nodes that are descendants of the root of the tree".
            let excluded = descendantIdentities(of: origin)
            return allNodes(in: origin.root)
                .filter { $0.documentPosition > origin.documentPosition
                          && !excluded.contains(ObjectIdentifier($0)) }

        case .preceding:
            // Everything before ORIGIN, minus its ancestors. Reverse
            // axis, so nearest-first.
            let excluded = Set(ancestors(of: origin).map(ObjectIdentifier.init))
            return allNodes(in: origin.root)
                .filter { $0.documentPosition < origin.documentPosition
                          && !excluded.contains(ObjectIdentifier($0)) }
                .reversed()
        }
    }

    // MARK: helpers

    private static func collectDescendants(of node: any XDMNode,
                                           into out: inout [any XDMNode]) {
        for child in node.children {
            out.append(child)
            collectDescendants(of: child, into: &out)
        }
    }

    private static func ancestors(of node: any XDMNode) -> [any XDMNode] {
        var out: [any XDMNode] = []
        var current = node.parent
        while let up = current {
            out.append(up)
            current = up.parent
        }
        return out
    }

    private static func siblings(of node: any XDMNode,
                                 following: Bool) -> [any XDMNode] {
        guard let parent = node.parent else { return [] }
        let brood = parent.children
        guard let index = brood.firstIndex(where: { $0.isSameNode(as: node) }) else {
            return []
        }
        return following
            ? Array(brood[brood.index(after: index)...])
            : Array(brood[..<index])
    }

    private static func descendantIdentities(of node: any XDMNode) -> Set<ObjectIdentifier> {
        var out: [any XDMNode] = []
        collectDescendants(of: node, into: &out)
        return Set(out.map(ObjectIdentifier.init))
    }

    /// ROOT and its descendants in document order — the population of
    /// following and preceding. Attributes and namespaces are not
    /// descendants, so they are not walked.
    private static func allNodes(in root: any XDMNode) -> [any XDMNode] {
        var out: [any XDMNode] = []
        func walk(_ node: any XDMNode) {
            out.append(node)
            for child in node.children { walk(child) }
        }
        walk(root)
        return out
    }
}

// MARK: - Document order

extension Array where Element == any XDMNode {
    /// Duplicates removed by identity, then sorted into document
    /// order — what XPath 3.1 §3.3.1.1 requires of every path step's result.
    public func inDocumentOrder() -> [any XDMNode] {
        var seen = Set<ObjectIdentifier>()
        var unique: [any XDMNode] = []
        for node in self where seen.insert(ObjectIdentifier(node)).inserted {
            unique.append(node)
        }
        return unique.sorted { $0.documentPosition < $1.documentPosition }
    }
}
