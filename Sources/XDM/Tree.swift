import Foundation

/// A concrete tree — the first backend behind `XDMNode`.
///
/// The CL engine runs one evaluator over several backends (FXML DOM,
/// cxml-stp, s-xml, the OOXML CLOS graph) through its navigator
/// protocol. This is the Swift side's first, and its job is partly to
/// find out what the protocol actually needs: an abstraction with one
/// implementation is a guess.
///
/// Reference type, because XDM node identity IS identity — `is`, `<<`
/// and `>>` ask which node you are holding, not what it contains.
/// Parent links are `weak`: children are owned by their parent, and
/// the whole tree is kept alive by its root, so a document that goes
/// out of scope takes its nodes with it.
/// Namespace URIs the specifications fix.
public enum Namespaces {
    /// Bound to `xml` implicitly on every element, never declared and
    /// never undeclarable (XML Names §3). Six older sites still spell
    /// this literal out; they were left alone rather than swept.
    public static let xml = "http://www.w3.org/XML/1998/namespace"
    /// The standard error namespace, bound to `err` (F&O 3.1 §1.1):
    /// every error code the specifications define is in it.
    public static let errors = "http://www.w3.org/2005/xqt-errors"
}

public final class TreeNode: XDMNode {
    public let nodeKind: NodeKind
    public let nodeName: QName?

    /// Character content for text / comment / processing-instruction.
    /// Empty for element and document, whose string value is the
    /// concatenation of their descendants' text.
    public let characterContent: String

    public private(set) weak var parentNode: TreeNode?
    public private(set) var childNodes: [TreeNode] = []
    public private(set) var attributeNodes: [TreeNode] = []

    /// Assigned in one preorder pass when the tree is sealed.
    public internal(set) var documentPosition: Int = 0

    /// Namespace declarations made ON THIS ELEMENT, prefix → URI.
    ///
    /// Kept because they are not recoverable from anything else. A
    /// parsed element knows its own name's URI, but not what OTHER
    /// prefixes were in scope where it was written — and for a
    /// stylesheet that is exactly what an XPath expression inside it
    /// needs, since a name test's prefix resolves against the static
    /// context of the element it appears on.
    ///
    /// The loader used to track these while parsing and drop them at
    /// the end, which left every prefixed name test in a stylesheet
    /// unresolvable: 46 refusals in the W3C survey, all XPST0081, all
    /// for prefixes the stylesheet declared perfectly well.
    public var namespaceDeclarations: [String: String] = [:]

    /// See `XDMNode.childrenInheritNamespaces`.
    public var childrenInheritNamespaces = true

    /// The tree's namespace-node store (see `XDMNode.namespaceNodeStore`),
    /// made on the ROOT the first time any element in the tree is asked,
    /// so one tree has one store. The rule and the nodes are
    /// `NamespaceAxis`'s; this is only where they are kept.
    private var ownNamespaceNodeStore: NamespaceNodeStore?

    public var namespaceNodeStore: NamespaceNodeStore? {
        var top = self
        while let up = top.parentNode { top = up }
        if let store = top.ownNamespaceNodeStore { return store }
        let store = NamespaceNodeStore()
        top.ownNamespaceNodeStore = store
        return store
    }

    /// Prefix → URI in scope at this node, nearest declaration first.
    /// Where this DOCUMENT came from, when it came from somewhere.
    ///
    /// Set only by `load(contentsOf:)` — a document parsed from a
    /// string has no URI, and inventing one would make `fn:base-uri`
    /// answer confidently about a location that does not exist.
    /// `fn:base-uri` falls back to this after xml:base.
    public var documentURI: String?

    /// A document's base URI when it is not its document URI: fn:parse-xml,
    /// parse-xml-fragment and json-to-xml take "the static base URI of the
    /// function call" and have no document URI (F&O 3.1 §14.7.1, §17.5.3;
    /// plan-0026 S4). `fn:base-uri` reads it before `documentURI`.
    public var baseURI: String?

    /// An attribute a DTD declares with type ID (XML 1.0 §3.3.1), set by
    /// the loader. `isID` adds xml:id, which needs no declaration.
    public var isDeclaredID = false

    public var isID: Bool { isDeclaredID || isXMLID }

    /// An attribute a DTD declares with type IDREF or IDREFS, set by the
    /// loader: dm:is-idrefs (XDM 3.1 §5.6).
    public var isDeclaredIDREFS = false

    public var isIDREFS: Bool { isDeclaredIDREFS }

    public var inScopeNamespaces: [String: String] {
        var bindings: [String: String] = [:]
        var node: TreeNode? = self
        while let current = node {
            for (prefix, uri) in current.namespaceDeclarations where bindings[prefix] == nil {
                bindings[prefix] = uri
            }
            if let parent = current.parentNode, !parent.childrenInheritNamespaces { break }
            node = current.parentNode
        }
        return bindings
    }

    public init(kind: NodeKind, name: QName? = nil, content: String = "") {
        self.nodeKind = kind
        self.nodeName = name
        self.characterContent = content
    }

    // MARK: - XDMNode

    public var parent: (any XDMNode)? { parentNode }
    public var children: [any XDMNode] { childNodes }
    public var attributes: [any XDMNode] { attributeNodes }

    public var stringValue: String {
        switch nodeKind {
        case .element, .document:
            // The concatenation of descendant TEXT NODES, in document
            // order (XDM §5.3). Not "children's string values": a
            // comment's string value is its text, but a comment inside
            // an element contributes NOTHING to the element's — the
            // map-and-join version leaked comment and PI content into
            // string(), and 3,382 differential cases never noticed
            // because none of them put a comment somewhere stringable.
            // Attributes contribute nothing either — not children.
            //
            // Into one buffer, not map-joined: the old version built a
            // String per descendant subtree per level, and this getter
            // was hot in a profile of a 3MB document.
            var out = ""
            appendTextDescendants(into: &out)
            return out
        case .text, .comment, .processingInstruction, .attribute, .namespace:
            return characterContent
        }
    }

    /// Element children with exactly this name, appended as
    /// existentials only ON MATCH.
    ///
    /// Lives HERE, not in the evaluator, because same-module access to
    /// `childNodes` and `nodeName` is direct where cross-module access
    /// goes through resilient accessors that copy — and this is the
    /// innermost loop of every `child::name` step. The evaluator's
    /// general path boxes all children first and filters second.
    public func appendMatchingChildren(namespaceURI: String, localName: String,
                                       into out: inout [any XDMNode]) {
        for child in childNodes where child.nodeKind == .element {
            if let name = child.nodeName, name.localName == localName,
               name.namespaceURI == namespaceURI {
                out.append(child)
            }
        }
    }

    /// The POSITIONth element child with this name, or nil — the
    /// no-allocation form of `appendMatchingChildren` for a step whose
    /// first predicate is a literal position.
    ///
    /// `../w:p[4646]` used to collect 4,647 boxed matches so an index
    /// could pick one; inside a per-paragraph test that was ~86M boxes
    /// per document. This walks, counts, and boxes nothing at all —
    /// the caller boxes the single survivor.
    ///
    /// The technique: spec:doc-swift-evaluation#position-is-an-index (implements) “A position is a place to stop”.
    public func nthMatchingChild(namespaceURI: String, localName: String,
                                 position: Int) -> TreeNode? {
        guard position >= 1 else { return nil }
        var remaining = position
        for child in childNodes where child.nodeKind == .element {
            if let name = child.nodeName, name.localName == localName,
               name.namespaceURI == namespaceURI {
                remaining -= 1
                if remaining == 0 { return child }
            }
        }
        return nil
    }

    private func appendTextDescendants(into out: inout String) {
        for child in childNodes {
            switch child.nodeKind {
            case .text: out += child.characterContent
            case .element: child.appendTextDescendants(into: &out)
            default: break
            }
        }
    }

    // MARK: - Construction

    @discardableResult
    public func appendChild(_ node: TreeNode) -> TreeNode {
        precondition(node.nodeKind != .attribute,
                     "attributes are added with addAttribute, not appendChild — "
                     + "they are not children in the data model")
        node.parentNode = self
        childNodes.append(node)
        return node
    }

    /// Append TEXT as character content: merged into the last child when
    /// that is a text node, else a new text child. A constructed tree's
    /// adjacent text nodes are one node (XSLT 3.0 §5.7.1: "Adjacent text
    /// nodes in the sequence are merged into a single text node"); three
    /// xsl:value-of in a row made three, and `out/text() = 'abc'` was
    /// false (QT3 fn-transform-54; plan-0028 S2). Empty text adds nothing.
    ///
    /// DISABLEOUTPUTESCAPING marks the text (XSLT 3.0 §26.2); text merges
    /// only with text marked the same, so the mark survives exactly where
    /// it was set.
    public func appendText(_ text: String, disableOutputEscaping: Bool = false) {
        guard !text.isEmpty else { return }
        if let last = childNodes.last, last.nodeKind == .text,
           last.disableOutputEscaping == disableOutputEscaping {
            let merged = TreeNode(kind: .text, content: last.characterContent + text)
            merged.disableOutputEscaping = disableOutputEscaping
            merged.parentNode = self
            childNodes[childNodes.count - 1] = merged
        } else {
            let node = TreeNode(kind: .text, content: text)
            node.disableOutputEscaping = disableOutputEscaping
            appendChild(node)
        }
    }

    /// A text node written with disable-output-escaping (XSLT 3.0 §26.2):
    /// the serializer writes its characters as they are. Not part of the
    /// data model — its string value is unchanged — and so not seen by
    /// any comparison.
    public var disableOutputEscaping = false

    /// A document's unparsed entities (XML 1.0 §4.2.2; XDM 3.1 §6.1.1
    /// dm:unparsed-entity-system-id / -public-id), name → identifiers as
    /// declared; the system identifier resolves against the document's
    /// base URI when asked for.
    public var unparsedEntities: [String: (systemID: String, publicID: String?)] = [:]

    /// The base URI a CONSTRUCTED element starts from: the static base of
    /// the stylesheet element that built it (XSLT 3.0 §11.1.2, §5.1), its
    /// own xml:base resolved on top as for any element. nil for a node
    /// that takes its base from its parent and document (plan-0028 S3).
    public var constructedBaseURI: String?

    /// Replace the children wholesale — `xsl:strip-space` removing
    /// whitespace-only text.
    ///
    /// The removed nodes keep their `parentNode` pointing here until
    /// they are freed, which is harmless: nothing can reach them
    /// except code that already held one, and clearing the pointer
    /// would make a caller's `parent` walk fail instead of merely
    /// describing a tree they are no longer part of.
    public func replaceChildren(_ children: [TreeNode]) {
        childNodes = children
        for child in children { child.parentNode = self }
    }


    @discardableResult
    public func addAttribute(_ node: TreeNode) -> TreeNode {
        precondition(node.nodeKind == .attribute)
        node.parentNode = self
        // REPLACES one of the same name. An element with two
        // attributes of one name is not a tree the data model has and
        // not XML that parses back; `use-attribute-sets` plus an
        // explicit attribute produced exactly that until this replaced
        // rather than appended.
        if let existing = attributeNodes.firstIndex(where: { $0.nodeName == node.nodeName }) {
            attributeNodes[existing] = node
        } else {
            attributeNodes.append(node)
        }
        return node
    }

    /// Replace the attribute at INDEX with NODE, in its place: namespace
    /// fixup renaming an attribute whose prefix the element binds otherwise
    /// (fn:update, cl plan-0355), which `addAttribute' — replacing by name —
    /// cannot express.
    public func replaceAttribute(at index: Int, with node: TreeNode) {
        precondition(node.nodeKind == .attribute)
        node.parentNode = self
        attributeNodes[index] = node
    }

    /// A deep copy of NODE as the root of a new tree (the copy fn:copy-of
    /// makes, XSLT 3.0 §18.3, and xsl:copy-of's): its kind, name,
    /// attributes, character content and every descendant. The copy has
    /// no parent, so an element copy declares every namespace that was IN
    /// SCOPE where the original stood — `NamespaceCopy`, from any backend.
    ///
    /// SEALED (document order assigned) unless the caller is about to
    /// edit the copy and seal it itself, as whitespace stripping does, or
    /// appends it into a tree that is sealed as a whole.
    ///
    /// PRESERVINGNAMESPACES is copy-namespaces (see `NamespaceCopy`).
    public static func deepCopy(of node: any XDMNode, sealed: Bool = true,
                                preservingNamespaces: Bool = true) -> TreeNode {
        func copy(_ original: any XDMNode, inherited: [String: String]) -> TreeNode {
            let copied = TreeNode(kind: original.nodeKind, name: original.nodeName,
                                  content: original.nodeKind == .element
                                      || original.nodeKind == .document
                                      ? "" : original.stringValue)
            if let text = original as? TreeNode, text.disableOutputEscaping {
                copied.disableOutputEscaping = true
            }
            if let document = original as? TreeNode, document.nodeKind == .document {
                copied.unparsedEntities = document.unparsedEntities
            }
            var scope = inherited
            if original.nodeKind == .element {
                let namespaces = NamespaceCopy.declarations(
                    of: original, inheriting: inherited, preserving: preservingNamespaces)
                scope = NamespaceCopy.inheritedByChildren(of: original, scope: namespaces.scope)
                copied.childrenInheritNamespaces = original.childrenInheritNamespaces
                for (prefix, uri) in namespaces.declare {
                    copied.namespaceDeclarations[prefix] = uri
                }
            }
            for attribute in original.attributes {
                copied.addAttribute(TreeNode(kind: .attribute, name: attribute.nodeName,
                                             content: attribute.stringValue))
            }
            for child in original.children {
                copied.appendChild(copy(child, inherited: scope))
            }
            return copied
        }
        let root = copy(node, inherited: [:])
        if sealed { root.sealDocumentOrder() }
        return root
    }

    /// Assign document positions across the whole tree.
    ///
    /// Attributes are numbered immediately after their element and
    /// before its children, which is the conventional reading of "the
    /// attribute axis is in no particular order but attributes come
    /// after their element" — enough for a total order, and stable.
    public func sealDocumentOrder() {
        // Each sealed tree takes its own range, so positions compare
        // ACROSS trees too, in the order the trees were sealed: XPath
        // 3.1 §2.4.1 makes the order of nodes in distinct trees
        // implementation-dependent but stable, and `<<` between two
        // documents had answered false both ways (QT3 nodeexpression31/
        // 47; plan-0026 S4). 2^40 positions to a tree.
        var counter = Self.nextTreeRange()
        func walk(_ node: TreeNode) {
            node.documentPosition = counter
            counter += 1
            for attribute in node.attributeNodes {
                attribute.documentPosition = counter
                counter += 1
            }
            for child in node.childNodes { walk(child) }
        }
        walk(self)
    }
}

extension TreeNode {
    private static let treeRanges = NSLock()
    nonisolated(unsafe) private static var treesSealed = 0

    /// The first position of every tree sealed from now on: a node whose
    /// `documentPosition` is at least this was sealed after it was read
    /// (`NodeArena.keepRoots`, plan-0364).
    public static var sealMark: Int {
        treeRanges.lock(); defer { treeRanges.unlock() }
        return (treesSealed + 1) << 40
    }

    /// The first position of the next sealed tree's range.
    static func nextTreeRange() -> Int {
        treeRanges.lock(); defer { treeRanges.unlock() }
        treesSealed += 1
        return treesSealed << 40
    }
}

// MARK: - Ergonomic construction

extension TreeNode {

    public static func document(_ children: TreeNode...) -> TreeNode {
        let node = TreeNode(kind: .document)
        for child in children { node.appendChild(child) }
        node.sealDocumentOrder()
        return node
    }

    public static func element(_ name: String,
                               namespaceURI: String = "",
                               attributes: [String: String] = [:],
                               _ children: TreeNode...) -> TreeNode {
        element(name, namespaceURI: namespaceURI,
                attributes: attributes, children: children)
    }

    public static func element(_ name: String,
                               namespaceURI: String = "",
                               attributes: [String: String] = [:],
                               children: [TreeNode]) -> TreeNode {
        let node = TreeNode(kind: .element,
                            name: QName(namespaceURI: namespaceURI, localName: name))
        // Sorted so construction is deterministic — a dictionary's
        // order is not, and document position must not depend on it.
        for key in attributes.keys.sorted() {
            node.addAttribute(TreeNode(kind: .attribute,
                                       name: QName(localName: key),
                                       content: attributes[key]!))
        }
        for child in children { node.appendChild(child) }
        return node
    }

    public static func text(_ content: String) -> TreeNode {
        TreeNode(kind: .text, content: content)
    }

    public static func comment(_ content: String) -> TreeNode {
        TreeNode(kind: .comment, content: content)
    }
}
