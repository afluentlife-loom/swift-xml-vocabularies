import Foundation

/// Arithmetic over `XSDNumber`, with the F&O type-promotion ladder.
///
/// This is the Swift counterpart of the CL engine's `/TYPED-MATH`:
/// operators that know about the numeric tower, kept beside the value
/// type rather than inside the evaluator, so there is one place where
/// promotion is decided.
///
/// The July port collapsed every operand pair to `Double` before
/// operating. That is the shortcut this replaces: it silently loses
/// integer exactness (and `xs:decimal` exactness entirely), which is
/// the one property the precision decision says to preserve at
/// whatever the platform limit currently is.
extension XSDNumber {

    /// Promotion rank, F&O §4.2: an operand is promoted to the
    /// SMALLEST type that covers both, and xs:float is a real step in
    /// that ladder rather than a narrow double.
    ///
    /// float and double used to share rank 2, which made "promote to
    /// the wider of the two" unable to express float+float — the pair
    /// promoted to double and the result changed type. The ladder only
    /// works if each rung is distinct.
    private var rank: Int {
        switch self {
        case .integer: return 0
        case .decimal: return 1
        case .float:   return 2
        case .double:  return 3
        }
    }

    private var asDecimal: Decimal {
        switch self {
        // An integer beyond Decimal's 38 digits cannot be carried
        // exactly; the double is the honest fallback and the caller
        // that needed exactness is in the integer arm anyway.
        case .integer(let i): return i.exactDecimal ?? Decimal(i.doubleValue)
        case .decimal(let d): return d
        case .float(let f): return Decimal(Double(f))
        case .double(let d): return Decimal(d)
        }
    }

    private var asDouble: Double {
        switch self {
        case .integer(let i): return i.doubleValue
        // Through the decimal's text: Swift's Double(String) rounds
        // correctly, NSDecimalNumber.doubleValue does not, and a decimal
        // that is a double's exact value must land on that double
        // (op:same-key, plan-0019 S2).
        case .decimal(let d): return Double(d.description) ?? NSDecimalNumber(decimal: d).doubleValue
        case .float(let f): return Double(f)
        case .double(let d): return d
        }
    }

    private var asFloat: Float {
        switch self {
        case .integer(let i): return Float(i.doubleValue)
        case .decimal(let d): return NSDecimalNumber(decimal: d).floatValue
        case .float(let f): return f
        case .double(let d): return Float(d)
        }
    }

    /// The value as a Decimal. Exposed because rounding to a negative
    /// precision needs it and the private accessor is not visible
    /// outside this file.
    public var asDecimalPublic: Decimal { asDecimal }

    /// The value as a Double. Exposed for fn:number, which is defined
    /// as a CAST to xs:double rather than as a pass-through.
    public var asDoublePublic: Double { asDouble }

    public var isExact: Bool {
        switch self {
        case .integer, .decimal: return true
        case .float, .double: return false
        }
    }

    // MARK: - Operators

    /// A decimal operation with Foundation's overflow and underflow told
    /// apart, where its operators answer NaN for both: overflow is FOAR0002
    /// (F&O 3.1 §4.2), underflow zero (QT3 numberformat121/122; plan-0038 S6).
    static func decimalOperation(
        _ a: Decimal, _ b: Decimal,
        _ op: (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>,
               NSDecimalNumber.RoundingMode) -> NSDecimalNumber.CalculationError) throws -> Decimal {
        var result = Decimal(), left = a, right = b
        switch op(&result, &left, &right, .plain) {
        case .overflow:
            throw XDMError(.FOAR0002, "xs:decimal overflow")
        case .underflow:
            return 0
        case .noError, .lossOfPrecision, .divideByZero:
            return result
        @unknown default:
            return result
        }
    }

    public static func add(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        switch max(a.rank, b.rank) {
        case 0:
            guard case .integer(let x) = a, case .integer(let y) = b else {
                throw XDMError(.XPTY0004, "non-integer operand in integer arithmetic")
            }
            // No overflow guard: xs:integer is unbounded, so the sum
            // of two integers is an integer. This used to raise
            // FOAR0002 at 2^63 — an error where the spec has a value.
            return .integer(x + y)
        case 1: return .decimal(try decimalOperation(a.asDecimal, b.asDecimal, NSDecimalAdd))
        // xs:float is its OWN precision, not a narrow double. This
        // arm used to be part of `default:`, so float+float was
        // computed in double and came back as a double: fn:sum of two
        // xs:float values answered -3.4028234663852886E38 where the
        // corpus wanted -3.4028235E38. Third time in this port a
        // `default:` arm has quietly absorbed a case that needed its
        // own answer.
        case 2: return .float(a.asFloat + b.asFloat)
        default: return .double(a.asDouble + b.asDouble)
        }
    }

    public static func subtract(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        switch max(a.rank, b.rank) {
        case 0:
            guard case .integer(let x) = a, case .integer(let y) = b else {
                throw XDMError(.XPTY0004, "non-integer operand in integer arithmetic")
            }
            return .integer(x - y)
        case 1: return .decimal(try decimalOperation(a.asDecimal, b.asDecimal, NSDecimalSubtract))
        case 2: return .float(a.asFloat - b.asFloat)
        default: return .double(a.asDouble - b.asDouble)
        }
    }

    public static func multiply(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        switch max(a.rank, b.rank) {
        case 0:
            guard case .integer(let x) = a, case .integer(let y) = b else {
                throw XDMError(.XPTY0004, "non-integer operand in integer arithmetic")
            }
            return .integer(x * y)
        case 1: return .decimal(try decimalOperation(a.asDecimal, b.asDecimal, NSDecimalMultiply))
        case 2: return .float(a.asFloat * b.asFloat)
        default: return .double(a.asDouble * b.asDouble)
        }
    }

    /// `div`. Note the F&O rule the July port explicitly skipped:
    /// integer div integer yields **xs:decimal**, not xs:double.
    public static func divide(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        // Only EXACT zero divisors raise. Float/double division by
        // zero yields ±INF or NaN per IEEE, which is a value, not an
        // error — the same distinction the CL engine draws in
        // `exact-zero-divisor-p`.
        if b.isExact && b.isZero {
            throw XDMError(.FOAR0001, "division by zero")
        }
        switch max(a.rank, b.rank) {
        case 0, 1: return .decimal(try decimalOperation(a.asDecimal, b.asDecimal, NSDecimalDivide))
        case 2:    return .float(a.asFloat / b.asFloat)
        default:   return .double(a.asDouble / b.asDouble)
        }
    }

    public static func integerDivide(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        if b.isZero {
            throw XDMError(.FOAR0001, "integer division by zero")
        }
        if case .integer(let x) = a, case .integer(let y) = b {
            // Int64.min idiv -1 overflows a machine word and is an
            // ordinary integer here, so the special case goes too.
            return .integer(x / y)
        }
        let quotient = a.asDouble / b.asDouble
        guard quotient.isFinite else {
            throw XDMError(.FOAR0002, "idiv of a non-finite operand")
        }
        // The RESULT range check is gone with the bound it enforced;
        // what remains is that a non-finite double has no integer.
        return .integer(BigInt(decimal: String(format: "%.0f", quotient.rounded(.towardZero)))
                        ?? BigInt(0))
    }

    public static func modulo(_ a: XSDNumber, _ b: XSDNumber) throws -> XSDNumber {
        if b.isExact && b.isZero {
            throw XDMError(.FOAR0001, "modulus by zero")
        }
        switch max(a.rank, b.rank) {
        case 0:
            guard case .integer(let x) = a, case .integer(let y) = b else {
                throw XDMError(.XPTY0004, "non-integer operand in integer arithmetic")
            }
            return .integer(x % y)
        case 1:
            // Decimal has no remainder operator; go through the
            // truncated quotient, which is what op:numeric-mod means.
            // TOWARD ZERO: NSDecimalRound's .down floors a negative
            // quotient, which made -999999999999999999 mod
            // 617375191608514839 the floored 234750383217029679
            // (op-numeric-moddec2args-1; plan-0026 S4).
            let q = (a.asDecimal / b.asDecimal)
            var truncated = Decimal()
            var qq = q
            NSDecimalRound(&truncated, &qq, 0, q < 0 ? .up : .down)
            return .decimal(a.asDecimal - (truncated * b.asDecimal))
        case 2:
            return .float(a.asFloat.truncatingRemainder(dividingBy: b.asFloat))
        default:
            return .double(a.asDouble.truncatingRemainder(dividingBy: b.asDouble))
        }
    }

    public static func negate(_ a: XSDNumber) throws -> XSDNumber {
        switch a {
        case .integer(let i):
            // -Int64.min was the last overflow in this file; a bignum
            // simply has the negation.
            return .integer(-i)
        case .decimal(let d): return .decimal(-d)
        case .double(let d): return .double(-d)
        case .float(let f): return .float(-f)
        }
    }

    // MARK: - Ordering

    /// Numeric comparison after promotion. Returns nil when either
    /// operand is NaN — which is not "unordered false", it is the
    /// caller's job to decide what NaN means for its operator.
    public static func compare(_ a: XSDNumber, _ b: XSDNumber) -> ComparisonResult? {
        if a.isNaN || b.isNaN { return nil }
        switch max(a.rank, b.rank) {
        case 0, 1:
            let (x, y) = (a.asDecimal, b.asDecimal)
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case 2:
            // A float against a decimal or integer is promoted to FLOAT
            // (XPath 3.1 §B.1), not to double: xs:float(3.1) eq 3.1 is
            // true, since the decimal 3.1 promotes to the same float.
            // Compared as doubles, 3.1f (3.0999999046…) was not 3.1
            // (plan-0019 S2, K-SeqExprCast-81).
            let (x, y) = (Float(a.asDouble), Float(b.asDouble))
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        default:
            let (x, y) = (a.asDouble, b.asDouble)
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        }
    }
}

// MARK: - Exact values (plan-0019 S2)

extension XSDNumber {
    /// A decimal literal's value, or FOAR0002 when its significant digits
    /// (first non-zero to last non-zero) are more than Foundation's
    /// Decimal holds (38): it rounded such a literal in silence. XPath
    /// 3.1 §3.1.1 lets a processor refuse a numeric literal past its
    /// limits with FOAR0002, which QT3 numberformat63 accepts for its
    /// 49-digit literal (plan-0026 S5: the limit kept, and made loud).
    public static func decimalLiteral(_ text: String) throws -> Decimal {
        let digits = text.filter(\.isNumber)
        let significant = digits.drop { $0 == "0" }.reversed().drop { $0 == "0" }.count
        guard significant <= 38, let value = Decimal(string: text) else {
            throw XDMError(.FOAR0002, "the decimal literal \(text) has \(significant) significant digits; "
                           + "this implementation's xs:decimal holds 38")
        }
        return value
    }

    /// The EXACT decimal expansion of a finite double, as plain digits.
    /// Every double is m × 2^e, and 2^-k = 5^k / 10^k, so the expansion
    /// always terminates: k fractional digits at most. 0.1e0 is
    /// 0.1000000000000000055511151231257827021181583404541015625.
    public static func exactDecimalString(_ d: Double) -> String {
        precondition(d.isFinite)
        if d == 0 { return "0" }
        let negative = d < 0
        let magnitude = d.magnitude
        var significand = BigInt(UInt64(magnitude.significandBitPattern)
                                 | (magnitude.isNormal ? UInt64(1) << 52 : 0))
        var exponent = Int(magnitude.isNormal ? magnitude.exponent : Double.leastNormalMagnitude.exponent) - 52
        let two = BigInt(2), five = BigInt(5)
        var digits: String
        if exponent >= 0 {
            for _ in 0..<exponent { significand = significand * two }
            digits = significand.description
        } else {
            // m × 2^-k = m × 5^k / 10^k
            for _ in 0..<(-exponent) { significand = significand * five }
            var text = significand.description
            let scale = -exponent
            if text.count <= scale { text = String(repeating: "0", count: scale - text.count + 1) + text }
            let point = text.index(text.endIndex, offsetBy: -scale)
            var fraction = String(text[point...])
            while fraction.hasSuffix("0") { fraction.removeLast() }
            digits = String(text[..<point]) + (fraction.isEmpty ? "" : "." + fraction)
            exponent = 0
        }
        return (negative ? "-" : "") + digits
    }

    /// A decimal numeral (sign, digits, at most one point) in one
    /// spelling: no leading or trailing zeros, no "-0".
    static func normalizedNumeral(_ text: String) -> String {
        var body = Substring(text)
        let negative = body.first == "-"
        if negative || body.first == "+" { body = body.dropFirst() }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        var whole = String(parts[0].drop(while: { $0 == "0" }))
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        while fraction.hasSuffix("0") { fraction.removeLast() }
        if whole.isEmpty { whole = "0" }
        let value = fraction.isEmpty ? whole : whole + "." + fraction
        return negative && value != "0" ? "-" + value : value
    }

    /// op:same-key for two numbers (F&O 3.1 §17.1.1): equal as
    /// mathematical values, so the relation is transitive — NOT `eq`,
    /// which promotes (a decimal compared with a float becomes a float),
    /// and under which 1.0e0, 1.00000000001e0 and
    /// 1.0000000000100000000001 could not be three keys (QT3
    /// map-put-023). NaN is the same key as NaN.
    public static func sameKey(_ x: XSDNumber, _ y: XSDNumber) -> Bool {
        if x.isNaN || y.isNaN { return x.isNaN && y.isNaN }
        switch (x.isExact, y.isExact) {
        case (true, true):
            return compare(x, y) == .orderedSame
        case (false, false):
            return x.asDouble == y.asDouble
        default:
            let (exact, inexact) = x.isExact ? (x, y) : (y, x)
            let d = inexact.asDouble
            guard d.isFinite, exact.asDouble == d else { return false }
            let exactText: String
            if case .integer(let i) = exact { exactText = i.description } else { exactText = "\(exact.asDecimal)" }
            return normalizedNumeral(exactText) == normalizedNumeral(exactDecimalString(d))
        }
    }
}
