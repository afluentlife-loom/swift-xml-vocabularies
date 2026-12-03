import Foundation
import XDM

/// A GNode (spec:xdm-40#generic-nodes “Generic Nodes (GNodes)”): an XNode or a JNode. The doors XPath
/// 4.0 widens from "node" to "GNode" — the path operator and axis steps,
/// the node comparisons, the set operators, document order — take this;
/// every other door goes on taking `.node` only (plan-0053, design B).
///
/// Only a 4.0 evaluation ever holds a JNode (`XDMJNode`), so a door's
/// JNode arm needs no language test of its own: XPath 3.1 reaches it with
/// XNodes only, and those take the arm they always took.
enum GNode {
    case x(any XDMNode)
    case j(XDMJNode)

    init?(_ item: Item) {
        switch item {
        case .node(let n): self = .x(n)
        case .jnode(let j): self = .j(j)
        default: return nil
        }
    }

    var item: Item {
        switch self {
        case .x(let n): return .node(n)
        case .j(let j): return .jnode(j)
        }
    }

    enum Key: Hashable {
        case x(ObjectIdentifier)
        case j(JNodeIdentity)
    }

    /// Identity: an XNode's object; a JNode's tree and route (spec:xdm-40#id-JNodes “JNodes”).
    var key: Key {
        switch self {
        case .x(let n): return .x(ObjectIdentifier(n))
        case .j(let j): return .j(j.identity)
        }
    }

    func isSame(as other: GNode) -> Bool { key == other.key }

    /// Document order, strict (spec:xdm-40#document-order “Document Order”): within a JTree the JNode's own
    /// order; "If any GNode in a given GTree T1 precedes any node in a
    /// different tree T2, then all GNodes in T1 are before all GNodes in
    /// T2" — so every XNode is put before every JNode, stably.
    func precedes(_ other: GNode) -> Bool {
        switch (self, other) {
        case (.x(let a), .x(let b)): return a.documentPosition < b.documentPosition
        case (.j(let a), .j(let b)): return a.precedes(b)
        case (.x, .j): return true
        case (.j, .x): return false
        }
    }

    static func isGNode(_ item: Item) -> Bool {
        switch item {
        case .node, .jnode: return true
        default: return false
        }
    }
}

extension Array where Element == Item {
    /// GNodes with duplicates removed by GNode identity, in document order
    /// (spec:xpath-40#id-path-operator “Path Operator (/)”: "duplicate GNodes are eliminated based on GNode
    /// identity. The resulting GNode sequence is returned in document
    /// order"). Every item must be a GNode.
    func gnodesInDocumentOrder() -> [Item] {
        var seen = Set<GNode.Key>()
        var unique: [GNode] = []
        for item in self {
            guard let g = GNode(item) else { continue }
            if seen.insert(g.key).inserted { unique.append(g) }
        }
        return unique.sorted { $0.precedes($1) }.map(\.item)
    }
}

// MARK: - The JNode node tests and item types

/// The first argument of a JNodeType, spec:xpath-40#id-jnode-types “JNode Types”: `*' (or none),
/// the root selector `()', or a constant the jkey must equal.
public enum JNodeKey: Equatable, @unchecked Sendable {
    case wildcard
    case root
    case key(AtomicValue)

    public static func == (a: JNodeKey, b: JNodeKey) -> Bool {
        switch (a, b) {
        case (.wildcard, .wildcard), (.root, .root): return true
        case (.key(let x), .key(let y)): return MapKey(x) == MapKey(y)
        default: return false
        }
    }
}

/// A DynamicNodeTest `{E}` (spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”, spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”): the expression,
/// or — once a step has evaluated it, "with an absent focus and coerced to
/// a required type of xs:anyAtomicType*" — its value A. Equal by identity.
public final class DynamicNodeTest: Equatable {
    public let expression: XPathIR?
    public let keys: [AtomicValue]

    public init(expression: XPathIR) {
        self.expression = expression
        self.keys = []
    }

    init(keys: [AtomicValue]) {
        self.expression = nil
        self.keys = keys
    }

    public static func == (a: DynamicNodeTest, b: DynamicNodeTest) -> Bool { a === b }

    /// spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”: "An XNode satisfies the NodeTest if its node
    /// kind is the principal node kind of the axis and either (a) its node
    /// name or (b) its local name is equal to one of the items present in
    /// A, under the rules of the atomic-equal function."
    func matches(_ node: any XDMNode, on axis: Axis) -> Bool {
        guard node.nodeKind == axis.principalNodeKind, let name = node.nodeName else { return false }
        let qname = MapKey(.qName(name)), local = MapKey(.string(name.localName))
        return keys.contains { let k = MapKey($0); return k == qname || k == local }
    }

    /// spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”: "A JNode satisfies the DynamicNodeTest if the value of its
    /// ·jkey· property is equal to one of the values present in A, under
    /// the rules of the atomic-equal function."
    func matches(_ j: XDMJNode) -> Bool {
        guard let key = j.key else { return false }
        let k = MapKey(key)
        return keys.contains { MapKey($0) == k }
    }
}

extension NodeTest {
    /// Does the JNode J, reached on a step's axis, satisfy this node test?
    /// spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”: "If the selector takes the
    /// form *, then it matches every JNode (including one whose ·jkey·
    /// property is absent). If the selector takes the form of an NCName,
    /// then it matches every JNode whose ·jkey· property is an atomic item
    /// … that is equal to this NCName under the rules of the
    /// fn:atomic-equal function. If the selector takes the form of any
    /// other EQName or wildcard, then it matches every JNode whose ·jkey·
    /// property is a matching xs:QName"; node() is the GNode type (spec:xpath-40#id-generalized-node-types “Generalized Node Types”)
    /// and a JNodeType its own judgment (spec:xpath-40#id-jnode-types “JNode Types”); no XNode kind test
    /// matches a JNode. As the CL engine's JNODE-TEST-MATCHES-P.
    ///
    /// A known limit: an unprefixed name test under a non-empty default
    /// element namespace arrives resolved as `.qname`, and is read here as
    /// an xs:QName selector, not as the NCName it was written as.
    func matches(_ j: XDMJNode) -> Bool {
        switch self {
        case .anyNode, .wildcard:
            return true
        case .name(let local):
            guard let key = j.key else { return false }
            return MapKey(key) == MapKey(.string(local))
        case .qname(let uri, let local):
            guard case .qName(let q)? = j.key?.primitive else { return false }
            return q.namespaceURI == uri && q.localName == local
        case .namespaceWildcard(let uri):
            guard case .qName(let q)? = j.key?.primitive else { return false }
            return q.namespaceURI == uri
        case .anyNamespaceName(let local):
            guard case .qName(let q)? = j.key?.primitive else { return false }
            return q.localName == local
        case .kind, .namedKind, .typed, .anyXNode:
            return false
        case .jnodeType(let key, let type):
            return SequenceType.jnodeMatches(j, key, type)
        case .dynamic(let test):
            return test.matches(j)
        }
    }
}

extension SequenceType {
    /// spec:xpath-40#id-jnode-types “JNode Types”: "A JNodeType matches a JNode"; "If the
    /// first argument is … a value that must match the value of the ·jkey·
    /// property of the JNode, according to the rules of the atomic-equal
    /// function"; for `()', "the ·jkey· property must be absent: that is,
    /// the JNode must be the root of a JTree"; "The second argument, if
    /// present, constrains the ·jvalue· property of the JNode … the ·jvalue·
    /// property of the JNode must match this sequence type."
    static func jnodeMatches(_ j: XDMJNode, _ key: JNodeKey, _ type: SequenceType?) -> Bool {
        switch key {
        case .wildcard: break
        case .root: guard j.isRoot else { return false }
        case .key(let k):
            guard let jkey = j.key, MapKey(jkey) == MapKey(k) else { return false }
        }
        return type?.matches(j.value) ?? true
    }
}
