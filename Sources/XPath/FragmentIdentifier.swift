import Foundation
import XDM

/// A fragment identifier on a URI reference to an XML resource — what
/// XSLT 3.0 §20.1 fn:document does with one: "the fragment identifier is
/// interpreted according to the rules for the media type of the resource
/// representation identified by the URI, and is used to select zero or
/// more nodes that are descendant-or-self nodes of the returned document
/// node". [ERR XTDE1160] when the fragment identifier "does not conform to
/// the rules for fragment identifiers for that media type".
///
/// For XML (RFC 7303 §5) those rules are the XPointer Framework: a
/// SHORTHAND POINTER (a bare NCName, the element whose ID it is), or
/// SCHEME-BASED pointer parts, tried left to right until one identifies
/// something. The schemes understood are `SCHEMES` — the one place to
/// add another (`xpointer()` would be the next); a pointer with no part
/// in a scheme understood here is XTDE1160, never a silent empty answer.
/// A well-formed pointer that identifies nothing selects nothing
/// (XSLT30TS id-001: `document('#non-existent', /)` is empty).
public enum FragmentIdentifier {

    /// The pointer schemes this processor interprets. `xmlns()` binds a
    /// prefix for the parts after it and identifies nothing by itself;
    /// `element()` (XPointer element() Scheme) is a child sequence.
    public static let schemes: Set<String> = ["element", "xmlns"]

    /// The nodes FRAGMENT (still percent-encoded, as written after `#`)
    /// selects in DOCUMENT.
    public static func select(_ fragment: String, in document: any XDMNode) throws -> [any XDMNode] {
        let pointer = fragment.removingPercentEncoding ?? fragment
        if isNCName(pointer) {
            return element(withID: pointer, in: document).map { [$0] } ?? []
        }
        let parts = try pointerParts(pointer)
        guard parts.contains(where: { schemes.contains($0.scheme) && $0.scheme != "xmlns" }) else {
            throw XDMError(.XTDE1160, "fn:document: the fragment identifier #\(fragment) uses no "
                           + "pointer scheme this processor interprets ("
                           + schemes.sorted().joined(separator: ", ") + ")")
        }
        for part in parts where part.scheme == "element" {
            if let node = try childSequence(part.data, in: document, fragment: fragment) {
                return [node]
            }
        }
        return []
    }

    /// XPointer Framework §3.2: the element with ID NAME — the first in
    /// document order, should a document repeat one.
    public static func element(withID name: String, in root: any XDMNode) -> (any XDMNode)? {
        IDLookup.elements(withIDs: [name], in: root).first
    }

    // MARK: - The grammar

    struct PointerPart { let scheme: String; let data: String }

    /// SchemeBased ::= PointerPart (S? PointerPart)*;
    /// PointerPart ::= SchemeName '(' SchemeData ')', where `^` escapes
    /// `(`, `)` and `^` inside the data and unescaped parentheses balance.
    static func pointerParts(_ pointer: String) throws -> [PointerPart] {
        func malformed() -> XDMError {
            XDMError(.XTDE1160, "fn:document: #\(pointer) is not a shorthand pointer or "
                     + "a sequence of XPointer scheme-based parts")
        }
        var parts: [PointerPart] = []
        var rest = Substring(pointer)
        while true {
            rest = rest.drop(while: \.isWhitespace)
            if rest.isEmpty { break }
            guard let open = rest.firstIndex(of: "(") else { throw malformed() }
            let scheme = String(rest[..<open])
            guard isQName(scheme) else { throw malformed() }
            var data = ""
            var depth = 1
            var i = rest.index(after: open)
            while i < rest.endIndex {
                let c = rest[i]
                if c == "^" {
                    let next = rest.index(after: i)
                    guard next < rest.endIndex, "()^".contains(rest[next]) else { throw malformed() }
                    data.append(rest[next])
                    i = rest.index(after: next)
                    continue
                }
                if c == "(" { depth += 1 }
                if c == ")" { depth -= 1; if depth == 0 { break } }
                data.append(c)
                i = rest.index(after: i)
            }
            guard depth == 0, i < rest.endIndex else { throw malformed() }
            parts.append(PointerPart(scheme: scheme, data: data))
            rest = rest[rest.index(after: i)...]
        }
        guard !parts.isEmpty else { throw malformed() }
        return parts
    }

    /// element() scheme: ElementSchemeData ::= (NCName ChildSequence?) |
    /// ChildSequence; ChildSequence ::= ('/' [1-9] [0-9]*)+ — the NCName a
    /// shorthand pointer, each step the n-th ELEMENT child.
    static func childSequence(_ data: String, in document: any XDMNode,
                              fragment: String) throws -> (any XDMNode)? {
        func malformed(_ why: String) -> XDMError {
            XDMError(.XTDE1160, "fn:document: element(\(data)) in #\(fragment): \(why)")
        }
        let steps = data.split(separator: "/", omittingEmptySubsequences: false)
        let head = String(steps[0])
        let positions = steps.dropFirst()
        let start: (any XDMNode)?
        if head.isEmpty {
            guard !positions.isEmpty else { throw malformed("no name and no child sequence") }
            start = document
        } else {
            guard isNCName(head) else { throw malformed("\(head) is not an NCName") }
            start = element(withID: head, in: document)
        }
        guard var node = start else { return nil }
        for step in positions {
            guard let n = Int(step), n >= 1, step.first != "0" else {
                throw malformed("\"\(step)\" is not a child position")
            }
            let elements = node.children.filter { $0.nodeKind == .element }
            guard n <= elements.count else { return nil }
            node = elements[n - 1]
        }
        return node
    }

    /// An ID's value is compared after whitespace normalization (XML 1.0
    /// §3.3.3: an ID attribute's value is tokenized-type normalized).
    static func trimmedID(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func isNCName(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first,
              first == "_" || CharacterSet.letters.contains(first) else { return false }
        return text.unicodeScalars.allSatisfy {
            $0 == "_" || $0 == "-" || $0 == "." || CharacterSet.alphanumerics.contains($0)
                || CharacterSet.nonBaseCharacters.contains($0)
        }
    }

    static func isQName(_ text: String) -> Bool {
        let pieces = text.split(separator: ":", omittingEmptySubsequences: false)
        return (1...2).contains(pieces.count) && pieces.allSatisfy { isNCName(String($0)) }
    }
}
