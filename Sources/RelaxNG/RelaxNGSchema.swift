import Foundation
import XDM

/// Where `include` and `externalRef` (RELAX NG §4.5–§4.7) find the schemas
/// they name — the compiler's ONE door to the outside. It is handed the
/// href already resolved against the inherited base (RFC 3986, by
/// `URIReference`), and answers the parsed schema, or nil when there is
/// none.
public protocol RelaxNGResolver {
    func load(_ uri: String) throws -> (any XDMNode)?
}

/// Loads a referenced schema from a file or other URL Foundation can read:
/// a `.rnc` file as COMPACT syntax (translated to the XML syntax on the way
/// in), anything else as XML — or every file as one syntax, when told.
public struct FileResolver: RelaxNGResolver {
    public enum Syntax: Sendable { case byExtension, xml, compact }
    public let syntax: Syntax

    public init(syntax: Syntax = .byExtension) { self.syntax = syntax }

    public func load(_ uri: String) throws -> (any XDMNode)? {
        guard let url = URL(string: uri) else { return nil }
        let compact = syntax == .compact || (syntax == .byExtension && url.pathExtension == "rnc")
        if compact { return try RelaxNGCompactSyntax.root(String(contentsOf: url, encoding: .utf8)) }
        return try XMLLoader.load(contentsOf: url)
    }
}

/// A resolver over compact-syntax TEXT: LOAD answers the text at a URI (or
/// nil), and each text is translated to the XML syntax on the way in.
public struct CompactTextResolver: RelaxNGResolver {
    let text: (String) throws -> String?
    public init(_ text: @escaping (String) throws -> String?) { self.text = text }
    public func load(_ uri: String) throws -> (any XDMNode)? {
        try text(uri).map(RelaxNGCompactSyntax.root)
    }
}

/// A compiled RELAX NG schema (RELAX NG Specification, OASIS 2001-12-03):
/// the full syntax simplified (§4), checked against the restrictions (§7),
/// and ready to validate instances by derivatives. Immutable; validation
/// keeps its working state per call, so one schema serves many threads.
public struct RelaxNGSchema: Sendable {
    let start: Pattern
    let patterns: FrozenPatterns

    /// Compile the schema whose root element (or document) is ROOT. BASE is
    /// the schema's URI, against which `include` / `externalRef` hrefs resolve.
    ///
    /// - Throws: `RelaxNGSchemaError` for an incorrect schema, naming the section.
    public init(root: any XDMNode, base: String = "",
                resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        guard let element = root.documentElement else { throw fail("3", "the schema has no root element") }
        let compiled = try Compiler(libraries: libraries, resolver: resolver).compile(element, base: base)
        start = compiled.start
        patterns = compiled.patterns
    }

    public init(contentsOf url: URL, resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        try self.init(root: try XMLLoader.load(contentsOf: url), base: url.absoluteString,
                      resolver: resolver, libraries: libraries)
    }

    public init(data: Data, base: String = "", resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        try self.init(root: try XMLLoader.load(data: data), base: base, resolver: resolver, libraries: libraries)
    }

    public init(string: String, base: String = "", resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        try self.init(root: try XMLLoader.load(string: string), base: base, resolver: resolver, libraries: libraries)
    }

    /// Compile a schema written in the COMPACT syntax (OASIS 2002-11-21):
    /// translated to the XML syntax, then compiled as any other. Its
    /// `include` / `external` references are resolved by RESOLVER — the
    /// default reads `.rnc` files as compact syntax.
    public init(compact text: String, base: String = "",
                resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        try self.init(root: try RelaxNGCompactSyntax.root(text), base: base, resolver: resolver, libraries: libraries)
    }

    public init(compactContentsOf url: URL, resolver: (any RelaxNGResolver)? = FileResolver(),
                libraries: RelaxNGDatatypeLibraries = .standard) throws {
        try self.init(compact: try String(contentsOf: url, encoding: .utf8), base: url.absoluteString,
                      resolver: resolver, libraries: libraries)
    }

    /// Validate an instance: its root element, or a document node.
    public func validate(_ instance: any XDMNode) -> RelaxNGValidationResult {
        guard let root = instance.documentElement else {
            return .invalid(RelaxNGValidationError(step: .document, section: "6.3", location: "/",
                                                   message: "the document has no element"))
        }
        return Validator(PatternBuilder(over: patterns)).validate(start, root)
    }

    public func isValid(_ instance: any XDMNode) -> Bool { validate(instance).isValid }
}

/// Schema → simplified IR → patterns: the CL engine's compile-schema.
struct Compiler {
    let libraries: RelaxNGDatatypeLibraries
    let resolver: (any RelaxNGResolver)?

    /// Parse and simplify, leaving the element defines in the simplifier.
    func simplify(_ root: any XDMNode, base: String) throws -> (IR, Simplifier) {
        guard root.isElement, root.namespace == rngNamespace else {
            throw fail("3", "the root is not a RELAX NG element")
        }
        let ir = try SchemaParser(libraries: libraries, resolver: resolver)
            .pattern(root, Inherited(ns: "", datatypeLibrary: "", base: base))
        let simplifier = Simplifier()
        return (try simplifier.simplify(ir), simplifier)
    }

    func compile(_ root: any XDMNode, base: String) throws -> (start: Pattern, patterns: FrozenPatterns) {
        let (start, simplifier) = try simplify(root, base: base)
        let b = PatternBuilder()
        // element objects first (the graph cycles through them), then contents
        var elements: [String: Pattern] = [:]
        for (name, e) in simplifier.elements { elements[name] = b.element(e.nameClass) }
        for (name, e) in simplifier.elements { b.setContent(elements[name]!, build(e.content, b, elements)) }
        let s = build(start, b, elements)
        return (s, b.freeze())
    }

    private func build(_ p: IR, _ b: PatternBuilder, _ elements: [String: Pattern]) -> Pattern {
        switch p {
        case .empty: return b.empty
        case .text: return b.text
        case .notAllowed: return b.notAllowed
        case .group(let x, let y): return b.group(build(x, b, elements), build(y, b, elements))
        case .interleave(let x, let y): return b.interleave(build(x, b, elements), build(y, b, elements))
        case .choice(let x, let y): return b.choice(build(x, b, elements), build(y, b, elements))
        case .oneOrMore(let x): return b.oneOrMore(build(x, b, elements))
        case .list(let x): return b.list(build(x, b, elements))
        case .attribute(let nc, let x): return b.attribute(nc, build(x, b, elements))
        case .data(let dt, _, let except):
            return except.map { b.dataExcept(dt, build($0, b, elements)) } ?? b.data(dt)
        case .value(let dt, let v, let cx): return b.value(dt, v, cx)
        case .ref(let name): return elements[name]!
        case .element, .parentRef, .grammar: preconditionFailure("simplification leaves none")
        }
    }
}
