import Foundation
import XDM

/// fn:serialize (F&O 3.1 §14.7.3): the parameters in both forms (an
/// output:serialization-parameters element, or a map), sequence
/// normalization (Serialization 3.1 §2), and the json and adaptive
/// methods (Serialization 3.1 §9, Serialization 3.1 §10), which are about XDM values. Declared and not
/// implemented until plan-0019 S3 (101 QT3 cases).
///
/// MARKUP is the host's. The xml, html and xhtml methods write nodes,
/// and the writer that does is the XSLT serializer — a module this one
/// cannot depend on (XSLT depends on XPath). So the normalized sequence
/// goes to `XPathEnvironment.serializer`, which the XSLT module and the
/// QT3 harness install (`Serializer.xpathSerializer`); with none
/// installed, a sequence that holds a node is SENR0001 here, and one of
/// atomic values alone is still written (as its text, escaped).
extension FunctionLibrary {

    static let serializeFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "serialize", minArity: 1, maxArity: 2) { args, env in
            let request = try SerializationRequest(parameters: args.count > 1 ? args[1] : [])
            return [.atomic(.string(try XPathSerialization.serialize(args[0], request, env)))]
        },
    ]
}

/// The serialization parameters fn:serialize was given, read and
/// checked. A value; the host's writer maps it onto its own.
public struct SerializationRequest {
    public var method = "xml"
    /// fn:serialize's default is yes (F&O 3.1 §14.7.3, the options table).
    public var omitXMLDeclaration = true
    /// "yes", "no" or "omit".
    public var standalone = "omit"
    public var version = "1.0"
    public var doctypeSystem: String?
    public var doctypePublic: String?
    public var htmlVersion: String?
    public var cdataSectionElements: [QName] = []
    public var suppressIndentation: [QName] = []
    public var characterMap: [String: String] = [:]
    public var indent = false
    public var itemSeparator: String?
    public var undeclarePrefixes = false
    public var encoding = "UTF-8"
    public var mediaType: String?
    public var escapeURIAttributes = true
    public var includeContentType = true
    public var byteOrderMark = false
    public var normalizationForm = "none"
    public var jsonNodeOutputMethod = "xml"
    public var allowDuplicateNames = false

    public init() {}

    static let outputNamespace = "http://www.w3.org/2010/xslt-xquery-serialization"

    enum Kind { case boolean, string, method, standalone, qNames, decimal, characterMap, normalization, yesNoOmit }

    /// Serialization 3.1 §3's parameters, by name, as the two forms type
    /// them.
    static let kinds: [String: Kind] = [
        "allow-duplicate-names": .boolean, "byte-order-mark": .boolean,
        "cdata-section-elements": .qNames, "doctype-public": .string, "doctype-system": .string,
        "encoding": .string, "escape-uri-attributes": .boolean, "html-version": .decimal,
        "include-content-type": .boolean, "indent": .boolean, "item-separator": .string,
        "json-node-output-method": .method, "media-type": .string, "method": .method,
        "normalization-form": .normalization, "omit-xml-declaration": .boolean,
        "standalone": .standalone, "suppress-indentation": .qNames,
        "undeclare-prefixes": .boolean, "use-character-maps": .characterMap, "version": .string,
    ]

    /// PARAMETERS: (), a map, or an output:serialization-parameters
    /// element (or its document). Public for fn:transform's
    /// serialization-params, read "as fn:serialize reads its $params"
    /// (F&O 3.1 §14.7.3; plan-0028 S2).
    public init(parameters: XDMSequence) throws {
        self.init()
        guard let first = parameters.first else { return }
        guard parameters.count == 1 else {
            throw XDMError(.XPTY0004, "fn:serialize takes one parameters item")
        }
        switch first {
        case .map(let map): try readMap(map)
        case .node(let node): try readElement(node)
        default: throw XDMError(.XPTY0004, "fn:serialize's parameters must be a map or an element")
        }
    }

    // MARK: The element form (Serialization 3.1 §3.1)

    mutating func readElement(_ given: any XDMNode) throws {
        var root = given
        if root.nodeKind == .document, let element = root.children.first(where: { $0.nodeKind == .element }) {
            root = element
        }
        guard root.nodeKind == .element, let name = root.nodeName,
              name.namespaceURI == Self.outputNamespace, name.localName == "serialization-parameters" else {
            throw XDMError(.XPTY0004, "fn:serialize's parameters element must be output:serialization-parameters")
        }
        // Attributes in no namespace or the output namespace are not in
        // the schema (SEPM0017); others are extensions, ignored.
        func checkAttributes(_ node: any XDMNode, allowed: Set<String>) throws {
            for attribute in node.attributes {
                guard let n = attribute.nodeName else { continue }
                if (n.namespaceURI.isEmpty || n.namespaceURI == Self.outputNamespace), !allowed.contains(n.localName) {
                    throw XDMError(.SEPM0017, "the attribute \(n.lexicalForm) is not a serialization parameter's")
                }
            }
        }
        func attribute(_ node: any XDMNode, _ local: String) -> String? {
            node.attributes.first { $0.nodeName?.namespaceURI == "" && $0.nodeName?.localName == local }?.stringValue
        }
        try checkAttributes(root, allowed: [])
        var seen: Set<String> = []
        for child in root.children {
            switch child.nodeKind {
            case .element: break
            case .text where child.stringValue.xmlWhitespaceTrimmed.isEmpty: continue
            case .comment, .processingInstruction: continue
            default: throw XDMError(.SEPM0017, "text in output:serialization-parameters")
            }
            guard let n = child.nodeName else { continue }
            let expanded = "Q{\(n.namespaceURI)}\(n.localName)"
            guard seen.insert(expanded).inserted else {
                throw XDMError(.SEPM0019, "the serialization parameter \(n.lexicalForm) is given twice")
            }
            if !n.namespaceURI.isEmpty && n.namespaceURI != Self.outputNamespace { continue }   // an extension
            guard n.namespaceURI == Self.outputNamespace, let kind = Self.kinds[n.localName] else {
                throw XDMError(.SEPM0017, "\(n.lexicalForm) is not a serialization parameter")
            }
            if kind == .characterMap {
                try checkAttributes(child, allowed: [])
                var map: [String: String] = [:]
                for entry in child.children {
                    if entry.nodeKind == .text, entry.stringValue.xmlWhitespaceTrimmed.isEmpty { continue }
                    if entry.nodeKind == .comment || entry.nodeKind == .processingInstruction { continue }
                    guard entry.nodeKind == .element, entry.nodeName?.namespaceURI == Self.outputNamespace,
                          entry.nodeName?.localName == "character-map" else {
                        throw XDMError(.SEPM0017, "use-character-maps holds only output:character-map")
                    }
                    try checkAttributes(entry, allowed: ["character", "map-string"])
                    guard let character = attribute(entry, "character"), character.count == 1,
                          let replacement = attribute(entry, "map-string") else {
                        throw XDMError(.SEPM0017, "an output:character-map needs one character and a map-string")
                    }
                    guard map.updateValue(replacement, forKey: character) == nil else {
                        throw XDMError(.SEPM0018, "the character \(character) is mapped twice")
                    }
                }
                characterMap = map
                continue
            }
            try checkAttributes(child, allowed: ["value"])
            guard let value = attribute(child, "value") else {
                throw XDMError(.SEPM0017, "\(n.lexicalForm) has no value attribute")
            }
            try set(n.localName, kind, lexical: value, scope: child)
        }
    }

    mutating func set(_ name: String, _ kind: Kind, lexical raw: String, scope: any XDMNode) throws {
        let value = raw.xmlWhitespaceTrimmed
        func boolean() throws -> Bool {
            switch value {
            case "yes", "true", "1": return true
            case "no", "false", "0": return false
            default: throw XDMError(.SEPM0017, "\(name)=\"\(raw)\" is not yes or no")
            }
        }
        func qNames() throws -> [QName] {
            try value.split(separator: " ").map { token in
                let text = String(token)
                if let colon = text.firstIndex(of: ":") {
                    let prefix = String(text[..<colon])
                    guard let uri = scope.inScopeNamespaces[prefix] else {
                        throw XDMError(.SEPM0017, "the prefix of \(text) is not bound")
                    }
                    return QName(namespaceURI: uri, localName: String(text[text.index(after: colon)...]), prefix: prefix)
                }
                return QName(localName: text)
            }
        }
        switch kind {
        case .boolean: setBoolean(name, try boolean())
        case .qNames:
            if name == "cdata-section-elements" { cdataSectionElements = try qNames() } else { suppressIndentation = try qNames() }
        case .standalone, .yesNoOmit:
            switch value {
            case "yes", "true", "1": standalone = "yes"
            case "no", "false", "0": standalone = "no"
            case "omit": standalone = "omit"
            default: throw XDMError(.SEPM0017, "standalone=\"\(raw)\" is not yes, no or omit")
            }
        case .method:
            guard ["xml", "html", "xhtml", "text", "json", "adaptive"].contains(value) || value.contains(":") else {
                throw XDMError(.SEPM0017, "\(value) is not an output method")
            }
            if name == "method" { method = value } else { jsonNodeOutputMethod = value }
        case .decimal:
            guard Decimal(string: value) != nil else { throw XDMError(.SEPM0017, "html-version=\"\(raw)\" is not a decimal") }
            htmlVersion = value
        case .normalization:
            normalizationForm = value
        case .string, .characterMap:
            setString(name, raw)
        }
    }

    mutating func setBoolean(_ name: String, _ value: Bool) {
        switch name {
        case "allow-duplicate-names": allowDuplicateNames = value
        case "byte-order-mark": byteOrderMark = value
        case "escape-uri-attributes": escapeURIAttributes = value
        case "include-content-type": includeContentType = value
        case "indent": indent = value
        case "omit-xml-declaration": omitXMLDeclaration = value
        case "undeclare-prefixes": undeclarePrefixes = value
        default: break
        }
    }

    mutating func setString(_ name: String, _ value: String) {
        switch name {
        case "doctype-public": doctypePublic = value
        case "doctype-system": doctypeSystem = value
        case "encoding": encoding = value
        case "item-separator": itemSeparator = value
        case "media-type": mediaType = value
        case "version": version = value
        default: break
        }
    }

    // MARK: The map form (F&O 3.1 §14.7.3, the option conventions §1.7)

    mutating func readMap(_ map: XDMMap) throws {
        for key in map.keys {
            // Keys that are not strings name no parameter of this
            // specification (a QName key is an extension), and are ignored.
            guard case .string(let name) = key.primitive, let kind = Self.kinds[name] else { continue }
            let value = map.get(key) ?? []
            func one() throws -> AtomicValue? {
                let atoms = try value.atomized()
                guard atoms.count <= 1 else {
                    throw XDMError(.XPTY0004, "the serialization parameter \(name) takes one value")
                }
                return atoms.first
            }
            func string() throws -> String? {
                guard let atom = try one() else { return nil }
                switch atom.primitive {
                case .string(let s), .untypedAtomic(let s), .anyURI(let s): return s
                default: throw XDMError(.XPTY0004, "the serialization parameter \(name) must be an xs:string")
                }
            }
            func boolean() throws -> Bool? {
                guard let atom = try one() else { return nil }
                switch atom.primitive {
                case .boolean(let b): return b
                case .untypedAtomic(let s):
                    switch s.xmlWhitespaceTrimmed {
                    case "true", "1": return true
                    case "false", "0": return false
                    default: throw XDMError(.XPTY0004, "\(s) is not an xs:boolean")
                    }
                default: throw XDMError(.XPTY0004, "the serialization parameter \(name) must be an xs:boolean")
                }
            }
            switch kind {
            case .boolean:
                if let b = try boolean() { setBoolean(name, b) }
            case .standalone, .yesNoOmit:
                standalone = try boolean().map { $0 ? "yes" : "no" } ?? "omit"
            case .qNames:
                let names = try value.atomized().map { atom -> QName in
                    guard case .qName(let q) = atom.primitive else {
                        throw XDMError(.XPTY0004, "the serialization parameter \(name) takes xs:QName values")
                    }
                    return q
                }
                if name == "cdata-section-elements" { cdataSectionElements = names } else { suppressIndentation = names }
            case .method:
                guard let atom = try one() else { continue }
                let text: String
                switch atom.primitive {
                case .string(let s), .untypedAtomic(let s): text = s
                case .qName(let q): text = q.lexicalForm
                default: throw XDMError(.XPTY0004, "the serialization parameter \(name) must be a string")
                }
                guard ["xml", "html", "xhtml", "text", "json", "adaptive"].contains(text) || text.contains(":") else {
                    throw XDMError(.SEPM0016, "\(text) is not an output method")
                }
                if name == "method" { method = text } else { jsonNodeOutputMethod = text }
            case .decimal:
                guard let atom = try one() else { continue }
                guard case .number(let n) = atom.primitive else {
                    throw XDMError(.XPTY0004, "html-version must be an xs:decimal")
                }
                htmlVersion = Item.atomic(.number(n)).stringValue
            case .normalization:
                if let s = try string() { normalizationForm = s }
            case .string:
                if let s = try string() { setString(name, s) }
            case .characterMap:
                guard value.count == 1, case .map(let entries) = value[0] else {
                    throw XDMError(.XPTY0004, "use-character-maps must be a map(xs:string, xs:string)")
                }
                var characters: [String: String] = [:]
                for character in entries.keys {
                    guard case .string(let c) = character.primitive else {
                        throw XDMError(.XPTY0004, "a character map's keys are xs:string")
                    }
                    guard c.count == 1 else {
                        throw XDMError(.SEPM0016, "a character map's key \"\(c)\" is not one character")
                    }
                    let mapped = entries.get(character) ?? []
                    guard mapped.count == 1, case .atomic(let atom) = mapped[0] else {
                        throw XDMError(.XPTY0004, "a character map's values are xs:string")
                    }
                    switch atom.primitive {
                    case .string(let s), .untypedAtomic(let s): characters[c] = s
                    default: throw XDMError(.XPTY0004, "a character map's values are xs:string")
                    }
                }
                characterMap = characters
            }
        }
    }
}

/// One item of a normalized sequence, as the host's markup writer
/// receives it: a node, or character data (atomic values and the
/// separators, already joined).
public enum SerializationPiece {
    case node(any XDMNode)
    case text(String)
}

/// Serialization 3.1 of a value under a request: what fn:serialize does
/// once its parameters are read. Public for a host that serializes a
/// query's result by its output declarations (plan-0038).
public enum XPathSerialization {

    public static func serialize(_ value: XDMSequence, _ request: SerializationRequest,
                                 _ env: XPathEnvironment) throws -> String {
        var text = try serializeUnnormalized(value, request, env)
        // normalization-form (Serialization 3.1 §4, §5.1.8): the output's
        // characters normalized (QT3 Serialization-json-31; plan-0038 S6)
        if let form = UnicodeNormalizer.Form(rawValue: request.normalizationForm.uppercased()) {
            text = UnicodeNormalizer.normalize(text, form, env.unicode)
        }
        // an encoding that cannot hold a character: the markup methods write
        // it as a character reference, a CDATA section closed and reopened
        // around it (Serialization 3.1 §5.1.5; QT3 K2-Serialization-35)
        if ["US-ASCII", "ASCII"].contains(request.encoding.uppercased()),
           ["xml", "html", "xhtml"].contains(request.method) {
            text = asciiReferences(text)
        }
        return text
    }

    static func asciiReferences(_ text: String) -> String {
        guard !text.unicodeScalars.allSatisfy(\.isASCII) else { return text }
        var out = ""
        var inCDATA = false
        var rest = Substring(text)
        while let c = rest.first {
            if !inCDATA, rest.hasPrefix("<![CDATA[") {
                inCDATA = true
                out += "<![CDATA["
                rest = rest.dropFirst(9)
                continue
            }
            if inCDATA, rest.hasPrefix("]]>") {
                inCDATA = false
                out += "]]>"
                rest = rest.dropFirst(3)
                continue
            }
            for scalar in String(c).unicodeScalars {
                if scalar.isASCII {
                    out.unicodeScalars.append(scalar)
                } else {
                    let reference = "&#x" + String(scalar.value, radix: 16, uppercase: true) + ";"
                    out += inCDATA ? "]]>" + reference + "<![CDATA[" : reference
                }
            }
            rest = rest.dropFirst()
        }
        return out
    }

    static func serializeUnnormalized(_ value: XDMSequence, _ request: SerializationRequest,
                                      _ env: XPathEnvironment) throws -> String {
        switch request.method {
        case "json":
            return try JSONOutput(request: request, env: env).item(value, topLevel: true)
        case "adaptive":
            return try value.map { try adaptive($0, request, env) }
                .joined(separator: request.itemSeparator ?? "\n")
        default:
            let pieces = try normalize(value, request)
            if request.method == "text" {
                return applying(request.characterMap, to: pieces.map {
                    switch $0 { case .text(let t): return t; case .node(let n): return n.stringValue }
                }.joined())
            }
            return try markup(pieces, request, env)
        }
    }

    /// Sequence normalization (Serialization 3.1 §2): arrays flattened;
    /// atomic values as strings, adjacent ones joined by a space unless
    /// item-separator is given, which then goes between every item; a
    /// document's children in its place; an attribute, a namespace node
    /// or a function item (a map included) is SENR0001.
    static func normalize(_ value: XDMSequence, _ request: SerializationRequest) throws -> [SerializationPiece] {
        var flat: XDMSequence = []
        func flatten(_ items: XDMSequence) {
            for item in items {
                if case .array(let a) = item { for m in a.members { flatten(m) } } else { flat.append(item) }
            }
        }
        flatten(value)
        var pieces: [SerializationPiece] = []
        var previousWasAtomic = false
        for (index, item) in flat.enumerated() {
            if let separator = request.itemSeparator, index > 0 { pieces.append(.text(separator)) }
            switch item {
            case .atomic:
                if request.itemSeparator == nil, previousWasAtomic { pieces.append(.text(" ")) }
                pieces.append(.text(item.stringValue))
                previousWasAtomic = true
            case .node(let node):
                guard node.nodeKind != .attribute, node.nodeKind != .namespace else {
                    throw XDMError(.SENR0001, "an attribute or namespace node cannot be serialized on its own")
                }
                pieces.append(.node(node))
                previousWasAtomic = false
            default:
                throw XDMError(.SENR0001, "a function item cannot be serialized by the \(request.method) method")
            }
        }
        return pieces
    }

    /// The host's writer, or, with none, character data alone.
    static func markup(_ pieces: [SerializationPiece], _ request: SerializationRequest,
                       _ env: XPathEnvironment) throws -> String {
        if let serializer = env.serializer { return try serializer(pieces, request) }
        var out = ""
        for piece in pieces {
            switch piece {
            case .text(let t):
                out += applying(request.characterMap, to: t
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;"))
            case .node:
                throw XDMError(.SENR0001, "no serializer for nodes is installed (XPathEnvironment.serializer)")
            }
        }
        return out
    }

    static func applying(_ map: [String: String], to text: String) -> String {
        guard !map.isEmpty else { return text }
        return text.map { map[String($0)] ?? String($0) }.joined()
    }

    /// A node as its own serialization by NODEMETHOD (json and adaptive
    /// write nodes this way), without a declaration.
    static func node(_ node: any XDMNode, method: String, _ request: SerializationRequest,
                     _ env: XPathEnvironment) throws -> String {
        var inner = request
        inner.method = method == "adaptive" || method == "json" ? "xml" : method
        inner.omitXMLDeclaration = true
        inner.itemSeparator = nil
        return try serialize([.node(node)], inner, env)
    }

    // MARK: The adaptive method (Serialization 3.1 §10)

    static func adaptive(_ item: Item, _ request: SerializationRequest, _ env: XPathEnvironment) throws -> String {
        switch item {
        case .atomic(let atom):
            return adaptiveAtomic(atom)
        case .node(let n):
            switch n.nodeKind {
            case .attribute:
                return "\(n.nodeName?.lexicalForm ?? "")=\"\(escapeAttribute(n.stringValue).replacingOccurrences(of: ">", with: "&gt;"))\""
            case .namespace:
                let prefix = n.nodeName?.localName ?? ""
                return (prefix.isEmpty ? "xmlns" : "xmlns:\(prefix)") + "=\"\(escapeAttribute(n.stringValue))\""
            default: return try node(n, method: "xml", request, env)
            }
        case .map(let map):
            // In key order, so the output is deterministic: a map's own
            // order is its hash's.
            return "map{" + (try sortedKeys(map).map { key in
                adaptiveAtomic(key) + ":" + (try adaptiveSequence(map.get(key) ?? [], request, env))
            }).joined(separator: ",") + "}"
        case .array(let array):
            return "[" + (try array.members.map { try adaptiveSequence($0, request, env) }).joined(separator: ",") + "]"
        case .jnode(let j):
            // spec:ser-40#adaptive-output “Adaptive Output Method”: "If the ·jkey· property is absent
            // (that is, for a parentless JNode), in the format jtree(V)
            // … If the ·jkey· property is present, then in the format
            // jnode(K: V)"
            let v = try adaptiveSequence(j.value, request, env)
            guard let key = j.key else { return "jtree(\(v))" }
            return "jnode(\(adaptiveAtomic(key)):\(v))"
        case .function(let f):
            // a name in a namespace with a standard prefix is written with
            // it (fn:exists#1; QT3 Serialization-adaptive-12)
            return (f.name.map { name -> String in
                if let prefix = standardPrefixes[name.namespaceURI] { return "\(prefix):\(name.localName)" }
                return "Q{\(name.namespaceURI)}\(name.localName)"
            } ?? "(anonymous-function)") + "#\(f.arity)"
        }
    }

    /// A map's keys in key order, so the output is deterministic: a
    /// map's own order is its hash's, which two evaluations of the same
    /// map need not share (the closure differential's serialize-json-011).
    static func sortedKeys(_ map: XDMMap) -> [AtomicValue] {
        map.keys.sorted { a, b in
            if case .number(let x) = a.primitive, case .number(let y) = b.primitive,
               let ordering = XSDNumber.compare(x, y), ordering != .orderedSame {
                return ordering == .orderedAscending
            }
            let (sa, sb) = (Item.atomic(a).stringValue, Item.atomic(b).stringValue)
            return sa != sb ? sa < sb : a.xsdTypeName < b.xsdTypeName
        }
    }

    static func adaptiveSequence(_ value: XDMSequence, _ request: SerializationRequest,
                                 _ env: XPathEnvironment) throws -> String {
        if value.count == 1 { return try adaptive(value[0], request, env) }
        return "(" + (try value.map { try adaptive($0, request, env) }).joined(separator: ",") + ")"
    }

    /// The prefixes the adaptive method writes a function's name with.
    static let standardPrefixes: [String: String] = [
        fnNamespace: "fn", "http://www.w3.org/2005/xpath-functions/math": "math",
        MapArrayLibrary.mapNamespace: "map", MapArrayLibrary.arrayNamespace: "array",
        Constructors.namespaceURI: "xs",
    ]

    /// Serialization 3.1 §10's adaptive form of an atomic value: a string
    /// quoted, a double as itself (NaN, INF, -INF bare), anything else
    /// `xs:T("lexical")' with T its PRIMITIVE type (a dateTimeStamp is an
    /// xs:dateTime, a dayTimeDuration an xs:duration), the binary types by
    /// their own names (QT3 Serialization-adaptive-*; plan-0038 S4).
    static func adaptiveAtomic(_ atom: AtomicValue) -> String {
        let text = Item.atomic(atom).stringValue
        if let binary = atom.derivedTypeName, binary == "hexBinary" || binary == "base64Binary" {
            return "xs:\(binary)(\"\(text)\")"
        }
        switch atom.primitive {
        case .string, .untypedAtomic, .anyURI:
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        case .boolean(let b): return b ? "true()" : "false()"
        case .number(let n):
            switch n {
            case .integer, .decimal: return text
            case .double(let d):
                guard d.isFinite else { return text }
                return doubleAdaptive(text)
            case .float: return "xs:float(\"\(text)\")"
            }
        case .qName(let q): return "Q{\(q.namespaceURI)}\(q.localName)"
        case .duration: return "xs:duration(\"\(text)\")"
        case .dateTime: return "xs:dateTime(\"\(text)\")"
        default: return "xs:\(atom.primitive.xsdTypeName)(\"\(text)\")"
        }
    }

    /// A double's adaptive form is its canonical form with an exponent
    /// ("1.0e0" for 1, Serialization 3.1 §10).
    static func doubleAdaptive(_ canonical: String) -> String {
        if canonical.contains("E") { return canonical.replacingOccurrences(of: "E", with: "e") }
        guard let d = Double(canonical) else { return canonical }
        var exponent = 0
        var mantissa = abs(d)
        if mantissa != 0 {
            while mantissa >= 10 { mantissa /= 10; exponent += 1 }
            while mantissa < 1 { mantissa *= 10; exponent -= 1 }
        }
        var m = "\(mantissa)"
        if !m.contains(".") { m += ".0" }
        return (d < 0 ? "-" : "") + m + "e\(exponent)"
    }

    static func escapeAttribute(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// The json method (Serialization 3.1 §10).
struct JSONOutput {
    let request: SerializationRequest
    let env: XPathEnvironment

    /// Characters the encoding cannot hold are written as \u escapes
    /// (json-114: ISO-8859-1 and U+1D11E).
    var limit: UInt32 {
        switch request.encoding.uppercased() {
        case "US-ASCII", "ASCII": return 0x7F
        case "ISO-8859-1", "LATIN-1", "LATIN1": return 0xFF
        default: return 0x10FFFF
        }
    }

    func item(_ value: XDMSequence, topLevel: Bool = false) throws -> String {
        guard value.count <= 1 else {
            throw XDMError(.SERE0023, "the json method takes at most one item where a sequence of \(value.count) was given")
        }
        guard let item = value.first else { return "null" }
        switch item {
        case .map(let map):
            var seen: Set<String> = []
            var members: [String] = []
            for key in XPathSerialization.sortedKeys(map) {
                let name = Item.atomic(key).stringValue
                guard seen.insert(name).inserted || request.allowDuplicateNames else {
                    throw XDMError(.SERE0022, "the map has two keys that serialize as \"\(name)\"")
                }
                members.append(string(name) + ":" + (try self.item(map.get(key) ?? [])))
            }
            return "{" + members.joined(separator: ",") + "}"
        case .array(let array):
            return "[" + (try array.members.map { try self.item($0) }).joined(separator: ",") + "]"
        case .atomic(let atom):
            switch atom.primitive {
            case .boolean(let b): return b ? "true" : "false"
            case .number(let n):
                if n.isNaN || !n.asDoublePublic.isFinite {
                    throw XDMError(.SERE0020, "\(Item.atomic(atom).stringValue) has no JSON number")
                }
                return Item.atomic(atom).stringValue
            default:
                return string(Item.atomic(atom).stringValue)
            }
        case .node(let n):
            return string(try XPathSerialization.node(n, method: request.jsonNodeOutputMethod, request, env))
        case .jnode(let j):
            // spec:ser-40#serializing-json-items “Serializing Items”: "A JNode is serialized by
            // serializing its ·jvalue· property"
            return try self.item(j.value)
        case .function:
            throw XDMError(.SERE0021, "a function item has no JSON serialization")
        }
    }

    func string(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "/": out += "\\/"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 || (scalar.value >= 0x7F && scalar.value <= 0x9F) || scalar.value > limit {
                    for unit in String(scalar).utf16 { out += String(format: "\\u%04X", unit) }
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}
