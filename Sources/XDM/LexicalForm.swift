import Foundation

extension XSDNumber {
    /// Canonical lexical form (XSD Part 2 §3.2).
    ///
    /// ONE renderer, deliberately. The compilability assay counted at
    /// least three general value renderers on the CL side — the
    /// residue of each consumer growing its own — and named that the
    /// hot surface for the two implementations to disagree on. Starting
    /// with one is cheaper than consolidating three later.
    public var lexicalForm: String {
        switch self {
        case .integer(let i):
            return i.description
        case .decimal(let d):
            // Foundation's description already drops trailing zeros
            // and never uses exponent notation, which is what
            // xs:decimal's canonical form requires.
            return d.description
        case .float(let f):
            // Rendered at FLOAT precision, not double. Widening first
            // prints xs:float 3.4028235E38 as 3.4028234663852886E38 —
            // the shortest form that round-trips a Double, but not the
            // one that round-trips the Float that was actually there.
            return Self.floatLexicalForm(f)
        case .double(let d):
            return Self.doubleLexicalForm(d)
        }
    }

    /// xs:double canonical form.
    ///
    /// DECLARED LIMIT: the spec's rule is the shortest representation
    /// that round-trips, with exponent notation outside
    /// [1e-6, 1e6). This implements the sentinels and the exponent
    /// boundaries but leans on Swift's shortest-round-trip
    /// `description` for the mantissa, which agrees with the spec on
    /// ordinary values and may differ in the last digit at extremes.
    /// Recorded here rather than discovered later — the CL engine
    /// needed a dedicated pass (gap 46g) to get this exactly right.
    static func floatLexicalForm(_ value: Float) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value > 0 ? "INF" : "-INF" }
        if value == 0 { return value.sign == .minus ? "-0" : "0" }
        let magnitude = abs(value)
        if magnitude >= 1e-6 && magnitude < 1e6 {
            if value == value.rounded() { return String(Int64(value)) }
            let plain = value.description
            return plain.contains("e") ? plainFromScientificDigits(plain) : plain
        }
        let raw = value.description          // Float's own shortest form
        let parts = raw.split(separator: "e")
        guard parts.count == 2 else { return scientificFromPlainDigits(raw) }
        var mantissa = String(parts[0])
        if !mantissa.contains(".") { mantissa += ".0" }
        return "\(mantissa)E\(Int(parts[1]) ?? 0)"
    }

    /// Re-point a plain decimal rendering into scientific notation
    /// WITHOUT going through another float conversion — the digits
    /// Swift produced already round-trip, so they are kept verbatim
    /// and only the decimal point moves.
/// A Swift exponential rendering back to PLAIN decimal, by moving
    /// the point rather than re-converting — the digits Swift chose
    /// already round-trip.
    ///
    /// Needed because `Double.description` does not stay decimal
    /// across the whole non-exponential range: at the lower boundary
    /// it prints `-1e-06` where XSD's canonical form is `-0.000001`.
    /// The range test above was right and the rendering under it was
    /// trusted; fn:xml-to-json's first probe against the oracle is
    /// what showed the difference (2026-08-14).
    static func plainFromScientificDigits(_ raw: String) -> String {
        let parts = raw.split(separator: "e")
        guard parts.count == 2, let exponent = Int(parts[1]) else { return raw }
        var mantissa = Substring(parts[0])
        let negative = mantissa.hasPrefix("-")
        if negative || mantissa.hasPrefix("+") { mantissa = mantissa.dropFirst() }
        let halves = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        var digits = String(halves.first ?? "") + (halves.count > 1 ? String(halves[1]) : "")
        // Where the point sits in DIGITS after applying the exponent.
        var point = (halves.first?.count ?? 0) + exponent
        if point <= 0 {
            digits = String(repeating: "0", count: -point) + digits
            point = 0
        }
        while digits.count < point { digits += "0" }
        let whole = point == 0 ? "0" : String(digits.prefix(point))
        let fraction = String(digits.dropFirst(point))
        let body = fraction.isEmpty ? whole : "\(whole).\(fraction)"
        return (negative ? "-" : "") + body
    }

    static func scientificFromPlainDigits(_ raw: String) -> String {
        var body = Substring(raw)
        let negative = body.hasPrefix("-")
        if negative || body.hasPrefix("+") { body = body.dropFirst() }
        let halves = body.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(halves.first ?? "")
        let fraction = halves.count > 1 ? String(halves[1]) : ""

        let significant = whole.drop { $0 == "0" }
        var digits: String
        var exponent: Int
        if !significant.isEmpty {
            exponent = significant.count - 1
            digits = significant + fraction
        } else {
            // A pure fraction: the exponent counts the leading zeros.
            let leadingZeros = fraction.prefix { $0 == "0" }.count
            guard leadingZeros < fraction.count else { return raw }
            exponent = -(leadingZeros + 1)
            digits = String(fraction.dropFirst(leadingZeros))
        }
        while digits.count > 1 && digits.hasSuffix("0") { digits.removeLast() }

        let head = digits.prefix(1)
        var tail = String(digits.dropFirst())
        if tail.isEmpty { tail = "0" }
        return "\(negative ? "-" : "")\(head).\(tail)E\(exponent)"
    }

    static func doubleLexicalForm(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value > 0 ? "INF" : "-INF" }
        if value == 0 { return value.sign == .minus ? "-0" : "0" }

        let magnitude = abs(value)
        if magnitude >= 1e-6 && magnitude < 1e6 {
            // Non-exponential range. Integral values still carry a
            // trailing zero: xs:double 1 is "1", not "1.0"… but the
            // spec's canonical form keeps the fraction digit, so "1"
            // becomes "1". Swift renders 1.0 as "1.0"; trim it.
            if value == value.rounded() && magnitude < 1e15 {
                return String(Int64(value))
            }
            let plain = value.description
            return plain.contains("e") ? plainFromScientificDigits(plain) : plain
        }
        // Exponential range: Swift renders "1e+25"; the spec wants
        // "1.0E25".
        //
        // ...but Swift only SWITCHES to `e` notation somewhere around
        // 1e16, while XSD switches at 1e6, so for everything between
        // the two this fell through to `raw` and returned
        // "-2147483648.0" where the canonical form is "-2.147483648E9".
        // The shortest-round-trip digits are still the right digits —
        // they just have to be re-pointed.
        let raw = value.description
        let parts = raw.split(separator: "e")
        guard parts.count == 2 else { return scientificFromPlainDigits(raw) }
        var mantissa = String(parts[0])
        if !mantissa.contains(".") { mantissa += ".0" }
        let exponent = Int(parts[1]) ?? 0
        return "\(mantissa)E\(exponent)"
    }
}

extension AtomicValue {
    /// The value's lexical form — what `fn:string` returns for it.
    public var lexicalForm: String {
        switch self {
        case .string(let s), .untypedAtomic(let s), .anyURI(let s):
            return s
        case .boolean(let b):
            return b ? "true" : "false"
        case .number(let n):
            return n.lexicalForm
        case .qName(let q):
            return q.lexicalForm
        case .dateTime(let v):  return v.lexicalForm
        case .date(let v):      return v.lexicalForm
        case .time(let v):      return v.lexicalForm
        case .gregorian(let v): return v.lexicalForm
        case .duration(let v):  return v.lexicalForm
        // xs:byte(0) and xs:integer(0) share a lexical form; only the
        // annotation differs.
        case .derived(let base, _): return base.lexicalForm
        }
    }
}

extension Item {
    /// `fn:string` of a single item: a node's string value, or an
    /// atomic value's lexical form.
    /// `fn:string` of an item.
    ///
    /// Maps and arrays have NO string value — fn:string on either is
    /// FOTY0014. This returns a placeholder only for diagnostics;
    /// callers that must be spec-correct use `stringValueOrThrow`.
    public var stringValue: String {
        (try? stringValueOrThrow) ?? "(function item)"
    }

    public var stringValueOrThrow: String {
        get throws {
            switch self {
            case .atomic(let a): return a.lexicalForm
            case .node(let n): return n.stringValue
            case .jnode(let j):
                // spec:fn-40#func-string “fn:string”: "If $value is a JNode, the
                // function returns the result of string(jvalue($value))"
                guard j.value.count <= 1 else {
                    throw XDMError(.XPTY0004, "fn:string: the jvalue of a JNode is more than one item")
                }
                return try j.value.first?.stringValueOrThrow ?? ""
            case .map, .array:
                throw XDMError(.FOTY0014,
                               "fn:string is not defined for a map or an array")
            case .function(let f):
                throw XDMError(.FOTY0014,
                               "fn:string is not defined for the function "
                               + f.describedName)
            }
        }
    }
}
