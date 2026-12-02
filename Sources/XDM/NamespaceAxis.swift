import Foundation

/// The namespace axis and the in-scope namespaces it is built from —
/// XPath 3.1 §3.3.2.1 and XDM 3.1 §6.4 — for EVERY node representation.
///
/// The one owner. Until this existed only a `TreeNode` built namespace
/// nodes, so `namespace::*` on a scaffold or piece node was silently
/// empty: the same shape of gap as the tree and pieces sinks once
/// differing (each backend answered for itself, and one answered
/// nothing). Now a backend supplies only what it alone knows —
/// `inScopeNamespaces`, its declarations walked upward — and an
/// identity store; WHICH namespace nodes an element has, in what order,
/// and which node object each one is, are decided here.
///
/// The rule (XDM 3.1 §6.4.1, §6.4.2):
///   - Only an element has namespace nodes; the axis is empty on any
///     other kind (XPath 3.1 §3.3.2.1: "If the context node is not an
///     element node, the namespace axis is empty").
///   - One per in-scope binding, nearest declaration winning.
///   - `xml` is always in scope, never declared (XML Names §3).
///   - A binding to the zero-length URI is an UNDECLARATION, not a
///     binding: `xmlns=""` (Namespaces 1.0) and `xmlns:p=""`
///     (Namespaces 1.1) leave no node for that prefix.
///   - Order is implementation-dependent but stable (XDM §2.4): ordered
///     by prefix, which is what the CL oracle answers ("", a, b, xml).
///     THE ORDER IS THIS SEAM — `ordered(_:)` — and nothing else sorts.
public enum NamespaceAxis {

    /// Prefix → URI for every namespace node ELEMENT has, `xml`
    /// included, undeclarations removed. Empty for a non-element.
    /// What fn:in-scope-prefixes and fn:namespace-uri-for-prefix read,
    /// so the functions and the axis cannot disagree.
    public static func bindings(of element: any XDMNode) -> [String: String] {
        guard element.nodeKind == .element else { return [:] }
        var bindings = element.inScopeNamespaces.filter { !$0.value.isEmpty }
        bindings["xml"] = Namespaces.xml
        return bindings
    }

    /// A PARENTLESS namespace node (XDM §6.4.2: its parent may be
    /// absent) — what `xsl:namespace` constructs when no element is
    /// being built to receive it, as in a variable with an `as`. Fresh
    /// on every call: a constructed node is a new identity.
    public static func parentless(prefix: String, uri: String) -> any XDMNode {
        NamespaceNode(prefix: prefix, uri: uri)
    }

    /// ELEMENT's namespace nodes, in the axis's (stable) order.
    ///
    /// The SAME node objects on every call while the bindings are
    /// unchanged, because namespace nodes have identity (XDM §2.4):
    /// `namespace::a is namespace::a` is true and
    /// `count(namespace::a | namespace::a)` is one. A backend that
    /// offers no store gets fresh nodes per call — correct names and
    /// values, unstable identity — and says so by returning nil.
    public static func nodes(of element: any XDMNode) -> [any XDMNode] {
        guard element.nodeKind == .element else { return [] }
        let current = bindings(of: element)
        func make() -> [NamespaceNode] {
            ordered(current).map { NamespaceNode(prefix: $0.key, uri: $0.value, element: element) }
        }
        guard let store = element.namespaceNodeStore else { return make() }
        return store.nodes(for: element, bindings: current, make: make)
    }

    /// The order of an element's namespace nodes: by prefix.
    static func ordered(_ bindings: [String: String]) -> [(key: String, value: String)] {
        bindings.sorted { $0.key < $1.key }
    }
}

/// A namespace node an element has — the axis's node, for any backend.
///
/// Name = the prefix (in no namespace; "" for the default namespace),
/// string value = the URI, parent = the element, which does not list it
/// among its children or attributes (XDM §6.4.3). The parent link is
/// WEAK, as a `TreeNode`'s is: the element (through its document's
/// store) owns its namespace nodes, not the other way round.
public final class NamespaceNode: XDMNode {
    public let prefix: String
    public let uri: String
    public private(set) weak var element: (any XDMNode)?

    init(prefix: String, uri: String, element: any XDMNode) {
        self.prefix = prefix
        self.uri = uri
        self.element = element
    }

    /// Parentless: `NamespaceAxis.parentless(prefix:uri:)` is the door.
    init(prefix: String, uri: String) {
        self.prefix = prefix
        self.uri = uri
    }

    public var nodeKind: NodeKind { .namespace }
    public var nodeName: QName? { QName(localName: prefix) }
    public var typeAnnotation: QName? { nil }
    public var stringValue: String { uri }
    public var parent: (any XDMNode)? { element }
    public var children: [any XDMNode] { [] }
    public var attributes: [any XDMNode] { [] }
    public var inScopeNamespaces: [String: String] { [:] }

    /// The element's own position, read live (a piece document's order
    /// moves under edits). A namespace node sits after its element and
    /// before its children; the element's position is the honest answer
    /// available, and the axis orders its nodes by prefix, not by this.
    public var documentPosition: Int { element?.documentPosition ?? 0 }
}

/// Where a document keeps its elements' namespace nodes, so each one
/// keeps its identity — one per document (or per tree, for `TreeNode`).
///
/// LOCKED, because a sealed scaffold promises concurrent readers and
/// this is a write on a read path: the axis is rare enough that one
/// lock per document costs nothing measurable, where one store per
/// element wrapper would cost an allocation per record.
///
/// An entry is reused only while it is still about the same element
/// (its nodes' weak parent is that element — an identifier can be
/// reused after a wrapper dies) with the same bindings (a piece
/// document's declarations change under edits).
public final class NamespaceNodeStore {
    private let lock = NSLock()
    private var built: [ObjectIdentifier: (bindings: [String: String], nodes: [NamespaceNode])] = [:]

    public init() {}

    func nodes(for element: any XDMNode, bindings: [String: String],
               make: () -> [NamespaceNode]) -> [any XDMNode] {
        lock.lock(); defer { lock.unlock() }
        let key = ObjectIdentifier(element)
        if let entry = built[key], entry.bindings == bindings,
           let first = entry.nodes.first, first.element === element {
            return entry.nodes
        }
        let nodes = make()
        built[key] = (bindings, nodes)
        return nodes
    }
}
