import Foundation
import XDM

/// fn:id, fn:element-with-id and fn:idref — F&O 3.1 §14.5.2, §14.5.3,
/// §14.5.4 — over the loaders' dm:is-id and dm:is-idrefs (`XDMNode.isID`,
/// `isIDREFS`). THE ONE OWNER of "which element has this ID", which
/// document()'s shorthand pointers (`FragmentIdentifier`) ask too.
public enum IDLookup {

    /// The target document: "the document containing $node, or the document
    /// containing the context item (.) if the second argument is omitted".
    /// "A dynamic error is raised [err:FODC0001] if $node, or the context
    /// item if the second argument is absent, is a node in a tree whose root
    /// is not a document node"; with no $node, XPDY0002 for an absent
    /// context item and XPTY0004 for one that is not a node.
    static func targetDocument(_ args: [XDMSequence], _ env: XPathEnvironment,
                               _ function: String) throws -> any XDMNode {
        let node: any XDMNode
        if args.count > 1 {
            guard args[1].count == 1, case .node(let given) = args[1][0] else {
                throw XDMError(.XPTY0004, "fn:\(function): the second argument must be one node")
            }
            node = given
        } else {
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "fn:\(function): the context item is absent")
            }
            guard case .node(let context) = item else {
                throw XDMError(.XPTY0004, "fn:\(function): the context item is not a node")
            }
            node = context
        }
        let root = node.root
        guard root.nodeKind == .document else {
            throw XDMError(.FODC0001, "fn:\(function): the node is in a tree whose root is not a document node")
        }
        return root
    }

    /// fn:id's and fn:element-with-id's candidate IDREFs: "for $s in $arg
    /// return fn:tokenize(fn:normalize-space($s), ' ')[. castable as
    /// xs:IDREF]".
    static func candidateIDREFs(_ arg: XDMSequence) -> Set<String> {
        var out: Set<String> = []
        for item in arg {
            for token in item.stringValue.split(whereSeparator: \.isWhitespace)
            where FragmentIdentifier.isNCName(String(token)) {
                out.insert(String(token))
            }
        }
        return out
    }

    /// Every element of ROOT's tree whose ID is one of IDS, in document
    /// order, the first only for an ID that repeats. An element has an ID
    /// through an attribute with dm:is-id; through ITSELF (fn:id) or through
    /// a CHILD element (fn:element-with-id) when an element has dm:is-id,
    /// which only a schema can give it — §14.5.3's whole difference.
    public static func elements(withIDs ids: Set<String>, in root: any XDMNode,
                                elementIDOwnedByParent: Bool = false) -> [any XDMNode] {
        guard !ids.isEmpty else { return [] }
        var found: [String: any XDMNode] = [:]
        func claim(_ value: String, _ element: any XDMNode) {
            let id = FragmentIdentifier.trimmedID(value)
            if ids.contains(id), found[id] == nil { found[id] = element }
        }
        var stack: [any XDMNode] = [root]
        while let node = stack.popLast() {
            if node.nodeKind == .element {
                for attribute in node.attributes where attribute.isID {
                    claim(attribute.stringValue, node)
                }
                if node.isID {
                    if elementIDOwnedByParent {
                        if let parent = node.parent, parent.nodeKind == .element {
                            claim(node.stringValue, parent)
                        }
                    } else {
                        claim(node.stringValue, node)
                    }
                }
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return Array(found.values).inDocumentOrder()
    }

    /// fn:idref: every attribute (or element) with dm:is-idrefs whose
    /// tokens hold one of the candidate IDs ("$arg[. castable as
    /// xs:NCName]"), in document order.
    static func referencing(_ arg: XDMSequence, in root: any XDMNode) -> [any XDMNode] {
        let ids = Set(arg.map { FragmentIdentifier.trimmedID($0.stringValue) }
            .filter(FragmentIdentifier.isNCName))
        guard !ids.isEmpty else { return [] }
        var out: [any XDMNode] = []
        func check(_ node: any XDMNode) {
            if node.isIDREFS,
               node.stringValue.split(whereSeparator: \.isWhitespace).contains(where: { ids.contains(String($0)) }) {
                out.append(node)
            }
        }
        var stack: [any XDMNode] = [root]
        while let node = stack.popLast() {
            if node.nodeKind == .element {
                check(node)
                node.attributes.forEach(check)
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return out
    }
}
