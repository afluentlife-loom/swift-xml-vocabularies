import Foundation

/// The exporter's IR->JSON (cl-xml-vocabularies tools/emit-qt3-cases.lisp),
/// ported: the IR the actions build, written as the wire form the export
/// carries, so a parse is compared with the export node by node. Every
/// clause of IR->JSON is here in its order, with the static context it
/// reads (the statically known namespaces and the default element
/// namespace); a shape it does not model is UNTRANSLATABLE, as there.
///
/// The module half (MODULE-JSON-FIELDS, DECLARATION-JSON, SETTINGS-JSON,
/// DATUM-JSON, PEEL-STAMPS) is here too: an XQuery row's "prolog",
/// "settings", "externals" and "library".
public struct Statics: Sendable {
    /// *STATIC-NAMESPACES*, first binding wins.
    public var namespaces: [(String, String)]
    /// *DEFAULT-ELEMENT-NAMESPACE*.
    public var defaultElementNamespace: String
    /// Not the exporter's: what XQuery evaluation needs that the CL wire
    /// loses (Rust's plan-0032 F2; plan-0038 S3). A constructor name the
    /// query WROTE (`element p:a {}', a direct constructor's) is written
    /// `"written": true' beside its literal, where one an expression
    /// computes (`element {"p:a"} {}') is a plain literal — a written
    /// name's unbound prefix is XPST0081, a computed one's XQDY0074; and a
    /// quantified binding's declared type follows its value
    /// (`(:binding n e :type T)'). Off, the wire is the CL exporter's.
    public var marksWrittenNames = false
    /// cl plan-0548 (decision 907): a library module's own settings (the
    /// stamps on its declarations) written as its "settings", as the CL
    /// exporter writes them since then — without the rest of
    /// `marksWrittenNames'.
    public var writesLibrarySettings = false

    public init(namespaces: [(String, String)], defaultElementNamespace: String) {
        self.namespaces = namespaces
        self.defaultElementNamespace = defaultElementNamespace
    }
}

/// A shape the writer does not model, named as the exporter names it.
public struct Untranslatable: Error, Sendable {
    public let what: String
}

/// The heads that are axis steps (+AXES+).
let axisHeads: Set<String> = [
    "child", "descendant", "descendant-or-self", "parent", "ancestor", "ancestor-or-self", "following-sibling",
    "preceding-sibling", "following", "preceding", "self", "attribute", "namespace",
]

let stampHeads: Set<String> = Set(stampOrder)

func node(_ h: String, _ a: [JSON]) -> JSON {
    .object([("h", .string(h)), ("a", .array(a))])
}

/// SBCL's `~a' of a double under *READ-DEFAULT-FLOAT-FORMAT* double-float:
/// the shortest digits that read back, fixed between 10^-3 and 10^7, else
/// `d.ddde±N'. A subnormal SBCL prints with more digits than the
/// shortest (least-positive-double-float as 4.9406564584124654e-324, 1d-310
/// as 9.99999999999997e-311), and so does this since cl plan-0334
/// (sbclSubnormalDigits; QT4 fn-format-number-limits-007), where until then
/// it printed the shortest (plan-0036 S4).
public func clDouble(_ x: Double) -> String {
    if x == 0 { return x.sign == .minus ? "-0.0" : "0.0" }
    // the shortest round-trip digits and the decimal exponent, from Swift's
    // own shortest printing (`1.5', `1e-05', `1.2345e+20')
    var text = "\(abs(x))"
    var exponent = 0
    if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        exponent = Int(text[text.index(after: e)...].replacingOccurrences(of: "+", with: "")) ?? 0
        text = String(text[..<e])
    }
    let (whole, fraction) = splitAt(text, ".")
    var digits = whole + fraction
    var point = whole.count + exponent          // digits before the point
    while digits.hasPrefix("0"), digits.count > 1 {
        digits.removeFirst()
        point -= 1
    }
    while digits.hasSuffix("0"), digits.count > 1 { digits.removeLast() }
    let a = abs(x)
    // Two strings of the shortest length can both read back, when the
    // double lies halfway between them: 1234567891234567.25 is
    // 1.2345678912345672e15 and …73e15. Swift's printing keeps the first;
    // SBCL's FLONUM-TO-DIGITS (Burger and Dybvig) rounds the last digit
    // HALF UP on the exact value (QT3 fn-ceiling-double-7). So the
    // shortest length is kept and the digits are the exact value rounded
    // half up to it, when that reads back.
    if let (d, p) = roundedHalfUp(a, digits: digits.count), Double("0.\(d)e\(p)") == a {
        digits = d
        point = p
        while digits.hasSuffix("0"), digits.count > 1 { digits.removeLast() }
    }
    if a.isSubnormal { (digits, point) = sbclSubnormalDigits(a) }
    let sign = x < 0 ? "-" : ""
    if a >= 1e-3 && a < 1e7 {
        let s: String
        if point <= 0 {
            s = "0." + String(repeating: "0", count: -point) + digits
        } else if point >= digits.count {
            s = digits + String(repeating: "0", count: point - digits.count) + ".0"
        } else {
            s = String(digits.prefix(point)) + "." + String(digits.dropFirst(point))
        }
        return sign + s
    }
    let m = digits.count == 1 ? digits + ".0" : String(digits.prefix(1)) + "." + String(digits.dropFirst())
    return "\(sign)\(m)e\(point - 1)"
}

/// SBCL's FLONUM-TO-DIGITS (Burger and Dybvig's free-format algorithm) for
/// the positive subnormal A. SBCL's INTEGER-DECODE-FLOAT answers a
/// subnormal's significand shifted up to 53 bits and its exponent below
/// -1074, so the gaps to the neighbours are taken as a 53-bit double's and
/// the digits are more than the shortest that read back. The digits and
/// the decimal exponent (the value is 0.DIGITS × 10^exponent).
func sbclSubnormalDigits(_ a: Double) -> (String, Int) {
    var f = a.significandBitPattern
    var e = -1074
    while f < 1 << 52 {
        f <<= 1
        e -= 1
    }
    // the value is r/s, the half gaps above and below mPlus/s and mMinus/s;
    // the gap below is half the gap above when f is the least significand
    let unequal = f == 1 << 52
    var r = Limbs(unequal ? f * 4 : f * 2)
    var s = Limbs.power2(unequal ? 2 - e : 1 - e)
    var mPlus = Limbs(unequal ? 2 : 1)
    var mMinus = Limbs(1)
    let even = f % 2 == 0  // high-ok and low-ok
    var k = Int((log10(a) - 1e-10).rounded(.up))
    for _ in 0..<(-k) {
        r.times(10)
        mPlus.times(10)
        mMinus.times(10)
    }
    func high(_ r: Limbs, _ mPlus: Limbs, _ s: Limbs) -> Bool {
        let c = (r + mPlus).compare(s)
        return even ? c >= 0 : c > 0
    }
    while high(r, mPlus, s) {
        s.times(10)
        k += 1
    }
    while true {
        var t = r + mPlus
        t.times(10)
        let c = t.compare(s)
        guard even ? c < 0 : c <= 0 else { break }
        r.times(10)
        mPlus.times(10)
        mMinus.times(10)
        k -= 1
    }
    var digits = ""
    while true {
        r.times(10)
        mPlus.times(10)
        mMinus.times(10)
        var d = 0
        while r.compare(s) >= 0 {
            r.subtract(s)
            d += 1
        }
        let c1 = r.compare(mMinus)
        let low = even ? c1 <= 0 : c1 < 0
        let up = high(r, mPlus, s)
        if !low && !up {
            digits += String(d)
            continue
        }
        if low && up {
            var twice = r
            twice.times(2)
            if twice.compare(s) >= 0 { d += 1 }
        } else if up {
            d += 1
        }
        digits += String(d)
        return (digits, k)
    }
}

/// A non-negative integer of any size, little-endian in 32-bit limbs: what
/// sbclSubnormalDigits needs and no more.
struct Limbs {
    var limbs: [UInt32]

    init(_ v: UInt64) { limbs = [UInt32(truncatingIfNeeded: v), UInt32(truncatingIfNeeded: v >> 32)] }

    static func power2(_ n: Int) -> Limbs {
        var x = Limbs(0)
        x.limbs = [UInt32](repeating: 0, count: n / 32 + 1)
        x.limbs[n / 32] = 1 << UInt32(n % 32)
        return x
    }

    mutating func times(_ k: UInt32) {
        var carry: UInt64 = 0
        for i in limbs.indices {
            let v = UInt64(limbs[i]) * UInt64(k) + carry
            limbs[i] = UInt32(truncatingIfNeeded: v)
            carry = v >> 32
        }
        if carry > 0 { limbs.append(UInt32(carry)) }
    }

    static func + (a: Limbs, b: Limbs) -> Limbs {
        var out = Limbs(0)
        out.limbs = []
        var carry: UInt64 = 0
        for i in 0..<max(a.limbs.count, b.limbs.count) {
            let v = UInt64(i < a.limbs.count ? a.limbs[i] : 0) + UInt64(i < b.limbs.count ? b.limbs[i] : 0) + carry
            out.limbs.append(UInt32(truncatingIfNeeded: v))
            carry = v >> 32
        }
        if carry > 0 { out.limbs.append(UInt32(carry)) }
        return out
    }

    /// self - b, b no greater than self.
    mutating func subtract(_ b: Limbs) {
        var borrow: Int64 = 0
        for i in limbs.indices {
            var v = Int64(limbs[i]) - (i < b.limbs.count ? Int64(b.limbs[i]) : 0) - borrow
            borrow = v < 0 ? 1 : 0
            if v < 0 { v += 1 << 32 }
            limbs[i] = UInt32(v)
        }
    }

    /// -1, 0 or 1 as self is less than, equal to or greater than b.
    func compare(_ b: Limbs) -> Int {
        for i in stride(from: max(limbs.count, b.limbs.count) - 1, through: 0, by: -1) {
            let x = i < limbs.count ? limbs[i] : 0
            let y = i < b.limbs.count ? b.limbs[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}

/// The positive double A's exact decimal value rounded half up to N
/// significant digits: the digits and the decimal exponent (the value is
/// 0.DIGITS × 10^exponent). The exact expansion is printf's, which is exact
/// on the platforms this package builds for; forty digits past N decide a
/// tie, and a value just past a tie rounds the same way.
func roundedHalfUp(_ a: Double, digits n: Int) -> (String, Int)? {
    let text = String(format: "%.\(n + 40)e", a)
    guard let e = text.firstIndex(of: "e"), let exponent = Int(text[text.index(after: e)...]) else { return nil }
    let all = Array(text[..<e].filter { $0 != "." })
    guard all.count > n else { return nil }
    var kept = all[0..<n].map { Int(String($0))! }
    var point = exponent + 1
    if all[n] >= "5" {
        var i = n - 1
        while i >= 0 {
            kept[i] += 1
            if kept[i] < 10 { break }
            kept[i] = 0
            i -= 1
        }
        if i < 0 {
            kept.insert(1, at: 0)
            kept.removeLast()
            point += 1
        }
    }
    return (kept.map(String.init).joined(), point)
}

extension Statics {
    /// PREFIX-URI: a string prefix looked up, (:uri U) read as U.
    func prefixURI(_ prefix: Sx) -> String? {
        if case .list(let v) = prefix, v.count == 2, v[0] == .kw("uri") { return v[1].string }
        if case .str(let p) = prefix { return lookup(namespaces, p) }
        return nil
    }

    /// RESOLVED-FIELDS: "uri", or "unbound" and "prefix".
    func resolvedFields(_ prefix: Sx, _ unprefixed: String) -> [(String, JSON)] {
        if prefix.isNil || prefix == .str("") { return [("uri", .string(unprefixed))] }
        if let u = prefixURI(prefix) { return [("uri", .string(u))] }
        return [("unbound", .bool(true)), ("prefix", .string(prefix.string ?? "\(prefix)"))]
    }

    /// VARIABLE-NAME-JSON.
    public func variableName(_ name: Sx) throws -> String {
        switch name {
        case .variable(let uri, let local): return uri.isEmpty ? local : "Q{\(uri)}\(local)"
        case .str(let s):
            if let (p, l) = splitColon(s), let u = prefixURI(.str(p)) { return "Q{\(u)}\(l)" }
            return s
        default: throw Untranslatable(what: "\(name)")
        }
    }

    func qnameJSON(_ prefix: Sx, _ local: Sx, _ unprefixed: String) throws -> JSON {
        guard case .str(let l) = local else { throw Untranslatable(what: "qname local \(local)") }
        return .object([("h", .string("qname")), ("a", .array([.string(prefix.string ?? ""), .string(l)]))]
                       + resolvedFields(prefix, unprefixed))
    }

    func kindTestJSON(_ form: [Sx]) throws -> JSON {
        guard form.count > 1, case .kw(let kind) = form[1] else { throw Untranslatable(what: "kind-test") }
        let elementLike = kind == "element" || kind == "schema-element"
        var fields: [(String, JSON)] = []
        func hasName() -> Bool { fields.contains { $0.0 == "name" } }
        for part in form.dropFirst(2) {
            switch part {
            case .star: fields.append(("name", .string("*")))
            case .kw("nillable"): fields.append(("nillable", .bool(true)))
            case .list(let v) where v.first == .kw("kind-test"): fields.append(("inner", try kindTestJSON(v)))
            case .list(let v) where v.first == .kw("qname"):
                fields.append((hasName() ? "type" : "name", try qnameJSON(v[1], v[2], "")))
            case .list(let v) where v.first == .kw("qname-uri"):
                fields.append((hasName() ? "type" : "name", try ir(part)))
            case .list(let v) where v.count == 1 && v[0].string != nil:
                fields.append(("name", try qnameJSON(.nil, v[0], elementLike ? defaultElementNamespace : "")))
            case .list(let v) where v.first?.isForm("qname") == true:
                let q = v[0].items
                fields.append(("name", try qnameJSON(q[1], q[2], "")))
            case .str(let s): fields.append(("target", .string(s)))
            default: throw Untranslatable(what: "kind-test")
            }
        }
        return .object([("h", .string("kind-test")), ("a", .array([node(kind, [])]))] + fields)
    }

    func nodeTestJSON(_ test: Sx, _ axis: String) throws -> JSON {
        switch test {
        case .str(let s):
            let uri = axis == "attribute" || axis == "namespace" ? "" : defaultElementNamespace
            return .object([("h", .string("name")), ("a", .array([.string(s)])), ("uri", .string(uri))])
        case .star: return node("wildcard", [])
        case .list(let v) where v.first == .kw("qname"): return try qnameJSON(v[1], v[2], "")
        case .list(let v) where v.first == .kw("namespace"):
            return .object([("h", .string("ns-wildcard")), ("a", .array([.string(v[1].string ?? "")]))]
                           + resolvedFields(v[1], ""))
        case .list(let v) where v.first == .kw("namespace-uri"):
            return .object([("h", .string("ns-wildcard")), ("a", .array([.string("")])), ("uri", .string(v[1].string ?? ""))])
        default: return try ir(test)
        }
    }

    func all(_ xs: ArraySlice<Sx>) throws -> [JSON] { try xs.map(ir) }

    /// A constructor's plist (:element, :attribute), its written name marked
    /// when `marksWrittenNames' asks.
    func constructorArguments(_ xs: ArraySlice<Sx>) throws -> [JSON] {
        guard marksWrittenNames else { return try all(xs) }
        var out: [JSON] = []
        var previous: Sx?
        for x in xs {
            if previous == .kw("name"), case .str(let name) = x {
                out.append(.object([("h", .string("literal")), ("a", .array([.string(name)])), ("written", .bool(true))]))
            } else {
                out.append(try ir(x))
            }
            previous = x
        }
        return out
    }

    /// IR->JSON.
    public func ir(_ ir: Sx) throws -> JSON {
        let v: [Sx]
        switch ir {
        case .nil: return node("empty-sequence", [])
        case .list(let l) where l.isEmpty: return node("empty-sequence", [])
        case .t: return node("literal", [.bool(true)])
        case .dec(let d): return node("decimal", [.string(d)])
        case .int(let i): return node("integer", [.number(i)])
        case .dbl(let d): return node("number", [.number(clDouble(d))])
        case .str(let s): return node("literal", [.string(s)])
        case .star: return node("wildcard", [])
        case .kw(let k): return node(k, [])
        case .variable: return .string(try variableName(ir))
        case .pair(let a, let b): return node("pair", [try self.ir(a), try self.ir(b)])
        case .list(let l): v = l
        }
        let head = v[0]
        if case .kw(let h) = head {
            let second = v.count > 1 ? v[1] : nil
            switch (h, second) {
            case ("number", .dec(let d)?): return node("decimal", [.string(d)])
            case ("number", .int(let i)?): return node("integer", [.number(i)])
            case ("number", .kw(let inf)?) where inf == "+inf" || inf == "-inf":
                return try self.ir(.form("call", [.form("qfunc", [.str("xs"), .str("double")]),
                                                  .form("literal", [.str(inf == "+inf" ? "INF" : "-INF")])]))
            case ("number", .dbl(let d)?): return node("number", [.number(clDouble(d))])
            case ("literal", .str(let s)?) where v.count == 2: return node("literal", [.string(s)])
            case ("variable", let name?): return node("variable", [.string(try variableName(name))])
            case ("binding", let name?):
                // the binding's plist — a declared :type, and XPath 4.0's
                // :over, :value, :value-type (plan-0046 S6) — after its value
                if marksWrittenNames, v.count > 4 {
                    var a: [JSON] = [.string(try variableName(name)), try self.ir(v[2])]
                    for (i, x) in v.dropFirst(3).enumerated() {
                        // a variable name in the plist (:value V) as the
                        // one string a binding's name is
                        a.append(i % 2 == 1 && v[2 + i] == .kw("value") ? .string(try variableName(x)) : try self.ir(x))
                    }
                    return node("binding", a)
                }
                return node("binding", [.string(try variableName(name)), try self.ir(v.count > 2 ? v[2] : .nil)])
            // XPath 4.0's namespace prolog (plan-0046 S6): with
            // marksWrittenNames the expression is written in the static
            // context the declarations make — "added to the static context of
            // the expression, overriding any namespace bindings initialized by
            // the host language" (spec:xpath-40#namespace-declarations “Namespace Declarations”) — where the CL exporter
            // writes it in the host's
            case ("in-scope-namespaces", .list(let bs)?) where marksWrittenNames && v.count == 3:
                var inner = self
                var added: [(String, String)] = []
                for b in bs { if case .pair(.str(let p), .str(let u)) = b { added.append((p, u)) } }
                inner.namespaces = added + namespaces
                return node("in-scope-namespaces", [try self.ir(v[1]), try inner.ir(v[2])])
            case ("default-element-namespace", .str(let uri)?) where marksWrittenNames && v.count == 3:
                var inner = self
                inner.defaultElementNamespace = uri
                return node("default-element-namespace", [.string(uri), try inner.ir(v[2])])
            case ("fn-param", let name?):
                var a: [JSON] = [.string(try variableName(name))]
                if v.count > 2 { a.append(try self.ir(v[2])) }
                return node("fn-param", a)
            case ("kind-test", _): return try kindTestJSON(v)
            case ("attribute", .kw("name")?) where marksWrittenNames:
                return node("attribute", try constructorArguments(v[1...]))
            case (let axis, let test?) where axisHeads.contains(axis):
                return node(axis, [try nodeTestJSON(test, axis)] + (try all(v[2...])))
            // spec:xpath-40#id-qname-literals “QName Literals” (plan-0051): "If the EQName
            // is an unprefixed NCName, then it is expanded using the
            // no-namespace rule. If there is no binding for the prefix in the
            // statically known namespaces then a static error is raised
            // [err:XPST0081]" — resolved here, under this port's evaluation
            // flag only, so the parity wire stays the CL exporter's
            case ("qname-literal", _) where marksWrittenNames && v.count == 3:
                var prefix = v[1]
                if case .list(let q) = v[1], q.count == 3 { prefix = .list(Array(q.prefix(2))) }
                return .object([("h", .string("qname-literal")), ("a", .array(try all(v[1...])))]
                               + resolvedFields(prefix, ""))
            case ("qname", _): return try qnameJSON(v[1], v[2], "")
            case ("qname-uri", _): return try qnameJSON(.form("uri", [v[1]]), v[2], "")
            case ("atomic-type", _):
                let p: Sx = v[1].string.map { .str($0) } ?? .str("")
                return .object([("h", .string("atomic-type")), ("a", .array([try self.ir(p), try self.ir(v[2])]))]
                               + resolvedFields(v[1], defaultElementNamespace))
            case ("named-fn-ref", _):
                let name = v[1]
                let prefix: Sx, local: Sx
                if case .list(let q) = name { (prefix, local) = (q[1], q[2]) } else { (prefix, local) = (.nil, name) }
                guard case .str(let l) = local, case .int(let arity) = v[2] else { throw Untranslatable(what: "named-fn-ref") }
                return .object([("h", .string("named-fn-ref")),
                                ("a", .array([try self.ir(name), node("integer", [.number(arity)])])),
                                ("name", .string(l))] + resolvedFields(prefix, fnURI))
            case ("map-ctor", _):
                var a: [JSON] = []
                for e in v.dropFirst() {
                    guard case .pair(let k, let val) = e else { throw Untranslatable(what: "map-ctor") }
                    a.append(node("map-entry", [try self.ir(k), try self.ir(val)]))
                }
                return node("map-ctor", a)
            case ("element", _):
                if case .list(let bs)? = ir.getf(1, "namespaces"), !bs.isEmpty {
                    var inner = self
                    var added: [(String, String)] = []
                    var dflt: String?
                    for b in bs {
                        if case .pair(.str(let p), .str(let u)) = b {
                            if p.isEmpty {
                                if dflt == nil { dflt = u }
                            } else {
                                added.append((p, u))
                            }
                        }
                    }
                    inner.namespaces = added + namespaces
                    if let dflt { inner.defaultElementNamespace = dflt }
                    return node("element", try inner.constructorArguments(v[1...]))
                }
                return node("element", try constructorArguments(v[1...]))
            default: break
            }
        }
        switch head {
        case .kw("call"): return try self.ir(.list(Array(v.dropFirst())))
        case .str(let name):
            return .object([("h", .string("call")), ("ns", .string("fn")), ("uri", .string(fnURI)),
                            ("name", .string(name)), ("a", .array(try all(v[1...])))])
        case .list(let q) where q.first == .kw("qfunc"):
            let prefix = q[1]
            guard case .str(let local) = q[2] else { throw Untranslatable(what: "qfunc") }
            return .object([("h", .string("call")), ("ns", .string(prefix.string ?? ""))]
                           + resolvedFields(prefix, fnURI)
                           + [("name", .string(local)), ("a", .array(try all(v[1...])))])
        case .list, .pair, .variable: return .array(try all(v[...]))
        case .kw(let h): return node(h, try all(v[1...]))
        default: throw Untranslatable(what: "\(head)")
        }
    }
}

// MARK: - the module's members (MODULE-JSON-FIELDS)

/// PEEL-STAMPS: IR without its stamp chain, and the chain in its order.
func peelStamps(_ ir: Sx) -> (Sx, Settings) {
    var settings: Settings = []
    var ir = ir
    while let h = ir.head, stampHeads.contains(h) {
        let it = ir.items
        settings.append((h, it[1]))
        ir = it[2]
    }
    return (ir, settings)
}

/// DATUM-JSON.
func datumJSON(_ d: Sx) throws -> JSON {
    switch d {
    case .nil: return .null
    case .list(let v) where v.isEmpty: return .null
    case .t: return .bool(true)
    case .str(let s): return .string(s)
    case .int(let i): return .number(i)
    case .dbl(let x): return .number(clDouble(x))
    case .kw(let k): return .string(k)
    case .variable(let u, let l): return .string(u.isEmpty ? l : "Q{\(u)}\(l)")
    case .list(let v): return .array(try v.map(datumJSON))
    case .pair(let a, let b): return .array([try datumJSON(a), try datumJSON(b)])
    default: throw Untranslatable(what: "datum \(d)")
    }
}

/// What MODULE-JSON-FIELDS writes for one module IR: the members, and the
/// body's JSON (nil for a library module).
public struct ModuleJSON: Sendable {
    public let members: [(String, JSON)]
    public let body: JSON?
}

func sxString(_ s: Sx) -> String {
    switch s {
    case .str(let x): return x
    case .kw(let k): return k
    default: return ""
    }
}

extension Statics {
    func declaredExpression(_ ir: Sx, _ moduleSettings: inout Settings?) throws -> JSON {
        let (inner, settings) = peelStamps(ir)
        if let m = moduleSettings {
            if !(m.count == settings.count && zip(m, settings).allSatisfy({ $0.0 == $1.0 && $0.1 == $1.1 })) {
                throw Untranslatable(what: "stamps")
            }
        } else {
            moduleSettings = settings
        }
        return try self.ir(inner)
    }

    func functionNameJSON(_ name: Sx) throws -> [(String, JSON)] {
        let prefix: Sx, local: String
        switch name {
        case .str(let s): (prefix, local) = (.nil, s)
        case .list(let v) where v.count == 2:
            guard case .str(let l) = v[1] else { throw Untranslatable(what: "function name") }
            (prefix, local) = (v[0], l)
        default: throw Untranslatable(what: "function name")
        }
        var m: [(String, JSON)] = [("local", .string(local))]
        m += resolvedFields(prefix, fnURI)
        if case .str(let p) = prefix { m.append(("prefix", .string(p))) }
        return m
    }

    func keysJSON(_ declHead: String, _ plist: ArraySlice<Sx>, _ ms: inout Settings?) throws -> [(String, JSON)] {
        var out: [(String, JSON)] = []
        let p = Array(plist)
        var i = 0
        while i + 1 < p.count {
            guard case .kw(let k) = p[i] else { throw Untranslatable(what: "\(declHead) key") }
            let value = p[i + 1]
            switch k {
            case "=", "value": out.append(("value", try declaredExpression(value, &ms)))
            case "body": out.append(("body", try declaredExpression(value, &ms)))
            case "type": out.append(("type", try ir(value)))
            case "return-type": out.append(("return-type", try ir(value)))
            case "params":
                var ps: [JSON] = []
                for prm in value.items {
                    let name: Sx, rest: [Sx]
                    if case .list(let v) = prm, !v.isEmpty, case .kw = v[0] {
                        (name, rest) = (prm, [])
                    } else if case .list(let v) = prm, !v.isEmpty {
                        (name, rest) = (v[0], Array(v.dropFirst()))
                    } else {
                        (name, rest) = (prm, [])
                    }
                    var m: [(String, JSON)] = [("name", .string(try variableName(name)))]
                    var j = 0
                    var type: Sx?, dflt: Sx?
                    while j + 1 < rest.count {
                        if rest[j] == .kw("type"), type == nil { type = rest[j + 1] }
                        if rest[j] == .kw("default"), dflt == nil { dflt = rest[j + 1] }
                        j += 2
                    }
                    if let type, !type.isNil { m.append(("type", try ir(type))) }
                    if let dflt { m.append(("default", try declaredExpression(dflt, &ms))) }
                    ps.append(.object(m))
                }
                out.append(("params", .array(ps)))
            case "annotations":
                var anns: [JSON] = []
                for a in value.items {
                    let it = a.items
                    guard case .pair(let u, let l)? = it.first else { throw Untranslatable(what: "annotation") }
                    anns.append(.object([("uri", .string(sxString(u))), ("local", .string(sxString(l))),
                                         ("a", .array(try all(it[1...])))]))
                }
                out.append(("annotations", .array(anns)))
            case "private": out.append(("private", .bool(!value.isNil)))
            case "external":
                out.append(("external", .bool(true)))
                if !(value.isNil || value == .t) { out.append(("default", try declaredExpression(value, &ms))) }
            default: throw Untranslatable(what: declHead)
            }
            i += 2
        }
        return out
    }

    func declarationJSON(_ d: Sx, _ ms: inout Settings?) throws -> JSON {
        let it = d.items
        switch d.head {
        case "variable"?:
            return .object([("h", .string("var-decl")), ("name", .string(try variableName(it[1])))]
                           + (try keysJSON("variable", it[2...], &ms)))
        case "function"?:
            return .object([("h", .string("function-decl"))] + (try functionNameJSON(it[1]))
                           + (try keysJSON("function", it[2...], &ms)))
        case "context-item-decl"?:
            return .object([("h", .string("context-item-decl"))] + (try keysJSON("context-item-decl", it[1...], &ms)))
        case "import-module"?:
            return .object([("h", .string("import-module")),
                            ("prefix", it[1].string.map { .string($0) } ?? .null),
                            ("uri", .string(sxString(it[2]))),
                            ("at", .array(it[3].items.map { .string(sxString($0)) }))])
        default:
            throw Untranslatable(what: "\(d)")
        }
    }

    /// MODULE-JSON-FIELDS.
    public func moduleJSON(_ ir: Sx) throws -> ModuleJSON {
        var ir = ir
        var language: Sx?
        if ir.isForm("language-version") {
            language = ir.items[1]
            ir = ir.items[2]
        }
        let (inner, top) = peelStamps(ir)
        let main = inner.isForm("main-module")
        let library = inner.isForm("module")
        let prolog = main || library ? (inner.getf(1, "prolog") ?? .nil) : .nil
        var ms: Settings?
        var settings = top
        var body: JSON?
        if main {
            let (b, per) = peelStamps(inner.getf(1, "body") ?? .nil)
            body = try self.ir(b)
            settings += per
            ms = per
        } else if !library {
            body = try self.ir(inner)
        }
        var decls: [JSON] = []
        var externals: [JSON] = []
        func external(_ plist: ArraySlice<Sx>) -> Bool {
            var i = plist.startIndex
            while i < plist.endIndex {
                if plist[i] == .kw("external") { return true }
                i += 2
            }
            return false
        }
        for d in prolog.items {
            decls.append(try declarationJSON(d, &ms))
            if d.isForm("variable"), external(d.items[2...]) { externals.append(.string(try variableName(d.items[1]))) }
            if d.isForm("context-item-decl"), external(d.items[1...]) { externals.append(.string(".")) }
        }
        // not the exporter's: a library module's own settings (the stamps on
        // its declarations), which the CL wire leaves out (Rust's plan-0034
        // S1); with marksWrittenNames, or writesLibrarySettings (the CL wire
        // carries them since cl plan-0548, decision 907)
        if library, marksWrittenNames || writesLibrarySettings, let ms { settings += ms }
        var members: [(String, JSON)] = []
        if let language {
            var l = sxString(language)
            while l.hasPrefix(":") { l.removeFirst() }
            members.append(("language", .string(l)))
        }
        if !settings.isEmpty {
            members.append(("settings", .object(try settings.map { ($0.0, try datumJSON($0.1)) })))
        }
        if library {
            members.append(("library", .object([("prefix", .string(sxString(inner.getf(1, "prefix") ?? .nil))),
                                                ("uri", .string(sxString(inner.getf(1, "uri") ?? .nil)))])))
        }
        if !decls.isEmpty { members.append(("prolog", .array(decls))) }
        if !externals.isEmpty { members.append(("externals", .array(externals))) }
        return ModuleJSON(members: members, body: body)
    }
}
