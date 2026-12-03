import Foundation

/// The attribute TYPES an internal DTD subset declares (XML 1.0 §3.3,
/// AttlistDecl) — for the two questions the data model asks of them: which
/// attributes are IDs (dm:is-id, XDM 3.1 §5.5) and which are IDREF or
/// IDREFS (dm:is-idrefs, XDM 3.1 §5.6). `Marking` is the answer both loaders apply.
///
/// Its own reader because the platform's will not say: Foundation's
/// XMLParser reports each ATTLIST declaration to its delegate with an
/// EMPTY `type` (measured 2026-10-19, Darwin), so an ID and a CDATA
/// attribute arrive identical. The loader calls this only once the
/// parser has reported a declaration, so a document without one pays
/// nothing.
///
///     AttlistDecl ::= '<!ATTLIST' S Name AttDef* S? '>'
///     AttDef      ::= S Name S AttType S DefaultDecl
///     AttType     ::= 'CDATA' | 'ID' | ... | 'NOTATION' S '(' ... ')' | '(' ... ')'
///     DefaultDecl ::= '#REQUIRED' | '#IMPLIED' | (('#FIXED' S)? AttValue)
///
/// Declarations written through parameter-entity references are not
/// expanded; an attribute declared that way is not seen as an ID.
public enum DTDAttributeTypes {

    /// What a declared type makes an attribute, for the data model.
    public enum Marking: Equatable, Sendable {
        /// dm:is-id: type ID.
        case id
        /// dm:is-idrefs: type IDREF or IDREFS.
        case idrefs

        public init?(declaredType type: String) {
            switch type {
            case "ID": self = .id
            case "IDREF", "IDREFS": self = .idrefs
            default: return nil
            }
        }
    }

    /// `element attribute` (qualified names as written) → the type the
    /// internal subset of DOCUMENT declares for it (`CDATA`, `ID`, `IDREFS`,
    /// an enumeration's group …). The FIRST declaration of an attribute is
    /// binding (XML 1.0 §3.3).
    public static func declaredTypes(in document: Data) -> [String: String] {
        guard let subset = internalSubset(of: document) else { return [:] }
        var types: [String: String] = [:]
        for declaration in attlists(in: subset) {
            var tokens = declaration[...]
            guard let element = tokens.popFirst() else { continue }
            while let name = tokens.popFirst(), let type = tokens.popFirst() {
                if type == "NOTATION" { _ = tokens.popFirst() }            // its (…) group
                guard let first = tokens.popFirst() else { break }
                if first == "#FIXED" { _ = tokens.popFirst() }            // its AttValue
                let key = "\(element) \(name)"
                if types[key] == nil { types[key] = type }
            }
        }
        return types
    }

    /// The attributes `declaredTypes` marks, by `element attribute`.
    public static func markings(in document: Data) -> [String: Marking] {
        declaredTypes(in: document).compactMapValues(Marking.init(declaredType:))
    }

    /// `element attribute` for every attribute declared with type ID.
    public static func idAttributes(in document: Data) -> Set<String> {
        Set(markings(in: document).filter { $0.value == .id }.keys)
    }

    /// The text between `<!DOCTYPE … [` and its `]`, if there is one —
    /// before the root element, skipping quoted literals.
    static func internalSubset(of document: Data) -> String? {
        let bytes = [UInt8](document.prefix(1 << 20))
        guard let doctype = find(Array("<!DOCTYPE".utf8), in: bytes, from: 0) else { return nil }
        var i = doctype
        var quote: UInt8?
        var open: Int?
        while i < bytes.count {
            let b = bytes[i]
            if let q = quote { if b == q { quote = nil } }
            else if b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") { quote = b }
            else if open == nil, b == UInt8(ascii: ">") { return nil }   // no internal subset
            else if open == nil, b == UInt8(ascii: "[") { open = i + 1 }
            else if let start = open, b == UInt8(ascii: "]") {
                return String(decoding: bytes[start..<i], as: UTF8.self)
            }
            i += 1
        }
        return nil
    }

    /// Each `<!ATTLIST …>` as tokens: names and keywords, a parenthesised
    /// group as one token, a quoted literal as one token. Comments and
    /// processing instructions are skipped.
    static func attlists(in subset: String) -> [[String]] {
        var result: [[String]] = []
        var rest = Substring(subset)
        while let start = rest.range(of: "<") {
            rest = rest[start.lowerBound...]
            if rest.hasPrefix("<!--") {
                guard let end = rest.range(of: "-->") else { break }
                rest = rest[end.upperBound...]; continue
            }
            if rest.hasPrefix("<?") {
                guard let end = rest.range(of: "?>") else { break }
                rest = rest[end.upperBound...]; continue
            }
            guard rest.hasPrefix("<!ATTLIST") else { rest = rest.dropFirst(); continue }
            rest = rest.dropFirst("<!ATTLIST".count)
            var tokens: [String] = []
            while let c = rest.first, c != ">" {
                if c.isWhitespace { rest = rest.dropFirst(); continue }
                let token: Substring
                if c == "\"" || c == "'" || c == "(" {
                    let closer: Character = c == "(" ? ")" : c
                    let body = rest.dropFirst()
                    let end = body.firstIndex(of: closer).map { body.index(after: $0) } ?? rest.endIndex
                    token = rest[..<end]
                } else {
                    token = rest.prefix { !$0.isWhitespace && $0 != ">" && $0 != "(" }
                }
                tokens.append(String(token))
                rest = rest[token.endIndex...]
            }
            rest = rest.dropFirst()
            result.append(tokens)
        }
        return result
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8], from: Int) -> Int? {
        guard needle.count <= haystack.count else { return nil }
        var i = from
        while i + needle.count <= haystack.count {
            if haystack[i] == needle[0], Array(haystack[i..<i + needle.count]) == needle { return i }
            i += 1
        }
        return nil
    }
}
