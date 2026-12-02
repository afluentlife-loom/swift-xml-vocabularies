import XDM

// A full-syntax RELAX NG schema read into the intermediate tree (IR): the CL
// engine's simplify.lisp, first half. The IR already carries each element's
// inherited ns / datatypeLibrary / base (§4.3, §4.5, §4.9) and has §4.1
// (annotations), §4.2 (whitespace), §4.8, §4.10 (names), §4.11 (div),
// §4.12–§4.15 (arity, mixed, optional, zeroOrMore) applied; §4.6/§4.7 load
// external schemas through the resolver. §3 (full syntax) is enforced on the
// way in.

let rngNamespace = "http://relaxng.org/ns/structure/1.0"
let xmlnsNamespace = "http://www.w3.org/2000/xmlns"

/// The IR: the CL engine's `(:element NC P)` … lists. An element carries an
/// identity (`id`) because §4.19 hoists each inline element ONCE, however
/// many times the define it sits in is inlined.
indirect enum IR {
    case element(id: Int, NameClass, IR)
    case attribute(NameClass, IR)
    case group(IR, IR)
    case interleave(IR, IR)
    case choice(IR, IR)
    case oneOrMore(IR)
    case list(IR)
    case empty
    case text
    case notAllowed
    case data(any RelaxNGDatatype, [RelaxNGParameter], except: IR?)
    case value(any RelaxNGDatatype, String, SchemaNamespaceContext)
    case ref(String)
    case parentRef(String)
    case grammar([Component])

    var isNotAllowed: Bool { if case .notAllowed = self { return true } else { return false } }
    var isEmpty: Bool { if case .empty = self { return true } else { return false } }
}

/// A grammar's content after §4.11 flattened its divs.
enum Component {
    case start(combine: String?, IR)
    case define(name: String, combine: String?, IR)
}

/// The inherited context (§4.3 datatypeLibrary, §4.5 base, §4.9 ns). A nil
/// ns means "not yet given" — an externalRef'd or included root whose own
/// ns attribute is then taken.
struct Inherited {
    var ns: String?
    var datatypeLibrary: String
    var base: String
}

// MARK: - The schema document, as §3 sees it

extension XDMNode {
    var localName: String { nodeName?.localName ?? "" }
    var namespace: String { nodeName?.namespaceURI ?? "" }
    var isElement: Bool { nodeKind == .element }

    /// The value of the no-namespace attribute NAME, or nil.
    func attribute(_ name: String) -> String? {
        attributes.first { $0.localName == name && $0.namespace.isEmpty }?.stringValue
    }

    var xmlBase: String? {
        attributes.first { $0.localName == "base" && $0.namespace == xmlNamespace }?.stringValue
    }

    /// The element itself, or a document's element child.
    var documentElement: (any XDMNode)? {
        nodeKind == .document ? children.first { $0.isElement } : self
    }
}

/// §3: which attributes each element may carry.
private let allowedAttributes: [String: Set<String>] = {
    let common: Set<String> = ["ns", "datatypeLibrary"]
    var table: [String: Set<String>] = [:]
    for name in ["group", "interleave", "choice", "optional", "zeroOrMore", "oneOrMore", "list", "mixed",
                 "empty", "text", "notAllowed", "grammar", "except", "div", "name", "anyName", "nsName"] {
        table[name] = common
    }
    for name in ["element", "attribute", "ref", "parentRef", "param"] { table[name] = common.union(["name"]) }
    for name in ["value", "data"] { table[name] = common.union(["type"]) }
    for name in ["externalRef", "include"] { table[name] = common.union(["href"]) }
    table["start"] = common.union(["combine"])
    table["define"] = common.union(["name", "combine"])
    return table
}()

private let textOnlyElements: Set<String> = ["value", "param", "name"]
private let nameClassElements: Set<String> = ["name", "anyName", "nsName", "choice"]

func checkAttributes(_ n: any XDMNode) throws {
    let allowed = allowedAttributes[n.localName] ?? []
    for a in n.attributes {
        if a.namespace.isEmpty && !allowed.contains(a.localName) {
            throw fail("3", "attribute \(a.localName) is not allowed on \(n.localName)")
        }
        // an attribute IN the RELAX NG namespace is not an annotation (§4.1
        // drops only foreign ones) and no RELAX NG attribute is qualified
        if a.namespace == rngNamespace {
            throw fail("3", "qualified RELAX NG attribute \(a.localName) on \(n.localName)")
        }
    }
}

/// The RELAX NG element children of N (§4.1: foreign elements are
/// annotations and dropped). Non-whitespace text is an error (§3) except in
/// value, param and name.
func rngChildren(_ n: any XDMNode) throws -> [any XDMNode] {
    var out: [any XDMNode] = []
    let textOnly = textOnlyElements.contains(n.localName)
    for c in n.children {
        switch c.nodeKind {
        case .element:
            if textOnly {
                // text-only content: even a foreign element is an error
                if n.namespace == rngNamespace { throw fail("3", "\(n.localName) holds text only") }
            } else if c.namespace == rngNamespace {
                out.append(c)
            }
        case .text:
            if !textOnly && !isWhitespace(c.stringValue) {
                throw fail("3", "text is not allowed in \(n.localName)")
            }
        default:
            break
        }
    }
    return out
}

/// RFC 2396: every character is a URI character, and every % begins an
/// escape of two hex digits.
private func uriCharactersOK(_ s: String) -> Bool {
    let chars = Array(s)
    var i = 0
    while i < chars.count {
        let c = chars[i]
        if c == "%" {
            guard i + 2 < chars.count, chars[i + 1].isHexDigit, chars[i + 2].isHexDigit else { return false }
            i += 3
        } else if (c.isLetter || c.isNumber) || "-_.!~*'();/?:@&=+$,[]#".contains(c) {
            i += 1
        } else {
            return false
        }
    }
    return true
}

/// §3 and §4.3: a datatypeLibrary value is empty or an absolute RFC 2396 URI
/// without a fragment — a scheme, a colon and at least one character after
/// it (spectest cases 56-58: "foo:", a bare %, a %xx that is not hex).
private func uriOKForLibrary(_ s: String) -> Bool {
    if s.isEmpty { return true }
    guard !s.contains("#"), uriCharactersOK(s), let colon = s.firstIndex(of: ":"),
          colon != s.startIndex, s.index(after: colon) < s.endIndex,
          let first = s.first, first.isLetter else { return false }
    return s[..<colon].allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
}

func childInherited(_ n: any XDMNode, _ cx: Inherited) throws -> Inherited {
    let dl = n.attribute("datatypeLibrary")
    if let dl, !uriOKForLibrary(dl) {
        throw fail("4.3", "datatypeLibrary \"\(dl)\" is not an absolute URI without a fragment")
    }
    return Inherited(ns: n.attribute("ns") ?? cx.ns,
                     datatypeLibrary: dl ?? cx.datatypeLibrary,
                     base: n.xmlBase.map { URIReference.resolve($0, against: cx.base) } ?? cx.base)
}

// MARK: - Names (§4.10)

/// The CL engine's NCName: a LETTER (a Unicode L* general category — XML
/// 1.0 2nd edition's reading, which the 2001 suite assumes: U+0E35, a
/// combining mark, starts no name; spectest cases 70-74) or `_`, then
/// letters, digits, `.`, `_`, `-`, or anything outside ASCII.
func isNCName(_ s: String) -> Bool {
    guard let first = s.unicodeScalars.first, first == "_" || isLetter(first),
          !s.unicodeScalars.contains(":") else { return false }
    return s.unicodeScalars.allSatisfy {
        $0.value > 127 || isLetter($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "_" || $0 == "-"
    }
}

private func isLetter(_ c: Unicode.Scalar) -> Bool {
    switch c.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
    default: return false
    }
}

func isQName(_ s: String) -> Bool {
    guard let colon = s.firstIndex(of: ":") else { return isNCName(s) }
    return isNCName(String(s[..<colon])) && isNCName(String(s[s.index(after: colon)...]))
}

/// (ns, local) of the QName S in N's namespace context; ns is nil for an
/// unprefixed name. §4.10.
func splitQName(_ s: String, _ n: any XDMNode) throws -> (String?, String) {
    let s = trimmed(s)
    guard let colon = s.firstIndex(of: ":") else { return (nil, s) }
    let prefix = String(s[..<colon])
    let ns: String?
    if prefix == "xml" {
        ns = xmlNamespace   // bound by definition
    } else if let uri = n.inScopeNamespaces[prefix], !uri.isEmpty {
        ns = uri
    } else {
        ns = nil
    }
    guard let ns else { throw fail("4.10", "undeclared prefix \(prefix) in \"\(s)\"") }
    return (ns, String(s[s.index(after: colon)...]))
}

// MARK: - The parser

/// DOM → IR. One per compile: it owns the element identities and the stack
/// of schemas being loaded (§4.6/§4.7 loop detection).
final class SchemaParser {
    let libraries: RelaxNGDatatypeLibraries
    let resolver: (any RelaxNGResolver)?
    private var loading: [String] = []
    private var nextElementID = 0

    init(libraries: RelaxNGDatatypeLibraries, resolver: (any RelaxNGResolver)?) {
        self.libraries = libraries
        self.resolver = resolver
    }

    /// §4.12: n-ary group/interleave/choice as left-nested binary.
    static func binary(_ items: [IR], _ op: (IR, IR) -> IR) -> IR {
        items.dropFirst().reduce(items[0], op)
    }

    // MARK: Name classes

    func nameClass(_ n: any XDMNode, _ outer: Inherited) throws -> NameClass {
        let cx = try childInherited(n, outer)
        try checkAttributes(n)
        switch n.localName {
        case "name":
            if n.children.contains(where: { $0.isElement }) { throw fail("3", "name holds text only") }   // case 86
            let text = trimmed(n.stringValue)
            guard isQName(text) else { throw fail("3", "\"\(text)\" is not a QName") }
            let (ns, local) = try splitQName(text, n)
            return .name(ns: ns ?? cx.ns ?? "", local: local)
        case "anyName":
            let ex = try exceptNameClass(n, cx)
            if let ex, ex.mentions([.anyName]) { throw fail("4.16", "anyName inside anyName's except") }
            return ex.map { .anyNameExcept($0) } ?? .anyName
        case "nsName":
            let ex = try exceptNameClass(n, cx)
            if let ex, ex.mentions([.anyName, .nsName]) {
                throw fail("4.16", "anyName or nsName inside nsName's except")
            }
            return ex.map { .nsNameExcept(cx.ns ?? "", $0) } ?? .nsName(cx.ns ?? "")
        case "choice":
            let kids = try rngChildren(n).map { try nameClass($0, cx) }
            guard let first = kids.first else { throw fail("3", "empty name-class choice") }
            return kids.dropFirst().reduce(first) { .choice($0, $1) }
        default:
            throw fail("3", "\(n.localName) is not a name class")
        }
    }

    private func exceptNameClass(_ n: any XDMNode, _ cx: Inherited) throws -> NameClass? {
        let kids = try rngChildren(n)
        guard !kids.isEmpty else { return nil }
        guard kids.count == 1, kids[0].localName == "except" else {
            throw fail("3", "\(n.localName) allows only an except child")
        }
        let ex = kids[0]
        let ecx = try childInherited(ex, cx)
        let items = try rngChildren(ex)
        try checkAttributes(ex)
        guard !items.isEmpty else { throw fail("3", "empty except") }
        let classes = try items.map { try nameClass($0, ecx) }
        return classes.dropFirst().reduce(classes[0]) { .choice($0, $1) }
    }

    // MARK: Patterns

    func patterns(_ n: any XDMNode, _ cx: Inherited) throws -> [IR] {
        let kids = try rngChildren(n)
        guard !kids.isEmpty else { throw fail("3", "\(n.localName) needs at least one pattern") }
        return try kids.map { try pattern($0, cx) }
    }

    private func group(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        Self.binary(try patterns(n, cx)) { .group($0, $1) }
    }

    /// §3's pattern elements, and only those; §4.12–§4.15 rewrites on the way in.
    func pattern(_ n: any XDMNode, _ outer: Inherited) throws -> IR {
        let known: Set<String> = ["element", "attribute", "group", "interleave", "choice", "optional",
                                  "zeroOrMore", "oneOrMore", "list", "mixed", "empty", "text",
                                  "notAllowed", "ref", "parentRef", "value", "data", "grammar", "externalRef"]
        guard known.contains(n.localName) else { throw fail("3", "\(n.localName) is not a pattern") }
        let cx = try childInherited(n, outer)
        try checkAttributes(n)
        switch n.localName {
        case "element": return try element(n, cx)
        case "attribute": return try attribute(n, cx)
        case "group": return try group(n, cx)
        case "interleave": return Self.binary(try patterns(n, cx)) { .interleave($0, $1) }
        case "choice": return Self.binary(try patterns(n, cx)) { .choice($0, $1) }
        case "optional": return .choice(try group(n, cx), .empty)
        case "zeroOrMore": return .choice(.oneOrMore(try group(n, cx)), .empty)
        case "oneOrMore": return .oneOrMore(try group(n, cx))
        case "list": return .list(try group(n, cx))
        case "mixed": return .interleave(try group(n, cx), .text)
        case "empty": return try emptyElement(n, .empty)
        case "text": return try emptyElement(n, .text)
        case "notAllowed": return try emptyElement(n, .notAllowed)
        case "ref", "parentRef": return try ref(n)
        case "value": return try value(n, cx)
        case "data": return try data(n, cx)
        case "grammar": return .grammar(try grammarContent(n, cx))
        default:   // externalRef
            if !(try rngChildren(n)).isEmpty { throw fail("3", "externalRef must be empty") }
            return try loadExternalRef(n, cx)
        }
    }

    private func emptyElement(_ n: any XDMNode, _ ir: IR) throws -> IR {
        if !(try rngChildren(n)).isEmpty { throw fail("3", "\(n.localName) must be empty") }
        return ir
    }

    private func ref(_ n: any XDMNode) throws -> IR {
        if !(try rngChildren(n)).isEmpty { throw fail("3", "\(n.localName) must be empty") }
        guard let name = n.attribute("name").map(trimmed), isNCName(name) else {
            throw fail("3", "\(n.localName) needs an NCName name")
        }
        return n.localName == "ref" ? .ref(name) : .parentRef(name)
    }

    /// The name class and content elements of an element or attribute
    /// element: the name attribute (§4.8) or a leading name-class child.
    private func namedContent(_ n: any XDMNode, _ cx: Inherited,
                              attribute: Bool) throws -> (NameClass, [any XDMNode]) {
        let kids = try rngChildren(n)
        if let name = n.attribute("name") {
            guard isQName(trimmed(name)) else { throw fail("3", "\"\(name)\" is not a QName") }
            let (ns, local) = try splitQName(name, n)
            // §4.8: an attribute's unprefixed name is in no namespace unless
            // the attribute element itself carries ns
            let inherited = attribute ? (n.attribute("ns") ?? "") : (cx.ns ?? "")
            return (.name(ns: ns ?? inherited, local: local), kids)
        }
        guard let first = kids.first, nameClassElements.contains(first.localName) else {
            throw fail("3", "\(n.localName) needs a name")
        }
        return (try nameClass(first, cx), Array(kids.dropFirst()))
    }

    private func element(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        let (nc, content) = try namedContent(n, cx, attribute: false)
        guard !content.isEmpty else { throw fail("3", "element needs a pattern") }
        nextElementID += 1
        let id = nextElementID
        return .element(id: id, nc, Self.binary(try content.map { try pattern($0, cx) }) { .group($0, $1) })
    }

    private func attribute(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        let (nc, content) = try namedContent(n, cx, attribute: true)
        if content.count > 1 { throw fail("3", "attribute takes at most one pattern") }
        try checkAttributeNameClass(nc)
        return .attribute(nc, try content.first.map { try pattern($0, cx) } ?? .text)
    }

    /// §4.16: an attribute's name class may not contain xmlns, nor any name
    /// in the xmlns namespace — SYNTACTICALLY, so an except counts too:
    /// <anyName><except><name>xmlns is an error although the class it
    /// denotes excludes xmlns (spectest cases 173-174).
    private func checkAttributeNameClass(_ nc: NameClass) throws {
        switch nc {
        case .name(let ns, let local):
            if (ns.isEmpty && local == "xmlns") || ns == xmlnsNamespace {
                throw fail("4.16", "attribute named xmlns or in the xmlns namespace")
            }
        case .nsName(let ns):
            if ns == xmlnsNamespace { throw fail("4.16", "attribute nsName for the xmlns namespace") }
        case .nsNameExcept(let ns, let x):
            if ns == xmlnsNamespace { throw fail("4.16", "attribute nsName for the xmlns namespace") }
            try checkAttributeNameClass(x)
        case .anyName:
            break
        case .anyNameExcept(let x):
            try checkAttributeNameClass(x)
        case .choice(let a, let b):
            try checkAttributeNameClass(a)
            try checkAttributeNameClass(b)
        }
    }

    private func datatype(_ n: any XDMNode, _ cx: Inherited, defaultType: String?,
                          parameters: [RelaxNGParameter] = []) throws -> any RelaxNGDatatype {
        let type = trimmed(n.attribute("type") ?? defaultType ?? "")
        let uri = n.attribute("type") != nil ? cx.datatypeLibrary : ""
        guard let dt = libraries.library(uri)?.datatype(named: type, parameters: parameters) else {
            throw fail("4.16", "unknown datatype \(type) in library \"\(uri)\"")
        }
        return dt
    }

    /// §4.4: value without a type is the built-in token.
    private func value(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        let dt = try datatype(n, cx, defaultType: "token")
        let text = n.stringValue
        if n.children.contains(where: { $0.isElement }) { throw fail("3", "value holds text only") }
        // §4.9's ns is the default namespace for a QName value
        let context = SchemaNamespaceContext(namespaces: n.inScopeNamespaces, defaultNamespace: cx.ns ?? "")
        guard dt.allows(text, context: context) else { throw fail("4.16", "value \"\(text)\" is not a \(dt.name)") }
        return .value(dt, text, context)
    }

    private func data(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        guard n.attribute("type") != nil else { throw fail("3", "data needs a type") }
        // the type is resolved first, as in CL: an unknown one is the error
        // a schema with both faults reports
        let unparameterized = try datatype(n, cx, defaultType: nil)
        let library = libraries.library(unparameterized.library)
        var params: [RelaxNGParameter] = []
        var except: IR?
        for k in try rngChildren(n) {
            switch k.localName {
            case "param":
                if except != nil { throw fail("3", "param after except") }
                try checkAttributes(k)
                guard let name = k.attribute("name") else { throw fail("3", "param needs a name") }
                if unparameterized.library.isEmpty { throw fail("4.16", "the built-in library takes no parameters") }
                guard library?.acceptsParameter(trimmed(name), datatype: unparameterized.name) == true else {
                    throw fail("4.16", "\(name) is not a parameter of \(unparameterized.name)")
                }
                params.append(RelaxNGParameter(name: trimmed(name), value: k.stringValue))
            case "except":
                if except != nil { throw fail("3", "two excepts") }
                try checkAttributes(k)
                except = Self.binary(try patterns(k, try childInherited(k, cx))) { .choice($0, $1) }
            default:
                throw fail("3", "\(k.localName) is not allowed in data")
            }
        }
        let dt = params.isEmpty ? unparameterized : try datatype(n, cx, defaultType: nil, parameters: params)
        return .data(dt, params, except: except)
    }

    // MARK: Grammars, include, externalRef (§4.5–§4.7, §4.11)

    /// Components of a grammar/div/include, divs flattened (§4.11).
    func grammarContent(_ n: any XDMNode, _ cx: Inherited) throws -> [Component] {
        var out: [Component] = []
        for k in try rngChildren(n) {
            let kcx = try childInherited(k, cx)
            try checkAttributes(k)
            switch k.localName {
            case "start":
                let ps = try patterns(k, kcx)
                if ps.count > 1 { throw fail("3", "start takes one pattern") }
                out.append(.start(combine: try combine(k), ps[0]))
            case "define":
                guard let name = k.attribute("name").map(trimmed), isNCName(name) else {
                    throw fail("3", "define needs an NCName name")
                }
                out.append(.define(name: name, combine: try combine(k), try group(k, kcx)))
            case "div":
                out += try grammarContent(k, kcx)
            case "include":
                out += try loadInclude(k, kcx)
            default:
                throw fail("3", "\(k.localName) is not allowed in a grammar")
            }
        }
        return out
    }

    private func combine(_ n: any XDMNode) throws -> String? {
        guard let c = n.attribute("combine").map(trimmed) else { return nil }
        guard c == "choice" || c == "interleave" else { throw fail("3", "combine \"\(c)\"") }
        return c
    }

    /// (root element, its base, its absolute URI) of an externalRef or include.
    private func load(_ n: any XDMNode, _ cx: Inherited) throws -> (any XDMNode, String, String) {
        guard let raw = n.attribute("href") else { throw fail("3", "\(n.localName) needs an href") }
        let href = trimmed(raw)
        if href.contains("#") { throw fail("4.5", "href \"\(href)\" has a fragment") }
        let uri = URIReference.resolve(href, against: cx.base)
        if loading.contains(uri) { throw fail("4.6", "\(uri) refers to itself") }
        guard let resolver else { throw fail("4.5", "no resolver for \(href)") }
        let loaded: (any XDMNode)?
        do { loaded = try resolver.load(uri) } catch { throw fail("4.5", "cannot load \(uri): \(error)") }
        guard let root = loaded?.documentElement else { throw fail("4.5", "cannot resolve \(href)") }
        return (root, uri, uri)
    }

    /// §4.6: the referenced schema is a pattern; the externalRef's ns is
    /// inherited by its root when that root has none.
    private func loadExternalRef(_ n: any XDMNode, _ cx: Inherited) throws -> IR {
        let (root, base, uri) = try load(n, cx)
        loading.append(uri)
        defer { loading.removeLast() }
        guard root.isElement, root.namespace == rngNamespace else {
            throw fail("4.6", "\(uri) is not a RELAX NG pattern")
        }
        return try pattern(root, Inherited(ns: root.attribute("ns") != nil ? nil : cx.ns,
                                           datatypeLibrary: "", base: base))
    }

    /// §4.7: the included grammar's components, minus the start and defines
    /// the include element itself overrides (each override must exist there).
    private func loadInclude(_ n: any XDMNode, _ cx: Inherited) throws -> [Component] {
        let (root, base, uri) = try load(n, cx)
        loading.append(uri)
        defer { loading.removeLast() }
        guard root.isElement, root.namespace == rngNamespace, root.localName == "grammar" else {
            throw fail("4.7", "\(uri) is not a grammar")
        }
        let included = try grammarContent(root, Inherited(ns: root.attribute("ns") != nil ? nil : cx.ns,
                                                          datatypeLibrary: "", base: base))
        let own = try grammarContent(n, cx)
        let ownStart = own.contains { if case .start = $0 { return true } else { return false } }
        let ownNames = Set(own.compactMap { if case .define(let name, _, _) = $0 { return name } else { return nil } })
        let includedStart = included.contains { if case .start = $0 { return true } else { return false } }
        let includedNames = Set(included.compactMap { if case .define(let name, _, _) = $0 { return name } else { return nil } })
        if ownStart && !includedStart { throw fail("4.7", "include overrides start but \(uri) has none") }
        for name in ownNames.sorted() where !includedNames.contains(name) {
            throw fail("4.7", "include overrides \(name) but \(uri) does not define it")
        }
        let kept = included.filter {
            switch $0 {
            case .start: return !ownStart
            case .define(let name, _, _): return !ownNames.contains(name)
            }
        }
        return kept + own
    }
}
