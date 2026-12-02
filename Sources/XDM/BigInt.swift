import Foundation

/// An arbitrary-precision signed integer.
///
/// **Why this exists.** `xs:integer` has no bounds in XSD — the spec
/// says "the standard mathematical concept of the integer numbers".
/// Carrying it as `Int64` meant every arithmetic operation needed an
/// overflow guard, and those guards answered **FOAR0002** where the
/// specification says the answer is a number:
///
///     9223372036854775807 + 1
///     CL:    9223372036854775808
///     Swift: raises FOAR0002
///
/// That is a conformance defect, not a declared limit, and it was the
/// root of several others — the year-magnitude ceiling, the `idiv`
/// range check, the trapping conversions. Fixing the substrate
/// removes the workarounds rather than documenting them.
///
/// **Fixnums and bignums.** Storage is a two-case enum: an `Int64`
/// fast path for values that fit, and sign-plus-magnitude limbs when
/// they do not. Promotion is automatic and invisible, which is why
/// exact `xs:integer` conformance needs no "mode" — nothing is traded
/// away for it. Small values still do one machine instruction and
/// allocate nothing.
///
/// A single representation is deliberate. The obvious cheaper change
/// — keeping `case integer(Int64)` and adding `case bigInteger` —
/// would put one mathematical value into two shapes, and every
/// equality, hash and switch would have to remember to treat them
/// alike. The port's development found that class of bug four times (map keys,
/// annotated atomics, duration kinds, `default:` arms); one
/// representation is how it is not found a fifth.
public struct BigInt: Hashable, Comparable, Sendable, CustomStringConvertible {

    /// Little-endian base 2^32 limbs, normalised: no trailing zeros,
    /// and zero is `.small(0)` rather than an empty magnitude.
    @usableFromInline
    enum Storage: Hashable, Sendable {
        case small(Int64)
        case large(negative: Bool, magnitude: [UInt32])
    }

    @usableFromInline var storage: Storage

    @usableFromInline
    init(storage: Storage) {
        self.storage = storage
        self.normalise()
    }

    // MARK: - Construction

    public init(_ value: Int64) { storage = .small(value) }
    public init(_ value: Int) { storage = .small(Int64(value)) }
    public init(_ value: UInt64) {
        if value <= UInt64(Int64.max) { storage = .small(Int64(value)) }
        else { storage = .large(negative: false, magnitude: Self.limbs(of: value)) }
    }

    /// A decimal literal. Returns nil on anything that is not an
    /// optional sign followed by at least one ASCII digit — the
    /// caller decides which spec error that is.
    public init?(decimal text: String) {
        var body = Substring(text)
        var negative = false
        if body.hasPrefix("-") { negative = true; body = body.dropFirst() }
        else if body.hasPrefix("+") { body = body.dropFirst() }
        guard !body.isEmpty, body.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        // Chunked so the common case costs a handful of operations
        // rather than one per digit.
        let powersOfTen: [Int64] = [1, 10, 100, 1000, 10_000, 100_000,
                                    1_000_000, 10_000_000, 100_000_000, 1_000_000_000]
        var result = BigInt(0)
        var index = body.startIndex
        while index < body.endIndex {
            let end = body.index(index, offsetBy: 9, limitedBy: body.endIndex)
                ?? body.endIndex
            let chunk = String(body[index..<end])
            guard let piece = Int64(chunk) else { return nil }
            result = result * BigInt(powersOfTen[chunk.count]) + BigInt(piece)
            index = end
        }
        self = negative ? -result : result
    }

    // MARK: - Inspection

    public var isZero: Bool {
        if case .small(let v) = storage { return v == 0 }
        return false          // large values are never zero once normalised
    }

    public var isNegative: Bool {
        switch storage {
        case .small(let v): return v < 0
        case .large(let negative, _): return negative
        }
    }

    /// The value as an `Int64` when it fits, else nil. Callers that
    /// need a machine integer must say what they do when it does not.
    public var int64Value: Int64? {
        switch storage {
        case .small(let v): return v
        case .large: return nil
        }
    }

    public var intValue: Int? { int64Value.map { Int($0) } }

    public var doubleValue: Double {
        switch storage {
        case .small(let v): return Double(v)
        case .large(let negative, let magnitude):
            // Horner from the top limb, so the rounding happens once
            // at the end rather than accumulating per limb.
            var result = 0.0
            for limb in magnitude.reversed() {
                result = result * 4294967296.0 + Double(limb)
            }
            return negative ? -result : result
        }
    }

    public var magnitude: BigInt {
        isNegative ? -self : self
    }

    // MARK: - Normalisation

    private mutating func normalise() {
        guard case .large(let negative, var magnitude) = storage else { return }
        while let last = magnitude.last, last == 0 { magnitude.removeLast() }
        if magnitude.isEmpty { storage = .small(0); return }
        // Demote to the fast path whenever the value fits, so equality
        // and hashing cannot see two shapes of one number.
        if magnitude.count <= 2 {
            let value = UInt64(magnitude[0])
                | (magnitude.count > 1 ? UInt64(magnitude[1]) << 32 : 0)
            if negative, value <= UInt64(Int64.max) + 1 {
                storage = .small(value == UInt64(Int64.max) + 1
                                 ? Int64.min : -Int64(value))
                return
            }
            if !negative, value <= UInt64(Int64.max) {
                storage = .small(Int64(value)); return
            }
        }
        storage = .large(negative: negative, magnitude: magnitude)
    }

    static func limbs(of value: UInt64) -> [UInt32] {
        value <= 0xFFFF_FFFF
            ? [UInt32(value)]
            : [UInt32(value & 0xFFFF_FFFF), UInt32(value >> 32)]
    }

    /// Sign and magnitude limbs, whatever the storage.
    var parts: (negative: Bool, magnitude: [UInt32]) {
        switch storage {
        case .small(let v):
            // Int64.min has no positive counterpart, so the magnitude
            // is taken in UInt64 space.
            let value = v < 0 ? UInt64(bitPattern: Int64(0) &- v) : UInt64(v)
            return (v < 0, value == 0 ? [] : Self.limbs(of: value))
        case .large(let negative, let magnitude):
            return (negative, magnitude)
        }
    }

    static func make(negative: Bool, magnitude: [UInt32]) -> BigInt {
        BigInt(storage: .large(negative: negative, magnitude: magnitude))
    }

    // MARK: - Magnitude arithmetic (unsigned, little-endian limbs)

    static func magnitudeCompare(_ a: [UInt32], _ b: [UInt32]) -> Int {
        if a.count != b.count { return a.count < b.count ? -1 : 1 }
        for index in stride(from: a.count - 1, through: 0, by: -1) where a[index] != b[index] {
            return a[index] < b[index] ? -1 : 1
        }
        return 0
    }

    static func magnitudeAdd(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(max(a.count, b.count) + 1)
        var carry: UInt64 = 0
        for index in 0..<max(a.count, b.count) {
            let sum = UInt64(index < a.count ? a[index] : 0)
                + UInt64(index < b.count ? b[index] : 0) + carry
            result.append(UInt32(sum & 0xFFFF_FFFF))
            carry = sum >> 32
        }
        if carry != 0 { result.append(UInt32(carry)) }
        return result
    }

    /// a - b, requiring a >= b.
    static func magnitudeSubtract(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(a.count)
        var borrow: Int64 = 0
        for index in 0..<a.count {
            var difference = Int64(a[index]) - borrow
                - Int64(index < b.count ? b[index] : 0)
            if difference < 0 { difference += 0x1_0000_0000; borrow = 1 } else { borrow = 0 }
            result.append(UInt32(difference))
        }
        return result
    }

    static func magnitudeMultiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        if a.isEmpty || b.isEmpty { return [] }
        var result = [UInt32](repeating: 0, count: a.count + b.count)
        for i in 0..<a.count {
            var carry: UInt64 = 0
            let ai = UInt64(a[i])
            if ai == 0 { continue }
            for j in 0..<b.count {
                let total = ai * UInt64(b[j]) + UInt64(result[i + j]) + carry
                result[i + j] = UInt32(total & 0xFFFF_FFFF)
                carry = total >> 32
            }
            var index = i + b.count
            while carry != 0 {
                let total = UInt64(result[index]) + carry
                result[index] = UInt32(total & 0xFFFF_FFFF)
                carry = total >> 32
                index += 1
            }
        }
        return result
    }

    /// Knuth Algorithm D. Returns (quotient, remainder), both
    /// magnitudes, with `b` non-empty.
    static func magnitudeDivide(_ a: [UInt32], _ b: [UInt32]) -> ([UInt32], [UInt32]) {
        if magnitudeCompare(a, b) < 0 { return ([], a) }
        if b.count == 1 {
            // The single-limb case is the common one and does not need
            // normalisation or the estimate-and-correct dance.
            let divisor = UInt64(b[0])
            var quotient = [UInt32](repeating: 0, count: a.count)
            var remainder: UInt64 = 0
            for index in stride(from: a.count - 1, through: 0, by: -1) {
                let current = (remainder << 32) | UInt64(a[index])
                quotient[index] = UInt32(current / divisor)
                remainder = current % divisor
            }
            return (quotient, remainder == 0 ? [] : [UInt32(remainder)])
        }

        // Normalise so the divisor's top limb has its high bit set,
        // which is what bounds the quotient-digit estimate error to 2.
        let shift = UInt32(b[b.count - 1].leadingZeroBitCount)
        let u = shiftLeft(a, by: shift, extraLimb: true)
        let v = shiftLeft(b, by: shift, extraLimb: false)
        let n = v.count
        let m = u.count - n - 1

        var quotient = [UInt32](repeating: 0, count: m + 1)
        var remainder = u
        let top = UInt64(v[n - 1])
        let second = UInt64(v[n - 2])

        for j in stride(from: m, through: 0, by: -1) {
            let numerator = (UInt64(remainder[j + n]) << 32) | UInt64(remainder[j + n - 1])
            var estimate = numerator / top
            var rhat = numerator % top
            while estimate > 0xFFFF_FFFF
                    || estimate * second > ((rhat << 32) | UInt64(remainder[j + n - 2])) {
                estimate -= 1
                rhat += top
                if rhat > 0xFFFF_FFFF { break }
            }

            // Multiply and subtract.
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0..<n {
                let product = estimate * UInt64(v[i]) + carry
                carry = product >> 32
                var difference = Int64(remainder[i + j]) - Int64(product & 0xFFFF_FFFF) - borrow
                if difference < 0 { difference += 0x1_0000_0000; borrow = 1 } else { borrow = 0 }
                remainder[i + j] = UInt32(difference)
            }
            var difference = Int64(remainder[j + n]) - Int64(carry) - borrow
            if difference < 0 { difference += 0x1_0000_0000; borrow = 1 } else { borrow = 0 }
            remainder[j + n] = UInt32(difference)

            if borrow != 0 {
                // The estimate was one too large: add the divisor back.
                estimate -= 1
                var addCarry: UInt64 = 0
                for i in 0..<n {
                    let sum = UInt64(remainder[i + j]) + UInt64(v[i]) + addCarry
                    remainder[i + j] = UInt32(sum & 0xFFFF_FFFF)
                    addCarry = sum >> 32
                }
                remainder[j + n] = UInt32((UInt64(remainder[j + n]) + addCarry) & 0xFFFF_FFFF)
            }
            quotient[j] = UInt32(estimate)
        }

        let finalRemainder = shiftRight(Array(remainder[0..<n]), by: shift)
        return (quotient, finalRemainder)
    }

    static func shiftLeft(_ limbs: [UInt32], by bits: UInt32, extraLimb: Bool) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: limbs.count + (extraLimb ? 1 : 0))
        if bits == 0 {
            for index in 0..<limbs.count { result[index] = limbs[index] }
            return result
        }
        var carry: UInt32 = 0
        for index in 0..<limbs.count {
            result[index] = (limbs[index] << bits) | carry
            carry = UInt32(UInt64(limbs[index]) >> (32 - UInt64(bits)))
        }
        if extraLimb { result[limbs.count] = carry }
        return result
    }

    static func shiftRight(_ limbs: [UInt32], by bits: UInt32) -> [UInt32] {
        if bits == 0 { return limbs }
        var result = [UInt32](repeating: 0, count: limbs.count)
        for index in 0..<limbs.count {
            let high = index + 1 < limbs.count
                ? UInt32(UInt64(limbs[index + 1]) << (32 - UInt64(bits)) & 0xFFFF_FFFF)
                : 0
            result[index] = (limbs[index] >> bits) | high
        }
        return result
    }

    // MARK: - Signed arithmetic

    public static func + (a: BigInt, b: BigInt) -> BigInt {
        if case .small(let x) = a.storage, case .small(let y) = b.storage {
            let (sum, overflow) = x.addingReportingOverflow(y)
            if !overflow { return BigInt(sum) }
        }
        let (an, am) = a.parts, (bn, bm) = b.parts
        if an == bn { return make(negative: an, magnitude: magnitudeAdd(am, bm)) }
        switch magnitudeCompare(am, bm) {
        case 0:  return BigInt(0)
        case 1:  return make(negative: an, magnitude: magnitudeSubtract(am, bm))
        default: return make(negative: bn, magnitude: magnitudeSubtract(bm, am))
        }
    }

    public static func - (a: BigInt, b: BigInt) -> BigInt { a + (-b) }

    public static prefix func - (a: BigInt) -> BigInt {
        if case .small(let v) = a.storage, v != Int64.min { return BigInt(-v) }
        if a.isZero { return a }
        let (negative, magnitude) = a.parts
        return make(negative: !negative, magnitude: magnitude)
    }

    public static func * (a: BigInt, b: BigInt) -> BigInt {
        if case .small(let x) = a.storage, case .small(let y) = b.storage {
            let (product, overflow) = x.multipliedReportingOverflow(by: y)
            if !overflow { return BigInt(product) }
        }
        if a.isZero || b.isZero { return BigInt(0) }
        let (an, am) = a.parts, (bn, bm) = b.parts
        return make(negative: an != bn, magnitude: magnitudeMultiply(am, bm))
    }

    /// Truncating division — the quotient rounds toward zero and the
    /// remainder takes the DIVIDEND's sign, which is what
    /// `op:numeric-integer-divide` and `op:numeric-mod` specify.
    public func quotientAndRemainder(dividingBy divisor: BigInt)
        -> (quotient: BigInt, remainder: BigInt) {
        precondition(!divisor.isZero, "BigInt division by zero")
        if case .small(let x) = storage, case .small(let y) = divisor.storage,
           !(x == Int64.min && y == -1) {
            return (BigInt(x / y), BigInt(x % y))
        }
        let (an, am) = parts, (bn, bm) = divisor.parts
        let (q, r) = Self.magnitudeDivide(am, bm)
        return (Self.make(negative: an != bn, magnitude: q),
                Self.make(negative: an, magnitude: r))
    }

    public static func / (a: BigInt, b: BigInt) -> BigInt {
        a.quotientAndRemainder(dividingBy: b).quotient
    }

    public static func % (a: BigInt, b: BigInt) -> BigInt {
        a.quotientAndRemainder(dividingBy: b).remainder
    }

    // MARK: - Comparison

    public static func < (a: BigInt, b: BigInt) -> Bool {
        if case .small(let x) = a.storage, case .small(let y) = b.storage { return x < y }
        if a.isNegative != b.isNegative { return a.isNegative }
        let (_, am) = a.parts, (_, bm) = b.parts
        let ordering = magnitudeCompare(am, bm)
        return a.isNegative ? ordering > 0 : ordering < 0
    }

    // MARK: - Rendering

    public var description: String {
        if case .small(let v) = storage { return String(v) }
        // Nine digits at a time: every chunk but the most significant
        // is zero-padded, because 000000123 in the middle of a number
        // is not 123.
        var chunks: [String] = []
        var value = magnitude
        let billion = BigInt(1_000_000_000)
        while !value.isZero {
            let (quotient, remainder) = value.quotientAndRemainder(dividingBy: billion)
            let piece = String(remainder.int64Value ?? 0)
            value = quotient
            chunks.append(value.isZero
                          ? piece
                          : String(repeating: "0", count: 9 - piece.count) + piece)
        }
        return (isNegative ? "-" : "") + chunks.reversed().joined()
    }
}

extension BigInt: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int64) { self.init(value) }
}

extension BigInt {
    /// The exact value as a `Decimal` where it fits, else nil.
    /// Decimal carries 38 significant digits; beyond that the
    /// conversion would silently round, so it refuses instead.
    public var exactDecimal: Decimal? {
        if let small = int64Value { return Decimal(small) }
        let text = description
        let digits = text.hasPrefix("-") ? text.count - 1 : text.count
        guard digits <= 38 else { return nil }
        return Decimal(string: text)
    }
}
