import Foundation
import XDM

/// The F&O 3.1 §4.8 math functions, in their own namespace.
///
/// Every one is defined by the REC as an IEEE 754 operation on 64-bit
/// binary floating point values, so each is Foundation's function of
/// that name applied to the argument promoted to xs:double — and the
/// REC's tables of special values (signed zeros, the infinities, NaN,
/// `pow`'s twenty cases) are IEEE's own, which is why they hold here
/// without a case analysis. The CL engine (`src/math/functions.lisp`)
/// reaches the same operations through its xnum layer, promoting an
/// xs:decimal argument first (the math-decimal-promotion arc,
/// 2026-09-10 — a downstream stylesheet found decimals answering
/// NaN there); the promotion happens here in `operand`.
public enum MathLibrary {

    public static let namespace = "http://www.w3.org/2005/xpath-functions/math"

    public static func call(localName: String,
                            arguments: [XDMSequence],
                            _ env: XPathEnvironment) throws -> XDMSequence {
        // `xs:double?` in, `xs:double?` out: an empty first argument is
        // an empty result for every function that takes one.
        func unary(_ f: (Double) -> Double) throws -> XDMSequence {
            guard let x = try operand(arguments[0], "math:\(localName)", position: 1) else { return [] }
            return [.atomic(.number(.double(f(x))))]
        }
        switch localName {
        case "pi":
            return [.atomic(.number(.double(Double.pi)))]
        case "exp":   return try unary(Foundation.exp)
        case "exp10": return try unary { Foundation.pow(10.0, $0) }
        case "log":   return try unary(Foundation.log)
        case "log10": return try unary(Foundation.log10)
        case "sqrt":  return try unary(Foundation.sqrt)
        case "sin":   return try unary(Foundation.sin)
        case "cos":   return try unary(Foundation.cos)
        case "tan":   return try unary(Foundation.tan)
        case "asin":  return try unary(Foundation.asin)
        case "acos":  return try unary(Foundation.acos)
        case "atan":  return try unary(Foundation.atan)
        case "pow":
            // §4.8.6: $x is xs:double?, $y is xs:numeric — required. An
            // integer $y is IEEE's pown, a fractional one its pow; for
            // a 64-bit double both are Foundation's `pow`.
            guard let x = try operand(arguments[0], "math:pow", position: 1) else { return [] }
            guard let y = try operand(arguments[1], "math:pow", position: 2) else {
                throw XDMError(.XPTY0004, "math:pow: the second argument must be a single number")
            }
            return [.atomic(.number(.double(Foundation.pow(x, y))))]
        case "atan2":
            // Both required: atan2($y, $x), the result in −π…π.
            guard let y = try operand(arguments[0], "math:atan2", position: 1),
                  let x = try operand(arguments[1], "math:atan2", position: 2) else {
                throw XDMError(.XPTY0004, "math:atan2: both arguments must be single numbers")
            }
            return [.atomic(.number(.double(Foundation.atan2(y, x))))]
        default:
            throw XDMError(.XPST0017, "math:\(localName) is not a function in this namespace")
        }
    }

    /// One `xs:double?` argument: empty is nil; a node or an
    /// untypedAtomic is cast to xs:double (FORG0001 on a bad lexical);
    /// an integer, decimal or float is promoted (XPath 3.1 §B.1); anything else
    /// — a string, a boolean, a date — is XPTY0004; and two items are
    /// XPTY0004 too.
    static func operand(_ argument: XDMSequence, _ who: String, position: Int) throws -> Double? {
        guard let atom = try argument.singletonAtomic() else { return nil }
        do {
            return try atom.asNumberForArithmetic().asDoublePublic
        } catch let error as XDMError where error.code == .XPTY0004 {
            throw XDMError(.XPTY0004,
                           "\(who): argument \(position) must be numeric; got \(atom.xsdTypeName)")
        }
    }
}
