import Foundation
import XDM
import XDMGenerated
import XPath
import XQueryParser

/// A form this evaluator does not build yet (validate, an unknown head):
/// the query is refused by name, never run.
public struct XQueryNotSupported: Error, CustomStringConvertible {
    public let what: String
    public init(_ what: String) { self.what = what }
    public var description: String { "not supported: \(what)" }
}

/// The CL engine's IR, as XQueryParser writes it to the wire (the
/// exporter's IR->JSON, plan-0036), decoded into XPathIR (plan-0038 D2).
///
/// The XPath half is the QT3 bridge's rules (Tests/XPathTests/QT3Bridge.swift
/// and QT3ConformanceTests.decode), carried to XQueryParser's JSON, whose
/// numbers keep their text; the bridge itself stays where it is, so the
/// universe's route does not move. The XQuery half builds the forms of
/// XQueryForms.swift and NodeConstruction.swift. Names on the wire are
/// RESOLVED except a constructor's, which this resolves in the namespaces
/// in scope where the constructor is written (`scope`).
final class WireDecoder {
    let module: ModuleContext
    /// The namespaces in scope, innermost last: the module's statically
    /// known namespaces, then each enclosing direct constructor's
    /// declarations (XQuery 3.1 §3.9.1.2).
    var scope: [(prefix: String, uri: String)]
    /// The default element namespace in scope ("" none).
    var defaultElementNamespace: String
    /// The namespace declarations of the direct element constructors this
    /// expression is inside, innermost last: a constructed element holds
    /// them too (XQuery 3.1 §3.9.1.2).
    var enclosingDeclarations: [(String, String)] = []

    init(module: ModuleContext) {
        self.module = module
        self.scope = module.staticNamespaces
        self.defaultElementNamespace = module.defaultElementNamespace
    }

    // MARK: - Reading the wire

    static func head(_ j: JSON) -> String? { j["h"]?.string }
    static func args(_ j: JSON) -> [JSON] { j["a"]?.array ?? [] }

    /// A string written as itself or as `(:literal S)`.
    static func text(_ j: JSON?) -> String? {
        guard let j else { return nil }
        if let s = j.string { return s }
        if head(j) == "literal", let s = args(j).first?.string { return s }
        return nil
    }

    /// A bare keyword node `{"h":K,"a":[]}` with no other member.
    static func keyword(_ j: JSON) -> String? {
        guard case .object(let members) = j, members.count == 2,
              let h = j["h"]?.string, j["a"]?.array?.isEmpty == true else { return nil }
        return h
    }

    /// A keyword plist from ARGS: (key, value) pairs; nil when it is not one.
    static func plist(_ args: ArraySlice<JSON>) -> [(String, JSON)]? {
        var out: [(String, JSON)] = []
        var i = args.startIndex
        while i < args.endIndex {
            guard let k = keyword(args[i]), i + 1 < args.endIndex else { return nil }
            out.append((k, args[i + 1]))
            i += 2
        }
        return out
    }

    static func get(_ plist: [(String, JSON)], _ key: String) -> JSON? {
        plist.first { $0.0 == key }?.1
    }

    /// A list argument: an array, or `empty-sequence` (CL's NIL) for none.
    static func items(_ j: JSON?) -> [JSON] { j?.array ?? [] }

    static func isTrue(_ j: JSON?) -> Bool {
        guard let j else { return false }
        if case .bool(let b) = j { return b }
        if head(j) == "literal", case .bool(let b)? = args(j).first { return b }
        return false
    }

    static func unsupported(_ what: String) -> XQueryNotSupported { XQueryNotSupported(what) }

    // MARK: - Names

    /// A resolved name's URI, or XPST0081 for an unbound prefix.
    static func resolvedURI(_ j: JSON) throws -> String {
        if case .bool(true)? = j["unbound"] {
            throw XDMError(.XPST0081, "the prefix \(j["prefix"]?.string ?? "?") is not bound")
        }
        let uri = j["uri"]?.string ?? ""
        // XPath 3.1 §2.1.2: the xmlns namespace names nothing an
        // expression may use (eqname-910).
        if uri == "http://www.w3.org/2000/xmlns/" {
            throw XDMError(.XQST0070, "a name in the namespace \(uri)")
        }
        return uri
    }

    /// A `qname` node — `{"h":"qname","a":[prefix, local],"uri":…}`.
    static func qName(_ j: JSON?) throws -> QName {
        guard let j, head(j) == "qname", case let parts = args(j), parts.count == 2,
              let local = text(parts[1]) else {
            throw unsupported("qname")
        }
        return QName(namespaceURI: try resolvedURI(j), localName: local, prefix: text(parts[0]) ?? "")
    }

    /// A call's function, resolved in the module's function space: a
    /// declared function, or one of F&O's that XQuery's static context
    /// holds; anything else XPST0017.
    func resolveFunction(_ uri: String, _ local: String, _ arity: Int) throws -> FunctionID {
        if let id = module.declaredFunction(uri, local, arity) { return id }
        // an XPath 4.0 expression's static context holds F&O 4.0's
        // functions, which answer first for their name and arity
        let space = module.language.functions
        if module.language == .xpath40, let id = space.resolve(namespace: uri, localName: local, arity: arity),
           space.isLanguage40(id) {
            return id
        }
        // fn:put, the XQuery Update Facility's (XQUF 3.0 §6.1): REFUSED by
        // name where the host has granted no storage — no host of this
        // evaluator has — never a default (cl plan-0433 F3; cl plan-0490,
        // Rust's xquf-put-ungranted). Until then XPST0017.
        if uri == fnNamespace, local == "put", arity == 2 || arity == 3 {
            throw XQueryNotSupported("xquf-put-ungranted: fn:put stores a document, and the host has granted no storage (cl plan-0433 F3, plan-0444)")
        }
        guard DeclaredSignatures.inXPathStaticContext(uri, local, arity: arity),
              let id = space.resolve(namespace: uri, localName: local, arity: arity) else {
            throw XDMError(.XPST0017, "no function Q{\(uri)}\(local)#\(arity)")
        }
        return id
    }

    // MARK: - Expressions

    func decode(_ j: JSON) throws -> XPathIR {
        // a list where an expression belongs is its items in sequence
        // (a content list, a CL NIL written as [])
        if let list = j.array { return list.isEmpty ? .emptySequence : .sequence(try list.map(decode)) }
        guard let h = Self.head(j) else { throw Self.unsupported("malformed") }
        let a = Self.args(j)
        switch h {
        case "literal":
            if let s = a.first?.string { return .literal(s) }
            if case .bool(let b)? = a.first { return .boolean(b) }
            throw Self.unsupported("literal")
        case "integer":
            guard case .number(let text)? = a.first else { throw Self.unsupported("integer") }
            if let exact = Int64(text) { return .integer(exact) }
            guard BigInt(decimal: text) != nil else { throw Self.unsupported("integer") }
            // xs:integer is unbounded; XPathIR.integer is an Int64
            return .functionCall(try resolveFunction(Constructors.namespaceURI, "integer", 1),
                                 arguments: [.literal(text)])
        case "number":
            guard case .number(let text)? = a.first, let d = Double(text) else { throw Self.unsupported("number") }
            return .number(d)
        case "decimal":
            guard let text = a.first?.string ?? { if case .number(let t)? = a.first { return t } else { return nil } }()
            else { throw Self.unsupported("decimal") }
            return .decimal(try XSDNumber.decimalLiteral(text))
        case "empty-sequence":
            return .emptySequence
        case "context-item":
            return .contextItem
        case "sequence":
            return .sequence(try a.map(decode))
        case "call":
            return try call(j, a)
        case "+", "-", "*", "div", "idiv", "mod", "neg",
             "=", "/=", "<", "<=", ">", ">=",
             "eq", "ne", "lt", "le", "gt", "ge",
             "and", "or", "to", "string-concat", "simple-map", "pos":
            return try binary(h, try a.map(decode))
        case "if":
            guard a.count == 3 else { throw Self.unsupported(h) }
            return .if(try decode(a[0]), try decode(a[1]), try decode(a[2]))
        case "instance-of":
            guard a.count == 2, Self.head(a[1]) == "seq-type" else { throw Self.unsupported(h) }
            return .instanceOf(try decode(a[0]), try sequenceType(a[1]))
        case "named-fn-ref":
            return try namedFunctionRef(j, a)
        case "square-array":
            return .squareArray(try a.map(decode))
        case "curly-array":
            guard let operand = a.first else { return .curlyArray(.emptySequence) }
            return .curlyArray(try decode(operand))
        case "map-ctor":
            let entries: [(key: XPathIR?, value: XPathIR)] = try a.map { entry in
                guard Self.head(entry) == "map-entry", case let pair = Self.args(entry), pair.count == 2 else {
                    throw Self.unsupported("map-entry")
                }
                // XPath 4.0's keyless entry, `{ $m, … }' (plan-0051)
                if module.language == .xpath40, Self.head(pair[0]) == "entries" {
                    return (key: nil, value: try decode(pair[1]))
                }
                return (key: try decode(pair[0]), value: try decode(pair[1]))
            }
            if entries.contains(where: { $0.key == nil }) {
                return .extensionExpression(MapConstructor40(entries))
            }
            return .mapConstructor(entries.map { (key: $0.key!, value: $0.value) })
        case "filter":
            return try filter(a)
        case "variable":
            guard let name = a.first?.string else { throw Self.unsupported(h) }
            // resolved as `local' or `Q{uri}local'; a lexical prefix:local
            // is one whose prefix did not resolve
            if !name.hasPrefix("Q{"), let colon = name.firstIndex(of: ":") {
                throw XDMError(.XPST0081, "the prefix \(name[..<colon]) of $\(name) is not bound")
            }
            return .variable(name)
        case "for", "let", "some", "every":
            return try bindingForm(h, a)
        case "path":
            return .path(try a.map(decode))
        case "root":
            return .root
        case "is", "precedes", "follows", "union", "intersect", "except":
            let x = try a.map(decode)
            guard x.count == 2 else { throw Self.unsupported(h) }
            switch h {
            case "is": return .nodeIs(x[0], x[1])
            case "precedes": return .nodePrecedes(x[0], x[1])
            case "follows": return .nodeFollows(x[0], x[1])
            case "union": return .union(x[0], x[1])
            case "intersect": return .intersect(x[0], x[1])
            default: return .except(x[0], x[1])
            }
        case "cast", "castable":
            guard a.count == 2, Self.head(a[1]) == "single-type", case let parts = Self.args(a[1]),
                  let typeNode = parts.first else { throw Self.unsupported(h) }
            let optional = parts.count > 1 && Self.head(parts[1]) == "optional"
            let type = SequenceType(try castTarget(typeNode), optional ? .optional : .one)
            let e = try decode(a[0])
            return h == "cast" ? .castAs(e, type) : .castableAs(e, type)
        case "treat":
            guard a.count == 2, Self.head(a[1]) == "seq-type" else { throw Self.unsupported(h) }
            return .treatAs(try decode(a[0]), try sequenceType(a[1]))
        case "placeholder":
            return .argumentPlaceholder
        case "inline-fn":
            return try inlineFunction(a)
        case "static-error":
            throw XDMError(ErrorCode(a.first?.string ?? "XPST0003"), "the parser refused the query")
        case "lookup-op", "dynamic-call":
            // only as a postfix inside a filter
            throw Self.unsupported(h)
        case "in-scope-namespaces" where module.language == .xpath40,
             "default-element-namespace" where module.language == .xpath40:
            // XPath 4.0's namespace prolog: the expression's names were
            // written in the context the declarations make (plan-0046 S6)
            guard a.count == 2 else { throw Self.unsupported(h) }
            return try decode(a[1])
        case "is-not" where module.language == .xpath40, "precedes-or-is" where module.language == .xpath40,
             "follows-or-is" where module.language == .xpath40:
            // XPath 4.0's node comparisons (plan-0046 S6)
            guard a.count == 2, let e = XPathIR.binary40(h, try decode(a[0]), try decode(a[1])) else {
                throw Self.unsupported(h)
            }
            return e
        case "qname-literal" where module.language == .xpath40:
            // spec:xpath-40#id-qname-literals “QName Literals” (plan-0051): "an expression
            // that evaluates to a single item of type xs:QName"
            guard a.count == 2, let local = Self.text(a[1]) else { throw Self.unsupported(h) }
            let uri = try Self.resolvedURI(j)
            let prefix = Self.text(a[0]) ?? (Self.head(a[0]) == "uri" ? Self.args(a[0]).dropFirst().first.flatMap { Self.text($0) } : nil) ?? ""
            return .functionCall(try resolveFunction("http://www.w3.org/2005/xpath-functions", "QName", 2),
                                 arguments: [.literal(uri), .literal(prefix.isEmpty ? local : prefix + ":" + local)])
        case "pipeline" where module.language == .xpath40:
            // XPath 4.0's `A -> B' (plan-0046 S6)
            guard a.count == 2 else { throw Self.unsupported(h) }
            return .pipeline(try decode(a[0]), try decode(a[1]))
        case "but-with" where module.language == .xpath40:
            // XPath 4.0's `A but with B' (cl plan-0347)
            guard a.count == 2 else { throw Self.unsupported(h) }
            return .butWith(try decode(a[0]), try decode(a[1]))
        default:
            if let form = try xquery(h, j, a) { return form }
            if let axis = Self.axes[h] {
                guard let test = a.first else { throw Self.unsupported(h) }
                return .step(axis, try nodeTest(test), try a.dropFirst().map(decode))
            }
            throw Self.unsupported(h)
        }
    }

    func call(_ j: JSON, _ a: [JSON]) throws -> XPathIR {
        guard let name = j["name"]?.string else { throw Self.unsupported("call") }
        let uri = try Self.resolvedURI(j)
        guard module.language == .xpath40 else {
            let arguments = try a.map(decode)
            return .functionCall(try resolveFunction(uri, name, arguments.count), arguments: arguments)
        }
        // XPath 4.0's keyword arguments (plan-0046 S6), bound to the
        // function's parameters by FunctionSignatures40.bind
        var arguments: [XPathIR] = []
        var keywords: [(String, XPathIR)] = []
        for raw in a {
            if Self.head(raw) == "keyword-argument", case let kv = Self.args(raw), kv.count == 2,
               let keyword = Self.text(kv[0]) {
                keywords.append((keyword, try decode(kv[1])))
            } else {
                arguments.append(try decode(raw))
            }
        }
        // spec:fn-40#constructor-functions-for-xsd-types “Constructor functions for XML Schema built-in atomic types”:
        // "xs:integer ( $value as xs:anyAtomicType? := . )"
        // and the like — the keyword `value', and no argument the context
        // value
        if uri == Constructors.namespaceURI {
            if let k = keywords.first, keywords.count == 1, k.0 == "value", arguments.isEmpty {
                arguments = [k.1]
                keywords = []
            } else if !keywords.isEmpty {
                throw XDMError(.XPST0017, "a constructor function's one parameter is $value")
            } else if arguments.isEmpty {
                arguments = [.contextItem]
            }
        }
        if !keywords.isEmpty {
            guard let bound = try FunctionSignatures40.bind(
                    namespace: uri, localName: name, positional: arguments, keywords: keywords,
                    resolve: { try self.resolveFunction($0, $1, $2) }) else {
                throw Self.unsupported("keyword-argument")
            }
            arguments = bound
        }
        return .functionCall(try resolveFunction(uri, name, arguments.count), arguments: arguments)
    }

    func namedFunctionRef(_ j: JSON, _ a: [JSON]) throws -> XPathIR {
        guard a.count == 2, case .number(let text)? = Self.args(a[1]).first else {
            throw Self.unsupported("named-fn-ref")
        }
        // an arity this implementation cannot hold is its integer limit
        guard let arity = Int(text) else {
            throw XDMError(.FOAR0002, "the arity \(text) is past this implementation's integers")
        }
        guard let local = j["name"]?.string else { throw Self.unsupported("named-fn-ref") }
        return .namedFunctionRef(try resolveFunction(try Self.resolvedURI(j), local, arity), arity: arity)
    }

    func binary(_ h: String, _ x: [XPathIR]) throws -> XPathIR {
        if (h == "-" || h == "neg") && x.count == 1 { return .negate(x[0]) }
        if (h == "+" || h == "pos") && x.count == 1 { return .positive(x[0]) }
        guard x.count == 2 else { throw Self.unsupported(h) }
        let (l, r) = (x[0], x[1])
        switch h {
        case "+": return .add(l, r)
        case "-": return .subtract(l, r)
        case "*": return .multiply(l, r)
        case "div": return .divide(l, r)
        case "idiv": return .integerDivide(l, r)
        case "mod": return .modulo(l, r)
        case "=": return .generalEqual(l, r)
        case "/=": return .generalNotEqual(l, r)
        case "<": return .generalLessThan(l, r)
        case "<=": return .generalLessOrEqual(l, r)
        case ">": return .generalGreaterThan(l, r)
        case ">=": return .generalGreaterOrEqual(l, r)
        case "eq": return .valueEqual(l, r)
        case "ne": return .valueNotEqual(l, r)
        case "lt": return .valueLessThan(l, r)
        case "le": return .valueLessOrEqual(l, r)
        case "gt": return .valueGreaterThan(l, r)
        case "ge": return .valueGreaterOrEqual(l, r)
        case "and": return .and(l, r)
        case "or": return .or(l, r)
        case "to": return .range(l, r)
        case "string-concat": return .stringConcat(l, r)
        case "simple-map": return .simpleMap(l, r)
        default: throw Self.unsupported(h)
        }
    }

    /// XPath's for, let, some and every: `(:for ((:binding n e)…) body)`.
    func bindingForm(_ h: String, _ a: [JSON]) throws -> XPathIR {
        guard a.count == 2, let list = a[0].array else { throw Self.unsupported(h) }
        if module.language == .xpath40, list.contains(where: { Self.args($0).count > 2 }) {
            return try bindings40(h, list, a[1])
        }
        let bindings = try list.map { entry -> XPathIR.Binding in
            guard Self.head(entry) == "binding", case let parts = Self.args(entry), parts.count == 2 || parts.count == 4,
                  let name = parts[0].string else { throw Self.unsupported("binding") }
            // a quantified binding's declared type (XQuery 3.1 §3.16): each
            // item it binds must match it — the binding's own, which the
            // engine applies (plan-0135; an extension expression around the
            // value until then)
            let type = parts.count == 4 ? try declaredType(parts[3]) : nil
            return XPathIR.Binding(name: try Self.bindingName(name), value: try decode(parts[1]), type: type)
        }
        let body = try decode(a[1])
        switch h {
        case "for": return .for(bindings, body)
        case "let": return .let(bindings, body)
        case "some": return .some(bindings, body)
        default: return .every(bindings, body)
        }
    }

    /// A binding's name as resolved: `local' or `Q{uri}local'; a lexical
    /// prefix:local's prefix did not resolve (XPST0081).
    static func bindingName(_ name: String) throws -> String {
        if !name.hasPrefix("Q{"), let colon = name.firstIndex(of: ":") {
            throw XDMError(.XPST0081, "the prefix \(name[..<colon]) of $\(name) is not bound")
        }
        return name
    }

    /// `(:filter primary postfix…)`: predicates, `?key` lookups and `(args)`
    /// calls in the order written, folded left.
    func filter(_ a: [JSON]) throws -> XPathIR {
        guard let first = a.first else { throw Self.unsupported("filter") }
        var e = try decode(first)
        var predicates: [XPathIR] = []
        func flush() {
            if !predicates.isEmpty { e = .filter(e, predicates); predicates = [] }
        }
        for raw in a.dropFirst() {
            switch Self.head(raw) {
            case "lookup-op":
                flush()
                e = .lookup(e, try lookupKey(Self.args(raw)))
            case "dynamic-call":
                flush()
                e = .dynamicCall(e, try Self.args(raw).map(decode))
            default:
                predicates.append(try decode(raw))
            }
        }
        flush()
        return e
    }

    func lookupKey(_ a: [JSON]) throws -> XPathIR.LookupKey {
        guard let key = a.first, let h = Self.head(key) else { throw Self.unsupported("lookup-op") }
        let k = Self.args(key)
        switch h {
        case "wildcard": return .wildcard
        case "integer":
            guard case .number(let text)? = k.first, let n = Int(text) else {
                // a position past Int: no array has it
                if case .number? = k.first { return .expression(try decode(key)) }
                throw Self.unsupported("lookup-op")
            }
            return .position(n)
        case "literal":
            guard let name = k.first?.string else { throw Self.unsupported("lookup-op") }
            return .name(name)
        case "paren":
            guard let inner = k.first else { return .expression(.emptySequence) }
            return .expression(try decode(inner))
        default:
            return .expression(try decode(key))
        }
    }

    /// ARGS without a trailing `:annotations (…)' pair: an inline
    /// function's or a function test's annotations, which XQuery 3.1
    /// gives no meaning beyond %public and %private (§4.15).
    static func withoutAnnotations(_ a: [JSON]) -> [JSON] {
        guard a.count >= 2, keyword(a[a.count - 2]) == "annotations" else { return a }
        return Array(a.dropLast(2))
    }

    func inlineFunction(_ annotated: [JSON]) throws -> XPathIR {
        let a = Self.withoutAnnotations(annotated)
        guard a.count == 3 else { throw Self.unsupported("inline-fn") }
        let parameters = try (a[0].array ?? []).map { raw -> XPathIR.InlineParameter in
            guard Self.head(raw) == "fn-param", case let parts = Self.args(raw), let name = parts.first?.string else {
                throw Self.unsupported("fn-param")
            }
            let type = try parts.dropFirst().first.flatMap { Self.head($0) == "seq-type" ? try sequenceType($0) : nil }
            return XPathIR.InlineParameter(name: try Self.bindingName(name), type: type)
        }
        // XPath 3.1 §3.1.7: two parameters of one name, XQST0039
        var names = Set<String>()
        for p in parameters where !names.insert(p.name).inserted {
            throw XDMError(.XQST0039, "the parameter $\(p.name) is declared twice")
        }
        for p in parameters { try p.type?.requireKnownType() }
        let result = try Self.head(a[1]) == "seq-type" ? sequenceType(a[1]) : nil
        try result?.requireKnownType()
        return .inlineFunction(parameters, result: result, body: try decode(a[2]))
    }

    // MARK: - Node tests and types

    static let axes: [String: Axis] = [
        "child": .child, "descendant": .descendant, "descendant-or-self": .descendantOrSelf,
        "parent": .parent, "ancestor": .ancestor, "ancestor-or-self": .ancestorOrSelf,
        "following-sibling": .followingSibling, "preceding-sibling": .precedingSibling,
        "following": .following, "preceding": .preceding, "self": .selfAxis,
        "attribute": .attribute, "namespace": .namespace,
        // XPath 4.0's item axis (cl plan-0347)
        "item": .item,
    ]

    static let kinds: [String: NodeKind] = [
        "text": .text, "comment": .comment, "processing-instruction": .processingInstruction,
        "element": .element, "attribute": .attribute, "document-node": .document,
        "namespace-node": .namespace, "schema-element": .element, "schema-attribute": .attribute,
    ]

    /// A kind test's name: a `qname' node, or nil for none or the
    /// wildcard (`element(*)' writes its name as "*").
    static func testName(_ j: JSON?) -> JSON? {
        guard let j, j.string == nil else { return nil }
        return j
    }

    /// A kind test's type name, `element(N, T)': written as "type", or for
    /// an attribute test as a second "name" (the exporter's spelling).
    static func testType(_ j: JSON) -> JSON? {
        if let t = j["type"] { return t }
        guard case .object(let members) = j else { return nil }
        let names = members.filter { $0.0 == "name" }
        return names.count > 1 ? names[1].1 : nil
    }

    /// XPST0008 for a type a kind test names that is not among the
    /// in-scope schema types (XPath 3.1 §2.5.5.3): no schema is imported,
    /// so only the xs: types are.
    static func checkTestType(_ j: JSON) throws {
        guard let type = testType(j) else { return }
        let q = try qName(type)
        let known = q.namespaceURI == Constructors.namespaceURI
            && (AtomicTypes.baseType[q.localName] != nil
                || ["anyType", "untyped", "anySimpleType", "anyAtomicType", "untypedAtomic",
                    "NMTOKENS", "IDREFS", "ENTITIES"].contains(q.localName))
        if !known { throw XDMError(.XPST0008, "the type \(q.lexicalForm) of a kind test is not a known schema type") }
    }

    /// A processing-instruction() test's target: an NCName once its
    /// whitespace is normalized, else XPTY0004 (XPath 3.1 §2.5.5.2).
    static func piTarget(_ j: JSON) throws -> String? {
        guard let t = j["target"]?.string else { return nil }
        let target = t.split(whereSeparator: { " \t\n\r".contains($0) }).joined(separator: " ")
        guard XMLNameChars.isNCName(target) else {
            throw XDMError(.XPTY0004, "the processing-instruction() target \(t) is not an NCName")
        }
        return target
    }

    static func isSchemaTest(_ j: JSON) -> Bool {
        let k = args(j).first.flatMap(head)
        return k == "schema-element" || k == "schema-attribute"
    }

    static func noSchemaDeclaration(_ name: JSON) -> XDMError {
        XDMError(.XPST0008, "no schema declaration for \(text(args(name).last) ?? "?") is in scope")
    }

    func nodeTest(_ j: JSON) throws -> NodeTest {
        guard let h = Self.head(j) else { throw Self.unsupported("node-test") }
        let a = Self.args(j)
        switch h {
        case "node": return .anyNode
        case "wildcard": return .wildcard
        case "literal":
            // a name test on a step whose head is no 3.1 axis, the item
            // axis's, is a literal on the wire (cl plan-0347)
            guard let local = a.first?.string else { throw Self.unsupported("literal") }
            return .name(local)
        case "name":
            guard let local = a.first?.string else { throw Self.unsupported("name") }
            let uri = j["uri"]?.string ?? ""
            return uri.isEmpty ? .name(local) : .qname(namespaceURI: uri, localName: local)
        case "qname":
            let name = try Self.qName(j)
            // under 4.0 a written EQName stays an xs:QName selector for a
            // JNode (spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”), and matches an XNode as `.name'
            // would (plan-0053)
            if module.language == .xpath40 { return .qname(namespaceURI: name.namespaceURI, localName: name.localName) }
            return name.namespaceURI.isEmpty ? .name(name.localName)
                : .qname(namespaceURI: name.namespaceURI, localName: name.localName)
        case "ns-wildcard":
            return .namespaceWildcard(try Self.resolvedURI(j))
        case "wildcard-local":
            guard let local = a.first.flatMap({ Self.text($0) ?? Self.args($0).first?.string }) else {
                throw Self.unsupported("wildcard-local")
            }
            return .anyNamespaceName(local)
        case "kind-test":
            guard let k = a.first.flatMap(Self.head) else { throw Self.unsupported("kind-test") }
            if k == "node" { return .anyNode }
            // XPath 4.0's xnode() as a step's node test (cl plan-0347)
            if k == "xnode", module.language == .xpath40 { return .anyXNode }
            guard let kind = Self.kinds[k] else { throw Self.unsupported("kind-test:" + k) }
            if let inner = j["inner"], let name = Self.testName(inner["name"]) {
                _ = try Self.qName(name)
                if Self.isSchemaTest(inner) { throw Self.noSchemaDeclaration(name) }
            }
            if Self.isSchemaTest(j), let name = Self.testName(j["name"]) {
                _ = try Self.qName(name)
                throw Self.noSchemaDeclaration(name)
            }
            try Self.checkTestType(j)
            if kind == .element || kind == .attribute, let type = Self.testType(j) {
                // element(N, T), attribute(N, T): T must be the node's
                // annotation or an ancestor of it
                let name = try Self.testName(j["name"]).map(Self.qName)
                return .typed(kind, name, type: try Self.qName(type))
            }
            if kind == .element || kind == .attribute, let name = Self.testName(j["name"]) {
                return .namedKind(kind, try Self.qName(name))
            }
            if kind == .processingInstruction, let target = try Self.piTarget(j) {
                return .namedKind(kind, QName(namespaceURI: "", localName: target))
            }
            return .kind(kind)
        case "jnode-type" where module.language == .xpath40:
            // spec:xpath-40#id-type-tests “Type Tests”: a JNodeType as a step's type test (plan-0053)
            let (key, type) = try jnodeTypeParts(a)
            return .jnodeType(key, type)
        case "dynamic-node-test" where module.language == .xpath40:
            // XPath 4.0's DynamicNodeTest `{E}' (spec:xpath-40#id-selectors-for-xnodes “Selectors for XNodes”, spec:xpath-40#id-selectors-for-JNodes “Selectors for JNodes”)
            guard let e = a.first else { throw Self.unsupported("dynamic-node-test") }
            return .dynamic(DynamicNodeTest(expression: try decode(e)))
        default:
            throw Self.unsupported("node-test:" + h)
        }
    }

    /// `(:JNODE-TYPE key type)': key `*', `root' or `(:key constant)'; the
    /// type a seq-type, or the empty-sequence head for none (XPath 4.0
    /// spec:xpath-40#id-jnode-types “JNode Types”; plan-0053).
    func jnodeTypeParts(_ a: [JSON]) throws -> (JNodeKey, SequenceType?) {
        guard a.count == 2 else { throw Self.unsupported("jnode-type") }
        let key: JNodeKey
        switch Self.head(a[0]) {
        case "*": key = .wildcard
        case "root": key = .root
        case "key":
            guard let constant = Self.args(a[0]).first else { throw Self.unsupported("jnode-type") }
            if let h = Self.head(constant), h == "true" || h == "false" {
                key = .key(.boolean(h == "true"))
                break
            }
            switch try decode(constant) {
            case .literal(let s): key = .key(.string(s))
            case .integer(let n): key = .key(.number(.integer(BigInt(n))))
            case .decimal(let d): key = .key(.number(.decimal(d)))
            case .number(let d): key = .key(.number(.double(d)))
            case .boolean(let b): key = .key(.boolean(b))
            case .negate(.integer(let n)): key = .key(.number(.integer(BigInt(-n))))
            default: throw Self.unsupported("jnode-type")
            }
        default: throw Self.unsupported("jnode-type")
        }
        if Self.head(a[1]) == "empty-sequence" { return (key, nil) }
        return (key, try sequenceType(a[1]))
    }

    /// `(:atomic-type prefix local)` with its resolved URI.
    func atomicItemType(_ j: JSON) throws -> SequenceType.ItemType {
        guard Self.head(j) == "atomic-type", let local = Self.text(Self.args(j).last) else {
            throw Self.unsupported("atomic-type")
        }
        if case .bool(true)? = j["unbound"] {
            return .staticallyInvalid(.XPST0081, "\(j["prefix"]?.string ?? "?"):\(local)")
        }
        if let uri = j["uri"]?.string, uri != Constructors.namespaceURI {
            // spec:xpath-40#id-labeled-record-types “Labeled Record Types” (plan-0130): F&O 4.0's built-in labeled
            // record types are in every 4.0 static context, in the fn
            // namespace; under 3.1, which has no record types, the name is
            // the XPST0051 it was, as the CL engine answers
            if uri == fnNamespace, module.language == .xpath40, BuiltInRecords.names.contains(local) {
                return .labeledRecord(local)
            }
            return .staticallyInvalid(.XPST0051, "Q{\(uri)}\(local)")
        }
        if j["uri"] == nil {
            // the exporter writes every resolved atomic type with its URI;
            // an unprefixed one with none is in no namespace (no default
            // element/type namespace bound)
            return .staticallyInvalid(.XPST0051, local)
        }
        if local != "anyAtomicType", AtomicTypes.baseType[local] == nil,
           !["numeric", "error"].contains(local) {
            return .staticallyInvalid(.XPST0051, "xs:\(local)")
        }
        return .atomic(local)
    }

    /// A cast's or castable's target as an item type, before a cast's own
    /// rule: XPath 4.0's choice, enumeration and record types, an array or
    /// map test (spec:xpath-40#casting-to-array “Casting to an Array Type”, .6), else an atomic type.
    func castItemType(_ j: JSON) throws -> SequenceType.ItemType {
        if module.language == .xpath40, Self.head(j) == "choice-type" || Self.head(j) == "enum-type"
            || Self.head(j) == "record-type" {
            return try itemType40(j)
        }
        if module.language == .xpath40, Self.head(j) == "array-test" || Self.head(j) == "map-test" {
            return try sequenceType(.object([("h", .string("seq-type")), ("a", .array([j]))])).itemType
        }
        return try atomicItemType(j)
    }

    /// A cast's or castable's target type, with XQuery's codes (XQuery 3.1
    /// §3.18.3): xs:anySimpleType, xs:anyAtomicType and xs:NOTATION are
    /// XPST0080; a name that is not a simple type in scope, XQST0052.
    func castTarget(_ j: JSON) throws -> SequenceType.ItemType {
        if module.language == .xpath40, ["choice-type", "enum-type", "record-type", "array-test", "map-test"]
            .contains(Self.head(j) ?? "") {
            return try castItemType(j)
        }
        // a built-in record type's name is a cast target under 4.0 (XPath 4.0
        // spec:xpath-40#casting-to-record “Casting to a Record Type”: "the name of a labeled record type"; plan-0136, the
        // static error it was since plan-0130 until then); castItemType reads
        // one only under 4.0
        let t = try castItemType(j)
        guard case .staticallyInvalid(let code, let what) = t, code == .XPST0051 else {
            if case .atomic(let local) = t, local == "anyAtomicType" || local == "NOTATION" {
                return .staticallyInvalid(.XPST0080, "xs:\(local)")
            }
            return t
        }
        if what == "xs:anySimpleType" { return .staticallyInvalid(.XPST0080, what) }
        return .staticallyInvalid(.XQST0052, what)
    }

    /// `(:seq-type item-type occurrence?)`.
    func sequenceType(_ j: JSON) throws -> SequenceType {
        let parts = Self.args(j)
        guard let item = parts.first, let ih = Self.head(item) else { throw Self.unsupported("seq-type") }
        let ia = ih == "function-test" ? Self.withoutAnnotations(Self.args(item)) : Self.args(item)
        var itemType: SequenceType.ItemType
        switch ih {
        case "choice-type" where module.language == .xpath40, "enum-type" where module.language == .xpath40,
             "record-type" where module.language == .xpath40:
            itemType = try itemType40(item)
        case "jnode-type" where module.language == .xpath40:
            // spec:xpath-40#id-jnode-types “JNode Types” (plan-0053)
            let (key, type) = try jnodeTypeParts(ia)
            itemType = .jnode(key, type)
        case "atomic-type":
            itemType = try atomicItemType(item)
        case "map-test":
            if ia.isEmpty {
                itemType = .map(key: nil, value: nil)
            } else if ia.count == 2 {
                switch try atomicItemType(ia[0]) {
                case .atomic(let k): itemType = .map(key: k, value: try sequenceType(ia[1]))
                case .staticallyInvalid(let code, let what): itemType = .staticallyInvalid(code, what)
                default: throw Self.unsupported("map-test")
                }
            } else {
                throw Self.unsupported("map-test")
            }
        case "array-test":
            itemType = .array(try ia.first.map(sequenceType))
        case "function-test":
            if ia.first.flatMap(Self.head) == "wildcard" {
                itemType = .function(.wildcard)
            } else if ia.count == 2 {
                let params: [JSON] = ia[0].array ?? (Self.head(ia[0]) == "empty-sequence" ? [] : [ia[0]])
                itemType = .function(.typed(parameters: try params.map(sequenceType),
                                            result: try sequenceType(ia[1])))
            } else {
                throw Self.unsupported("function-test")
            }
        case "parenthesized", "paren":
            guard let inner = ia.first else { throw Self.unsupported(ih) }
            let t = try sequenceType(.object([("h", .string("seq-type")), ("a", .array([inner]))]))
            itemType = t.itemType
        case "kind-test":
            guard let k = ia.first.flatMap(Self.head) ?? ia.first?.string else { throw Self.unsupported("kind-test") }
            do {
                try Self.checkTestType(item)
            } catch let e as XDMError {
                itemType = .staticallyInvalid(e.code, e.message)
                break
            }
            if Self.isSchemaTest(item), let name = Self.testName(item["name"]) {
                _ = try Self.qName(name)
                itemType = .staticallyInvalid(.XPST0008, "no schema declaration is in scope")
                break
            }
            if let kind = Self.kinds[k], kind == .element || kind == .attribute || kind == .document {
                let inner = Self.testName(item["inner"]?["name"])
                if let name = kind == .document ? inner : Self.testName(item["name"]) {
                    itemType = .namedNode(kind, try Self.qName(name))
                    break
                }
            }
            if k == "processing-instruction", let target = try Self.piTarget(item) {
                itemType = .namedNode(.processingInstruction, QName(localName: target))
                break
            }
            switch k {
            case "item": itemType = .anyItem
            case "empty-sequence": itemType = .emptySequence
            case "node": itemType = .node(nil)
            // XPath 4.0's xnode() (cl plan-0347)
            case "xnode" where module.language == .xpath40: itemType = .xnode
            case "element": itemType = .node(.element)
            case "attribute": itemType = .node(.attribute)
            case "text": itemType = .node(.text)
            case "comment": itemType = .node(.comment)
            case "document-node": itemType = .node(.document)
            case "processing-instruction": itemType = .node(.processingInstruction)
            case "namespace-node": itemType = .node(.namespace)
            case "schema-element": itemType = .node(.element)
            case "schema-attribute": itemType = .node(.attribute)
            default: throw Self.unsupported("kind-test:" + k)
            }
        default:
            throw Self.unsupported(ih)
        }
        var occurrence = SequenceType.Occurrence.one
        if parts.count > 1 {
            switch Self.head(parts[1]) ?? parts[1].string ?? "" {
            case "?": occurrence = .optional
            case "*": occurrence = .zeroOrMore
            case "+": occurrence = .oneOrMore
            default: break
            }
        }
        return SequenceType(itemType, occurrence)
    }

    /// XPath 4.0's choice and enumeration item types (plan-0051): `(A | B |
    /// …)', each alternative any item type; `enum("a", …)'.
    func itemType40(_ j: JSON) throws -> SequenceType.ItemType {
        let a = Self.args(j)
        if Self.head(j) == "record-type" {
            // `record(*)', or each field as the writer spells a list headed
            // by a string: {"h":"call","name":N,"a":[T]}
            if a.count == 1, Self.head(a[0]) == "wildcard" { return .record(nil) }
            return .record(try a.map {
                guard let name = $0["name"]?.string, let t = Self.args($0).first else { throw Self.unsupported("record-type") }
                return SequenceType.RecordField(name: name, type: try sequenceType(t))
            })
        }
        if Self.head(j) == "enum-type" {
            return .enumeration(try a.map { guard let s = Self.text($0) else { throw Self.unsupported("enum-type") }; return s })
        }
        return .choice(try a.map { try sequenceType(.object([("h", .string("seq-type")), ("a", .array([$0]))])).itemType })
    }

    /// A declared type (a variable's, a parameter's): its names must exist.
    func declaredType(_ j: JSON?) throws -> SequenceType? {
        guard let j, Self.head(j) == "seq-type" else { return nil }
        let t = try sequenceType(j)
        try t.requireKnownType()
        return t
    }
}
