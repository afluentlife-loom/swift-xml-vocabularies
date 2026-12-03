import Foundation

/// A JNode (spec:xdm-40#id-JNodes “JNodes”): "A JNode is a kind of item used to represent a
/// value within the context of a tree of maps and arrays. A root JNode
/// represents a map or array; a non-root JNode represents a member of an
/// array or an entry in a map."
///
/// DESIGN (B), as the CL engine's src/dom/jnode.lisp (plan-0053; David,
/// 2026-10-30): a JNode is its own case of `Item`, not a `NodeKind` behind
/// `XDMNode`. Every door that takes `.node` goes on taking XNodes only;
/// the doors XPath 4.0 widens from "node" to "GNode" take `.jnode` too,
/// and only under the 4.0 language. Nothing in an XPath 3.1, XQuery 3.1
/// or XSLT 3.0 evaluation constructs one: the constructors are fn:jtree,
/// array:members and the implicit wrapping of a path, all 4.0-only.
///
/// IDENTITY is spec:xdm-40#id-JNodes “JNodes”'s definition: "The identity of a root JNode is
/// established when the root JNode is constructed", and "two non-root
/// JNodes are identical by definition if and only if their jparents are
/// identical and their jposition and jkey properties are equal". So a JNode
/// IS its tree's creation ordinal and its path of child indexes: two routes
/// to the same entry give two objects that are the same JNode, with no
/// interning cache and no parent-child reference cycle. A root is fresh
/// per construction (spec:fn-40#func-jtree “fn:jtree” allows reuse; neither engine does).
///
/// DOCUMENT ORDER (spec:xdm-40#document-order “Document Order”): "The root JNode precedes any other JNode",
/// siblings in j-children order, and one tree's GNodes all on one side of
/// another's — the tree ordinal, then the child-index path compared
/// lexicographically, which is preorder.
public final class XDMJNode {
    /// The jvalue: any sequence.
    public let value: XDMSequence
    /// The jparent; nil at a root.
    public let parent: XDMJNode?
    /// The jposition: the 1-based position, in the parent's jvalue, of the
    /// map or array this entry or member belongs to; nil at a root.
    public let position: Int?
    /// The jkey: the 1-based member index (an xs:integer) or the map key;
    /// nil at a root.
    public let key: AtomicValue?
    /// The creation ordinal of this JNode's tree, fixed at its root.
    public let tree: Int
    /// The indexes, among each ancestor's j-children, from the root here.
    public let path: [Int]

    private init(value: XDMSequence, parent: XDMJNode?, position: Int?, key: AtomicValue?,
                 tree: Int, path: [Int]) {
        self.value = value
        self.parent = parent
        self.position = position
        self.key = key
        self.tree = tree
        self.path = path
    }

    private static let counter = OrdinalCounter()

    /// A fresh root JNode whose jvalue is VALUE (spec:fn-40#func-jtree “fn:jtree”:
    /// "it returns a root JNode whose jvalue property is $input, and whose
    /// jparent, jposition, and jkey properties are absent").
    /// KEY is the jkey of fn:update's processed C, the one root that has one
    /// (spec:fn-40#func-update “fn:update”: `A JNode C retains the ·jkey·
    /// property of N' and `C has no ·jparent·'; the CL engine's
    /// %UPDATE-DETACHED-JNODE, cl plan-0355); fn:jtree passes none.
    public static func root(_ value: XDMSequence, key: AtomicValue? = nil) -> XDMJNode {
        XDMJNode(value: value, parent: nil, position: nil, key: key,
                 tree: counter.next(), path: [])
    }

    public var isRoot: Bool { parent == nil }

    /// The root of this JNode's JTree.
    public var root: XDMJNode {
        var node = self
        while let up = node.parent { node = up }
        return node
    }

    /// spec:xdm-40#id-JNodes “JNodes” dm:j-children, built by the JNode's kind, which its
    /// jvalue gives (spec:xdm-40#id-JNodes “JNodes”: "JNodes can be
    /// classified as one of four kinds, based on the ·jvalue· property"),
    /// as the CL engine's DOM::%J-CHILDREN: a Sequence JNode (two or more
    /// items) "one child JNode for each item J in the sequence (retaining
    /// order), with … ·jvalue·: J ·jkey·: the 1-based position of J" — a map
    /// or array item is the child's own value, its members or entries one
    /// level further down; an Array JNode one per member (jkey the 1-based
    /// index); a Map JNode one per entry (jkey the key, in the map's entry
    /// order: spec:xpath-40#id-document-order “Document Order” "The children of a JNode that wraps a map
    /// follow the ordering of the entries in the map"); a Leaf none. Until
    /// cl plan-0355 (decision 579) a Sequence JNode's children were the
    /// members and entries of the arrays and maps among its items, so
    /// `count(jtree((1, 2))/*)' was 0 where the engine's is 2.
    public var children: [XDMJNode] {
        if value.count > 1 {
            return value.enumerated().map { i, item in
                child([item], i + 1, .number(.integer(BigInt(i + 1))), i)
            }
        }
        switch value.first {
        case .array(let a)?:
            return a.members.enumerated().map { i, member in
                child(member, 1, .number(.integer(BigInt(i + 1))), i)
            }
        case .map(let m)?:
            return m.entries.enumerated().map { i, entry in child(entry.1, 1, entry.0.value, i) }
        default:
            return []
        }
    }

    private func child(_ value: XDMSequence, _ position: Int, _ key: AtomicValue, _ index: Int) -> XDMJNode {
        XDMJNode(value: value, parent: self, position: position, key: key, tree: tree, path: path + [index])
    }

    /// The item axis from this JNode (spec:xpath-40#axes “Axes”, the CL
    /// engine's DOM:J-ITEM-AXIS): "If G is a Sequence JNode … it selects the
    /// same JNodes as the child axis. If G is a Leaf JNode whose ·jvalue· is
    /// the empty sequence it returns the empty sequence. In all other cases
    /// … it selects a JNode J whose properties are as follows. ·jkey· = 1
    /// ·jvalue· = jvalue(G) ·jparent· = G Note that G is the parent of J, but
    /// J is not a child of G." J's route is this one and `itemStep', so every
    /// route to it is the same JNode, it follows G in document order and
    /// precedes G's children, and no index of `children' names it (cl
    /// plan-0347).
    public var itemAxis: [XDMJNode] {
        switch value.count {
        case 0: return []
        case 1:
            return [XDMJNode(value: value, parent: self, position: nil, key: .number(.integer(BigInt(1))),
                             tree: tree, path: path + [Self.itemStep])]
        default: return children
        }
    }

    /// The route step of the item axis's J: below every child index.
    public static let itemStep = -1

    /// Identity (spec:xdm-40#id-JNodes “JNodes”): the same tree and the same route in it.
    public func isSameJNode(as other: XDMJNode) -> Bool {
        tree == other.tree && path == other.path
    }

    /// Document order (spec:xdm-40#document-order “Document Order”), strict.
    public func precedes(_ other: XDMJNode) -> Bool {
        if tree != other.tree { return tree < other.tree }
        return path.lexicographicallyPrecedes(other.path)
    }

    /// A hashable identity key.
    public var identity: JNodeIdentity { JNodeIdentity(tree: tree, path: path) }
}

public struct JNodeIdentity: Hashable {
    public let tree: Int
    public let path: [Int]
}

/// Is ITEM a map or an array: an item that has j-children as a jvalue, and
/// the item spec:fn-40#func-jtree “fn:jtree” says a path wraps implicitly.
public func isJTreeContainer(_ item: Item) -> Bool {
    switch item {
    case .map, .array: return true
    default: return false
    }
}

private final class OrdinalCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }
}
