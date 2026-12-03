import Foundation
import XDM

// F&O 4.0 functions, second slice (plan-0046 S6): sorting by key records and
// comparators, the extremes, strings, QNames, durations and node sets. Each
// carries the draft's sentence (13 October 2026) it implements.

extension Functions40 {
    static func string(_ s: XDMSequence) -> String { FunctionLibrary.stringOrEmpty(s) }

    static func boolean(_ b: Bool) -> XDMSequence { [.atomic(.boolean(b))] }

    /// A map argument's entry KEY (a string key), or nil.
    static func option(_ s: XDMSequence, _ key: String) -> XDMSequence? {
        guard case .map(let m)? = s.first else { return nil }
        return m.get(.string(key))
    }

    /// spec:fn-40#sort-key-record “Record fn:sort-key-record” fn:sort-key-record's fields as a sort key definition:
    /// `key' (default fn:data#1), `collation' (default the default
    /// collation), `order' ("ascending" or "descending"); a record that is
    /// not a map, or another order, fails the declared type, XPTY0004.
    static func sortKeys(_ s: XDMSequence, _ env: XPathEnvironment, _ who: String) throws -> [FunctionLibrary.SortKeyDefinition] {
        if s.isEmpty { return [(env.defaultCollation, nil, false)] }
        return try s.map { record in
            guard case .map(let m) = record else {
                throw XDMError(.XPTY0004, "\(who): a sort key definition is a sort key record")
            }
            let key = try m.get(.string("key")).flatMap { $0.isEmpty ? nil : try FunctionLibrary.requireFunction($0, who) }
            let collation = try m.get(.string("collation")).flatMap { c -> Collation? in
                guard let uri = FunctionLibrary.optionalString(c), !uri.isEmpty else { return nil }
                return try Collation.resolve(uri, base: env.staticBaseURI)
            } ?? env.defaultCollation
            var descending = false
            if let o = m.get(.string("order")), let order = FunctionLibrary.optionalString(o) {
                guard order == "ascending" || order == "descending" else {
                    throw XDMError(.XPTY0004, "\(who): order is enum('ascending', 'descending'), got \"\(order)\"")
                }
                descending = order == "descending"
            }
            return (collation, key, descending)
        }
    }

    /// fn:sort-with's comparators (spec:fn-40#func-sort-with “fn:sort-with”): major to minor, the
    /// first non-zero answer decides; each answers one xs:integer.
    static func sortWith(_ units: [XDMSequence], _ comparators: XDMSequence, _ who: String) throws -> [XDMSequence] {
        let cs = try comparators.map { try FunctionLibrary.requireFunction([$0], who) }
        guard !cs.isEmpty else { throw XDMError(.XPTY0004, "\(who): at least one comparator is required") }
        var failure: Error?
        let sorted = units.enumerated().sorted { p, q in
            if failure != nil { return p.offset < q.offset }
            do {
                for c in cs {
                    let r = try call(c, [p.element, q.element], who)
                    guard r.count == 1, let atom = try r.singletonAtomic(), case .number(.integer(let n)) = atom.primitive else {
                        throw XDMError(.XPTY0004, "\(who): a comparator returns one xs:integer")
                    }
                    if n < 0 { return true }
                    if n > 0 { return false }
                }
            } catch {
                failure = error
            }
            return p.offset < q.offset
        }
        if let failure { throw failure }
        return sorted.map(\.element)
    }

    /// fn:highest / fn:lowest (spec:fn-40#func-highest “fn:highest”, spec:fn-40#func-lowest “fn:lowest”): "the supplied
    /// function for computing key values is wrapped in a function that
    /// converts any xs:untypedAtomic values in its result to xs:double";
    /// "The function returns those items $A from the input sequence that are
    /// contextually equal to $B, retaining their order".
    static func extremes(_ args: [XDMSequence], _ env: XPathEnvironment, highest: Bool, _ who: String) throws -> XDMSequence {
        let input = args[0]
        guard !input.isEmpty else { return [] }
        let collation = try FunctionLibrary.collation(args, at: 1, env)
        let key = args.count > 2 ? try function(args[2], who) : nil
        let keys: [[AtomicValue]] = try input.map { item in
            let raw = try key.map { try call($0, [[item]], who) } ?? [item]
            return try raw.atomized().map { atom in
                guard case .untypedAtomic = atom else { return atom }
                guard case .atomic(let d)? = try Constructors.construct("double", [.atomic(atom)]).first else { return atom }
                return d
            }
        }
        func less(_ a: [AtomicValue], _ b: [AtomicValue]) throws -> Bool {
            do {
                return try FunctionLibrary.sortKeyLessThan(a[...], b[...], collation: collation,
                                                            implicitTimezone: env.implicitTimezone)
            } catch {
                throw XDMError(.XPTY0004, "\(who): keys are not comparable using the lt operator (\(error))")
            }
        }
        var best = keys[0]
        for k in keys.dropFirst() where try highest ? less(best, k) : less(k, best) { best = k }
        var out: XDMSequence = []
        for (item, k) in zip(input, keys) {
            if try !less(k, best), try !less(best, k) { out.append(item) }
        }
        return out
    }

    /// spec:fn-40#func-compare “fn:compare” of two atomic items: -1, 0 or 1, or nil when
    /// the two are not comparable (the caller's XPTY0004).
    static func compare40(_ a: AtomicValue, _ b: AtomicValue, _ collation: Collation, _ env: XPathEnvironment) throws -> Int? {
        func sign<T: Comparable>(_ x: T, _ y: T) -> Int { x < y ? -1 : x > y ? 1 : 0 }
        func isString(_ v: AtomicValue) -> String? {
            switch v.primitive {
            case .string(let s), .anyURI(let s), .untypedAtomic(let s): return s
            default: return nil
            }
        }
        if let bx = XSDBinary.octets(of: a), let by = XSDBinary.octets(of: b) {
            // "the sequence of integers … representing the octets", compared
            // in turn, a shorter prefix first
            for (x, y) in zip(bx, by) where x != y { return x < y ? -1 : 1 }
            return sign(bx.count, by.count)
        }
        // "If $value1 is an instance of xs:string, xs:anyURI, or
        // xs:untypedAtomic, and if $value2 is …, the values are compared as
        // strings … according to the rules of the collation"
        if let x = isString(a), let y = isString(b) { return sign(collation.compare(x, y), 0) }
        // "If both $value1 and $value2 are instances of xs:QName": the
        // namespace URIs, then the local names, by codepoint (plan-0053)
        if case .qName(let x) = a.primitive, case .qName(let y) = b.primitive {
            switch XPathEvaluator.qnameOrdering(x, y) {
            case .orderedAscending: return -1
            case .orderedSame: return 0
            case .orderedDescending: return 1
            }
        }
        switch (a.primitive, b.primitive) {
        case (.number(let x), .number(let y)):
            // "NaN is equal to itself and less than any other value";
            // "Negative zero is equal to positive zero"
            let (dx, dy) = (x.asDoublePublic, y.asDoublePublic)
            if dx.isNaN || dy.isNaN { return dx.isNaN && dy.isNaN ? 0 : dx.isNaN ? -1 : 1 }
            switch (x, y) {
            case (.integer(let i), .integer(let j)): return i < j ? -1 : i > j ? 1 : 0
            case (.double, _), (.float, _), (_, .double), (_, .float): return sign(dx, dy)
            default:
                let (ex, ey) = (decimal(x), decimal(y))
                return sign(ex, ey)
            }
        case (.boolean(let x), .boolean(let y)):
            // "fn:compare(xs:integer($value1), xs:integer($value2))"
            return sign(x ? 1 : 0, y ? 1 : 0)
        case (.duration(let x), .duration(let y)):
            // "Let $C be fn:compare($M1, $M2). If $C is non-zero, return $C.
            // Otherwise, return fn:compare($S1, $S2)."
            let c = sign(x.months, y.months)
            return c != 0 ? c : sign(x.seconds, y.seconds)
        default:
            // the date/time types: "Any absent components, other than the
            // timezone, are substituted with the corresponding components of
            // the xs:dateTime value 1972-01-01T00:00:00", the timezone with the
            // implicit timezone
            func instant(_ v: AtomicValue) -> (String, XSDDateTime)? {
                switch v.primitive {
                case .dateTime(let d): return ("dateTime", d)
                case .date(let d): return ("date", XSDDateTime(year: d.year, month: d.month, day: d.day, timezone: d.timezone))
                case .time(let t): return ("time", XSDDateTime(year: 1972, month: 1, day: 1, hour: t.hour, minute: t.minute,
                                                               second: t.second, timezone: t.timezone))
                case .gregorian(let g): return (g.kind.rawValue, XSDDateTime(year: g.year ?? 1972, month: g.month ?? 1,
                                                                             day: g.day ?? 1, timezone: g.timezone))
                default: return nil
                }
            }
            guard let (kx, ix) = instant(a), let (ky, iy) = instant(b), kx == ky else { return nil }
            return sign(try ix.timelineSeconds(implicitTimezone: env.implicitTimezone),
                        try iy.timelineSeconds(implicitTimezone: env.implicitTimezone))
        }
    }

    static func decimal(_ n: XSDNumber) -> Decimal {
        switch n {
        case .integer(let i): return i.exactDecimal ?? Decimal(i.doubleValue)
        case .decimal(let d): return d
        case .double(let d): return Decimal(d)
        case .float(let f): return Decimal(Double(f))
        }
    }

    static let moreRows: [Row] = [
        // spec:fn-40#func-hash “fn:hash”: "$value … converted to a sequence of octets on the
        // basis of UTF-8 encoding" or a binary's octets; "The effective value
        // of $algorithm is the value of the expression
        // fn:upper-case(fn:normalize-space($algorithm))", MD5 by default;
        // "err:FOHA0001 if the effective value of $algorithm is not one of the
        // values supported"
        fn("hash", 1...3) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            let octets: [UInt8]
            if let b = XSDBinary.octets(of: atom) {
                octets = b
            } else {
                switch atom.primitive {
                case .string(let s), .untypedAtomic(let s), .anyURI(let s): octets = Array(s.utf8)
                default: throw XDMError(.XPTY0004, "fn:hash: $value is (xs:string | xs:hexBinary | xs:base64Binary)?")
                }
            }
            let algorithm = (args.count > 1 && !args[1].isEmpty ? string(args[1]) : "MD5")
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).joined(separator: " ").uppercased()
            let digest: [UInt8]
            switch algorithm {
            case "MD5": digest = Hashes.md5(octets)
            case "SHA-1": digest = Hashes.sha1(octets)
            case "SHA-256": digest = Hashes.sha256(octets)
            case "BLAKE3": digest = Hashes.blake3(octets)
            case "CRC-32": digest = Hashes.crc32(octets)
            default: throw XDMError(ErrorCode("FOHA0001"), "fn:hash: the algorithm \(algorithm) is not supported")
            }
            return [.atomic(.derived(.string(XSDBinary.hexCanonical(digest)), type: "hexBinary"))]
        },
        // spec:fn-40#func-collation “fn:collation”: "http://www.w3.org/2013/collation/UCA followed
        // by an optional query part … one keyword-value pair for each entry …
        // except where the value is of type xs:boolean, in which case true
        // and false are translated to yes and no"
        fn("collation", 1) { args, _ in
            let m = try requireMap(args[0], "fn:collation")
            var parameters: [String] = []
            for (k, v) in m.entries {
                switch k.value.primitive {
                case .string, .anyURI, .untypedAtomic: break
                default: throw XDMError(.XPTY0004, "fn:collation: the option key \(k.value.lexicalForm) is not a string")
                }
                guard v.count == 1, case .atomic(let a) = v[0] else {
                    throw XDMError(.XPTY0004, "fn:collation: the value of \(k.value.lexicalForm) is not castable to xs:string")
                }
                let text: String
                if case .boolean(let b) = a.primitive { text = b ? "yes" : "no" } else { text = a.lexicalForm }
                parameters.append("\(k.value.lexicalForm)=\(text)")
            }
            let uca = "http://www.w3.org/2013/collation/UCA"
            return [.atomic(.string(parameters.isEmpty ? uca : uca + "?" + parameters.joined(separator: ";")))]
        },
        // spec:fn-40#func-collation-available “fn:collation-available”: "true if and only if the
        // implementation recognizes the candidate collation URI"
        fn("collation-available", 1) { args, env in
            boolean((try? Collation.resolve(string(args[0]), base: env.staticBaseURI)) != nil)
        },
        // spec:fn-40#func-compare “fn:compare”, "expanded in scope to handle comparison of values
        // other than strings"
        fn("compare", 2...3) { args, env in
            let a = try args[0].atomized(), b = try args[1].atomized()
            guard a.count <= 1, b.count <= 1 else { throw XDMError(.XPTY0004, "fn:compare: $value1 and $value2 are xs:anyAtomicType?") }
            guard let x = a.first, let y = b.first else { return [] }
            guard let c = try compare40(x, y, try FunctionLibrary.collation(args, at: 2, env), env) else {
                throw XDMError(.XPTY0004, "fn:compare: \(x.lexicalForm) and \(y.lexicalForm) are not comparable")
            }
            return [integerItem(c)]
        },
        // spec:fn-40#func-sort-by “fn:sort-by”: "$input … sorted … by the supplied sort key
        // definitions", major to minor
        fn("sort-by", 2) { args, env in
            try FunctionLibrary.sortUnits(args[0].map { [$0] }, keys: sortKeys(args[1], env, "fn:sort-by"),
                                          implicitTimezone: env.implicitTimezone, who: "fn:sort-by").flatMap { $0 }
        },
        // spec:fn-40#func-sort-with “fn:sort-with”
        fn("sort-with", 2) { args, _ in
            try sortWith(args[0].map { [$0] }, args[1], "fn:sort-with").flatMap { $0 }
        },
        fn("highest", 1...3) { args, env in try extremes(args, env, highest: true, "fn:highest") },
        fn("lowest", 1...3) { args, env in try extremes(args, env, highest: false, "fn:lowest") },
        // spec:fn-40#func-parse-integer “fn:parse-integer”: whitespace and underscores stripped, an
        // optional sign and digits of the radix; "err:FORG0011 … radix … not in
        // the range 2 to 36"; "err:FORG0012 … not … an integer in that radix"
        fn("parse-integer", 1...2) { args, _ in
            guard !args[0].isEmpty else { return [] }
            let radix = args.count > 1 ? try integer(args[1], "fn:parse-integer") ?? 10 : 10
            guard (2...36).contains(radix) else {
                throw XDMError(ErrorCode("FORG0011"), "fn:parse-integer: radix \(radix) is not in the range 2 to 36")
            }
            var s = string(args[0]).filter { !["\t", "\n", "\r", " ", "_"].contains($0) }
            var negative = false
            if let c = s.first, c == "+" || c == "-" {
                negative = c == "-"
                s.removeFirst()
            }
            guard !s.isEmpty, s.allSatisfy({ $0.isASCII && Int(String($0), radix: radix) != nil }) else {
                throw XDMError(ErrorCode("FORG0012"), "fn:parse-integer: \"\(string(args[0]))\" is not an integer in radix \(radix)")
            }
            let digits = decimalDigits(s.lowercased(), radix: UInt32(radix))
            guard let n = BigInt(decimal: (negative && digits != "0" ? "-" : "") + digits) else {
                throw XDMError(ErrorCode("FOAR0002"), "fn:parse-integer: \(s) is too large")
            }
            return [.atomic(.number(.integer(n)))]
        },
        // spec:fn-40#func-pad-string “fn:pad-string”: "padding" (default " ", zero-length
        // FORG0001) and "side" (end, start or both, the odd character at the
        // end); never truncates
        fn("pad-string", 2...3) { args, _ in
            let s = args[0].isEmpty ? "" : string(args[0])
            let target = try integer(args[1], "fn:pad-string") ?? 0
            let padding = args.count > 2 ? option(args[2], "padding").map(string) ?? " " : " "
            let side = args.count > 2 ? option(args[2], "side").map(string) ?? "end" : "end"
            guard !padding.isEmpty else { throw XDMError(.FORG0001, "fn:pad-string: the padding is a zero-length string") }
            guard ["start", "end", "both"].contains(side) else {
                throw XDMError(.XPTY0004, "fn:pad-string: side is enum('start', 'end', 'both'), got \"\(side)\"")
            }
            let n = target - s.unicodeScalars.count
            guard n > 0 else { return [.atomic(.string(s))] }
            let p = Array(padding.unicodeScalars)
            func run(_ k: Int) -> String {
                var v = String.UnicodeScalarView()
                for i in 0..<max(k, 0) { v.append(p[i % p.count]) }
                return String(v)
            }
            switch side {
            case "start": return [.atomic(.string(run(n) + s))]
            case "both": return [.atomic(.string(run(n / 2) + s + run(n - n / 2)))]
            default: return [.atomic(.string(s + run(n)))]
            }
        },
        // spec:fn-40#func-index-of-substring “fn:index-of-substring”: "the positions of the first
        // characters of all occurrences of $substring in $value"; a
        // zero-length $substring "occurs at every position from one to
        // string-length($value) + 1"
        fn("index-of-substring", 2) { args, _ in
            let s = Array(string(args[0]).unicodeScalars), sub = Array(string(args[1]).unicodeScalars)
            guard sub.count <= s.count else { return [] }
            var out: XDMSequence = []
            for start in 0...(s.count - sub.count) where Array(s[start..<(start + sub.count)]) == sub {
                out.append(integerItem(start + 1))
            }
            return out
        },
        // spec:fn-40#func-trim-space “fn:trim-space”: "The whitespace characters are U+0020,
        // U+0009, U+000D, and U+000A"; side start, end or both
        fn("trim-space", 0...2) { args, env in
            let value: XDMSequence
            if args.isEmpty {
                guard let item = env.contextItem else { throw XDMError(.XPDY0002, "fn:trim-space: no context item") }
                value = [.atomic(.string(item.stringValue))]
            } else {
                value = args[0]
            }
            let side = args.count > 1 ? option(args[1], "side").map(string) ?? "both" : "both"
            let white: Set<Unicode.Scalar> = [" ", "\t", "\r", "\n"]
            var scalars = Array(string(value).unicodeScalars)
            switch side {
            case "both", "start", "end": break
            default: throw XDMError(.XPTY0004, "fn:trim-space: side is enum('start', 'end', 'both'), got \"\(side)\"")
            }
            if side != "end" { while let f = scalars.first, white.contains(f) { scalars.removeFirst() } }
            if side != "start" { while let l = scalars.last, white.contains(l) { scalars.removeLast() } }
            var v = String.UnicodeScalarView()
            v.append(contentsOf: scalars)
            return [.atomic(.string(String(v)))]
        },
        // spec:fn-40#func-substring-before-last “fn:substring-before-last” / fn:substring-after-last: the part
        // before (after) the LAST occurrence (codepoint collation here)
        fn("substring-before-last", 2...3) { args, _ in
            let s = string(args[0]), sub = string(args[1])
            if sub.isEmpty { return [.atomic(.string(s))] }
            guard let r = s.range(of: sub, options: [.backwards, .literal]) else { return [.atomic(.string(""))] }
            return [.atomic(.string(String(s[..<r.lowerBound])))]
        },
        fn("substring-after-last", 2...3) { args, _ in
            let s = string(args[0]), sub = string(args[1])
            if sub.isEmpty { return [.atomic(.string(""))] }
            guard let r = s.range(of: sub, options: [.backwards, .literal]) else { return [.atomic(.string(""))] }
            return [.atomic(.string(String(s[r.upperBound...])))]
        },
        // spec:fn-40#func-expanded-QName “fn:expanded-QName”: "Q{uri}local"
        fn("expanded-QName", 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .qName(let q) = atom.primitive else { throw XDMError(.XPTY0004, "fn:expanded-QName: $value is xs:QName?") }
            return [.atomic(.string("Q{\(q.namespaceURI)}\(q.localName)"))]
        },
        // spec:fn-40#func-parse-QName “fn:parse-QName”: an NCName in no namespace; prefix:local by
        // the static context; Q{uri}local and Q{uri}prefix:local;
        // "err:FOCA0002" otherwise, "err:FONS0004" for an unbound prefix
        fn("parse-QName", 1) { args, env in
            guard !args[0].isEmpty else { return [] }
            let v = string(args[0]).xmlWhitespaceTrimmed
            if v.hasPrefix("Q{"), let close = v.firstIndex(of: "}") {
                let uri = collapse(String(v[v.index(v.startIndex, offsetBy: 2)..<close]))
                let rest = String(v[v.index(after: close)...])
                guard let parts = FunctionLibrary.lexicalQNameParts(rest), !uri.contains("{") else {
                    throw XDMError(.FOCA0002, "fn:parse-QName: \"\(v)\" is not an EQName")
                }
                if parts.prefix != nil && uri.isEmpty {
                    throw XDMError(.FOCA0002, "fn:parse-QName: \"\(v)\" has a prefix and no namespace URI")
                }
                return [.atomic(.qName(QName(namespaceURI: uri, localName: parts.local, prefix: parts.prefix ?? "")))]
            }
            guard let parts = FunctionLibrary.lexicalQNameParts(v) else {
                throw XDMError(.FOCA0002, "fn:parse-QName: \"\(v)\" is not an EQName")
            }
            guard let prefix = parts.prefix else {
                return [.atomic(.qName(QName(namespaceURI: "", localName: parts.local)))]
            }
            guard let uri = env.staticNamespaces[prefix] else {
                throw XDMError(.FONS0004, "fn:parse-QName: the prefix \(prefix) is not bound")
            }
            return [.atomic(.qName(QName(namespaceURI: uri, localName: parts.local, prefix: prefix)))]
        },
        // spec:fn-40#func-atomic-equal “fn:atomic-equal”: "under the rules used for comparing keys in
        // a map"
        fn("atomic-equal", 2) { args, _ in
            let a = try args[0].atomized(), b = try args[1].atomized()
            guard a.count == 1, b.count == 1 else { throw XDMError(.XPTY0004, "fn:atomic-equal: two atomic items are required") }
            return boolean(MapKey(a[0]) == MapKey(b[0]))
        },
        // spec:fn-40#func-seconds “fn:seconds”: "an xs:dayTimeDuration value whose length in
        // seconds is equal to $value"
        fn("seconds", 1) { args, _ in
            guard let n = try FunctionLibrary.optionalNumber(args[0]) else { return [] }
            let seconds: Decimal
            switch n {
            case .integer(let i): seconds = i.exactDecimal ?? Decimal(i.doubleValue)
            case .decimal(let d): seconds = d
            default: throw XDMError(.XPTY0004, "fn:seconds: $value is xs:decimal?")
            }
            return [.atomic(.duration(XSDDuration(kind: .dayTimeDuration, seconds: seconds)))]
        },
        // spec:fn-40#func-unix-dateTime “fn:unix-dateTime”: "xs:dateTime('1970-01-01T00:00:00Z') +
        // ($value otherwise 0) * seconds(0.001)"; $value as xs:integer? since
        // the draft of 28 October 2026, "allowing instants before 1970" (cl
        // plan-0080; xs:nonNegativeInteger? before, so a negative was XPTY0004)
        fn("unix-dateTime", 0...1) { args, _ in
            let ms = args.isEmpty ? nil : try integer(args[0], "fn:unix-dateTime")
            let epoch = XSDDateTime(year: 1970, month: 1, day: 1, hour: 0, minute: 0, second: 0, timezone: 0)
            return [.atomic(.dateTime(try DateTimeArithmetic.addingSeconds(Decimal(ms ?? 0) / 1000, to: epoch)))]
        },
        // spec:fn-40#func-transitive-closure “fn:transitive-closure”: "the set of GNodes that are reachable
        // from $node by applying the $step function one or more times", in
        // document order with no duplicates
        fn("transitive-closure", 2) { args, _ in
            if case .jnode? = args[0].first { return try gnodeTransitiveClosure(args) }
            guard case .node(let start)? = args[0].first else { return [] }
            let step = try FunctionLibrary.requireFunction(args[1], "fn:transitive-closure")
            var seen = Set<ObjectIdentifier>()
            var result: [any XDMNode] = []
            var frontier: [any XDMNode] = [start]
            while !frontier.isEmpty {
                var next: [any XDMNode] = []
                for n in frontier {
                    for item in try call(step, [[.node(n)]], "fn:transitive-closure") {
                        guard case .node(let m) = item else {
                            throw XDMError(.XPTY0004, "fn:transitive-closure: $step returns nodes")
                        }
                        if seen.insert(ObjectIdentifier(m)).inserted {
                            result.append(m)
                            next.append(m)
                        }
                    }
                }
                frontier = next
            }
            return result.inDocumentOrder().map { .node($0) }
        },
    ].flatMap { $0 }

    /// TEXT's digits in RADIX as decimal digits, unbounded.
    static func decimalDigits(_ text: String, radix: UInt32) -> String {
        var digits: [UInt8] = [0]  // little-endian base 10
        for c in text.unicodeScalars {
            guard let d = UInt32(String(c), radix: Int(radix)) else { continue }
            var carry = d
            for i in digits.indices {
                let v = UInt32(digits[i]) * radix + carry
                digits[i] = UInt8(v % 10)
                carry = v / 10
            }
            while carry > 0 {
                digits.append(UInt8(carry % 10))
                carry /= 10
            }
        }
        while digits.count > 1, digits.last == 0 { digits.removeLast() }
        return String(digits.reversed().map { Character(String($0)) })
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).joined(separator: " ")
    }
}

// MARK: - fn:min and fn:max (spec:fn-40#func-max “fn:max”, spec:fn-40#func-min “fn:min”)

extension Functions40 {
    /// spec:fn-40#func-max “fn:max” (WANT 1) and spec:fn-40#func-min “fn:min” (WANT -1), as the CL
    /// engine's %MIN-MAX-40 (plan-0053 S5): "Any item in $values that is an
    /// instance of xs:untypedAtomic is first cast to xs:double"; "If the
    /// converted sequence contains the value NaN, the value NaN is
    /// returned"; "Two items A and B from the converted sequence are
    /// compared by calling fn:compare(A, B, $collation)"; "The result of the
    /// function is a value from the converted sequence" — the item itself,
    /// never a promoted copy (the change note: "the result is an xs:integer
    /// or xs:decimal"); items fn:compare cannot compare, FORG0006. Left to
    /// right, each item cast when it is reached, so a NaN met first answers
    /// before a later item can fail (QT4 K-SeqMAXFunc-21a).
    static func minMax40(_ args: [XDMSequence], _ env: XPathEnvironment, want: Int, _ name: String) throws -> XDMSequence {
        let collation = try FunctionLibrary.collation(args, at: 1, env)
        var best: AtomicValue?
        for raw in try args[0].atomized() {
            var x = raw
            if case .untypedAtomic = raw.primitive,
               case .atomic(let cast)? = try Constructors.construct("double", [.atomic(raw)]).first {
                x = cast
            }
            if case .number(let n) = x.primitive, n.isNaN { return [.atomic(x)] }
            guard let b = best else { best = x; continue }
            guard let c = try compare40(b, x, collation, env) else {
                throw XDMError(.FORG0006, "fn:\(name): \(b.xsdTypeName) and \(x.xsdTypeName) are not mutually comparable")
            }
            if c == -want { best = x }
        }
        return best.map { [.atomic($0)] } ?? []
    }

    static let minMaxRows: [Row] = [
        fn("min", 1...2) { args, env in try minMax40(args, env, want: -1, "min") },
        fn("max", 1...2) { args, env in try minMax40(args, env, want: 1, "max") },
    ].flatMap { $0 }
}

// MARK: - fn:unparsed-text's $options (spec:fn-40#func-unparsed-text “fn:unparsed-text”-7)

extension Functions40 {
    /// The $options of fn:unparsed-text, -lines or -available as (encoding,
    /// normalize-newlines), as the CL engine's %UNPARSED-TEXT-OPTIONS
    /// (plan-0053 S5): "The $options argument, for backwards compatibility
    /// reasons, may be supplied either as a map, or as a string. Supplying a
    /// value $S that is not a map is equivalent to supplying the map {
    /// "encoding": $S }. After that substitution, the option parameter
    /// conventions apply" — encoding (xs:string?), normalize-newlines
    /// (xs:boolean, fn:unparsed-text only) and fallback; any other item
    /// fails the declared type (xs:string | map(*))?, XPTY0004.
    static func unparsedTextOptions(_ options: XDMSequence, _ described: [String], _ who: String) throws
        -> (encoding: XDMSequence, normalize: Bool) {
        guard options.count == 1, case .map(let m) = options[0] else {
            guard options.count <= 1 else { throw XDMError(.XPTY0004, "\(who): $options is (xs:string | map(*))?") }
            if let o = options.first {
                guard case .atomic(let a) = o, case .string = a.primitive else {
                    if case .atomic(let a) = o, case .untypedAtomic = a.primitive { return (options, false) }
                    if case .atomic(let a) = o, case .anyURI = a.primitive { return (options, false) }
                    throw XDMError(.XPTY0004, "\(who): $options is (xs:string | map(*))?")
                }
            }
            return (options, false)
        }
        try checkDescribed(m, described, who)
        var encoding: XDMSequence = []
        if let v = m.get(.string("encoding")), !v.isEmpty {
            guard v.count == 1, case .atomic(let a) = v[0], case .string = a.primitive else {
                throw XDMError(.XPTY0004, "\(who): the option encoding is xs:string?")
            }
            encoding = v
        }
        func boolean(_ key: String) throws -> Bool {
            guard let v = m.get(.string(key)), !v.isEmpty else { return false }
            guard v.count == 1, case .atomic(let a) = v[0], case .boolean(let b) = a.primitive else {
                throw XDMError(.XPTY0004, "\(who): the option \(key) is xs:boolean")
            }
            return b
        }
        let normalize = described.contains("normalize-newlines") ? try boolean("normalize-newlines") : false
        if described.contains("fallback") { _ = try boolean("fallback") }
        return (encoding, normalize)
    }

    /// "The character U+000D (CARRIAGE RETURN) and the character pair
    /// (U+000D (CARRIAGE RETURN), U+000A (NEWLINE)) are converted to the
    /// single character U+000A (NEWLINE)."
    static func newlinesNormalized(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    static let unparsedTextRows: [Row] = [
        fn("unparsed-text", 2) { args, env in
            let (encoding, normalize) = try unparsedTextOptions(args[1], ["encoding", "normalize-newlines", "fallback"],
                                                                "fn:unparsed-text")
            guard let text = try FunctionLibrary.unparsedText([args[0], encoding], env) else { return [] }
            return [.atomic(.string(normalize ? newlinesNormalized(text) : text))]
        },
        // spec:fn-40#func-unparsed-text-lines “fn:unparsed-text-lines”: "two options, encoding and fallback"; the lines of
        // unparsed-text($source, map:put($options, 'normalize-newlines',
        // true())) split at NL, a final empty line dropped
        fn("unparsed-text-lines", 2) { args, env in
            let (encoding, _) = try unparsedTextOptions(args[1], ["encoding", "fallback"], "fn:unparsed-text-lines")
            guard let text = try FunctionLibrary.unparsedText([args[0], encoding], env) else { return [] }
            var lines = newlinesNormalized(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.last == "" { lines.removeLast() }
            return lines.map { .atomic(.string($0)) }
        },
        // spec:fn-40#func-unparsed-text-available “fn:unparsed-text-available”: false when the call "would fail with a non-recoverable
        // dynamic error" — a type error in $options is raised first
        fn("unparsed-text-available", 2) { args, env in
            let (encoding, _) = try unparsedTextOptions(args[1], ["encoding", "normalize-newlines", "fallback"],
                                                        "fn:unparsed-text-available")
            let available = ((try? FunctionLibrary.unparsedText([args[0], encoding], env)) ?? nil) != nil
            return [.atomic(.boolean(available))]
        },
    ].flatMap { $0 }
}
