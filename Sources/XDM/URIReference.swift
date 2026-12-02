/// RFC 3986 reference resolution (§5.2), lexically: no filesystem, no
/// Foundation `URL`, no percent-decoding.
///
/// THE ONE OWNER. xsl:include / xsl:import (and the function pre-pass
/// that walks them), xsl:source-document, fn:doc / document(),
/// fn:resolve-uri and xml:base all resolve here. There were two
/// resolvers before this — a segment-collapse in the XSLT compiler and
/// `URL(string:relativeTo:)` in XPath — and the first had no idea a
/// reference could carry a scheme: `xsl:import href="file:///Users/…"`
/// became `…/sico/file:///Users/…`, an absolute reference treated as a
/// relative path (§5.2.2 takes an absolute reference AS IS, less its
/// dot segments).
///
/// A base with no scheme — a plain path, which is what the string-only
/// callers and the corpus harness pass — runs through the same
/// algorithm with the scheme undefined, so `../lib.xsl` against
/// `a/b/main.xsl` is `a/lib.xsl` either way.
public enum URIReference {

    /// The five components of RFC 3986 Appendix B's regular expression.
    /// Nil is UNDEFINED, which the algorithm distinguishes from empty
    /// (`file:///x` has an empty authority; `x` has none).
    struct Parts: Equatable {
        var scheme: String?
        var authority: String?
        var path: String
        var query: String?
        var fragment: String?

        /// §5.3 recomposition.
        var recomposed: String {
            var out = ""
            if let scheme { out += scheme + ":" }
            if let authority { out += "//" + authority }
            out += path
            if let query { out += "?" + query }
            if let fragment { out += "#" + fragment }
            return out
        }
    }

    /// Appendix B: `^(([^:/?#]+):)?(//([^/?#]*))?([^?#]*)(\?([^#]*))?(#(.*))?`,
    /// by hand (every string matches it; the groups are found in order).
    static func parse(_ reference: String) -> Parts {
        var rest = Substring(reference)
        var parts = Parts(path: "")
        if let hash = rest.firstIndex(of: "#") {
            parts.fragment = String(rest[rest.index(after: hash)...])
            rest = rest[..<hash]
        }
        if let mark = rest.firstIndex(of: "?") {
            parts.query = String(rest[rest.index(after: mark)...])
            rest = rest[..<mark]
        }
        // Only a SYNTACTIC scheme (§3.1) is one: Appendix B's looser
        // group would take `my file:x` apart, which no resolver wants.
        if let colon = rest.firstIndex(of: ":"), hasScheme(String(rest)) {
            parts.scheme = String(rest[..<colon])
            rest = rest[rest.index(after: colon)...]
        }
        if rest.hasPrefix("//") {
            rest = rest.dropFirst(2)
            let end = rest.firstIndex(of: "/") ?? rest.endIndex
            parts.authority = String(rest[..<end])
            rest = rest[end...]
        }
        parts.path = String(rest)
        return parts
    }

    /// True when REFERENCE begins with a scheme (§3.1:
    /// `ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`) — an absolute
    /// reference, which no base changes.
    public static func hasScheme(_ reference: String) -> Bool {
        guard let colon = reference.firstIndex(of: ":"), colon != reference.startIndex,
              let first = reference.first, first.isASCII, first.isLetter else { return false }
        return reference[..<colon].allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0))
        }
    }

    /// REFERENCE resolved against BASE: §5.2.2, strict. An EMPTY base
    /// answers REFERENCE unchanged (the string-only callers' contract:
    /// with nothing to resolve against, the href is the key).
    public static func resolve(_ reference: String, against base: String) -> String {
        let r = parse(reference)
        // §5.2.2's first branch needs no base at all.
        if r.scheme != nil {
            var t = r
            t.path = removeDotSegments(r.path)
            return t.recomposed
        }
        guard !base.isEmpty else { return reference }
        let b = parse(base)
        var t = Parts(path: "")
        if r.authority != nil {
            t.authority = r.authority
            t.path = removeDotSegments(r.path)
            t.query = r.query
        } else {
            if r.path.isEmpty {
                t.path = b.path
                t.query = r.query ?? b.query
            } else {
                t.path = r.path.hasPrefix("/")
                    ? removeDotSegments(r.path)
                    : removeDotSegments(merge(b, r.path))
                t.query = r.query
            }
            t.authority = b.authority
        }
        t.scheme = b.scheme
        t.fragment = r.fragment
        return t.recomposed
    }

    /// §5.2.3. The base's QUERY and FRAGMENT take no part: only its path
    /// up to the last "/" — which is why a "/" inside `?x=a/b` must not
    /// be taken for a directory, and why the base is parsed first.
    static func merge(_ base: Parts, _ path: String) -> String {
        if base.authority != nil && base.path.isEmpty { return "/" + path }
        guard let slash = base.path.lastIndex(of: "/") else { return path }
        return String(base.path[...slash]) + path
    }

    /// §5.2.4, the algorithm as written (input buffer → output buffer).
    static func removeDotSegments(_ path: String) -> String {
        var input = Substring(path)
        var output: [Substring] = []   // each segment carries its leading "/", if any
        while !input.isEmpty {
            if input.hasPrefix("../") {
                input = input.dropFirst(3)                                   // A
            } else if input.hasPrefix("./") {
                input = input.dropFirst(2)                                   // A
            } else if input.hasPrefix("/./") {
                input = input.dropFirst(2)                                   // B
            } else if input == "/." {
                input = "/"                                                  // B
            } else if input.hasPrefix("/../") {
                input = input.dropFirst(3)                                   // C
                if !output.isEmpty { output.removeLast() }
            } else if input == "/.." {
                input = "/"                                                  // C
                if !output.isEmpty { output.removeLast() }
            } else if input == "." || input == ".." {
                input = ""                                                   // D
            } else {                                                         // E
                let start = input.hasPrefix("/") ? input.index(after: input.startIndex)
                                                 : input.startIndex
                let end = input[start...].firstIndex(of: "/") ?? input.endIndex
                output.append(input[..<end])
                input = input[end...]
            }
        }
        return output.joined()
    }
}
