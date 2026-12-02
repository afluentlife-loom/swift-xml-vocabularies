import Foundation
import XDM
import XPath

// The XSD datatype library (RELAX NG XSD Datatypes, 2001-09-07), answered by
// THIS PACKAGE'S XPath — `castable as`, `eq` and the facet expressions over
// xs: types — so there is one implementation of XSD datatypes on the Swift
// side, as there is on the CL side (src/relaxng/datatypes.lisp). Every
// expression is parsed ONCE, when the schema is compiled; values reach it
// as variable bindings, never spliced into the text.

/// The XSD library: every XSD built-in datatype but anySimpleType (RELAX NG
/// XSD Datatypes §2), and the ten facets as parameters.
public struct XSDDatatypeLibrary: RelaxNGDatatypeLibrary {
    public init() {}
    public var uri: String { "http://www.w3.org/2001/XMLSchema-datatypes" }

    static let types: Set<String> = [
        "string", "normalizedString", "token", "language", "Name", "NCName", "NMTOKEN", "NMTOKENS",
        "ID", "IDREF", "IDREFS", "ENTITY", "ENTITIES", "QName", "NOTATION", "anyURI", "boolean",
        "decimal", "integer", "nonPositiveInteger", "negativeInteger", "long", "int", "short", "byte",
        "nonNegativeInteger", "unsignedLong", "unsignedInt", "unsignedShort", "unsignedByte",
        "positiveInteger", "float", "double", "duration", "dateTime", "time", "date", "gYearMonth",
        "gYear", "gMonthDay", "gDay", "gMonth", "hexBinary", "base64Binary",
    ]

    static let facets: Set<String> = [
        "length", "minLength", "maxLength", "pattern", "totalDigits", "fractionDigits",
        "minInclusive", "maxInclusive", "minExclusive", "maxExclusive",
    ]

    public func acceptsParameter(_ name: String, datatype: String) -> Bool {
        Self.facets.contains(name)
    }

    public func datatype(named name: String, parameters: [RelaxNGParameter]) -> (any RelaxNGDatatype)? {
        guard Self.types.contains(name) else { return nil }
        // QName and NOTATION are context-dependent: a prefix resolves where
        // the value is written, which XPath's cast cannot see.
        let qnameLike = name == "QName" || name == "NOTATION"
        let facetType = qnameLike ? "string" : name
        return XSDDatatype(
            name: name,
            qnameLike: qnameLike,
            castable: qnameLike ? nil : XPathCheck("$v castable as xs:\(name)"),
            equal: qnameLike ? nil : XPathCheck("xs:\(name)($v) eq xs:\(name)($w)"),
            facets: parameters.map { XSDDatatype.facet($0, type: facetType) })
    }
}

/// One compiled XPath predicate, or the failure to compile it (which then
/// answers false, as the CL engine's handler-case does).
struct XPathCheck: @unchecked Sendable {
    // @unchecked: XPathIR is an immutable value tree that does not declare
    // Sendable; nothing here mutates it after init.
    let ir: XPathIR?

    init(_ source: String) { ir = try? XPathParser.parse(source) }

    func callAsFunction(_ bindings: [String: String]) -> Bool {
        guard let ir else { return false }
        var env = XPathEnvironment()
        for (name, value) in bindings { env.variables[name] = [.atomic(.string(value))] }
        guard let result = try? XPathEvaluator.eval(ir, env), let first = result.first,
              case .atomic(.boolean(let b)) = first else { return false }
        return b
    }
}

struct XSDDatatype: RelaxNGDatatype {
    let name: String
    let qnameLike: Bool
    let castable: XPathCheck?
    let equal: XPathCheck?
    /// Each parameter as a check of the value, bound as $v.
    let facets: [@Sendable (String) -> Bool]

    var library: String { "http://www.w3.org/2001/XMLSchema-datatypes" }

    func allows(_ value: String, context: any RelaxNGNamespaceContext) -> Bool {
        if qnameLike {
            guard resolveQName(value, context) != nil else { return false }
        } else if let castable, !castable(["v": value]) {
            return false
        }
        return facets.allSatisfy { $0(value) }
    }

    func equal(_ a: String, _ contextA: any RelaxNGNamespaceContext,
               _ b: String, _ contextB: any RelaxNGNamespaceContext) -> Bool {
        if qnameLike {
            guard let x = resolveQName(a, contextA), let y = resolveQName(b, contextB) else { return false }
            return x == y
        }
        return equal?(["v": a, "w": b]) ?? false
    }

    /// An XPath string literal of S.
    static func literal(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }

    /// A facet (RELAX NG XSD Datatypes §2) as a check: on the typed value
    /// where the facet is on the value space, on the lexical form where it
    /// is on the lexical space (pattern). The argument is part of the
    /// expression, as in the CL engine — a malformed one fails to parse and
    /// the facet then admits nothing.
    static func facet(_ p: RelaxNGParameter, type: String) -> @Sendable (String) -> Bool {
        let arg = p.value.trimmingCharacters(in: [" "])
        switch p.name {
        case "length", "minLength", "maxLength":
            let op = p.name == "length" ? "=" : p.name == "minLength" ? ">=" : "<="
            if type == "hexBinary" {
                let check = XPathCheck("(string-length($t) idiv 2) \(op) \(arg)")
                return { check(["t": $0.trimmingCharacters(in: [" "])]) }
            }
            let len = ["NMTOKENS", "IDREFS", "ENTITIES"].contains(type)
                ? "count(tokenize(normalize-space($v), ' '))"
                : "string-length(string(xs:\(type)($v)))"
            let check = XPathCheck("\(len) \(op) \(arg)")
            return { check(["v": $0]) }
        case "pattern":
            let check = XPathCheck("matches($v, \(literal("^(?:" + p.value + ")$")))")
            return { check(["v": $0]) }
        case "minInclusive", "maxInclusive", "minExclusive", "maxExclusive":
            let op = ["minInclusive": "ge", "maxInclusive": "le", "minExclusive": "gt"][p.name] ?? "lt"
            let check = XPathCheck("xs:\(type)($v) \(op) xs:\(type)(\(literal(p.value)))")
            return { check(["v": $0]) }
        case "totalDigits":
            let check = XPathCheck(
                "string-length(replace(string(abs(xs:decimal($v))), '[^0-9]|^0+|\\.0*$', '')) le \(arg)")
            return { check(["v": $0]) }
        case "fractionDigits":
            let check = XPathCheck("string-length(substring-after(string(xs:decimal($v)), '.')) le \(arg)")
            return { check(["v": $0]) }
        default:
            return { _ in true }
        }
    }
}
