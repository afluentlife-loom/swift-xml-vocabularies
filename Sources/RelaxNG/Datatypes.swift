import XDM

// RELAX NG §6.2.8–§6.2.9 leave datatypes to LIBRARIES: the empty URI is the
// built-in library (string, token), and
// "http://www.w3.org/2001/XMLSchema-datatypes" is W3C XML Schema's (RELAX NG
// XSD Datatypes, 2001-09-07). Which libraries exist is decided in ONE place,
// `RelaxNGDatatypeLibraries` — the seam a caller extends.

/// Where a QName-valued datatype resolves its prefixes: the schema's value
/// element (whose default namespace is its inherited ns, §4.9) or the
/// instance element (whose default is its in-scope default namespace).
public protocol RelaxNGNamespaceContext {
    /// The namespace URI bound to PREFIX, "" naming the default namespace
    /// (answered "" when there is none); nil when PREFIX is unbound.
    func namespaceURI(forPrefix prefix: String) -> String?
}

/// One datatype of a library, with its parameters already applied.
public protocol RelaxNGDatatype: Sendable {
    var library: String { get }
    var name: String { get }
    /// Is VALUE (as written, unnormalized) in the datatype's lexical space,
    /// and does it satisfy the parameters?
    func allows(_ value: String, context: any RelaxNGNamespaceContext) -> Bool
    /// Do the two lexical forms denote the same value (§6.2.8's value pattern)?
    func equal(_ a: String, _ contextA: any RelaxNGNamespaceContext,
               _ b: String, _ contextB: any RelaxNGNamespaceContext) -> Bool
}

/// A `param` of a `data` pattern.
public struct RelaxNGParameter: Sendable, Hashable {
    public let name: String
    public let value: String
    public init(name: String, value: String) { self.name = name; self.value = value }
}

/// A datatype library (RELAX NG §6.2.8), named by its URI.
public protocol RelaxNGDatatypeLibrary: Sendable {
    var uri: String { get }
    /// Does the library take parameter NAME for DATATYPE? §4.16: a schema
    /// passing one it does not take is incorrect.
    func acceptsParameter(_ name: String, datatype: String) -> Bool
    /// The datatype NAME with PARAMETERS applied, or nil when the library
    /// has no such type (§4.16: the schema is incorrect).
    func datatype(named name: String, parameters: [RelaxNGParameter]) -> (any RelaxNGDatatype)?
}

/// The datatype libraries a schema may name — THE seam for which libraries
/// exist. `standard` is the built-in library and XSD's; `adding` puts
/// another beside them (or replaces one with the same URI).
public struct RelaxNGDatatypeLibraries: Sendable {
    let byURI: [String: any RelaxNGDatatypeLibrary]

    public init(_ libraries: [any RelaxNGDatatypeLibrary]) {
        var table: [String: any RelaxNGDatatypeLibrary] = [:]
        for library in libraries { table[library.uri] = library }
        byURI = table
    }

    public static let standard = RelaxNGDatatypeLibraries([BuiltinDatatypeLibrary(), XSDDatatypeLibrary()])

    public func adding(_ library: any RelaxNGDatatypeLibrary) -> RelaxNGDatatypeLibraries {
        RelaxNGDatatypeLibraries(Array(byURI.values.filter { $0.uri != library.uri }) + [library])
    }

    func library(_ uri: String) -> (any RelaxNGDatatypeLibrary)? { byURI[uri] }
}

// MARK: - The built-in library (§6.2.9)

/// RELAX NG §6.2.9: string compares by identity, token after whitespace
/// normalization; neither takes parameters.
public struct BuiltinDatatypeLibrary: RelaxNGDatatypeLibrary {
    public init() {}
    public var uri: String { "" }
    public func acceptsParameter(_ name: String, datatype: String) -> Bool { false }
    public func datatype(named name: String, parameters: [RelaxNGParameter]) -> (any RelaxNGDatatype)? {
        switch name {
        case "string": return Builtin(name: name, normalize: false)
        case "token": return Builtin(name: name, normalize: true)
        default: return nil
        }
    }

    struct Builtin: RelaxNGDatatype {
        let name: String
        let normalize: Bool
        var library: String { "" }
        func allows(_ value: String, context: any RelaxNGNamespaceContext) -> Bool { true }
        func equal(_ a: String, _ contextA: any RelaxNGNamespaceContext,
                   _ b: String, _ contextB: any RelaxNGNamespaceContext) -> Bool {
            normalize ? normalizeWhitespace(a) == normalizeWhitespace(b) : a == b
        }
    }
}

// MARK: - Whitespace (the four XML whitespace characters, as the CL engine)
//
// On Unicode SCALARS, never Characters: "\r\n" is ONE Swift Character,
// equal to neither "\r" nor "\n" (spectest case 257's &#xD; between two
// newlines read as non-whitespace text).

func isXMLWhitespace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" }
func isWhitespace(_ s: String) -> Bool { s.unicodeScalars.allSatisfy(isXMLWhitespace) }
func trimmed(_ s: String) -> String {
    var sub = Substring(s).unicodeScalars
    while let f = sub.first, isXMLWhitespace(f) { sub = sub.dropFirst() }
    while let l = sub.last, isXMLWhitespace(l) { sub = sub.dropLast() }
    return String(sub)
}
func splitWhitespace(_ s: String) -> [String] {
    s.unicodeScalars.split(whereSeparator: isXMLWhitespace).map { String(String.UnicodeScalarView($0)) }
}
func normalizeWhitespace(_ s: String) -> String { splitWhitespace(s).joined(separator: " ") }

// MARK: - Namespace contexts

let xmlNamespace = "http://www.w3.org/XML/1998/namespace"

/// A schema value element's context: its in-scope namespaces, and the
/// inherited ns (§4.9) as the default.
struct SchemaNamespaceContext: RelaxNGNamespaceContext, Sendable, Hashable {
    let namespaces: [String: String]
    let defaultNamespace: String

    func namespaceURI(forPrefix prefix: String) -> String? {
        if prefix == "xml" { return xmlNamespace }
        if prefix.isEmpty { return defaultNamespace }
        guard let uri = namespaces[prefix], !uri.isEmpty else { return nil }
        return uri
    }
}

/// An instance element's context, read from the node only when a
/// QName-valued datatype asks.
struct InstanceNamespaceContext: RelaxNGNamespaceContext {
    let node: (any XDMNode)?

    func namespaceURI(forPrefix prefix: String) -> String? {
        if prefix == "xml" { return xmlNamespace }
        let bindings = node?.inScopeNamespaces ?? [:]
        if prefix.isEmpty { return bindings[""] ?? "" }
        guard let uri = bindings[prefix], !uri.isEmpty else { return nil }
        return uri
    }
}

/// (ns, local) of the QName S in CONTEXT, or nil when it is not one or its
/// prefix is unbound. As lax as the CL engine's `%qname`: a non-empty local
/// part without a colon or a space, and a non-empty prefix when there is a
/// colon.
func resolveQName(_ s: String, _ context: any RelaxNGNamespaceContext) -> (String, String)? {
    let s = trimmed(s)
    let colon = s.firstIndex(of: ":")
    let prefix = colon.map { String(s[..<$0]) } ?? ""
    let local = colon.map { String(s[s.index(after: $0)...]) } ?? s
    guard !local.isEmpty, !local.contains(":"), !local.contains(" "),
          colon == nil || !prefix.isEmpty,
          let ns = context.namespaceURI(forPrefix: prefix) else { return nil }
    return (ns, local)
}
