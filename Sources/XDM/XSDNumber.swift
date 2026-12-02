import Foundation

/// The numeric tower, at platform limits.
///
/// Per the 2026-08-10 decision: architect so precision can be raised
/// later, but stick to compiler/platform limits now. Every consumer
/// goes through this enum and through `NumericLimits`, so widening
/// later is an added case plus a changed constant — not a rewrite of
/// the call sites.
///
/// The CL engine has the seam already (`/XNUM` + `/TYPED-MATH` isolate
/// numerics behind typed operations); this is the same seam expressed
/// in a language that cannot offer exact rationals for free.
public enum XSDNumber: Hashable, Sendable {
    /// xs:integer is UNBOUNDED in XSD — "the standard mathematical
    /// concept of the integer numbers". Carrying it as Int64 made
    /// every operation raise FOAR0002 at 2^63, where the spec says
    /// the answer is a number. See BigInt: small values still travel
    /// in a machine word, so exactness costs nothing here.
    case integer(BigInt)
    case decimal(Decimal)
    case double(Double)
    case float(Float)
}

extension XSDNumber {
    /// True for the IEEE NaNs only. Exact types cannot be NaN.
    public var isNaN: Bool {
        switch self {
        case .double(let d): return d.isNaN
        case .float(let f): return f.isNaN
        case .integer, .decimal: return false
        }
    }

    public var isZero: Bool {
        switch self {
        case .integer(let i): return i == 0
        case .decimal(let d): return d == 0
        case .double(let d): return d == 0
        case .float(let f): return f == 0
        }
    }
}

/// What this kernel currently promises about precision — declared as
/// data, so the limits are readable, testable, and diffable rather
/// than folklore.
///
/// This mirrors the CL engine's habit of turning limits into declared
/// values (gap 46c, "declared limits") instead of leaving them
/// implicit in whichever function happened to overflow first.
public enum NumericLimits {
    /// `xs:integer` is unbounded in the spec. Here it is `Int64`.
    /// Raising this means adding an arbitrary-precision case to
    /// `XSDNumber`; the substitution point is deliberately this one
    /// constant plus that one case.
    public static let integerIsArbitraryPrecision = false

    /// Bit width backing `xs:integer` while the above is false.
    public static let integerBits = 64

    /// `xs:decimal` requires at least 18 digits; the spec permits more
    /// and the CL engine carries exact rationals. Foundation's
    /// `Decimal` gives 38 significant digits, which clears the
    /// required minimum but is not the engine's exactness.
    public static let decimalIsArbitraryPrecision = false

    /// Significant decimal digits available from `Decimal`.
    public static let decimalSignificantDigits = 38
}
