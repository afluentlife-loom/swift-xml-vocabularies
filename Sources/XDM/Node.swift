/// The seven node kinds of the XDM.
public enum NodeKind: Sendable, Hashable {
    case document
    case element
    case attribute
    case text
    case comment
    case processingInstruction
    case namespace
}

/// A node in a tree, abstracted over the concrete tree implementation.
///
/// This is the Swift form of the CL engine's *navigator protocol* —
/// the abstraction that lets one evaluator run over several backends
/// (FXML DOM, cxml-stp, s-xml, the OOXML CLOS graph). xrust reaches
/// the same shape from Rust with its generic `Node` trait, which is
/// mild evidence that the abstraction is forced by the problem rather
/// than by any one language.
///
/// `AnyObject` is load-bearing, not incidental: XDM node identity is
/// *identity*, not value equality — `is`, `<<` and `>>` compare nodes
/// by which node they are. Constraining to a class binds that to
/// reference identity, so the model's rule is the language's rule.
///
/// The technique: spec:doc-swift-document-tree#one-navigator (implements) “One evaluator over every kind of tree”.
public protocol XDMNode: AnyObject {
    var nodeKind: NodeKind { get }

    /// Nil for kinds that have no name (text, comment, document).
    var nodeName: QName? { get }

    /// The XDM type annotation (schema-aware slice 1). Defaulted to
    /// the unvalidated kinds' answers (`xs:untyped` for elements,
    /// `xs:untypedAtomic` for attributes and text, nil elsewhere);
    /// backends that carry a type column override. A REQUIREMENT
    /// rather than only an extension so the override is reached
    /// through `any XDMNode` — an extension-only property would
    /// statically dispatch to the default and silently ignore every
    /// annotation ever written.
    var typeAnnotation: QName? { get }

    var stringValue: String { get }

    var parent: (any XDMNode)? { get }
    var children: [any XDMNode] { get }

    /// Attributes are NOT children — they are reached only by the
    /// attribute axis, and they have a parent that does not list them.
    /// The asymmetry is the data model's, not an implementation quirk.
    var attributes: [any XDMNode] { get }

    /// Position in document order, total within one tree.
    ///
    /// A declared requirement on backends rather than something the
    /// evaluator derives, because deriving it costs a tree walk per
    /// comparison and document order is consulted constantly — every
    /// path step sorts by it, and `<<` / `>>` are defined in terms of
    /// it. A backend that cannot supply it cheaply will be slow in a
    /// way no amount of evaluator cleverness fixes.
    ///
    /// Comparisons BETWEEN trees are not meaningful here; the spec
    /// makes cross-tree ordering implementation-defined but stable,
    /// which a later backend can supply by seeding per-tree ranges.
    var documentPosition: Int { get }

    /// Prefix → namespace URI for every binding in scope at this node
    /// (its namespace nodes, for an element), nearest declaration first.
    ///
    /// A REQUIREMENT, not something each consumer recovers by casting to
    /// the one backend it knows. Every backend already answered it, but
    /// only as a member of its own class, so code holding `any XDMNode`
    /// wrote `if let tree = node as? TreeNode` — and silently copied no
    /// namespaces at all from a scaffold or piece node. That is how the
    /// two source loaders came to give different transform output.
    var inScopeNamespaces: [String: String] { get }

    /// False when this element's CHILDREN do not inherit its namespaces:
    /// XSLT 3.0 `inherit-namespaces="no"` on xsl:copy, xsl:element or a
    /// literal result element (XSLT 3.0 §11.9.1, XSLT 3.0 §11.2, XSLT 3.0 §11.1.2: "the new element
    /// ... is not inherited by its children"). Every backend's
    /// `inScopeNamespaces` stops its upward walk at such a parent.
    ///
    /// A requirement with a default (true, below) so it dispatches
    /// through `any XDMNode` — the backends that BUILD trees (`TreeNode`,
    /// `PieceNode`) answer it; a parsed tree's elements always inherit.
    var childrenInheritNamespaces: Bool { get }

    /// Where this node's document keeps its elements' namespace nodes,
    /// so `NamespaceAxis` hands out the same node each time (namespace
    /// nodes have identity). Storage only: which nodes an element has is
    /// decided by `NamespaceAxis`, never by a backend.
    ///
    /// A requirement with a default (nil, below) for the same reason as
    /// the two above. Nil means fresh nodes per step: right names and
    /// values, unstable identity.
    var namespaceNodeStore: NamespaceNodeStore? { get }

    /// XDM 3.1 §5.5 dm:is-id — true for an attribute that is an ID: an
    /// `xml:id` (xml:id Recommendation §4: "the attribute is an ID"), or
    /// one a DTD declares with type ID (XML 1.0 §3.3.1). A requirement
    /// with a default (xml:id only, below) so it dispatches through `any
    /// XDMNode`; a backend whose loader read the DTD answers for both.
    var isID: Bool { get }

    /// XDM 3.1 §5.6 dm:is-idrefs — true for an attribute of type IDREF or
    /// IDREFS. A requirement with a default (false, below): without a DTD or
    /// a schema nothing has the property.
    var isIDREFS: Bool { get }
}

extension XDMNode {
    public var childrenInheritNamespaces: Bool { true }
    public var namespaceNodeStore: NamespaceNodeStore? { nil }
    public var isID: Bool { isXMLID }
    public var isIDREFS: Bool { false }

    /// An `xml:id` attribute — always an ID, whatever the DTD says.
    public var isXMLID: Bool {
        nodeKind == .attribute && nodeName?.namespaceURI == Namespaces.xml
            && nodeName?.localName == "id"
    }
}

/// What a COPY of an element declares — XSLT 3.0 §11.9.1 (xsl:copy) and
/// §11.9.2 (xsl:copy-of), copy-namespaces="yes": "the namespace nodes of
/// the [copied] element are copied", so the copy has the original's
/// in-scope namespaces, used or not; fn:copy-of (XSLT 3.0 §18.3) the same.
///
/// The one place that rule is decided. Every copy — the tree deep copy,
/// xsl:copy, the shallow-copy mode rule, the piece builder's copy and its
/// scaffold blit — asks here, so no copy can carry a different set from
/// another. Before this there were five, two of which carried nothing
/// (and two more that DELIBERATELY carried nothing, to match them).
public enum NamespaceCopy {
    /// The declarations a copy of ELEMENT carries when placed where
    /// INHERITED is already in scope (empty for the root of a copy; the
    /// parent copy's scope for an element inside one), sorted by prefix,
    /// `xml` never declared; and the element's full scope, for the
    /// children of the copy to inherit.
    ///
    /// PRESERVING is the instruction's copy-namespaces: "yes", the
    /// default, carries every namespace node; "no" carries only what the
    /// element's own name and its attributes' names use — namespace
    /// fixup, nothing more — and the copy's children inherit that, not
    /// the original's scope. Until this was a parameter, copy-namespaces
    /// was not read at all: copy-of carried nothing, which happened to
    /// be "no", and once it carried everything (as "yes" must),
    /// si-copy-of-020 and -026 broke their own assertion.
    public static func declarations(of element: any XDMNode,
                                    inheriting inherited: [String: String] = [:],
                                    preserving: Bool = true)
        -> (declare: [(prefix: String, uri: String)], scope: [String: String]) {
        let scope = preserving
            ? element.inScopeNamespaces
            : used(by: element, inheriting: inherited)
        let declare = scope
            .filter { $0.key != "xml" && inherited[$0.key] != $0.value }
            .sorted { $0.key < $1.key }
            .map { (prefix: $0.key, uri: $0.value) }
        return (declare, scope)
    }

    /// What the copied CHILDREN of ELEMENT inherit, given SCOPE (the
    /// copy's own, from `declarations`): SCOPE — unless the original's
    /// children did not inherit its namespaces, and then nothing, so each
    /// child copy declares its whole scope as the original child had it.
    /// The copy of ELEMENT is marked the same way by its builder, so a
    /// copy has the original's namespace nodes at every level.
    public static func inheritedByChildren(of element: any XDMNode,
                                           scope: [String: String]) -> [String: String] {
        element.childrenInheritNamespaces ? scope : [:]
    }

    /// INHERITED plus the bindings ELEMENT's name and attribute names
    /// need. An unprefixed element in no namespace under an inherited
    /// default namespace needs the default UNDECLARED, or the copy would
    /// change its name.
    private static func used(by element: any XDMNode,
                             inheriting inherited: [String: String]) -> [String: String] {
        var scope = inherited
        if let name = element.nodeName {
            if !name.namespaceURI.isEmpty || !name.prefix.isEmpty {
                scope[name.prefix] = name.namespaceURI
            } else if let inheritedDefault = inherited[""], !inheritedDefault.isEmpty {
                scope[""] = ""
            }
        }
        for attribute in element.attributes {
            if let name = attribute.nodeName, !name.prefix.isEmpty {
                scope[name.prefix] = name.namespaceURI
            }
        }
        return scope
    }
}

extension XDMNode {
    /// The root of this node's tree.
    public var root: any XDMNode {
        var node: any XDMNode = self
        while let up = node.parent { node = up }
        return node
    }

    /// Identity as the data model means it: which node this IS.
    public func isSameNode(as other: any XDMNode) -> Bool {
        ObjectIdentifier(self) == ObjectIdentifier(other)
    }
}
