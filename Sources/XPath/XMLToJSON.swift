import Foundation
import XDM

/// `fn:xml-to-json` — F&O 3.1 §17.5.4.
///
/// The inverse direction of the XML representation of JSON (§17.4.2): a
/// node tree in the fn namespace (`map` / `array` / `string` / `number` /
/// `boolean` / `null`, keys on `@key`) becomes JSON text. The input is
/// checked as §17.5.4 requires of a processor that does not validate — "the
/// content of the element, after stripping all attributes (at any depth) in
/// namespaces other than http://www.w3.org/2005/xpath-functions, is such
/// that validation against the schema would have an outcome of valid" —
/// and FOJS0006 names what is not. String escaping is `JSONText.written`'s.
///
/// The lexical form of a number is NOT preserved: "the string result of
/// xs:string(xs:double(fn:string($E)))", so `007` is `7` and `-1E-6` is
/// `-1.0E-6`.
enum XMLToJSON {

    static let fnNamespace = "http://www.w3.org/2005/xpath-functions"

    /// The whitespace between tokens: §17.5.4's `indent` — "false: The
    /// processor must not insert any insignificant whitespace between JSON
    /// tokens. true: The processor may insert whitespace between JSON tokens
    /// in order to improve readability. The specification imposes no
    /// constraints on how this is done." THE ONE PLACE that choice is made:
    /// indented is a newline and two spaces per level before each member,
    /// and ": " after a key.
    enum Layout {
        case compact, indented

        func open(_ level: Int) -> String {
            self == .compact ? "" : "\n" + String(repeating: "  ", count: level)
        }

        var colon: String { self == .compact ? ":" : ": " }
    }

    static func convert(_ node: any XDMNode, options: OptionMap = .none) throws -> String {
        let layout: Layout = try options.boolean("indent") == true ? .indented : .compact
        var start = node
        switch node.nodeKind {
        case .document:
            // "A document node having exactly one element child and no text
            // node children"
            let elements = node.children.filter { $0.nodeKind == .element }
            guard elements.count == 1, !node.children.contains(where: { $0.nodeKind == .text }) else {
                throw invalid("a document node must have exactly one element child and no text")
            }
            start = elements[0]
        case .element: break
        default: throw invalid("the input must be a document or element node")
        }
        var out = ""
        try write(start, allowedKey: true, layout, level: 0, into: &out)
        return out
    }

    private static func invalid(_ message: String) -> XDMError {
        XDMError(.FOJS0006, "fn:xml-to-json: \(message)")
    }

    /// The attributes the schema allows on an element named LOCAL (in no
    /// namespace or the fn namespace — attributes elsewhere are stripped).
    private static func checkAttributes(_ node: any XDMNode, _ local: String, keyed: Bool) throws {
        for attribute in node.attributes {
            guard let name = attribute.nodeName else { continue }
            guard name.namespaceURI.isEmpty || name.namespaceURI == fnNamespace else { continue }
            let allowed = name.namespaceURI.isEmpty
                && ((keyed && (name.localName == "key" || name.localName == "escaped-key"))
                    || (local == "string" && name.localName == "escaped"))
            guard allowed else {
                throw invalid("the attribute \(name.localName) is not allowed on \(local)")
            }
            if name.localName != "key", boolean(attribute.stringValue) == nil {
                throw invalid("@\(name.localName)=\"\(attribute.stringValue)\" is not an xs:boolean")
            }
        }
    }

    /// The xs:boolean value of TEXT, whitespace collapsed; nil if none.
    private static func boolean(_ text: String) -> Bool? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }

    /// XSD 1.1 Part 2 §3.3.5, xs:double's lexical space less INF and NaN —
    /// "the value must not be positive or negative infinity, nor NaN".
    private static func isFiniteDoubleLexical(_ text: String) -> Bool {
        var scalars = Substring(text)
        if let sign = scalars.first, sign == "+" || sign == "-" { scalars = scalars.dropFirst() }
        let mantissa = scalars.prefix { $0 != "e" && $0 != "E" }
        let exponent = scalars.dropFirst(mantissa.count)
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              parts.contains(where: { !$0.isEmpty }) else { return false }
        if exponent.isEmpty { return true }
        var digits = exponent.dropFirst()
        if let sign = digits.first, sign == "+" || sign == "-" { digits = digits.dropFirst() }
        return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func write(_ node: any XDMNode, allowedKey: Bool, _ layout: Layout,
                              level: Int, into out: inout String) throws {
        guard node.nodeKind == .element, let name = node.nodeName, name.namespaceURI == fnNamespace else {
            throw invalid("expected an element in the fn namespace, found \(node.nodeName?.localName ?? "a \(node.nodeKind)")")
        }
        let local = name.localName
        try checkAttributes(node, local, keyed: allowedKey)
        let elements = node.children.filter { $0.nodeKind == .element }
        let text = node.children.filter { $0.nodeKind == .text }.map(\.stringValue).joined()
        switch local {
        case "map", "array":
            guard text.allSatisfy(\.isWhitespace) else {
                throw invalid("\(local) has text content")
            }
        default:
            guard elements.isEmpty else { throw invalid("\(local) has element content") }
        }
        switch local {
        case "map":
            out += "{"
            var keys: Set<String> = []
            for (index, child) in elements.enumerated() {
                if index > 0 { out += "," }
                out += layout.open(level + 1)
                guard let key = attribute(child, "key") else {
                    throw invalid("a child of map has no key")
                }
                let escapedKey = flag(child, "escaped-key")
                // "the normalized key": escapes expanded under escaped-key
                let normalized = escapedKey ? try unescaped(key) : key
                guard keys.insert(normalized).inserted else {
                    throw invalid("the map has the key \"\(normalized)\" twice")
                }
                out += "\"" + (try JSONText.written(key, escaped: escapedKey)) + "\"" + layout.colon
                try write(child, allowedKey: true, layout, level: level + 1, into: &out)
            }
            if !elements.isEmpty { out += layout.open(level) }
            out += "}"
        case "array":
            out += "["
            for (index, child) in elements.enumerated() {
                if index > 0 { out += "," }
                out += layout.open(level + 1)
                try write(child, allowedKey: false, layout, level: level + 1, into: &out)
            }
            if !elements.isEmpty { out += layout.open(level) }
            out += "]"
        case "string":
            out += "\"" + (try JSONText.written(node.stringValue, escaped: flag(node, "escaped"))) + "\""
        case "number":
            let lexical = node.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isFiniteDoubleLexical(lexical), let value = Double(lexical), value.isFinite else {
                throw invalid("\"\(lexical)\" is not a finite xs:double")
            }
            out += Item.atomic(.number(.double(value))).stringValue
        case "boolean":
            guard let value = boolean(node.stringValue) else {
                throw invalid("\"\(node.stringValue)\" is not an xs:boolean")
            }
            out += value ? "true" : "false"
        case "null":
            guard text.allSatisfy(\.isWhitespace) else { throw invalid("null has content") }
            out += "null"
        default:
            throw invalid("unexpected element \(local)")
        }
    }

    /// KEY with its JSON escapes expanded — FOJS0007 for an invalid one.
    private static func unescaped(_ key: String) throws -> String {
        // `written` checks every escape (FOJS0007); the expansion is the
        // parser's, reading the checked text as a JSON string.
        let checked = try JSONText.written(key, escaped: true)
        guard case .string(let string) = try JSONText.parse(
            "\"" + checked + "\"", strings: .unescaped(fallback: nil)) else { return key }
        return string.text
    }

    private static func attribute(_ node: any XDMNode, _ name: String) -> String? {
        node.attributes.first { $0.nodeName?.localName == name && $0.nodeName?.namespaceURI == "" }?
            .stringValue
    }

    private static func flag(_ node: any XDMNode, _ name: String) -> Bool {
        boolean(attribute(node, name) ?? "false") ?? false
    }
}
