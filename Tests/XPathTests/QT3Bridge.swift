import Foundation
@testable import XPath
import XSLT
@testable import XDM
import XDMGenerated
import XQuery

/// The heads version 2 of the export brings (plan-0014 S3): variables
/// and the binding forms, paths and axis steps with resolved node tests,
/// casts and treat, node comparisons and set operators, the postfix
/// lookup and dynamic call, the placeholder, and the static errors the
/// CL front end decided. Each is a head the Swift IR already has; what
/// it has no case for (inline functions) stays unsupported by name.
///
/// Names arrive RESOLVED (tools/emit-qt3-cases.lisp): a node with
/// `"uri"` is in that namespace, one with `"unbound": true` named a
/// prefix nothing binds, which is XPST0081 — a static error, raised
/// here because this side has no front end of its own for these cases.
extension QT3ConformanceTests {

    static let axes: [String: Axis] = [
        "child": .child, "descendant": .descendant, "descendant-or-self": .descendantOrSelf,
        "parent": .parent, "ancestor": .ancestor, "ancestor-or-self": .ancestorOrSelf,
        "following-sibling": .followingSibling, "preceding-sibling": .precedingSibling,
        "following": .following, "preceding": .preceding, "self": .selfAxis,
        "attribute": .attribute, "namespace": .namespace,
        // XPath 4.0's item axis, which the 4.0 reader reads (cl plan-0334)
        // and the evaluator follows since cl plan-0347
        "item": .item,
    ]

    /// The kind keyword of a kind test, as the parser's `kindTests` table
    /// reads it.
    static let kinds: [String: NodeKind] = [
        "text": .text, "comment": .comment, "processing-instruction": .processingInstruction,
        "element": .element, "attribute": .attribute, "document-node": .document,
        "namespace-node": .namespace, "schema-element": .element, "schema-attribute": .attribute,
    ]

    /// A resolved name's URI, or XPST0081 for an unbound prefix.
    static func resolvedURI(_ object: [String: Any]) throws -> String {
        if (object["unbound"] as? Bool) == true {
            let prefix = object["prefix"] as? String ?? "?"
            throw XDMError(.XPST0081, "the prefix \(prefix) is not bound")
        }
        let uri = object["uri"] as? String ?? ""
        // XPath 3.1 §2.1.2 (EQName): the xmlns namespace names nothing an
        // expression may use, XQST0070 (eqname-910; plan-0026 S4).
        if uri == "http://www.w3.org/2000/xmlns/" {
            throw XDMError(.XQST0070, "a name in the namespace \(uri)")
        }
        return uri
    }

    /// A `qname` node — `{"h":"qname","a":[prefix, local],"uri":…}` — as a QName.
    static func qName(_ node: Any?) throws -> QName {
        guard let object = node as? [String: Any], (object["h"] as? String) == "qname",
              let parts = object["a"] as? [Any], parts.count == 2,
              let local = parts[1] as? String else {
            throw Unsupported.head("qname")
        }
        return QName(namespaceURI: try resolvedURI(object), localName: local,
                     prefix: parts[0] as? String ?? "")
    }

    /// Version 2's heads; nil for a head this does not know.
    func decodeVersion2(_ head: String, _ object: [String: Any], _ rawArgs: [Any]) throws -> XPathIR? {
        switch head {
        case "in-scope-namespaces", "default-element-namespace":
            // XPath 4.0's namespace prolog: the expression's names were
            // written in the context the declarations make (plan-0046 S6)
            guard language40, rawArgs.count == 2 else { throw Unsupported.head(head) }
            return try decode(rawArgs[1])
        case "is-not", "precedes-or-is", "follows-or-is":
            // XPath 4.0's node comparisons (plan-0046 S6)
            guard language40, rawArgs.count == 2 else { throw Unsupported.head(head) }
            return XPathIR.binary40(head, try decode(rawArgs[0]), try decode(rawArgs[1]))!
        case "qname-literal":
            // spec:xpath-40#id-qname-literals “QName Literals” (plan-0051): "an expression
            // that evaluates to a single item of type xs:QName; it is thus an
            // alternative to calling the xs:QName constructor function with a
            // literal string argument"
            guard language40, rawArgs.count == 2, let local = Self.plainString(rawArgs[1]) else {
                throw Unsupported.head(head)
            }
            if object["unbound"] as? Bool == true {
                throw XDMError(.XPST0081, "the prefix of the QName literal #\(object["prefix"] ?? "?"):\(local) is not bound")
            }
            let p = rawArgs[0] as? [String: Any]
            let prefix = Self.plainString(rawArgs[0])
                ?? ((p?["h"] as? String) == "uri" ? ((p?["a"] as? [Any])?.dropFirst().first).flatMap(Self.plainString) : nil) ?? ""
            let uri = object["uri"] as? String ?? ""
            return .functionCall(FunctionSpace.builtins.resolve(namespace: "http://www.w3.org/2005/xpath-functions", localName: "QName", arity: 2)!,
                                 arguments: [.literal(uri), .literal(prefix.isEmpty ? local : prefix + ":" + local)])
        case "pipeline":
            // XPath 4.0's `A -> B' (plan-0046 S6)
            guard language40, rawArgs.count == 2 else { throw Unsupported.head(head) }
            return .pipeline(try decode(rawArgs[0]), try decode(rawArgs[1]))
        case "but-with":
            // XPath 4.0's `A but with B' (cl plan-0347)
            guard language40, rawArgs.count == 2 else { throw Unsupported.head(head) }
            return .butWith(try decode(rawArgs[0]), try decode(rawArgs[1]))
        case "variable":
            guard let name = rawArgs.first as? String else { throw Unsupported.head(head) }
            // The exporter writes a variable it resolved as `local` or
            // `Q{uri}local`; a lexical `prefix:local` is one whose prefix
            // did not resolve — XPST0081, as a parser says (plan-0019 S4;
            // it was XPST0008, an unbound variable).
            if !name.hasPrefix("Q{"), let colon = name.firstIndex(of: ":") {
                throw XDMError(.XPST0081, "the prefix \(name[..<colon]) of $\(name) is not bound")
            }
            return .variable(name)

        case "for", "let", "some", "every":
            guard rawArgs.count == 2, let list = rawArgs[0] as? [Any] else {
                throw Unsupported.head(head)
            }
            if language40, list.contains(where: { (($0 as? [String: Any])?["a"] as? [Any])?.count ?? 0 > 2 }) {
                return try decodeBindings40(head, list, rawArgs[1])
            }
            let bindings = try list.map { entry -> XPathIR.Binding in
                guard let node = entry as? [String: Any], (node["h"] as? String) == "binding",
                      let parts = node["a"] as? [Any], parts.count == 2,
                      let name = parts[0] as? String else {
                    throw Unsupported.head("binding")
                }
                return XPathIR.Binding(name: name, value: try decode(parts[1]))
            }
            let body = try decode(rawArgs[1])
            switch head {
            case "for": return .for(bindings, body)
            case "let": return .let(bindings, body)
            case "some": return .some(bindings, body)
            default: return .every(bindings, body)
            }

        case "path":
            return .path(try rawArgs.map(decode))
        case "root":
            return .root

        case "is", "precedes", "follows", "union", "intersect", "except":
            let args = try rawArgs.map(decode)
            guard args.count == 2 else { throw Unsupported.head(head) }
            switch head {
            case "is": return .nodeIs(args[0], args[1])
            case "precedes": return .nodePrecedes(args[0], args[1])
            case "follows": return .nodeFollows(args[0], args[1])
            case "union": return .union(args[0], args[1])
            case "intersect": return .intersect(args[0], args[1])
            default: return .except(args[0], args[1])
            }

        case "cast", "castable":
            // (:CAST expr (:SINGLE-TYPE atomic-type :OPTIONAL?))
            guard rawArgs.count == 2, let single = rawArgs[1] as? [String: Any],
                  (single["h"] as? String) == "single-type",
                  let parts = single["a"] as? [Any], let typeNode = parts.first as? [String: Any] else {
                throw Unsupported.head(head)
            }
            let optional = parts.count > 1
                && ((parts[1] as? [String: Any])?["h"] as? String) == "optional"
            let item = try Self.bridged { try WireTypes.castItemType(typeNode, language: language) }
            let type = SequenceType(item, optional ? .optional : .one)
            let expression = try decode(rawArgs[0])
            return head == "cast" ? .castAs(expression, type) : .castableAs(expression, type)

        case "treat":
            guard rawArgs.count == 2, let typeNode = rawArgs[1] as? [String: Any],
                  (typeNode["h"] as? String) == "seq-type" else {
                throw Unsupported.head(head)
            }
            return .treatAs(try decode(rawArgs[0]), try wireSequenceType(typeNode))

        case "placeholder":
            return .argumentPlaceholder

        case "inline-fn":
            // (:INLINE-FN (params…) result-seq-type body); no parameters
            // and no declared result arrive as the empty sequence.
            guard rawArgs.count == 3 else { throw Unsupported.head(head) }
            let parameters = try (rawArgs[0] as? [Any] ?? []).map { raw -> XPathIR.InlineParameter in
                guard let node = raw as? [String: Any], (node["h"] as? String) == "fn-param",
                      let parts = node["a"] as? [Any], let name = parts.first as? String else {
                    throw Unsupported.head("fn-param")
                }
                let type = try (parts.dropFirst().first as? [String: Any])
                    .flatMap { ($0["h"] as? String) == "seq-type" ? try wireSequenceType($0) : nil }
                return XPathIR.InlineParameter(name: name, type: type)
            }
            // XPath 3.1 §3.1.7: "It is a static error [err:XQST0039] for an
            // inline function expression to have more than one parameter
            // with the same name" — names as resolved (plan-0026 S4).
            var names = Set<String>()
            for parameter in parameters where !names.insert(parameter.name).inserted {
                throw XDMError(.XQST0039, "the parameter $\(parameter.name) is declared twice")
            }
            // The declared types are static: an unknown one is raised here,
            // not when an argument first fails to match it (FunctionCall-027).
            for parameter in parameters { try parameter.type?.requireKnownType() }
            let result = try (rawArgs[1] as? [String: Any])
                .flatMap { ($0["h"] as? String) == "seq-type" ? try wireSequenceType($0) : nil }
            try result?.requireKnownType()
            return .inlineFunction(parameters, result: result, body: try decode(rawArgs[2]))

        case "static-error":
            // The CL front end's own verdict — its parser refused the
            // text — crossing like any other decision it makes.
            throw XDMError(ErrorCode(rawArgs.first as? String ?? "XPST0003"),
                           "the CL parser refused the expression")

        case "lookup-op", "dynamic-call":
            // Only as a postfix inside a filter (decodeFilter).
            throw Unsupported.head(head)

        default:
            if let axis = Self.axes[head] {
                guard let testNode = rawArgs.first else { throw Unsupported.head(head) }
                return .step(axis, try nodeTest(testNode),
                             try rawArgs.dropFirst().map(decode))
            }
            return nil
        }
    }

    /// `(:FILTER primary postfix…)`: predicates, `?key` lookups and `(args)`
    /// calls in the order written, folded left so each applies to what
    /// the ones before it produced.
    func decodeFilter(_ rawArgs: [Any]) throws -> XPathIR {
        guard let first = rawArgs.first else { throw Unsupported.head("filter") }
        var expression = try decode(first)
        var predicates: [XPathIR] = []
        func flush() {
            if !predicates.isEmpty { expression = .filter(expression, predicates); predicates = [] }
        }
        for raw in rawArgs.dropFirst() {
            let node = raw as? [String: Any]
            switch node?["h"] as? String {
            case "lookup-op":
                flush()
                expression = .lookup(expression, try lookupKey(node?["a"] as? [Any] ?? []))
            case "dynamic-call":
                flush()
                expression = .dynamicCall(expression, try (node?["a"] as? [Any] ?? []).map(decode))
            default:
                predicates.append(try decode(raw))
            }
        }
        flush()
        return expression
    }

    private func lookupKey(_ args: [Any]) throws -> XPathIR.LookupKey {
        guard let key = args.first as? [String: Any], let head = key["h"] as? String else {
            throw Unsupported.head("lookup-op")
        }
        let keyArgs = key["a"] as? [Any] ?? []
        switch head {
        case "wildcard": return .wildcard
        case "integer":
            guard let n = keyArgs.first as? NSNumber else { throw Unsupported.head("lookup-op") }
            return .position(n.intValue)
        case "literal":
            guard let name = keyArgs.first as? String else { throw Unsupported.head("lookup-op") }
            return .name(name)
        case "paren":
            guard let inner = keyArgs.first else { return .expression(.emptySequence) }
            return .expression(try decode(inner))
        default:
            return .expression(try decode(key))
        }
    }

    static func isSchemaTest(_ node: [String: Any]) -> Bool {
        let keyword = ((node["a"] as? [Any])?.first as? [String: Any])?["h"] as? String
        return keyword == "schema-element" || keyword == "schema-attribute"
    }

    static func noSchemaDeclaration(_ name: [String: Any]) -> XDMError {
        let local = (name["a"] as? [Any])?.last as? String ?? "?"
        return XDMError(.XPST0008, "no schema declaration for \(local) is in scope")
    }

    /// An axis step's node test, resolved by the exporter.
    func nodeTest(_ raw: Any) throws -> NodeTest {
        guard let node = raw as? [String: Any], let head = node["h"] as? String else {
            throw Unsupported.head("node-test")
        }
        let args = node["a"] as? [Any] ?? []
        switch head {
        case "node": return .anyNode
        case "wildcard": return .wildcard
        case "literal":
            // the exporter writes a name test as a literal on a step whose
            // head is no 3.1 axis, the item axis's (cl plan-0334)
            guard let local = args.first as? String else { throw Unsupported.head("literal") }
            return .name(local)
        case "name":
            guard let local = args.first as? String else { throw Unsupported.head("name") }
            let uri = node["uri"] as? String ?? ""
            return uri.isEmpty ? .name(local) : .qname(namespaceURI: uri, localName: local)
        case "qname":
            let name = try Self.qName(node)
            // under 4.0 a written EQName stays an xs:QName selector for a
            // JNode (spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”), and matches an XNode as `.name'
            // would (plan-0053)
            if language40 { return .qname(namespaceURI: name.namespaceURI, localName: name.localName) }
            return name.namespaceURI.isEmpty ? .name(name.localName)
                : .qname(namespaceURI: name.namespaceURI, localName: name.localName)
        case "ns-wildcard":
            return .namespaceWildcard(try Self.resolvedURI(node))
        case "wildcard-local":
            guard let local = (args.first as? [String: Any]).flatMap({ ($0["a"] as? [Any])?.first as? String })
                    ?? args.first as? String else {
                throw Unsupported.head("wildcard-local")
            }
            return .anyNamespaceName(local)
        case "kind-test":
            guard let keyword = (args.first as? [String: Any])?["h"] as? String else {
                throw Unsupported.head("kind-test")
            }
            if keyword == "node" { return .anyNode }
            // XPath 4.0's xnode() as a step's node test (cl plan-0347)
            if keyword == "xnode", language40 { return .anyXNode }
            guard let kind = Self.kinds[keyword] else { throw Unsupported.head("kind-test:" + keyword) }
            // document-node(element(p:n)): the inner test's name is resolved
            // too, so an unbound prefix there is XPST0081 (version 3 writes
            // it as "name"; plan-0026 S2). The step still tests the kind.
            if let innerTest = node["inner"] as? [String: Any],
               let inner = innerTest["name"] as? [String: Any] {
                _ = try Self.qName(inner)
                if Self.isSchemaTest(innerTest) { throw Self.noSchemaDeclaration(inner) }
            }
            // schema-element(N), schema-attribute(N): with no schema there
            // are no declarations in scope, XPST0008 (XPath 3.1 §2.5.5.4;
            // K2-NameTest-37/38, K2-NodeTest-19; plan-0026 S4).
            if Self.isSchemaTest(node), let name = node["name"] as? [String: Any] {
                _ = try Self.qName(name)   // an unbound prefix is XPST0081 first
                throw Self.noSchemaDeclaration(name)
            }
            if let type = node["type"] as? [String: Any] {
                // element(N, T): a type outside xs: is not in the in-scope
                // schema types here (XPath 3.1 §2.5.5.3, XPST0008) — the
                // parser's rule, kept the same.
                if try Self.qName(type).namespaceURI != Constructors.namespaceURI {
                    throw XDMError(.XPST0008, "unknown type in a kind test")
                }
            }
            if kind == .element || kind == .attribute,
               let name = node["name"] as? [String: Any] {
                return .namedKind(kind, try Self.qName(name))
            }
            // processing-instruction(N): the exporter writes the target
            // apart (plan-0026 S4; it was dropped, and every PI matched).
            if kind == .processingInstruction, let target = node["target"] as? String {
                return .namedKind(kind, QName(namespaceURI: "", localName: target))
            }
            return .kind(kind)
        case "jnode-type" where language40:
            // spec:xpath-40#id-type-tests “Type Tests”: a JNodeType as a step's type test (plan-0053)
            let (key, type) = try jnodeTypeParts(args)
            return .jnodeType(key, type)
        case "dynamic-node-test" where language40:
            // XPath 4.0's DynamicNodeTest `{E}' (spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”, spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”)
            guard let e = args.first else { throw Unsupported.head("dynamic-node-test") }
            return .dynamic(DynamicNodeTest(expression: try decode(e)))
        default:
            throw Unsupported.head("node-test:" + head)
        }
    }

    /// `(:JNODE-TYPE key type)': key `*', `root' or `(:key constant)'; the
    /// type a seq-type, or the empty-sequence head for none (XPath 4.0
    /// spec:xpath-40#id-jnode-types “JNode Types”; plan-0053).
    func jnodeTypeParts(_ args: [Any]) throws -> (JNodeKey, SequenceType?) {
        // the production reader's (plan-0135: WireTypes)
        try Self.bridged { try WireTypes.jnodeTypeParts(args) }
    }

    /// `(:ATOMIC-TYPE prefix local)` with its resolved URI: an xs: type
    /// by local name, anything else XPST0051 (no other atomic types
    /// exist here), an unbound prefix XPST0081 — carried as a type the
    /// static phase rejected, as the parser does.
    func atomicItemType(_ node: [String: Any]) throws -> SequenceType.ItemType {
        // the production reader's type-name rule (plan-0135: WireTypes)
        try Self.bridged { try WireTypes.atomicItemType(node, language: language) }
    }

    static func plainLiteral(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let node = value as? [String: Any], (node["h"] as? String) == "literal" {
            return (node["a"] as? [Any])?.first as? String
        }
        return nil
    }
}

/// The documents of one export, parsed once each and shared by the
/// cases that read them: a source document is not modified by an XPath
/// expression, so one tree per file serves every case.
final class QT3Documents: @unchecked Sendable {
    let export: QT3Export
    private var parsed: [String: TreeNode] = [:]
    /// Declared URI (a <source uri> or <resource uri>) → path under the
    /// corpus, from every environment of the export.
    private(set) var declared: [String: String] = [:]
    /// Declared resource URI → its media type and encoding, the external
    /// information a server would send (QT3 <resource media-type encoding>).
    private(set) var resourceInfo: [String: (mediaType: String?, encoding: String?)] = [:]

    /// The library modules a case may load, where its row does not carry
    /// them: the universe's, from its supplement (qt3-universe-modules.json,
    /// tools/emit-universe-modules.py; plan-0038 P3) — case → (namespace,
    /// file), file → text.
    var moduleTables: [String: [(String, String)]] = [:]
    var moduleFiles: [String: String] = [:]

    init(_ export: QT3Export) {
        self.export = export
        for (name, env) in export.environments {
            // A relative declared URI ("mildred.json") is relative to the
            // test set it was declared in, whose cases' base is the set's
            // file under the virtual root ("file:///qt3tests/app/
            // UseCaseJSON.xml"): registered resolved too (plan-0019 S4).
            let set = name.split(separator: "#").first.map(String.init) ?? ""
            let setBase = export.virtualRoot + set + ".xml"
            for key in ["sources", "resources"] {
                for entry in env[key] as? [[String: Any]] ?? [] {
                    if let uri = entry["uri"] as? String, let file = entry["file"] as? String {
                        declared[uri] = file
                        let info = (entry["media-type"] as? String, entry["encoding"] as? String)
                        if key == "resources" { resourceInfo[uri] = info }
                        if !uri.contains(":") {
                            let resolved = QT3ConformanceTests.resolve(uri, against: setBase)
                            declared[resolved] = file
                            if key == "resources" { resourceInfo[resolved] = info }
                        }
                    }
                }
            }
        }
    }

    /// The URI a file of the corpus has: under the export's virtual root.
    func uri(of path: String) -> String { export.virtualRoot + path }

    /// The corpus path an absolute URI names, if any.
    func path(of uri: String) -> String? {
        if let file = declared[uri] { return file }
        if uri.hasPrefix(export.virtualRoot) {
            let path = String(uri.dropFirst(export.virtualRoot.count))
            // a file whose name has a `#' is named with `%23' (QT3
            // n_structure_trailing_%23; plan-0038 S6)
            if export.documents[path] == nil, let decoded = path.removingPercentEncoding,
               export.documents[decoded] != nil {
                return decoded
            }
            return path
        }
        return nil
    }

    /// Guards `parsed`: the XQuery run reads documents from several
    /// threads (plan-0038).
    private let lock = NSLock()

    func document(_ path: String, uri: String? = nil) throws -> TreeNode? {
        lock.lock(); defer { lock.unlock() }
        if uri == nil, let tree = parsed[path] { return tree }
        guard let data = export.documents[path] else { return nil }
        let tree = try XMLLoader.load(data: data)
        tree.documentURI = uri ?? self.uri(of: path)
        if uri == nil { parsed[path] = tree }
        return tree
    }
}

extension QT3ConformanceTests {

    static let predeclaredNamespaces: [String: String] = [
        "xml": "http://www.w3.org/XML/1998/namespace",
        "xs": "http://www.w3.org/2001/XMLSchema",
        "fn": "http://www.w3.org/2005/xpath-functions",
        "math": "http://www.w3.org/2005/xpath-functions/math",
        "map": "http://www.w3.org/2005/xpath-functions/map",
        "array": "http://www.w3.org/2005/xpath-functions/array",
        "err": "http://www.w3.org/2005/xqt-errors",
    ]

    /// The static context fn:load-xquery-module reads a case's library
    /// modules in: the case's module table (its row's "modules", else the
    /// supplement's), each file's text from the export's documents or the
    /// supplement, its URI under the virtual root.
    static func moduleContext(_ testCase: [String: Any], _ documents: QT3Documents) -> XQueryStaticContext {
        var sc = XQueryStaticContext()
        sc.baseURI = testCase["base"] as? String ?? ""
        sc.xml11 = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String == "1.1"
        let table = (testCase["modules"] as? [[String: Any]])?.compactMap { m -> (String, String)? in
            guard let uri = m["uri"] as? String, let file = m["file"] as? String else { return nil }
            return (uri, file)
        } ?? documents.moduleTables[testCase["name"] as? String ?? ""] ?? []
        sc.moduleTexts = { uri, _ in
            table.filter { $0.0 == uri }.compactMap { (_, file) in
                let text = documents.export.documents[file].map { String(decoding: $0, as: UTF8.self) }
                    ?? documents.moduleFiles[file]
                return text.map { XQueryModuleText(text: $0, baseURI: documents.uri(of: file)) }
            }
        }
        return sc
    }

    /// `reference` resolved against `base` (RFC 3986), as a string.
    static func resolve(_ reference: String, against base: String) -> String {
        if let url = URL(string: reference, relativeTo: URL(string: base)) {
            return url.absoluteString
        }
        return reference
    }

    /// The dynamic and static context one case runs in, built from its
    /// environment as the CL driver builds it (QT3-ENVIRONMENT-SPEC):
    /// the `.' source as the context item, `$name' sources and params as
    /// variables, documents and text resources found by URI, the
    /// namespaces, decimal formats, default collation and static base
    /// URI. What it cannot supply throws `Unsupported` with its name.
    func environment(for testCase: [String: Any], _ documents: QT3Documents,
                     regexCache: RegexCache) throws -> XPathEnvironment {
        var env = XPathEnvironment()
        // the run's language: the qt4tests run's F&O 4.0 functions and
        // regex dialect (plan-0046 S6), by the one value (plan-0051)
        env.language = language
        // fn:serialize's markup writer is the XSLT module's (plan-0019 S3).
        env.serializer = Serializer.xpathSerializer
        // ...and fn:transform's processor (plan-0028 S2)
        env.transformer = FnTransform.transform
        // ...and fn:load-xquery-module's (plan-0038 P3): the case's library
        // modules, as its row or the universe's supplement locates them
        env.xqueryModuleLoader = XQueryModule.moduleLoader(Self.moduleContext(testCase, documents))
        env.regexCache = regexCache
        env.staticNamespaces = Self.predeclaredNamespaces
        env.staticBaseURI = testCase["base"] as? String ?? ""
        if (testCase["xpath10"] as? Bool) == true {
            throw Unsupported.head("environment: xpath-1.0-compatibility")
        }
        var defaultCollation = testCase["default-collation"] as? String
        // Version 3: the xml-version the CL driver chose for the case.
        if let version = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String {
            env.xmlVersion = version
        }
        // ...and the default language it set (cl plan-0154; on the row since
        // cl plan-0220, decision 334): default-language-006's fr-CA
        if let language = (testCase["dependencies"] as? [String: Any])?["default-language"] as? String {
            env.defaultLanguage = language
        }
        // ...and the run's environment variables, the export header's (cl
        // plan-0231's "environment-variables", read since cl plan-0249), as
        // the CL driver binds FN::*ENVIRONMENT-VARIABLES* for every case
        env.environmentVariables = documents.export.environmentVariables

        let definition: [String: Any]
        if let id = testCase["env"] as? String {
            guard let found = documents.export.environments[id] else {
                throw Unsupported.head("environment: missing")
            }
            definition = found
        } else {
            definition = [:]
        }
        if let unmodelled = definition["unmodelled"] as? [String], !unmodelled.isEmpty {
            throw Unsupported.head("environment: " + unmodelled.joined(separator: ","))
        }
        if let base = definition["static-base-uri"] as? String {
            env.staticBaseURI = base
        }
        // The empty prefix is the default element namespace (a QT3
        // <namespace prefix=""/>), kept under "" as fn:resolve-QName and
        // xs:QName read it; the exporter has already resolved the names
        // in the IR, so nothing else consults it.
        for pair in definition["namespaces"] as? [[String]] ?? [] where pair.count == 2 {
            env.staticNamespaces[pair[0]] = pair[1]
        }
        // The prefixes the CL driver's XPath route binds behind the
        // environment's in an XQuery-only set (XQuery's predeclared `local',
        // `xsi'; cl plan-0220, decision 344): K-FunctionProlog-63's `local'
        for pair in testCase["static-namespaces"] as? [[String]] ?? [] where pair.count == 2 {
            if env.staticNamespaces[pair[0]] == nil { env.staticNamespaces[pair[0]] = pair[1] }
        }
        for collation in definition["collations"] as? [[String: Any]] ?? [] {
            if (collation["default"] as? Bool) == true, defaultCollation == nil {
                defaultCollation = collation["uri"] as? String
            }
        }
        if let uri = defaultCollation {
            // An unsupported collation is the conforming FOCH0002, which
            // the run counts in its own bucket.
            env.defaultCollation = try Collation.resolve(Self.resolve(uri, against: env.staticBaseURI))
            env.defaultCollationURI = uri
        }
        for format in definition["decimal-formats"] as? [[String: Any]] ?? [] {
            var decimal = DecimalFormat()
            for (property, value) in format["properties"] as? [String: String] ?? [:] {
                guard let first = value.first else { continue }
                switch property {
                case "decimal-separator": decimal.decimalSeparator = first
                case "grouping-separator": decimal.groupingSeparator = first
                case "exponent-separator": decimal.exponentSeparator = first
                case "minus-sign": decimal.minusSign = first
                case "percent": decimal.percent = first
                case "per-mille": decimal.perMille = first
                case "zero-digit": decimal.zeroDigit = first
                case "digit": decimal.digit = first
                case "pattern-separator": decimal.patternSeparator = first
                case "infinity": decimal.infinity = value
                case "NaN": decimal.notANumber = value
                default: break
                }
            }
            env.decimalFormats[format["name"] as? String ?? ""] = decimal
        }

        // Documents by URI: the sources' declared URIs and every file of
        // the export under its virtual root; text resources the same way.
        let base = env.staticBaseURI
        env.documentLookup = { reference in
            let absolute = Self.resolve(reference, against: base)
            guard let path = documents.path(of: absolute) else { return nil }
            return try documents.document(path)
        }
        env.textResources = { reference in
            let absolute = Self.resolve(reference, against: base)
            guard let path = documents.path(of: absolute),
                  let data = documents.export.documents[path] else { return nil }
            // A declared resource comes with its media type and encoding,
            // as a server would send them (plan-0026 S4).
            let info = documents.resourceInfo[absolute] ?? documents.resourceInfo[reference]
            return TextResource(bytes: [UInt8](data), mediaType: info?.mediaType, encoding: info?.encoding)
        }

        // Collections: each source file a document, under the
        // collection's URI ("" the default collection; plan-0019 S3); and
        // each query's value, evaluated as a param is, with no context item
        // (QT3 <collection><query>; plan-0038 S6).
        for collection in definition["collections"] as? [[String: Any]] ?? [] {
            var items: XDMSequence = []
            for file in collection["sources"] as? [String] ?? [] {
                guard let tree = try documents.document(file) else {
                    throw Unsupported.head("environment: collection file missing")
                }
                items.append(.node(tree))
            }
            for query in collection["queries"] as? [Any] ?? [] {
                var scope = env
                scope.contextItem = nil
                items.append(contentsOf: try XPathEvaluator.eval(try decode(query), scope))
            }
            env.collections[collection["uri"] as? String ?? ""] = items
        }
        // Version 3's "reads": what each literal URI the case passes to a
        // reading function names. A file is already a document under the
        // virtual root, and no file ("file": null) is already absent; a
        // directory's files are the collection of that URI, as the CL
        // engine's HANDLE-COLLECTION reads a directory.
        for read in testCase["reads"] as? [[String: Any]] ?? [] {
            guard let uri = read["uri"] as? String, let files = read["files"] as? [String] else { continue }
            var items: XDMSequence = []
            for file in files {
                guard let tree = try documents.document(file) else {
                    throw Unsupported.head("reads: collection file missing")
                }
                items.append(.node(tree))
            }
            env.collections[uri] = items
        }
        for source in definition["sources"] as? [[String: Any]] ?? [] {
            // A source with no role is only available by its URI: parsed
            // when fn:doc asks, so a malformed one is fn:doc's FODC0002,
            // not an error before the case runs (fn-doc-27/28; plan-0026 S4).
            guard source["role"] is String else { continue }
            guard let file = source["file"] as? String,
                  let tree = try documents.document(file, uri: source["uri"] as? String) else {
                throw Unsupported.head("environment: source file missing")
            }
            switch source["role"] as? String {
            case ".":
                env.contextItem = .node(tree)
                env.contextPosition = 1
                env.contextSize = 1
            case let role? where role.hasPrefix("$"):
                env.variables[String(role.dropFirst())] = [.node(tree)]
            default:
                break
            }
        }
        // Params: evaluated as the CL driver evaluates them, without a
        // context item, in order.
        for param in definition["params"] as? [[String: Any]] ?? [] {
            guard let name = param["name"] as? String else { continue }
            guard let node = param["ir"], !(node is NSNull) else {
                throw Unsupported.head("environment: param not translated")
            }
            var scope = env
            scope.contextItem = nil
            env.variables[name] = try XPathEvaluator.eval(try decode(node), scope)
        }
        if let item = definition["context-item"] as? [String: Any] {
            guard let node = item["ir"], !(node is NSNull) else {
                throw Unsupported.head("environment: context item not translated")
            }
            var scope = env
            scope.contextItem = nil
            let value = try XPathEvaluator.eval(try decode(node), scope)
            if value.count == 1 {
                env.contextItem = value[0]
                env.contextPosition = 1
                env.contextSize = 1
            }
        }
        return env
    }

    /// XPath 4.0's bindings (plan-0046 S6): each binding's value decoded
    /// here, its declared types read by the production reader and the forms
    /// built by the production builder (plan-0135: WireTypes.declaredType,
    /// WireTypes.bindingForm — a name that is no type XPST0051 when the case
    /// is read). Until plan-0135 this was a copy of WireDecoder.bindings40,
    /// its drop of a type it could not read included.
    func decodeBindings40(_ head: String, _ list: [Any], _ bodyNode: Any) throws -> XPathIR {
        var bindings: [WireBinding] = []
        for entry in list {
            guard let node = entry as? [String: Any], (node["h"] as? String) == "binding",
                  let parts = node["a"] as? [Any], parts.count >= 2, let name = parts[0] as? String else {
                throw Unsupported.head("binding")
            }
            var b = WireBinding(name: name, value: try decode(parts[1]))
            var i = 2
            while i + 1 < parts.count {
                let key = (parts[i] as? [String: Any])?["h"] as? String
                let raw = parts[i + 1]
                switch key {
                case "type": b.type = try Self.bridged { try WireTypes.declaredType(raw, language: language) }
                case "value-type": b.valueType = try Self.bridged { try WireTypes.declaredType(raw, language: language) }
                case "over": b.over = (raw as? [String: Any])?["h"] as? String
                case "value": b.valueName = raw as? String
                default: break
                }
                i += 2
            }
            bindings.append(b)
        }
        return WireTypes.bindingForm(head, bindings, body: try decode(bodyNode))
    }
}
