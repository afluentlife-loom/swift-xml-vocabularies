import Foundation
import XDM

/// spec:fn-40#func-parse-uri “fn:parse-uri” and fn:build-uri, and spec:fn-40#func-decode-from-uri “fn:decode-from-uri”'s decoding which
/// fn:decode-from-uri and parse-uri's "uri decoding" share (plan-0051 S3),
/// ported from the CL engine's src/fn/fn40-uri.lisp (cl 98ae45c8), each step
/// of spec:fn-40#func-parse-uri “fn:parse-uri” one function, in the draft's order.
extension Functions40 {
    static let uriRows: [Row] = [
        // spec:fn-40#func-decode-from-uri “fn:decode-from-uri”: "If $value is the empty sequence, the
        // function returns the zero-length string"; "Plus signs are no longer
        // decoded as spaces"
        fn("decode-from-uri", 1) { args, _ in
            [.atomic(.string(args[0].isEmpty ? "" : URI40.decode(args[0][0].stringValue)))]
        },
        // spec:fn-40#func-parse-uri “fn:parse-uri”($value as xs:string?, $options as map(*)? :=
        // {}) as fn:uri-structure-record?
        fn("parse-uri", 1...2) { args, _ in
            let options = try URI40.options(args.count > 1 ? args[1] : [], "fn:parse-uri")
            guard let v = args[0].first else { return [] }
            return [.map(try URI40.parse(v.stringValue, options))]
        },
        // spec:fn-40#func-build-uri “fn:build-uri”($parts as fn:uri-structure-record, $options as
        // map(*)? := {}) as xs:string
        fn("build-uri", 1...2) { args, _ in
            let options = try URI40.options(args.count > 1 ? args[1] : [], "fn:build-uri")
            guard args[0].count == 1, case .map(let parts) = args[0][0] else {
                throw XDMError(.XPTY0004, "fn:build-uri: $parts is fn:uri-structure-record")
            }
            return [.atomic(.string(try URI40.build(parts, options)))]
        },
    ].flatMap { $0 }
}

enum URI40 {
    // MARK: - spec:fn-40#func-decode-from-uri “fn:decode-from-uri” decoding

    static func isXMLChar(_ c: UInt32) -> Bool {
        c == 0x9 || c == 0xA || c == 0xD || (0x20...0xD7FF).contains(c) || (0xE000...0xFFFD).contains(c)
            || (0x10000...0x10FFFF).contains(c)
    }

    /// "the value is first converted to a sequence of octets. Any substring
    /// that matches the regular expression %[a-fA-F0-9][a-fA-F0-9] is
    /// replaced with an octet …"; "If % is followed by up to two characters
    /// that are not hexadecimal digits, these characters are replaced by
    /// octets xEF, xBF, and xBD" — up to two OCTETS (QT4 decode-from-uri-14,
    /// -15); then the octets read as UTF-8: "If an invalid UTF-8 octet
    /// sequence is encountered, the octets that have successfully been parsed
    /// are replaced with a Unicode replacement character", as is "a UTF-8
    /// octet sequence that represents a codepoint that is not a valid XML
    /// character".
    static func decode(_ value: String) -> String {
        guard value.contains("%") else { return value }
        let source = Array(value.utf8)
        var octets: [UInt8] = []
        func hex(_ k: Int) -> UInt8? {
            guard k < source.count else { return nil }
            switch source[k] {
            case 0x30...0x39: return source[k] - 0x30
            case 0x41...0x46: return source[k] - 0x41 + 10
            case 0x61...0x66: return source[k] - 0x61 + 10
            default: return nil
            }
        }
        var i = 0
        while i < source.count {
            if source[i] != 0x25 {
                octets.append(source[i]); i += 1
            } else if let h = hex(i + 1), let l = hex(i + 2) {
                octets.append(h * 16 + l); i += 3
            } else {
                octets += [0xEF, 0xBF, 0xBD]; i = min(source.count, i + 3)
            }
        }
        var out = String.UnicodeScalarView()
        let replacement: Unicode.Scalar = "\u{FFFD}"
        i = 0
        while i < octets.count {
            let lead = octets[i]
            let need: Int
            switch lead {
            case 0..<0x80: need = 1
            case 0xC2...0xDF: need = 2
            case 0xE0...0xEF: need = 3
            case 0xF0...0xF4: need = 4
            default: out.append(replacement); i += 1; continue
            }
            var code = UInt32(need == 1 ? lead : need == 2 ? lead & 0x1F : need == 3 ? lead & 0x0F : lead & 0x07)
            var taken = 1
            while taken < need, i + taken < octets.count, octets[i + taken] & 0xC0 == 0x80 {
                code = (code << 6) | UInt32(octets[i + taken] & 0x3F)
                taken += 1
            }
            let minimum: UInt32 = [0, 0, 0x80, 0x800, 0x10000][need]
            if taken == need, code >= minimum, isXMLChar(code), let s = Unicode.Scalar(code) {
                out.append(s)
            } else {
                out.append(replacement)
            }
            i += taken
        }
        return String(out)
    }

    // MARK: - Options and what this implementation knows

    struct Options {
        var allowDeprecatedFeatures = false
        var omitDefaultPorts = false
        var uncPath = false
    }

    /// spec:fn-40#options “Options”: "Use of an option keyword that is not defined in the
    /// specification and is not known to the implementation now results in
    /// a dynamic error" (XPTY0004, as the CL engine's %OPTIONS-MAP-40).
    static func options(_ given: XDMSequence, _ who: String) throws -> Options {
        var o = Options()
        guard let first = given.first else { return o }
        guard given.count == 1, case .map(let m) = first else { throw XDMError(.XPTY0004, "\(who): the options are not a map") }
        for (k, v) in m.entries {
            guard case .string(let name) = k.value.primitive else { continue }
            let flag: Bool
            do { flag = try v.effectiveBooleanValue() } catch { throw XDMError(.XPTY0004, "\(who): the option \(name) is not a boolean") }
            switch name {
            case "allow-deprecated-features": o.allowDeprecatedFeatures = flag
            case "omit-default-ports": o.omitDefaultPorts = flag
            case "unc-path": o.uncPath = flag
            default: throw XDMError(.XPTY0004, "\(who): \(name) is not an option of this function")
            }
        }
        return o
    }

    /// "If the scheme is known to be hierarchical, or known not to be
    /// hierarchical, then hierarchical is set accordingly" — the set is the
    /// implementation's.
    static let hierarchicalSchemes: Set<String> = ["file", "ftp", "http", "https", "ldap", "ldaps", "sftp", "ssh", "telnet", "ws", "wss"]
    static let nonHierarchicalSchemes: Set<String> = ["jar", "mailto", "news", "tag", "tel", "urn"]
    /// "Implementations should recognize the default ports for http (80),
    /// https (443), ftp (21), and ssh (22)."
    static let defaultPorts: [String: Int] = ["http": 80, "https": 443, "ftp": 21, "ssh": 22]

    static func known(_ scheme: String?) -> Bool? {
        guard let s = scheme?.lowercased() else { return nil }
        if hierarchicalSchemes.contains(s) { return true }
        if nonHierarchicalSchemes.contains(s) { return false }
        return nil
    }

    static func isDefaultPort(_ scheme: String?, _ port: Int?) -> Bool {
        guard let s = scheme?.lowercased(), let port, let d = defaultPorts[s] else { return false }
        return d == port
    }

    static func hasPassword(_ userinfo: String?) -> Bool {
        guard let u = userinfo, let colon = u.firstIndex(of: ":") else { return false }
        return u.index(after: colon) < u.endIndex
    }

    static func isASCIILetter(_ c: Character) -> Bool { c.isASCII && c.isLetter }

    // MARK: - spec:fn-40#func-parse-uri “fn:parse-uri” the transformations, in the draft's order

    /// "If the string matches ^(.*?)#(.*)$ …", then "^(.*?)\?(.*)$".
    static func splitFragmentAndQuery(_ s: String) -> (String, String?, String?) {
        var rest = Substring(s), fragment: String?, query: String?
        if let hash = rest.firstIndex(of: "#") {
            fragment = String(rest[rest.index(after: hash)...])
            rest = rest[..<hash]
        }
        if let mark = rest.firstIndex(of: "?") {
            query = String(rest[rest.index(after: mark)...])
            rest = rest[..<mark]
        }
        return (String(rest), query, fragment)
    }

    /// "^([a-zA-Z][A-Za-z0-9\+\-\.]+):(.*)$": two characters at least, so a
    /// drive letter is not a scheme.
    static func splitScheme(_ s: String) -> (String?, String) {
        guard let colon = s.firstIndex(of: ":") else { return (nil, s) }
        let head = s[..<colon]
        guard head.count >= 2, let first = head.first, isASCIILetter(first),
              head.dropFirst().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
            return (nil, s)
        }
        return (String(head), String(s[s.index(after: colon)...]))
    }

    /// "^/*([a-zA-Z][:|].*)$": "a single solidus followed by the first match
    /// group with the second character changed to a colon".
    static func drivePath(_ s: String) -> String? {
        let rest = s.drop(while: { $0 == "/" })
        guard rest.count >= 2, let c = rest.first, isASCIILetter(c) else { return nil }
        let second = rest[rest.index(after: rest.startIndex)]
        guard second == ":" || second == "|" else { return nil }
        return "/" + String(c) + ":" + String(rest.dropFirst(2))
    }

    /// The file scheme's string and filepath: a UNC path under unc-path; a
    /// drive path ("all but one leading slash is removed from string and the
    /// filepath is the string with all leading slashes removed"); otherwise
    /// "any sequence of leading slashes replaced by a single slash".
    static func fileParts(_ s: String, _ unc: Bool) -> (String, String) {
        let slashes = s.prefix(while: { $0 == "/" }).count
        let rest = String(s.dropFirst(slashes))
        let r = Array(rest)
        if unc, slashes >= 2, !rest.isEmpty { return ("//" + rest, "//" + rest) }
        if slashes >= 1, r.count >= 3, isASCIILetter(r[0]), r[1] == ":", r[2] == "/" { return ("/" + rest, rest) }
        let single = slashes > 0 ? "/" + rest : s
        return (single, single)
    }

    /// "If the string matches ^//([^/]+)$ …"; "^//([^/]*)(/.*)$ …"; an empty
    /// authority is no authority (QT4 fn-parse-uri-046f).
    static func hierarchicalAuthority(_ s: String) -> (String?, String) {
        guard s.hasPrefix("//") else { return (nil, s) }
        let after = s.dropFirst(2)
        if let slash = after.firstIndex(of: "/") {
            let a = String(after[..<slash])
            return (a.isEmpty ? nil : a, String(after[slash...]))
        }
        return after.isEmpty ? (nil, s) : (String(after), "")
    }

    /// (userinfo, host, port) by spec:fn-40#func-parse-uri “fn:parse-uri”'s four expressions; an open square
    /// bracket with no close is FOUR0001.
    static func authorityParts(_ authority: String) throws -> (String?, String?, String?) {
        var userinfo: String?, rest = Substring(authority)
        if let at = authority.firstIndex(of: "@") {
            userinfo = String(authority[..<at])
            rest = authority[authority.index(after: at)...]
        }
        func hostAndPort(_ host: Substring, _ after: Substring) -> (String?, String?, String?)? {
            if after.isEmpty { return (userinfo, String(host), nil) }
            if after.first == ":", !after.dropFirst().contains(":") { return (userinfo, String(host), String(after.dropFirst())) }
            return nil
        }
        if rest.first == "[" {
            if let close = rest.firstIndex(of: "]"),
               let r = hostAndPort(rest[...close], rest[rest.index(after: close)...]) {
                return r
            }
            throw XDMError(ErrorCode("FOUR0001"), "fn:parse-uri: an open square bracket in the authority \(authority) is not matched by a close square bracket")
        }
        let host = rest.prefix(while: { $0 != ":" })
        if !host.isEmpty, let r = hostAndPort(host, rest[host.endIndex...]) { return r }
        return (userinfo, nil, nil)
    }

    /// "Tokenize the query on the ampersand …"; form decoding is a plus
    /// read as a space, then uri decoding.
    static func queryParameters(_ query: String?) -> XDMMap? {
        guard let query else { return nil }
        var keys: [String] = [], values: [String: [String]] = [:]
        func formDecode<S: StringProtocol>(_ s: S) -> String { decode(s.replacingOccurrences(of: "+", with: " ")) }
        for token in query.split(separator: "&", omittingEmptySubsequences: false) {
            let key: String, value: String
            if let eq = token.firstIndex(of: "=") {
                key = formDecode(token[..<eq]); value = formDecode(token[token.index(after: eq)...])
            } else {
                key = ""; value = formDecode(token)
            }
            if values[key] == nil { keys.append(key) }
            values[key, default: []].append(value)
        }
        return XDMMap(keys.map { k in (.string(k), values[k]!.map { .atomic(.string($0)) }) })
    }

    static func str(_ s: String?) -> XDMSequence { s.map { [.atomic(.string($0))] } ?? [] }

    static func parse(_ uri: String, _ o: Options) throws -> XDMMap {
        var (string, query, fragment) = splitFragmentAndQuery(uri.replacingOccurrences(of: "\\", with: "/"))
        // the fragment is uri decoded; a zero-length one, or query, is discarded
        fragment = fragment.flatMap { $0.isEmpty ? nil : decode($0) }
        query = query.flatMap { $0.isEmpty ? nil : $0 }
        // the scheme; "If scheme is the empty sequence or file": a drive
        // path makes it file, "Otherwise, if unc-path is true: the scheme is
        // file and the string is unchanged"
        let (explicit, afterScheme) = splitScheme(string)
        var scheme = explicit
        string = afterScheme
        if scheme == nil || scheme?.lowercased() == "file" {
            if let drive = drivePath(string) { scheme = "file"; string = drive } else if o.uncPath { scheme = "file" }
        }
        // "if the string is the zero-length string, hierarchical is the empty
        // sequence (i.e. not known), otherwise hierarchical is true if string
        // begins with U+002F and false otherwise"
        let hierarchical: Bool? = known(scheme) ?? (string.isEmpty ? nil : string.hasPrefix("/"))
        var authority: String?, filepath: String?
        if scheme?.lowercased() == "file" {
            (string, filepath) = fileParts(string, o.uncPath)
        } else {
            if hierarchical == true { (authority, string) = hierarchicalAuthority(string) }
            // "If the scheme is the empty sequence, filepath is also the
            // whole string"
            if scheme == nil, !string.isEmpty { filepath = string }
        }
        var userinfo: String?, host: String?, port: Int?
        if let authority {
            let (u, h, p) = try authorityParts(authority)
            port = p.flatMap { !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int($0) : nil }
            // a password "is discarded and set to the empty sequence unless
            // the allow-deprecated-features option is true"; a default port
            // under omit-default-ports
            userinfo = !hasPassword(u) || o.allowDeprecatedFeatures ? u : nil
            host = h
            if o.omitDefaultPorts, isDefaultPort(scheme, port) { port = nil }
        }
        // "If the scheme is not empty and the fragment is empty, absolute is
        // true"; "If the URI is not hierarchical, absolute is the empty
        // sequence"
        let absolute: XDMSequence = explicit != nil && fragment == nil && hierarchical != false ? [.atomic(.boolean(true))] : []
        return XDMMap([
            (.string("uri"), str(uri)),
            (.string("scheme"), str(scheme)),
            (.string("absolute"), absolute),
            (.string("hierarchical"), hierarchical.map { [.atomic(.boolean($0))] } ?? []),
            (.string("authority"), str(authority)),
            (.string("userinfo"), str(userinfo)),
            (.string("host"), str(host)),
            (.string("port"), port.map { [integerItem($0)] } ?? []),
            (.string("path"), str(string.isEmpty ? nil : string)),
            (.string("query"), str(query)),
            (.string("fragment"), str(fragment)),
            (.string("path-segments"), string.isEmpty ? []
                : string.split(separator: "/", omittingEmptySubsequences: false).map { .atomic(.string(decode(String($0)))) }),
            (.string("query-parameters"), queryParameters(query).map { [.map($0)] } ?? []),
            (.string("filepath"), str(filepath.map(decode))),
        ]).labeled("uri-structure-record")
    }

    static func integerItem(_ i: Int) -> Item { .atomic(.number(.integer(BigInt(i)))) }

    // MARK: - spec:fn-40#func-build-uri “fn:build-uri”

    /// Control characters ("codepoints less than 0x20") and exclusively
    /// CHARACTERS "replaced with their percent-escaped forms".
    static func escape(_ s: String, _ characters: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            if c.value < 0x20 || characters.unicodeScalars.contains(c) {
                out += String(format: "%%%02X", c.value)
            } else {
                out.unicodeScalars.append(c)
            }
        }
        return out
    }

    /// "a field is considered to be present if it is supplied and its value
    /// is non-empty".
    static func field(_ parts: XDMMap, _ name: String) -> String? {
        guard let v = parts.get(.string(name)), !v.isEmpty else { return nil }
        let s = v.map(\.stringValue).joined(separator: " ")
        return s.isEmpty ? nil : s
    }

    static func build(_ parts: XDMMap, _ o: Options) throws -> String {
        let scheme = field(parts, "scheme")
        // "A URI is considered to be non-hierarchical if either the
        // hierarchical field is present with the value false or if the scheme
        // is known to be non-hierarchical."
        var nonHierarchical = known(scheme) == false
        if let h = parts.get(.string("hierarchical")), !h.isEmpty, try !h.effectiveBooleanValue() { nonHierarchical = true }
        var out = ""
        if let scheme {
            // QT4 fn-build-uri-008: the colon alone for any non-hierarchical
            // URI (the CL engine's reading)
            out += scheme + (nonHierarchical ? ":" : scheme.lowercased() == "file" && o.uncPath ? ":////" : "://")
        }
        // the authority from userinfo, host and port when any is present,
        // otherwise the authority field: "no attempt is made to determine if
        // a password or standard port are present"
        var userinfo = field(parts, "userinfo"), port = field(parts, "port")
        let host = field(parts, "host")
        if hasPassword(userinfo), !o.allowDeprecatedFeatures { userinfo = nil }
        if let p = port, o.omitDefaultPorts, isDefaultPort(scheme, Int(p)) { port = nil }
        if userinfo != nil || host != nil || port != nil {
            out += (userinfo.map { $0 + "@" } ?? "") + (host ?? "") + (port.map { ":" + $0 } ?? "")
        } else if let a = field(parts, "authority") {
            out += a
        }
        // the path: path-segments, each escaped unless non-hierarchical
        // ("[#0-#20%/\?\#\[\]]"), else the path field, else ""
        if let segments = parts.get(.string("path-segments")), !segments.isEmpty {
            out += segments.map { nonHierarchical ? $0.stringValue : escape($0.stringValue, " %/?#[]") }.joined(separator: "/")
        } else {
            out += field(parts, "path") ?? ""
        }
        // the query: query-parameters ("[#0-#20%=&\#\+\[\]]"), else the field
        if let qp = parts.get(.string("query-parameters")), qp.count == 1, case .map(let m) = qp[0], m.count > 0 {
            var strings: [String] = []
            for (k, values) in m.entries {
                let key = k.value.primitive
                let keyText = Item.atomic(key).stringValue
                for v in values {
                    let value = escape(v.stringValue, " %=&#+[]")
                    strings.append(keyText.isEmpty ? value : escape(keyText, " %=&#+[]") + "=" + value)
                }
            }
            out += "?" + strings.joined(separator: "&")
        } else if let q = field(parts, "query") {
            out += "?" + q
        }
        if let f = field(parts, "fragment") { out += "#" + escape(f, " %#[]") }
        return out
    }
}
