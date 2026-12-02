import Foundation
import XDM
import XPath
import XQueryParser

let xmlNamespace = "http://www.w3.org/XML/1998/namespace"
let xmlnsNamespace = "http://www.w3.org/2000/xmlns/"

/// A constructor's name: known when the query is compiled, or computed
/// from an expression and read in the namespaces in scope where the
/// constructor is written (XQuery 3.1 §3.9.3.1).
enum ConstructorName {
    case known(QName)
    case computed(XPathIR, scope: [(prefix: String, uri: String)], defaultNamespace: String)

    var children: [XPathIR] {
        if case .computed(let e, _, _) = self { return [e] }
        return []
    }

    /// The name, an expanded QName with its prefix.
    func resolve(_ env: XPathEnvironment) throws -> QName {
        switch self {
        case .known(let q):
            return q
        case .computed(let e, let scope, let defaultNamespace):
            let atoms = try XPathEvaluator.eval(e, env).atomized()
            guard atoms.count == 1, let a = atoms.first else {
                throw XDMError(.XPTY0004, "a computed name of \(atoms.count) items")
            }
            switch a.primitive {
            case .qName(let q):
                return q
            case .string(let s), .untypedAtomic(let s):
                return try Self.lexical(s, scope, defaultNamespace)
            default:
                throw XDMError(.XPTY0004, "a computed name is not an xs:QName, an xs:string or an xs:untypedAtomic")
            }
        }
    }

    /// A lexical QName read at run time in SCOPE (innermost last):
    /// XQDY0074 when it is not one or its prefix is unbound.
    static func lexical(_ text: String, _ scope: [(prefix: String, uri: String)], _ defaultNamespace: String) throws -> QName {
        let lex = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
        if lex.hasPrefix("Q{"), let close = lex.firstIndex(of: "}") {
            let uri = String(lex[lex.index(lex.startIndex, offsetBy: 2)..<close])
            let local = String(lex[lex.index(after: close)...])
            guard XMLNameChars.isNCName(local), !uri.contains("{") else {
                throw XDMError(.XQDY0074, "\(lex) is not a QName")
            }
            return QName(namespaceURI: uri.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                         localName: local)
        }
        let parts = lex.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let (prefix, local) = parts.count == 2 ? (parts[0], parts[1]) : ("", lex)
        guard XMLNameChars.isNCName(local), prefix.isEmpty || XMLNameChars.isNCName(prefix) else {
            throw XDMError(.XQDY0074, "\(lex) is not a lexical QName")
        }
        if prefix.isEmpty { return QName(namespaceURI: defaultNamespace, localName: local) }
        if prefix == "xml" { return QName(namespaceURI: xmlNamespace, localName: local, prefix: "xml") }
        guard let uri = scope.last(where: { $0.prefix == prefix })?.uri, !uri.isEmpty else {
            throw XDMError(.XQDY0074, "the prefix \(prefix) of \(lex) is not bound")
        }
        return QName(namespaceURI: uri, localName: local, prefix: prefix)
    }
}

/// The string an enclosed expression's atomized value makes: its items'
/// string values joined by single spaces.
func joinedAtoms(_ value: XDMSequence) throws -> String {
    try value.atomized().map { Item.atomic($0).stringValue }.joined(separator: " ")
}

extension WireDecoder {
    /// A name the query WROTE (the writer marks it, Statics.marksWrittenNames),
    /// read now (XPST0081 for an unbound prefix); one an expression computes
    /// is read at run time (XQDY0074).
    func constructorName(_ name: JSON, namespace: JSON?, element: Bool) throws -> ConstructorName {
        if let lex = Self.text(name), name.string != nil || Self.head(name) == "literal" {
            if let uri = namespace.flatMap(Self.text) {
                // an EQName, Q{uri}local, written in the query
                return .known(QName(namespaceURI: uri, localName: lex))
            }
            if case .bool(true)? = name["written"] {
                let parts = lex.split(separator: ":", maxSplits: 1).map(String.init)
                let (prefix, local) = parts.count == 2 ? (parts[0], parts[1]) : ("", lex)
                if prefix.isEmpty {
                    return .known(QName(namespaceURI: element ? defaultElementNamespace : "", localName: local))
                }
                if prefix == "xml" { return .known(QName(namespaceURI: xmlNamespace, localName: local, prefix: "xml")) }
                guard let uri = scope.last(where: { $0.prefix == prefix })?.uri, !uri.isEmpty else {
                    throw XDMError(.XPST0081, "the prefix \(prefix) of \(lex) is not bound")
                }
                return .known(QName(namespaceURI: uri, localName: local, prefix: prefix))
            }
        }
        return .computed(try decode(name), scope: scope, defaultNamespace: element ? defaultElementNamespace : "")
    }

    /// `(:element :name N [:namespace U] [:namespaces ((p . u)…)] :attrs (…) :content (…))`.
    func elementConstructor(_ a: [JSON]) throws -> ElementConstructor {
        guard let pl = Self.plist(a[...]), let name = Self.get(pl, "name") else { throw Self.unsupported("element") }
        var declarations: [(String, String)] = []
        for p in Self.items(Self.get(pl, "namespaces")) {
            guard Self.head(p) == "pair", case let pair = Self.args(p), pair.count == 2,
                  let prefix = Self.text(pair[0]), let uri = Self.text(pair[1]) else { continue }
            if declarations.contains(where: { $0.0 == prefix }) {
                throw XDMError(.XQST0071, "the namespace declaration of \"\(prefix)\" twice")
            }
            if prefix == "xmlns" || uri == xmlnsNamespace || (prefix == "xml") != (uri == xmlNamespace) {
                throw XDMError(.XQST0070, "the namespace declaration \(prefix) = \(uri) is reserved")
            }
            // XQuery 3.1 §3.9.1.2: an undeclaration of a prefix needs XML
            // Names 1.1
            if !prefix.isEmpty && uri.isEmpty && !module.xml11 {
                throw XDMError(.XQST0085, "the namespace declaration xmlns:\(prefix)=\"\" undeclares a prefix")
            }
            declarations.append((prefix, uri))
        }
        let savedScope = scope, savedDefault = defaultElementNamespace, savedEnclosing = enclosingDeclarations
        defer { scope = savedScope; defaultElementNamespace = savedDefault; enclosingDeclarations = savedEnclosing }
        for (p, u) in declarations {
            if p.isEmpty { defaultElementNamespace = u } else { scope.append((p, u)) }
        }
        let inherited = enclosingDeclarations
        enclosingDeclarations += declarations
        let cname = try constructorName(name, namespace: Self.get(pl, "namespace"), element: true)
        let attributes = try Self.items(Self.get(pl, "attrs")).map { x -> XPathIR in
            if Self.head(x) == "attribute", Self.args(x).first.flatMap(Self.keyword) == "name" {
                return .extensionExpression(try attributeConstructor(Self.args(x), written: true))
            }
            return try decode(x)
        }
        let content = try Self.items(Self.get(pl, "content")).map(decode)
        return ElementConstructor(name: cname, declarations: declarations, inherited: inherited,
                                  attributes: attributes,
                                  content: content, copyNamespaces: module.copyNamespaces,
                                  baseURI: module.staticBaseURI,
                                  inScope: scope, defaultNamespace: defaultElementNamespace)
    }

    /// `(:attribute :name N [:namespace U] :value V)`: a direct
    /// constructor's (WRITTEN) or a computed one, whose literal name is
    /// a computed one's literal name (Statics.marksWrittenNames tells them apart).
    func attributeConstructor(_ a: [JSON], written: Bool) throws -> AttributeConstructor {
        guard let pl = Self.plist(a[...]), let name = Self.get(pl, "name") else { throw Self.unsupported("attribute") }
        let cname = try constructorName(name, namespace: Self.get(pl, "namespace"), element: false)
        return AttributeConstructor(name: cname, value: try Self.get(pl, "value").map(decode) ?? .emptySequence,
                                    direct: written)
    }

    func processingInstructionConstructor(_ a: [JSON]) throws -> ProcessingInstructionConstructor {
        guard let pl = Self.plist(a[...]), let target = Self.get(pl, "target") else { throw Self.unsupported("pi") }
        let t: ProcessingInstructionConstructor.Target
        if let s = Self.text(target) { t = .known(s) } else { t = .computed(try decode(target)) }
        return ProcessingInstructionConstructor(target: t, data: try Self.get(pl, "data").map(decode) ?? .emptySequence)
    }
}

/// What an element's content is built from, item by item (XQuery 3.1
/// §3.9.1.3, §3.9.3.1): adjacent atomic values of one enclosed expression
/// joined by spaces into text, nodes copied, attribute and namespace nodes
/// before any other content.
struct ContentBuilder {
    let parent: TreeNode
    let copyNamespaces: (preserve: Bool, inherit: Bool)
    var started = false
    var attributeNames: Set<QName> = []
    /// The bindings namespace nodes in the content made (in scope on the
    /// element, and inherited by its children).
    var namespaceNodes: [String: String] = [:]

    init(parent: TreeNode, copyNamespaces: (preserve: Bool, inherit: Bool)) {
        self.parent = parent
        self.copyNamespaces = copyNamespaces
    }

    var isElement: Bool { parent.nodeKind == .element }

    mutating func add(_ items: XDMSequence) throws {
        var atoms: [String] = []
        func flush() {
            guard !atoms.isEmpty else { return }
            let text = atoms.joined(separator: " ")
            atoms = []
            if !text.isEmpty {
                parent.appendText(text)
                started = true
            }
        }
        func flattened(_ items: XDMSequence) -> XDMSequence {
            items.flatMap { item -> XDMSequence in
                if case .array(let a) = item { return flattened(a.members.flatMap { $0 }) }
                return [item]
            }
        }
        for item in flattened(items) {
            switch item {
            case .atomic(let a):
                atoms.append(Item.atomic(a).stringValue)
            case .map, .function:
                throw XDMError(.XQTY0105, "a function item in a constructor's content")
            case .jnode:
                // XQuery 3.1 holds no JNode (plan-0053: only a 4.0 XPath
                // evaluation constructs one); refused with this door's own
                // code for an item that is neither a node nor atomic
                throw XDMError(.XQTY0105, "a JNode in a constructor's content")
            case .array:
                preconditionFailure("flattened")
            case .node(let node):
                flush()
                try add(node)
            }
        }
        flush()
    }

    mutating func add(_ node: any XDMNode) throws {
        switch node.nodeKind {
        case .attribute:
            guard isElement else { throw XDMError(.XPTY0004, "an attribute node in a document node's content") }
            if started { throw XDMError(.XQTY0024, "an attribute node after the element's other content") }
            guard let name = node.nodeName else { return }
            guard attributeNames.insert(name).inserted else {
                throw XDMError(.XQDY0025, "the attribute \(name.lexicalForm) twice")
            }
            ElementConstructor.addAttribute(parent, name, node.stringValue)
        case .namespace:
            guard isElement else { throw XDMError(.XPTY0004, "a namespace node in a document node's content") }
            if started { throw XDMError(.XQTY0024, "a namespace node after the element's other content") }
            let prefix = node.nodeName?.localName ?? ""
            let uri = node.stringValue
            if let bound = parent.namespaceDeclarations[prefix], bound != uri {
                throw XDMError(.XQDY0102, "the namespace binding \(prefix) = \(uri) conflicts with \(bound)")
            }
            if let name = parent.nodeName, name.prefix == prefix, name.namespaceURI != uri {
                throw XDMError(.XQDY0102, "the namespace binding \(prefix) = \(uri) conflicts with the element's name")
            }
            parent.namespaceDeclarations[prefix] = uri
            namespaceNodes[prefix] = uri
        case .document:
            for child in node.children { try add(child) }
        case .text:
            let text = node.stringValue
            if !text.isEmpty {
                parent.appendText(text)
                started = true
            }
        case .element, .comment, .processingInstruction:
            let copy = TreeNode.deepCopy(of: node, sealed: false, preservingNamespaces: copyNamespaces.preserve)
            if copy.nodeKind == .element, let name = copy.nodeName, name.prefix.isEmpty, name.namespaceURI.isEmpty,
               copy.namespaceDeclarations[""] == nil, let inherited = parent.inScopeNamespaces[""], !inherited.isEmpty {
                // namespace fixup: an element in no namespace under a
                // default namespace undeclares it
                copy.namespaceDeclarations[""] = ""
            }
            parent.appendChild(copy)
            started = true
        }
    }
}

/// XQuery 3.1 §3.9.1 and §3.9.3.1: a direct or computed element
/// constructor. The element is PARENTLESS, its attributes and children
/// copies of what its content produced.
final class ElementConstructor: XPathExtensionExpression {
    let constructorName: ConstructorName
    /// The direct constructor's namespace declaration attributes.
    let declarations: [(String, String)]
    /// The enclosing direct constructors' declarations, innermost last.
    let inherited: [(String, String)]
    let attributes: [XPathIR]
    let content: [XPathIR]
    let copyNamespaces: (preserve: Bool, inherit: Bool)
    let baseURI: String?
    /// The namespaces statically in scope inside the constructor, for a
    /// lexical QName read at run time in its content (xs:QName("p:x")).
    let inScope: [(prefix: String, uri: String)]
    let defaultNamespace: String

    init(name: ConstructorName, declarations: [(String, String)], inherited: [(String, String)] = [],
         attributes: [XPathIR], content: [XPathIR],
         copyNamespaces: (preserve: Bool, inherit: Bool), baseURI: String?,
         inScope: [(prefix: String, uri: String)], defaultNamespace: String) {
        self.constructorName = name
        self.declarations = declarations
        self.inherited = inherited
        self.attributes = attributes
        self.content = content
        self.copyNamespaces = copyNamespaces
        self.baseURI = baseURI
        self.inScope = inScope
        self.defaultNamespace = defaultNamespace
    }

    var name: String { "element" }
    var children: [XPathIR] { constructorName.children + attributes + content }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    /// ATTRIBUTE on ELEMENT, its prefix bound there (namespace fixup,
    /// XQuery 3.1 §3.9.3.1): a namespaced attribute with no prefix, or
    /// whose prefix the element binds otherwise, takes a prefix of its own.
    static func addAttribute(_ element: TreeNode, _ name: QName, _ value: String) {
        var q = name
        if !q.namespaceURI.isEmpty, q.namespaceURI != xmlNamespace {
            if q.prefix.isEmpty || (element.namespaceDeclarations[q.prefix].map { $0 != q.namespaceURI } ?? false)
                || (element.nodeName.map { $0.prefix == q.prefix && $0.namespaceURI != q.namespaceURI } ?? false) {
                if let existing = element.namespaceDeclarations.first(where: { !$0.key.isEmpty && $0.value == q.namespaceURI })?.key {
                    q = QName(namespaceURI: q.namespaceURI, localName: q.localName, prefix: existing)
                } else {
                    var n = 0
                    while element.namespaceDeclarations["ns\(n)"] != nil { n += 1 }
                    q = QName(namespaceURI: q.namespaceURI, localName: q.localName, prefix: "ns\(n)")
                }
            }
            element.namespaceDeclarations[q.prefix] = q.namespaceURI
        }
        let isXMLID = q.namespaceURI == xmlNamespace && q.localName == "id"
        element.addAttribute(TreeNode(kind: .attribute, name: q,
                                      content: isXMLID ? normalizedSpace(value) : value))
    }

    static func normalizedSpace(_ s: String) -> String {
        s.split(whereSeparator: { " \t\n\r".contains($0) }).joined(separator: " ")
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        // XQuery 3.1 §3.9.1.2: the constructor's namespace declarations are
        // statically known in its attributes and content, which a lexical
        // QName read at run time sees
        var scope = env
        if !declarations.isEmpty {
            for (p, u) in inScope { scope.staticNamespaces[p] = u }
            scope.staticNamespaces[""] = defaultNamespace.isEmpty ? nil : defaultNamespace
        }
        var qname = try constructorName.resolve(scope)
        try Self.checkName(qname)
        // the bindings of the direct constructors around this one, then its
        // own (XQuery 3.1 §3.9.1.2)
        var bindings: [String: String] = [:]
        for (p, u) in inherited + declarations { bindings[p] = u }
        // a namespace node in the content that binds the name's prefix
        // otherwise: the name takes another prefix (namespace fixup, QT3
        // nscons-011), decided before the element is made
        if !qname.prefix.isEmpty, !qname.namespaceURI.isEmpty,
           let clash = try contentNamespaceBinding(qname.prefix, scope), clash != qname.namespaceURI {
            var n = 0
            while bindings["\(qname.prefix)_\(n)"] != nil { n += 1 }
            qname = QName(namespaceURI: qname.namespaceURI, localName: qname.localName, prefix: "\(qname.prefix)_\(n)")
        }
        let element = TreeNode(kind: .element, name: qname)
        for (p, u) in bindings { element.namespaceDeclarations[p] = u }
        if !qname.namespaceURI.isEmpty, qname.prefix != "xml" {
            if let bound = element.namespaceDeclarations[qname.prefix], bound != qname.namespaceURI {
                if declarations.contains(where: { $0.0 == qname.prefix }) {
                    throw XDMError(.XQDY0102, "the element name's prefix \(qname.prefix) is bound to \(bound)")
                }
            }
            element.namespaceDeclarations[qname.prefix] = qname.namespaceURI
        } else if qname.namespaceURI.isEmpty, qname.prefix.isEmpty, !(bindings[""] ?? "").isEmpty {
            // an element in no namespace cannot have a default namespace
            element.namespaceDeclarations[""] = ""
        }
        var builder = ContentBuilder(parent: element, copyNamespaces: copyNamespaces)
        for a in attributes {
            if case .extensionExpression(let form) = a, let attribute = form as? AttributeConstructor, attribute.direct {
                let name = try attribute.attributeName(scope)
                if builder.attributeNames.contains(name) {
                    throw XDMError(.XQST0040, "the attribute \(name.lexicalForm) twice")
                }
                builder.attributeNames.insert(name)
                Self.addAttribute(element, name, try joinedAtoms(XPathEvaluator.eval(attribute.value, scope)))
            } else {
                try builder.add(try XPathEvaluator.eval(a, scope))
            }
        }
        // the children a nested constructor made (not those copied from
        // nodes made elsewhere)
        var nested = Set<ObjectIdentifier>()
        for c in content {
            let before = element.childNodes.count
            try builder.add(try XPathEvaluator.eval(c, scope))
            if case .extensionExpression(let form) = c, form is ElementConstructor {
                for child in element.childNodes[before...] { nested.insert(ObjectIdentifier(child)) }
            }
        }
        if let baseURI { element.constructedBaseURI = baseURI }
        if !copyNamespaces.inherit {
            element.childrenInheritNamespaces = false
        } else {
            // A binding namespace fixup adds for the element's own name or
            // attributes is not inherited by an element a NESTED constructor
            // made, whose bindings are the declared and enclosing ones and
            // the namespace nodes (QT3 cbcl-directconelem-002,
            // K2-InScopePrefixesFunc-25, K2-NameTest-30); a node copied from
            // elsewhere inherits them all (copynamespace-4). A tree inherits
            // structurally, so each child is given its bindings explicitly.
            var inheritable = bindings
            for (p, u) in builder.namespaceNodes { inheritable[p] = u }
            let fixedUp = element.namespaceDeclarations.contains { inheritable[$0.key] != $0.value }
            if fixedUp, !nested.isEmpty {
                element.childrenInheritNamespaces = false
                for child in element.childNodes where child.nodeKind == .element {
                    let given = nested.contains(ObjectIdentifier(child)) ? inheritable : element.namespaceDeclarations
                    for (p, u) in given where child.namespaceDeclarations[p] == nil {
                        child.namespaceDeclarations[p] = u
                    }
                }
            }
        }
        element.sealDocumentOrder()
        env.nodeArena?.keep(element)
        return [.node(element)]
    }

    /// The URI a computed namespace constructor among the content binds
    /// PREFIX to, if one does; only the content's top-level namespace
    /// constructors are looked at, evaluated once more for the purpose.
    func contentNamespaceBinding(_ prefix: String, _ env: XPathEnvironment) throws -> String? {
        for c in content {
            var forms: [XPathIR] = [c]
            if case .sequence(let items) = c { forms = items }
            for f in forms {
                guard case .extensionExpression(let form) = f, let ns = form as? NamespaceConstructor else { continue }
                guard case .node(let node)? = try ns.evaluate(env).first,
                      node.nodeName?.localName ?? "" == prefix else { continue }
                return node.stringValue
            }
        }
        return nil
    }

    /// XQDY0096: a name in the xmlns namespace, or the xml prefix and
    /// namespace apart (XQuery 3.1 §3.9.3.1).
    static func checkName(_ q: QName) throws {
        if q.namespaceURI == xmlnsNamespace || q.prefix == "xmlns"
            || (q.prefix == "xml" && q.namespaceURI != xmlNamespace)
            || (q.namespaceURI == xmlNamespace && !q.prefix.isEmpty && q.prefix != "xml") {
            throw XDMError(.XQDY0096, "the element name \(q.lexicalForm) is in a reserved namespace")
        }
    }
}

/// XQuery 3.1 §3.9.3.2: an attribute constructor, direct (inside an
/// element's start tag) or computed. A computed one is a PARENTLESS
/// attribute node.
final class AttributeConstructor: XPathExtensionExpression {
    let constructorName: ConstructorName
    let value: XPathIR
    let direct: Bool

    init(name: ConstructorName, value: XPathIR, direct: Bool) {
        self.constructorName = name
        self.value = value
        self.direct = direct
    }

    var name: String { "attribute" }
    var children: [XPathIR] { constructorName.children + [value] }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    func attributeName(_ env: XPathEnvironment) throws -> QName {
        var q = try constructorName.resolve(env)
        // the xml namespace is bound to xml, and only to it
        if q.prefix.isEmpty, q.namespaceURI == xmlNamespace {
            q = QName(namespaceURI: xmlNamespace, localName: q.localName, prefix: "xml")
        }
        if q.namespaceURI == xmlnsNamespace || q.prefix == "xmlns"
            || (q.prefix.isEmpty && q.namespaceURI.isEmpty && q.localName == "xmlns") {
            throw XDMError(.XQDY0044, "the attribute name \(q.lexicalForm) is reserved")
        }
        if (q.prefix == "xml") != (q.namespaceURI == xmlNamespace) {
            throw XDMError(.XQDY0044, "the attribute name \(q.lexicalForm) misuses the xml namespace")
        }
        return q
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var q = try attributeName(env)
        // a namespaced attribute needs a prefix
        if !q.namespaceURI.isEmpty, q.prefix.isEmpty {
            q = QName(namespaceURI: q.namespaceURI, localName: q.localName, prefix: "ns0")
        }
        var text = try joinedAtoms(XPathEvaluator.eval(value, env))
        if q.namespaceURI == xmlNamespace && q.localName == "id" { text = ElementConstructor.normalizedSpace(text) }
        let node = TreeNode(kind: .attribute, name: q, content: text)
        node.sealDocumentOrder()
        env.nodeArena?.keep(node)
        return [.node(node)]
    }
}

/// XQuery 3.1 §3.9.3.4–5: a text or comment node from its content's
/// atomized value. Text of the empty sequence is no node; a comment may
/// not hold `--' or end in `-' (XQDY0072).
final class TextConstructor: XPathExtensionExpression {
    let kind: NodeKind
    let content: XPathIR

    init(kind: NodeKind, content: XPathIR) {
        self.kind = kind
        self.content = content
    }

    var name: String { kind == .text ? "text" : "comment" }
    var children: [XPathIR] { [content] }
    var freeVariables: Set<String> { content.freeVariables }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let atoms = try XPathEvaluator.eval(content, env).atomized()
        if kind == .text && atoms.isEmpty { return [] }
        let text = atoms.map { Item.atomic($0).stringValue }.joined(separator: " ")
        if kind == .comment && (text.contains("--") || text.hasSuffix("-")) {
            throw XDMError(.XQDY0072, "a comment's content contains -- or ends with -")
        }
        let node = TreeNode(kind: kind, content: text)
        node.sealDocumentOrder()
        env.nodeArena?.keep(node)
        return [.node(node)]
    }
}

/// XQuery 3.1 §3.9.3.6: a processing instruction.
final class ProcessingInstructionConstructor: XPathExtensionExpression {
    enum Target {
        case known(String)
        case computed(XPathIR)
    }

    let target: Target
    let data: XPathIR

    init(target: Target, data: XPathIR) {
        self.target = target
        self.data = data
    }

    var name: String { "processing-instruction" }
    var children: [XPathIR] {
        if case .computed(let e) = target { return [e, data] }
        return [data]
    }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let name: String
        switch target {
        case .known(let s):
            name = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
        case .computed(let e):
            let atoms = try XPathEvaluator.eval(e, env).atomized()
            guard atoms.count == 1, let a = atoms.first else {
                throw XDMError(.XPTY0004, "a processing instruction's target is not one item")
            }
            switch a.primitive {
            case .string(let s), .untypedAtomic(let s):
                name = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
            default:
                throw XDMError(.XPTY0004, "a processing instruction's target is not a string")
            }
        }
        guard XMLNameChars.isNCName(name) else { throw XDMError(.XQDY0041, "\(name) is not an NCName") }
        if name.lowercased() == "xml" { throw XDMError(.XQDY0064, "a processing instruction's target is xml") }
        var text = try joinedAtoms(XPathEvaluator.eval(data, env))
        if text.contains("?>") { throw XDMError(.XQDY0026, "a processing instruction's content contains ?>") }
        text = String(text.drop { " \t\n\r".contains($0) })
        let node = TreeNode(kind: .processingInstruction, name: QName(localName: name), content: text)
        node.sealDocumentOrder()
        env.nodeArena?.keep(node)
        return [.node(node)]
    }
}

/// XQuery 3.1 §3.9.3.3: a document node, its content copied.
final class DocumentConstructor: XPathExtensionExpression {
    let content: [XPathIR]
    let baseURI: String?

    init(content: [XPathIR], baseURI: String?) {
        self.content = content
        self.baseURI = baseURI
    }

    var name: String { "document" }
    var children: [XPathIR] { content }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let document = TreeNode(kind: .document)
        var builder = ContentBuilder(parent: document, copyNamespaces: (true, true))
        for c in content { try builder.add(try XPathEvaluator.eval(c, env)) }
        if let baseURI { document.baseURI = baseURI }
        document.sealDocumentOrder()
        env.nodeArena?.keep(document)
        return [.node(document)]
    }
}

/// XQuery 3.1 §3.9.3.7: a namespace node, parentless.
final class NamespaceConstructor: XPathExtensionExpression {
    let prefix: XPathIR
    let uri: XPathIR

    init(prefix: XPathIR, uri: XPathIR) {
        self.prefix = prefix
        self.uri = uri
    }

    var name: String { "namespace" }
    var children: [XPathIR] { [prefix, uri] }
    var freeVariables: Set<String> { prefix.freeVariables.union(uri.freeVariables) }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        // the prefix: (), or one xs:string, xs:untypedAtomic or a type
        // derived from xs:string (XQuery 3.1 §3.9.3.7), else XPTY0004
        let prefixAtoms = try XPathEvaluator.eval(prefix, env).atomized()
        guard prefixAtoms.count <= 1 else { throw XDMError(.XPTY0004, "a namespace node's prefix is more than one item") }
        var p = ""
        if let a = prefixAtoms.first {
            switch a.primitive {
            case .string(let text), .untypedAtomic(let text): p = text
            default: throw XDMError(.XPTY0004, "a namespace node's prefix is not a string")
            }
        }
        p = p.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
        let u = try joinedAtoms(XPathEvaluator.eval(uri, env))
        if !p.isEmpty && !XMLNameChars.isNCName(p) {
            throw XDMError(.XQDY0074, "\(p) is not an NCName")
        }
        if p == "xmlns" || u == xmlnsNamespace || (p == "xml") != (u == xmlNamespace) || u.isEmpty {
            throw XDMError(.XQDY0101, "a namespace node binding \(p) to \(u)")
        }
        return [.node(NamespaceAxis.parentless(prefix: p, uri: u))]
    }
}
