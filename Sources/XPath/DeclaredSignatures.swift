import Foundation
import XDM

/// The function signatures F&O 3.1 declares in the fn, math, map and array
/// namespaces (plan-0026 S4): the CL engine's spec-derived table
/// (`DeclaredSignatures.generated.swift`, tools/emit-declared-signatures.py).
///
/// What it decides, for a host that is XPath alone (the QT3 bridge, which
/// stands where a parser's static phase would): which names and arities are
/// in the static context. A call to anything else in those namespaces is
/// XPST0017, as the CL engine's XPath route has it — format-date#3 (F&O
/// declares 2 and 5), and XSLT's own functions (current, document, key,
/// system-property …), which this package's function space carries for the
/// XSLT host. An XSLT host keeps them; nothing here changes the shared
/// `FunctionSpace`.
public enum DeclaredSignatures {

    struct Row {
        let prefix: String, localName: String, arity: Int, variadic: Bool
        let result: String, parameters: [String]
        init(_ prefix: String, _ localName: String, _ arity: Int, _ variadic: Bool,
             _ result: String, _ parameters: [String]) {
            self.prefix = prefix; self.localName = localName; self.arity = arity
            self.variadic = variadic; self.result = result; self.parameters = parameters
        }
    }

    static let namespaces: [String: String] = [
        "fn": fnNamespace, "math": MathLibrary.namespace,
        "map": MapArrayLibrary.mapNamespace, "array": MapArrayLibrary.arrayNamespace,
    ]

    private struct Key: Hashable { let namespaceURI: String, localName: String }

    private static let byName: [Key: [Row]] = {
        var table: [Key: [Row]] = [:]
        for row in rows {
            table[Key(namespaceURI: namespaces[row.prefix]!, localName: row.localName), default: []].append(row)
        }
        return table
    }()

    /// Does F&O 3.1 govern this namespace (so that a name or arity it does
    /// not declare is not a function)?
    public static func governs(_ namespaceURI: String) -> Bool {
        namespaces.values.contains(namespaceURI)
    }

    /// Is NAMESPACE:LOCAL#ARITY a function F&O 3.1 declares? (A variadic
    /// row, fn:concat, declares its arity and every one above it.)
    public static func declares(_ namespaceURI: String, _ localName: String, arity: Int) -> Bool {
        (byName[Key(namespaceURI: namespaceURI, localName: localName)] ?? []).contains {
            $0.variadic ? arity >= $0.arity : arity == $0.arity
        }
    }

    /// The declared signature of a fixed-arity row, its types read by this
    /// package's own sequence-type parser; nil when F&O declares none, or a
    /// type does not parse here. Read while `FunctionSpace.builtins` is
    /// being built, so it parses against an empty space (a sequence type
    /// names no function).
    static func parsedArguments(_ namespaceURI: String, _ localName: String, arity: Int) -> FunctionSignature? {
        guard let row = (byName[Key(namespaceURI: namespaceURI, localName: localName)] ?? [])
            .first(where: { !$0.variadic && $0.arity == arity }) else { return nil }
        func parse(_ text: String) -> SequenceType? {
            try? XPathParser.parseSequenceType(text, namespaces: typeNamespaces, functions: emptySpace)
        }
        let parameters = row.parameters.compactMap(parse)
        guard parameters.count == row.parameters.count, let result = parse(row.result) else { return nil }
        return FunctionSignature(parameters: parameters, result: result)
    }

    private static let typeNamespaces: [String: String] = namespaces.merging(
        ["xs": "http://www.w3.org/2001/XMLSchema"]) { first, _ in first }

    private static let emptySpace = FunctionSpace(
        names: [], arities: [], tiers: [], implementations: [], policies: [], signatures: [],
        variadicSignatures: [], ancestors: [])

    /// Is NAMESPACE:LOCAL#ARITY in an XPath host's static context: declared
    /// by F&O 3.1, or in a namespace F&O 3.1 does not govern?
    public static func inXPathStaticContext(_ namespaceURI: String, _ localName: String, arity: Int) -> Bool {
        !governs(namespaceURI) || declares(namespaceURI, localName, arity: arity)
    }

    /// A function XSLT declares for itself (plan-0133,
    /// `XSLTSignatures.generated.swift`, tools/xslt-signatures.py): XSLT 3.0's
    /// prototypes, and XSLT 4.0's for the two this package's space carries
    /// that 3.0 has not.
    struct XSLTRow {
        let source: String, localName: String, arity: Int
        let result: String, parameters: [String]
        init(_ source: String, _ localName: String, _ arity: Int, _ result: String, _ parameters: [String]) {
            self.source = source; self.localName = localName; self.arity = arity
            self.result = result; self.parameters = parameters
        }
    }

    /// XSLT's declared signature of fn:LOCAL#ARITY, or nil when XSLT declares
    /// none: read as `parsedArguments` reads F&O's (against an empty space:
    /// it is read while `FunctionSpace.builtins` is built), a parenthesised
    /// choice (XSLT 4.0's `(xs:string | xs:QName)') alternative by
    /// alternative.
    static func parsedXSLT(_ localName: String, arity: Int) -> FunctionSignature? {
        guard let row = xsltRows.first(where: { $0.localName == localName && $0.arity == arity }) else { return nil }
        func parse(_ text: String) -> SequenceType? {
            if text.hasPrefix("("), let close = text.lastIndex(of: ")"), text.contains("|") {
                let occurrence: SequenceType.Occurrence? = ["": .one, "?": .optional, "*": .zeroOrMore,
                                                            "+": .oneOrMore][String(text[text.index(after: close)...])]
                let alternatives = text[text.index(after: text.startIndex)..<close].split(separator: "|").map {
                    parse($0.trimmingCharacters(in: .whitespaces))
                }
                guard let occurrence, alternatives.allSatisfy({ $0?.occurrence == .one }) else { return nil }
                return SequenceType(.choice(alternatives.map { $0!.itemType }), occurrence)
            }
            return try? XPathParser.parseSequenceType(text, namespaces: typeNamespaces, functions: emptySpace)
        }
        let parameters = row.parameters.compactMap(parse)
        guard parameters.count == row.parameters.count, let result = parse(row.result) else { return nil }
        return FunctionSignature(parameters: parameters, result: result)
    }

    /// XPath 3.1's constructor function form, F&O 3.1 §18.1: "The form of the
    /// constructor function for an atomic type eg:TYPE is: eg:TYPE($arg as
    /// xs:anyAtomicType?) as eg:TYPE?" (a list type's result is its item
    /// type's `*', which an argument policy does not read).
    static func constructor(_ localName: String) -> FunctionSignature {
        FunctionSignature(parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
                          result: SequenceType(.atomic(localName), .optional))
    }
}
