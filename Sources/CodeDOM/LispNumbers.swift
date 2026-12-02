// LispNumbers.swift — reading a numeric token as SBCL's reader would,
// and printing the result as PRINC does.
//
// The CL builder keeps a number atom's @value as (PRINC-TO-STRING
// (READ-FROM-STRING token)) with *READ-BASE* 10 and the default
// *READ-DEFAULT-FLOAT-FORMAT* (SINGLE-FLOAT): `007` is "7", `4/2` is the
// INTEGER "2", `1.5` a single "1.5", `1.5d0` a double "1.5d0", `1e7`
// "1.0e7". Pinned against SBCL 2026-10-14 (REPORT.md, S2).

enum LispNumbers {

    /// NUMERIC-TOKEN-P (builder.lisp): integer, ratio or float in the
    /// standard syntax, base 10.
    static func isNumericToken(_ s: [Unicode.Scalar]) -> Bool {
        var i = 0
        let n = s.count
        func digits() -> Int {
            let from = i
            while i < n, isDigit(s[i]) { i += 1 }
            return i - from
        }
        func at(_ c: Unicode.Scalar) -> Bool { i < n && s[i] == c }
        func exponent() -> Bool {
            guard i < n, "esfdlESFDL".unicodeScalars.contains(s[i]) else { return false }
            i += 1
            if i < n, s[i] == "+" || s[i] == "-" { i += 1 }
            return digits() > 0 && i == n
        }
        if i < n, s[i] == "+" || s[i] == "-" { i += 1 }
        let int = digits()
        if i == n { return int > 0 }
        if at("/") { i += 1; return int > 0 && digits() > 0 && i == n }
        if at(".") {
            i += 1
            let frac = digits()
            return (int > 0 || frac > 0) && (i == n || exponent())
        }
        return int > 0 && exponent()
    }

    /// The number a token READS as (already known numeric), or nil when the
    /// reader would refuse it (1/0, a float out of range).
    static func readDecimal(_ s: [Unicode.Scalar]) -> LObj? {
        var i = 0
        var negative = false
        if s.first == "+" || s.first == "-" { negative = s.first == "-"; i = 1 }
        var intDigits: [UInt32] = []
        while i < s.count, isDigit(s[i]) { intDigits.append(s[i].value - 0x30); i += 1 }
        if i == s.count || (s[i] == "." && i + 1 == s.count) {
            return integer(BigUInt(digits: intDigits, radix: 10), negative: negative)
        }
        if s[i] == "/" {
            let den = BigUInt(digits: s[(i + 1)...].map { $0.value - 0x30 }, radix: 10)
            return ratio(BigUInt(digits: intDigits, radix: 10), den, negative: negative)
        }
        // a float: [int][.frac][marker[sign]exp]
        var frac: [UInt32] = []
        if s[i] == "." {
            i += 1
            while i < s.count, isDigit(s[i]) { frac.append(s[i].value - 0x30); i += 1 }
        }
        var double = false
        var exponent = ""
        if i < s.count {
            let m = s[i]
            double = (m == "d" || m == "D" || m == "l" || m == "L")
            exponent = String(String.UnicodeScalarView(s[(i + 1)...]))
        }
        let mantissa = (intDigits.isEmpty ? "0" : intDigits.map(String.init).joined())
            + "." + (frac.isEmpty ? "0" : frac.map(String.init).joined())
        let literal = (negative ? "-" : "") + mantissa + (exponent.isEmpty ? "" : "e" + exponent)
        if double {
            guard let d = Double(literal), d.isFinite else { return nil }
            return .number(.float, printDouble(d))
        }
        guard let f = Float(literal), f.isFinite else { return nil }
        return .number(.float, printSingle(f))
    }

    /// #x… #b… #o… #nR… #*…: the leaf a radix or bit-vector dispatch
    /// READS as, or nil when it does not read.
    static func readDispatch(name: String, text: String) -> LObj? {
        let scalars = Array(text.unicodeScalars)
        guard let sub = name.unicodeScalars.last else { return nil }
        let arg = String(name.unicodeScalars.dropLast())
        // TEXT is # ARG SUB BODY; NAME is ARG and SUB upcased
        let body = Array(scalars.dropFirst(2 + arg.unicodeScalars.count))
        if sub == "*" {
            guard body.allSatisfy({ $0 == "0" || $0 == "1" }) else { return nil }
            var bits = body.map { String(Character($0)) }
            if let n = Int(arg) {
                // #n*bits: the last bit repeats to length n
                guard n >= bits.count, n == 0 || !bits.isEmpty else { return nil }
                if let last = bits.last { while bits.count < n { bits.append(last) } }
            }
            return .bitVector("#*" + bits.joined())
        }
        let radix: Int
        switch sub {
        case "X": radix = 16
        case "B": radix = 2
        case "O": radix = 8
        case "R":
            guard let r = Int(arg), r >= 2, r <= 36 else { return nil }
            radix = r
        default: return nil
        }
        return readRational(body, radix: radix)
    }

    private static func readRational(_ s: [Unicode.Scalar], radix: Int) -> LObj? {
        var i = 0
        var negative = false
        if s.first == "+" || s.first == "-" { negative = s.first == "-"; i = 1 }
        func run() -> [UInt32]? {
            var out: [UInt32] = []
            while i < s.count, let d = digitValue(s[i], radix: radix) { out.append(d); i += 1 }
            return out.isEmpty ? nil : out
        }
        guard let num = run() else { return nil }
        if i == s.count { return integer(BigUInt(digits: num, radix: radix), negative: negative) }
        guard s[i] == "/" else { return nil }
        i += 1
        guard let den = run(), i == s.count else { return nil }
        return ratio(BigUInt(digits: num, radix: radix), BigUInt(digits: den, radix: radix),
                     negative: negative)
    }

    private static func integer(_ n: BigUInt, negative: Bool) -> LObj {
        .number(.integer, (negative && !n.isZero ? "-" : "") + n.decimal)
    }

    private static func ratio(_ num: BigUInt, _ den: BigUInt, negative: Bool) -> LObj? {
        guard !den.isZero else { return nil }
        let g = BigUInt.gcd(num, den)
        let (n, _) = num.divMod(g)
        let (d, _) = den.divMod(g)
        if d.isOne { return integer(n, negative: negative) }
        return .number(.ratio, (negative && !n.isZero ? "-" : "") + n.decimal + "/" + d.decimal)
    }

    static func isDigit(_ c: Unicode.Scalar) -> Bool { c.value >= 0x30 && c.value <= 0x39 }

    private static func digitValue(_ c: Unicode.Scalar, radix: Int) -> UInt32? {
        let v = c.value
        let d: UInt32
        if v >= 0x30 && v <= 0x39 { d = v - 0x30 }
        else if v >= 0x41 && v <= 0x5A { d = v - 0x41 + 10 }
        else if v >= 0x61 && v <= 0x7A { d = v - 0x61 + 10 }
        else { return nil }
        return d < UInt32(radix) ? d : nil
    }

    // MARK: printing floats as SBCL's PRINC does

    static func printSingle(_ f: Float) -> String {
        format(swiftText: "\(f)", negative: f.sign == .minus, isZero: f == 0, double: false)
    }

    static func printDouble(_ d: Double) -> String {
        format(swiftText: "\(d)", negative: d.sign == .minus, isZero: d == 0, double: true)
    }

    /// Swift's description is the SHORTEST round-trip digit string, as
    /// SBCL's FLONUM-TO-DIGITS is; only the layout differs. With
    /// x = 0.DIGITS × 10^K: free form when -3 < K < 8, else d.ddd and an
    /// exponent of K-1; a double carries its marker `d' (and `d0' in free
    /// form), a single — the default format — only a non-zero exponent `e'.
    private static func format(swiftText: String, negative: Bool, isZero: Bool, double: Bool) -> String {
        let sign = negative ? "-" : ""
        if isZero { return sign + (double ? "0.0d0" : "0.0") }
        var text = Substring(swiftText)
        if text.first == "-" { text = text.dropFirst() }
        var exp10 = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exp10 = Int(text[text.index(after: e)...].replacingOccurrences(of: "+", with: "")) ?? 0
            text = text[..<e]
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(parts[0])
        let fracPart = parts.count > 1 ? String(parts[1]) : ""
        var digits = Array(intPart + fracPart)
        var k = intPart.count + exp10
        while let first = digits.first, first == "0" { digits.removeFirst(); k -= 1 }
        while let last = digits.last, last == "0" { digits.removeLast() }
        let ds = String(digits)
        var out = sign
        if k > -3 && k < 8 {
            if k > 0 {
                let head = min(ds.count, k)
                out += ds.prefix(head)
                out += String(repeating: "0", count: max(0, k - ds.count))
                out += "."
                out += ds.dropFirst(head)
                if ds.count <= k { out += "0" }
            } else {
                out += "0." + String(repeating: "0", count: -k) + ds
            }
            if double { out += "d0" }
        } else {
            out += ds.prefix(1) + "." + ds.dropFirst(1)
            if ds.count == 1 { out += "0" }
            out += (double ? "d" : "e") + String(k - 1)
        }
        return out
    }
}

/// A non-negative integer of any size: what an integer token, a radix
/// leaf or a ratio's terms read as. Little-endian base 2^32 limbs.
struct BigUInt {
    private(set) var limbs: [UInt32]   // no trailing zero limbs; [] is 0

    init(_ v: UInt32 = 0) { limbs = v == 0 ? [] : [v] }

    init(digits: [UInt32], radix: Int) {
        limbs = []
        for d in digits { mulAdd(UInt32(radix), d) }
    }

    var isZero: Bool { limbs.isEmpty }
    var isOne: Bool { limbs == [1] }

    private mutating func mulAdd(_ m: UInt32, _ a: UInt32) {
        var carry = UInt64(a)
        for i in limbs.indices {
            let p = UInt64(limbs[i]) * UInt64(m) + carry
            limbs[i] = UInt32(truncatingIfNeeded: p)
            carry = p >> 32
        }
        if carry != 0 { limbs.append(UInt32(carry)) }
    }

    /// (quotient, remainder) by a small divisor.
    private func divSmall(_ d: UInt32) -> (BigUInt, UInt32) {
        var q = BigUInt()
        q.limbs = Array(repeating: 0, count: limbs.count)
        var r: UInt64 = 0
        for i in stride(from: limbs.count - 1, through: 0, by: -1) {
            let cur = (r << 32) | UInt64(limbs[i])
            q.limbs[i] = UInt32(cur / UInt64(d))
            r = cur % UInt64(d)
        }
        q.trim()
        return (q, UInt32(r))
    }

    private mutating func trim() { while limbs.last == 0 { limbs.removeLast() } }

    var decimal: String {
        if isZero { return "0" }
        var chunks: [UInt32] = []
        var x = self
        while !x.isZero { let (q, r) = x.divSmall(1_000_000_000); chunks.append(r); x = q }
        var s = String(chunks.last!)
        for c in chunks.dropLast().reversed() {
            let t = String(c)
            s += String(repeating: "0", count: 9 - t.count) + t
        }
        return s
    }

    private var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    private func bit(_ i: Int) -> Bool { (limbs[i / 32] >> UInt32(i % 32)) & 1 == 1 }

    static func < (a: BigUInt, b: BigUInt) -> Bool {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count }
        for i in stride(from: a.limbs.count - 1, through: 0, by: -1) where a.limbs[i] != b.limbs[i] {
            return a.limbs[i] < b.limbs[i]
        }
        return false
    }

    private mutating func subtract(_ b: BigUInt) {   // self >= b
        var borrow: Int64 = 0
        for i in limbs.indices {
            var v = Int64(limbs[i]) - borrow - (i < b.limbs.count ? Int64(b.limbs[i]) : 0)
            borrow = 0
            if v < 0 { v += 1 << 32; borrow = 1 }
            limbs[i] = UInt32(v)
        }
        trim()
    }

    private mutating func shiftLeftOne(or low: Bool) {
        var carry: UInt32 = low ? 1 : 0
        for i in limbs.indices {
            let next = limbs[i] >> 31
            limbs[i] = (limbs[i] << 1) | carry
            carry = next
        }
        if carry != 0 { limbs.append(carry) }
    }

    /// Long division, a bit at a time: ratios are rare and short.
    func divMod(_ d: BigUInt) -> (BigUInt, BigUInt) {
        if d.limbs.count == 1 { let (q, r) = divSmall(d.limbs[0]); return (q, BigUInt(r)) }
        var q = BigUInt(), r = BigUInt()
        for i in stride(from: bitWidth - 1, through: 0, by: -1) {
            r.shiftLeftOne(or: bit(i))
            q.shiftLeftOne(or: false)
            if !(r < d) { r.subtract(d); q.limbs = q.limbs.isEmpty ? [1] : q.limbs; q.limbs[0] |= 1 }
        }
        return (q, r)
    }

    static func gcd(_ a: BigUInt, _ b: BigUInt) -> BigUInt {
        var a = a, b = b
        while !b.isZero { let (_, r) = a.divMod(b); a = b; b = r }
        return a
    }
}
