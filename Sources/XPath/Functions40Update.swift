import Foundation
import XDM

/// F&O 4.0 fn:update (spec:fn-40#func-update, the draft of 11 November 2026;
/// cl plan-0355, decision 580), ported from the CL engine's FN:|update|
/// (src/fn/fn40-update.lisp): "Returns a copy of a tree in which selected
/// nodes have been changed, renamed, replaced, or deleted, or in which nodes
/// have been inserted next to them." The origin node is $value if it is a
/// node, else fn:jtree($value); the selected nodes are ONE call of $select on
/// it; every node of the origin tree is PROCESSED, its attributes and
/// children first, giving a node C with no parent, and a selected node's
/// place is taken by what the actions make of C. #2 is #3 with the default
/// `{ 'replace': () }', which deletes the selected nodes.
///
/// TWO HALVES, one per node model, as the engine's. XNodes are rebuilt as
/// TreeNodes: a node with no selected node at or below it is copied whole,
/// one with a selected descendant constructed afresh, and only a SELECTED
/// node is built as a parentless C. JNodes are rebuilt as VALUES: a
/// processed JNode is the (key, value) pairs it contributes to its parent,
/// and a parent's jvalue is rebuilt from its children's pairs.
extension Functions40 {
    static let updateRows: [Row] = fn("update", 2...3) { args, _ in
        var update = try Update(actions: args.count == 3 ? args[2] : nil)
        return try update.run(value: args[0], select: args[1])
    }
}

/// One call of fn:update: its actions, and the selection it makes.
struct Update {
    /// The actions, (name, value), each name an action the $actions type
    /// enumerates.
    let actions: [(String, XDMSequence)]
    private var selected = Set<GNode.Key>()
    private var above = Set<GNode.Key>()

    static func refuse(_ code: String, _ message: String) -> XDMError {
        XDMError(ErrorCode(code), "fn:update: \(message)")
    }

    /// %UPDATE-ACTIONS: $actions as (name, value) pairs, or the default `{
    /// 'replace': () }'. "A dynamic error is raised [err:FOUP0004] …
    /// $actions contains replace together with value or rename", whatever
    /// $select returns, so it is asked before any node is selected.
    init(actions supplied: XDMSequence?) throws {
        guard let supplied else {
            actions = [("replace", [])]
            return
        }
        guard supplied.count == 1, case .map(let m) = supplied[0] else {
            throw XDMError(.XPTY0004, "fn:update: $actions is map(enum('value', 'rename', 'replace', 'before', 'after'), item()*), got \(supplied.count) items")
        }
        var pairs: [(String, XDMSequence)] = []
        for (key, value) in m.entries {
            let name: String?
            switch key.value.primitive {
            case .string(let s), .untypedAtomic(let s): name = s
            default: name = nil
            }
            guard let name, ["value", "rename", "replace", "before", "after"].contains(name) else {
                throw XDMError(.XPTY0004, "fn:update: the key \(key.value.lexicalForm) of $actions is not one of 'value', 'rename', 'replace', 'before', 'after'")
            }
            pairs.append((name, value))
        }
        let names = Set(pairs.map(\.0))
        if names.contains("replace"), names.contains("value") || names.contains("rename") {
            throw Self.refuse("FOUP0004", "$actions contains replace together with \(names.contains("value") ? "value" : "rename")")
        }
        actions = pairs
    }

    /// FN:|update|: "The origin node is $value if it is a node, and the
    /// result of calling fn:jtree($value) otherwise. … If $value is a node,
    /// the result is R; otherwise it is the ·jvalue· property of R, a map or
    /// an array of the same kind."
    mutating func run(value: XDMSequence, select: XDMSequence) throws -> XDMSequence {
        guard value.count == 1 else {
            throw XDMError(.XPTY0004, "fn:update: $value is (node() | map(*) | array(*)), got \(value.count) items")
        }
        let origin: GNode
        switch value[0] {
        case .node(let n): origin = .x(n)
        case .jnode(let j): origin = .j(j)
        case .map, .array: origin = .j(XDMJNode.root(value))
        default: throw XDMError(.XPTY0004, "fn:update: $value is (node() | map(*) | array(*))")
        }
        let f = try FunctionLibrary.requireFunction(select, "fn:update")
        try selection(origin, Functions40.call(f, [[origin.item]], "fn:update"))
        switch (value[0], origin) {
        case (.jnode(let j), _):
            return [.jnode(XDMJNode.root(try jvalue(j), key: j.key))]
        case (_, .j(let j)):
            return try jvalue(j)
        case (_, .x(let n)):
            if n.nodeKind == .document {
                let document = TreeNode(kind: .document)
                for child in n.children { try emit(child, into: document, attribute: false) }
                document.sealDocumentOrder()
                return [.node(document)]
            }
            return [.node(try detached { holder in try emit(n, into: holder, attribute: n.nodeKind == .attribute) })]
        }
    }

    // MARK: - The selection

    /// %UPDATE-SELECTION: ONE walk DOWN from ORIGIN by attribute and child
    /// steps — an XNode's attributes and children, a JNode's j-children —
    /// finds each selected node, and one it does not reach is FOUP0003: "if
    /// a selected node cannot be reached from the origin node by one or more
    /// attribute and child steps. This excludes the origin node itself,
    /// namespace nodes, and the JNodes that the item axis returns".
    private mutating func selection(_ origin: GNode, _ chosen: XDMSequence) throws {
        var wanted = Set<GNode.Key>()
        for item in chosen {
            guard let g = GNode(item) else { throw XDMError(.XPTY0004, "fn:update: $select returns GNodes") }
            wanted.insert(g.key)
        }
        let originWanted = wanted.remove(origin.key) != nil
        func walk(_ g: GNode) -> Bool {
            var below = false
            switch g {
            case .x(let n):
                if n.nodeKind == .element {
                    for a in n.attributes where walk(.x(a)) { below = true }
                }
                for c in n.children where walk(.x(c)) { below = true }
            case .j(let j):
                for c in j.children where walk(.j(c)) { below = true }
            }
            if below { above.insert(g.key) }
            if wanted.remove(g.key) != nil { selected.insert(g.key) }
            return below || selected.contains(g.key)
        }
        _ = walk(origin)
        selected.remove(origin.key)
        if originWanted || !wanted.isEmpty {
            throw Self.refuse("FOUP0003", "a selected node cannot be reached from the origin node by attribute and child steps")
        }
    }

    // MARK: - The actions

    /// %UPDATE-ACTION: the value of the action NAME for the constructed node
    /// C, nil when absent. "If the value of an action is a single function
    /// item that is neither a map nor an array, it is coerced to the type
    /// fn(node()) as item()* and called with C as its argument" — a function
    /// of lower arity called with the prefix of that argument list, as 4.0's
    /// coercion admits it (`true#0': qt4tests fn-update-array-016).
    private func action(_ name: String, _ c: Item) throws -> XDMSequence? {
        guard let value = actions.first(where: { $0.0 == name })?.1 else { return nil }
        if value.count == 1, case .function(let f) = value[0] {
            return try Functions40.call(f, [[c]], "fn:update")
        }
        return value
    }

    // MARK: - XNodes

    /// %UPDATE-DETACHED: the node BUILD writes into a holder, with no
    /// parent: "C has no parent, so no navigation from it leads back to the
    /// tree of N".
    private func detached(_ build: (TreeNode) throws -> Void) throws -> TreeNode {
        let holder = TreeNode(kind: .element, name: QName(localName: "holder"))
        try build(holder)
        let node = holder.attributeNodes.first ?? holder.childNodes.first!
        let free = TreeNode.deepCopy(of: node, sealed: false)
        free.sealDocumentOrder()
        return free
    }

    /// %UPDATE-EMIT: what NODE, an attribute or a child of PARENT, PROCESSES
    /// to: a copy when no selected node is at or below it; the node
    /// constructed from it when one is below it; and when it is selected,
    /// what the actions make of the parentless C constructed from it.
    private func emit(_ node: any XDMNode, into parent: TreeNode, attribute: Bool) throws {
        let key = GNode.x(node).key
        if selected.contains(key) {
            let c = try detached { holder in try construct(node, into: holder) }
            try emitActions(c, into: parent, attribute: attribute)
        } else if above.contains(key) {
            try construct(node, into: parent)
        } else {
            try copy(node, into: parent)
        }
    }

    /// %UPDATE-COPY: NODE copied into PARENT, an attribute noted
    /// (FOUP0004 for a second of its name).
    private func copy(_ node: any XDMNode, into parent: TreeNode) throws {
        switch node.nodeKind {
        case .attribute:
            try addAttribute(TreeNode(kind: .attribute, name: node.nodeName, content: node.stringValue), to: parent)
        case .document:
            for child in node.children { try copy(child, into: parent) }
        case .text:
            parent.appendText(node.stringValue)
        default:
            parent.appendChild(TreeNode.deepCopy(of: node, sealed: false))
        }
    }

    /// FOUP0004 when "The result would contain two attributes of the same
    /// element with the same name"; else ATTRIBUTE added. A holder (a
    /// parentless C) takes any.
    private func addAttribute(_ attribute: TreeNode, to element: TreeNode) throws {
        let name = attribute.nodeName ?? QName(localName: "")
        if element.attributeNodes.contains(where: {
            $0.nodeName?.namespaceURI == name.namespaceURI && $0.nodeName?.localName == name.localName
        }) {
            throw Self.refuse("FOUP0004", "the element would have two attributes named Q{\(name.namespaceURI)}\(name.localName)")
        }
        element.addAttribute(attribute)
    }

    /// %UPDATE-CONSTRUCT: the node constructed from NODE into PARENT: its
    /// own kind and name, its attributes and children each processed. With
    /// TEXT, the string a value action gives ("The resulting string
    /// replaces the children of an element with a single text node, and its
    /// attributes are retained; for an attribute, text node, comment, or
    /// processing instruction, it replaces the string value"); with NAME, a
    /// rename action's.
    private func construct(_ node: any XDMNode, into parent: TreeNode, text: String? = nil, name: QName? = nil) throws {
        let value = text ?? node.stringValue
        switch node.nodeKind {
        case .element:
            let own = name ?? node.nodeName ?? QName(localName: "")
            let element = TreeNode(kind: .element, name: own)
            var bindings = node.inScopeNamespaces
            bindings["xml"] = nil
            if name != nil {
                let hadDefault = !(bindings[""] ?? "").isEmpty
                bindings[own.prefix] = nil
                if own.prefix.isEmpty, own.namespaceURI.isEmpty, hadDefault { bindings[""] = "" }
            }
            if !own.namespaceURI.isEmpty || !own.prefix.isEmpty { bindings[own.prefix] = own.namespaceURI }
            element.namespaceDeclarations = bindings
            parent.appendChild(element)
            for a in node.attributes { try emit(a, into: element, attribute: true) }
            if let text {
                element.appendText(text)
            } else {
                for c in node.children { try emit(c, into: element, attribute: false) }
            }
            Self.fixupAttributeNamespaces(element)
        case .attribute:
            let own = name ?? node.nodeName ?? QName(localName: "")
            let xmlID = (name != nil || text != nil) && own.namespaceURI == Namespaces.xml && own.localName == "id"
            try addAttribute(TreeNode(kind: .attribute, name: own,
                                      content: xmlID ? value.split(whereSeparator: { " \t\n\r".contains($0) }).joined(separator: " ") : value),
                             to: parent)
        case .text:
            parent.appendText(value)
        case .comment:
            parent.appendChild(TreeNode(kind: .comment, content: try Self.checked(value, comment: true)))
        case .processingInstruction:
            parent.appendChild(TreeNode(kind: .processingInstruction,
                                        name: QName(localName: name?.localName ?? node.nodeName?.localName ?? ""),
                                        content: try Self.checked(value, comment: false)))
        case .document:
            if let text {
                parent.appendText(text)
            } else {
                for c in node.children { try emit(c, into: parent, attribute: false) }
            }
        case .namespace:
            break
        }
    }

    /// %UPDATE-CHECKED-CONTENT: FOUP0004 when "The value of value does not
    /// satisfy the constraints that the data model places on the content of
    /// a comment or a processing instruction".
    static func checked(_ s: String, comment: Bool) throws -> String {
        if comment ? (s.contains("--") || s.hasSuffix("-")) : s.contains("?>") {
            throw refuse("FOUP0004", "\"\(s)\" cannot be the content of a \(comment ? "comment" : "processing-instruction")")
        }
        return s
    }

    /// The engine's %PB-FIXUP-ATTRIBUTE-NAMESPACES on ELEMENT, complete:
    /// each prefixed attribute in a namespace keeps its prefix unless the
    /// element binds it otherwise, and then takes the first PREFIX_n free
    /// or already bound to its URI; the binding it ends with is declared.
    static func fixupAttributeNamespaces(_ element: TreeNode) {
        func bound(_ p: String) -> String? {
            if element.nodeName?.prefix == p, let n = element.nodeName, !(p.isEmpty && n.namespaceURI.isEmpty) {
                return n.namespaceURI
            }
            return element.namespaceDeclarations[p] ?? element.parentNode?.inScopeNamespaces[p]
        }
        for (i, a) in element.attributeNodes.enumerated() {
            guard let q = a.nodeName, !q.prefix.isEmpty, q.prefix != "xml", !q.namespaceURI.isEmpty,
                  bound(q.prefix) != q.namespaceURI else { continue }
            var p = q.prefix
            if bound(p) != nil {
                var n = 1
                while let b = bound("\(q.prefix)_\(n)"), b != q.namespaceURI { n += 1 }
                p = "\(q.prefix)_\(n)"
            }
            if bound(p) != q.namespaceURI { element.namespaceDeclarations[p] = q.namespaceURI }
            if p != q.prefix {
                let renamed = TreeNode(kind: .attribute, name: QName(namespaceURI: q.namespaceURI, localName: q.localName, prefix: p),
                                       content: a.characterContent)
                element.replaceAttribute(at: i, with: renamed)
            }
        }
    }

    /// %UPDATE-EMIT-ACTIONS: "The result is the sequence of nodes supplied
    /// by before, followed by the nodes supplied by replace if that action
    /// is present, or otherwise by C with the changes of value and rename,
    /// followed by the nodes supplied by after." Every action is evaluated
    /// before anything is written.
    private func emitActions(_ c: TreeNode, into parent: TreeNode, attribute: Bool) throws {
        let replace = try action("replace", .node(c))
        let value = try action("value", .node(c))
        let rename = try action("rename", .node(c))
        let before = try action("before", .node(c)) ?? []
        let after = try action("after", .node(c)) ?? []
        let name = try rename.map { try Self.newName(c, $0) }
        let text = try value.map { try $0.atomized().map(\.lexicalForm).joined(separator: " ") }
        try supply(c, before, into: parent, attribute: attribute)
        if let replace {
            try supply(c, replace, into: parent, attribute: attribute)
        } else if text != nil || name != nil {
            let none = Update(unselected: self)
            try none.construct(c, into: parent, text: text, name: name)
        } else {
            try copy(c, into: parent)
        }
        try supply(c, after, into: parent, attribute: attribute)
    }

    /// The same actions with nothing selected: C rebuilt as it is.
    private init(unselected: Update) {
        actions = unselected.actions
    }

    /// %UPDATE-EMIT-SUPPLIED: the nodes ITEMS supply at the position of the
    /// selected XNode whose C is C. "a document node or a root JNode
    /// supplies copies of its children, a map or an array the children of
    /// the root JNode that fn:jtree returns for it, and any other node a
    /// copy of itself"; FOUP0004 for an item neither a node, a map nor an
    /// array, and for a node that cannot stand at the position: "the nodes
    /// supplied for an attribute must be attributes, and those supplied for
    /// a child of an element or document node must be XNodes that are
    /// neither attributes nor namespace nodes".
    private func supply(_ c: TreeNode, _ items: XDMSequence, into parent: TreeNode, attribute: Bool) throws {
        func place(_ n: any XDMNode) throws {
            switch n.nodeKind {
            case .document:
                for child in n.children { try place(child) }
            case .namespace:
                throw Self.refuse("FOUP0004", "a namespace node cannot appear at the position of a selected node")
            default:
                guard (n.nodeKind == .attribute) == attribute else {
                    throw Self.refuse("FOUP0004", "\(attribute ? "a node that is not an attribute" : "an attribute") cannot appear at the position of \(attribute ? "an attribute" : "a child")")
                }
                try copy(n, into: parent)
            }
        }
        for item in items {
            switch item {
            case .node(let n): try place(n)
            case .jnode: throw Self.refuse("FOUP0004", "a JNode cannot appear at the position of an XNode")
            case .map, .array: throw Self.refuse("FOUP0004", "a map or an array supplies JNodes, which cannot appear at the position of an XNode")
            default: throw Self.refuse("FOUP0004", "\(item.stringValue) is neither a node, a map, nor an array")
            }
        }
    }

    /// %UPDATE-NEW-NAME: the name a rename action's ITEMS give the XNode C.
    /// FOUP0004 for a node that is not an element, an attribute or a
    /// processing instruction, or a name the computed constructors refuse
    /// (no prefix or namespace xmlns, the prefix xml with the XML namespace
    /// and nothing else, no attribute named xmlns), and a processing
    /// instruction's with a namespace or named xml; XPTY0004 for anything
    /// but a single xs:QName. A namespaced attribute name with no prefix
    /// takes `ns', as in a computed attribute constructor.
    static func newName(_ c: TreeNode, _ items: XDMSequence) throws -> QName {
        let kind = c.nodeKind
        guard [.element, .attribute, .processingInstruction].contains(kind) else {
            throw refuse("FOUP0004", "a \(kind) node cannot be renamed")
        }
        guard items.count == 1, case .atomic(let a) = items[0], case .qName(let q) = a.primitive else {
            throw XDMError(.XPTY0004, "fn:update: the value of rename for an XNode must be a single xs:QName")
        }
        let xmlns = "http://www.w3.org/2000/xmlns/"
        let invalid = kind == .processingInstruction
            ? !q.namespaceURI.isEmpty || q.localName.lowercased() == "xml"
            : q.prefix == "xmlns" || q.namespaceURI == xmlns || (q.prefix == "xml") != (q.namespaceURI == Namespaces.xml)
                || (kind == .attribute && q.prefix.isEmpty && q.namespaceURI.isEmpty && q.localName == "xmlns")
        if invalid { throw refuse("FOUP0004", "\(q.lexicalForm) is not a valid name for a renamed \(kind)") }
        if kind == .attribute, q.prefix.isEmpty, !q.namespaceURI.isEmpty {
            return QName(namespaceURI: q.namespaceURI, localName: q.localName, prefix: "ns")
        }
        return q
    }

    // MARK: - JNodes

    /// %UPDATE-JNODE-KIND's answers.
    enum Kind { case map, array, sequence }

    /// The JNode kind ITEM makes a parent (%UPDATE-CONTAINER-KIND).
    static func containerKind(_ item: Item) -> Kind? {
        switch item {
        case .map: return .map
        case .array: return .array
        default: return nil
        }
    }

    /// %UPDATE-JNODE-KIND: Sequence for two or more items, else the one
    /// item's container kind, or nil for a Leaf.
    static func kind(_ j: XDMJNode) -> Kind? {
        j.value.count > 1 ? .sequence : j.value.first.flatMap(containerKind)
    }

    /// %UPDATE-PARENT-KIND: the kind of J's jparent, nil for a root and for
    /// the item axis's J ("G is the parent of J, but J is not a child of
    /// G"), which so fills no Map or Array position.
    static func parentKind(_ j: XDMJNode) -> Kind? {
        guard let p = j.parent, j.path.last != XDMJNode.itemStep else { return nil }
        return kind(p)
    }

    /// %UPDATE-JVALUE: the jvalue of the JNode constructed from NODE — its
    /// own when no selected node is below it, else rebuilt from its
    /// j-children's pairs by its kind: "a map of their keys and values if N
    /// is a Map JNode, an array of their values if it is an Array JNode,
    /// and the sequence of their values if it is a Sequence JNode".
    private func jvalue(_ node: XDMJNode) throws -> XDMSequence {
        guard above.contains(GNode.j(node).key) else { return node.value }
        var pairs: [(AtomicValue?, XDMSequence)] = []
        for c in node.children { pairs += try jnodePairs(c) }
        switch Self.kind(node) {
        case .map:
            var m = XDMMap()
            for (k, v) in pairs {
                guard let k else { throw Self.refuse("FOUP0004", "an entry of a map has no key") }
                if m.contains(k) { throw Self.refuse("FOUP0004", "the map would have two entries with the key \(k.lexicalForm)") }
                m = m.put(k, v)
            }
            return [.map(m)]
        case .array:
            return [.array(XDMArray(pairs.map(\.1)))]
        case .sequence:
            return pairs.flatMap(\.1)
        case nil:
            return node.value
        }
    }

    /// %UPDATE-JNODE-PAIRS: the (key, value) children the processed JNode
    /// NODE contributes to its jparent's rebuilt jvalue. "The value of value
    /// becomes the ·jvalue· property of C … The value of rename becomes its
    /// ·jkey· property."
    private func jnodePairs(_ node: XDMJNode) throws -> [(AtomicValue?, XDMSequence)] {
        let value = try jvalue(node)
        guard selected.contains(GNode.j(node).key) else { return [(node.key, value)] }
        let kind = Self.parentKind(node)
        let c = Item.jnode(XDMJNode.root(value, key: node.key))
        let replace = try action("replace", c)
        let newValue = try action("value", c)
        let rename = try action("rename", c)
        let before = try action("before", c) ?? []
        let after = try action("after", c) ?? []
        var out = try Self.suppliedPairs(before, kind)
        if let replace {
            out += try Self.suppliedPairs(replace, kind)
        } else {
            out.append((try rename.map { try Self.newKey(kind, $0) } ?? node.key, newValue ?? value))
        }
        return out + (try Self.suppliedPairs(after, kind))
    }

    /// %UPDATE-NEW-KEY: FOUP0004 unless the parent is a Map JNode ("A node
    /// is renamed that is neither an element, an attribute, a processing
    /// instruction, nor a child of a Map JNode"); XPTY0004 for anything but
    /// a single atomic item.
    static func newKey(_ kind: Kind?, _ items: XDMSequence) throws -> AtomicValue {
        guard kind == .map else {
            throw refuse("FOUP0004", "a child of \(kind.map { "a \($0) JNode" } ?? "no Map JNode") cannot be renamed: only a child of a Map JNode can")
        }
        guard items.count == 1, case .atomic(let k) = items[0] else {
            throw XDMError(.XPTY0004, "fn:update: the value of rename for a JNode must be a single atomic item")
        }
        return k
    }

    /// %UPDATE-SUPPLIED-PAIRS: the pairs ITEMS supply at the position of a
    /// selected JNode whose parent is of KIND. "For JNodes, the nodes
    /// supplied for a child of a Map JNode must be children of a Map JNode,
    /// and those supplied for a child of an Array JNode must be children of
    /// an Array JNode, and those supplied for a child of a Sequence JNode
    /// must not be children of a Map JNode. A JNode with no parent … is
    /// accepted in either position; its ·jkey· is used where the position
    /// requires one." A root JNode with no key supplies its children.
    static func suppliedPairs(_ items: XDMSequence, _ kind: Kind?) throws -> [(AtomicValue?, XDMSequence)] {
        var out: [(AtomicValue?, XDMSequence)] = []
        func childPair(_ j: XDMJNode) throws {
            let jk = parentKind(j)
            if j.parent == nil {
                if let key = j.key {
                    out.append((key, j.value))
                } else {
                    for child in j.children { try childPair(child) }
                }
            } else if kind == .sequence ? jk != .map : jk == kind {
                out.append((j.key, j.value))
            } else {
                throw refuse("FOUP0004", "\(jk.map { "a child of a \($0) JNode" } ?? "a JNode that is not a child of its parent") cannot appear at the position of a child of a \(kind.map { "\($0)" } ?? "leaf") JNode")
            }
        }
        for item in items {
            switch item {
            case .jnode(let j):
                try childPair(j)
            case .node:
                throw refuse("FOUP0004", "an XNode cannot appear at the position of a child of a JNode")
            case .map(let m) where kind == .map:
                for (k, v) in m.entries { out.append((k.value, v)) }
            case .array(let a) where kind == .array || kind == .sequence:
                for (i, m) in a.members.enumerated() { out.append((.number(.integer(BigInt(i + 1))), m)) }
            case .map, .array:
                throw refuse("FOUP0004", "a map or an array supplies children that cannot appear at the position of a child of a \(kind.map { "\($0)" } ?? "leaf") JNode")
            default:
                throw refuse("FOUP0004", "\(item.stringValue) is neither a node, a map, nor an array")
            }
        }
        return out
    }
}
