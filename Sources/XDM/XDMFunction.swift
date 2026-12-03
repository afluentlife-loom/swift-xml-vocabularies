import Foundation

/// A function item — the fourth kind of item, and the one the data
/// model calls a *function* proper.
///
/// **What it is.** A callable value carrying its own name, arity and
/// declared signature. That is the whole of it: higher-order support
/// is not a host-language question, because Swift closures already
/// capture environments. What was missing was a VALUE KIND, not a
/// capability.
///
/// **Why the signature travels with it.** `instance of function(P) as
/// R` is a subtyping question — parameters contravariant, return
/// covariant — and it cannot be answered from a name and an arity.
/// The CL engine reaches a declared manifest at the point of the
/// question; this carries the same declaration on the value, sourced
/// from the emitted table, so partial application and inline
/// functions cannot disagree with it.
///
/// A function item is the runtime face of a COMBINER: an arrow with
/// its ends written down. Subtyping is then exactly the rule for when
/// one may stand in for another in a composition.
public struct XDMFunction {

    /// The declared type of one end of the arrow. `nil` means the end
    /// is unconstrained — `item()*` — which is what an undeclared
    /// built-in reference amounts to.
    public typealias TypeName = String

    /// Absent for an inline function, which has no name.
    public let name: QName?
    public let arity: Int

    /// The function's row in the space it came from, when it has one.
    ///
    /// nil for an inline function, and for a map or array used as a
    /// function — those are values with no row anywhere. Everything
    /// built from a NAME carries one: a named reference, a partial
    /// application, and `fn:function-lookup`.
    ///
    /// This is what fixed the `my:abs` bug. Typed function tests used
    /// to answer from `FunctionSignatures` by LOCAL NAME, so a
    /// stylesheet's `my:abs#1` borrowed `fn:abs`'s signature and
    /// claimed a numeric type it had never declared. With an id the
    /// question is asked of the right row, and an undeclared function
    /// answers `function(item()*) as item()*` — which is what it is.
    public let id: FunctionID?

    /// The body. Every function item is ultimately this: arguments in,
    /// sequence out, with whatever it closed over already captured.
    ///
    /// NOT `@Sendable`, deliberately, and this was `@Sendable` until
    /// 2026-08-16. What a function item closes over is an evaluation:
    /// `let $f := function($x) { $x/name }` captures the environment,
    /// and a partial application captures already-bound arguments —
    /// both of which reach NODES, which are classes. So the annotation
    /// claimed something the values could not honour, and every
    /// construction site was warned about the capture rather than the
    /// claim. A function item is per-evaluation state and does not
    /// cross threads; when nodes become `Sendable` (the struct-handle
    /// work) this can come back and MEAN something.
    public let apply: ([XDMSequence]) throws -> XDMSequence

    /// The signature an INLINE function declares (`function($m as
    /// map(*)) as xs:integer`), which has no row to look up: opaque here,
    /// since the types are the XPath module's (a `FunctionSignature`
    /// there). Nil for a function with a row or with no declared types
    /// (plan-0019 S4: `instance of function(...)` was answered by arity).
    public let declaredSignature: Any?

    public init(id: FunctionID? = nil,
                name: QName?,
                arity: Int,
                declaredSignature: Any? = nil,
                apply: @escaping ([XDMSequence]) throws -> XDMSequence) {
        self.id = id
        self.name = name
        self.arity = arity
        self.declaredSignature = declaredSignature
        self.apply = apply
    }

    /// XPath 3.1 §3.2.2: invoking with the wrong number of arguments is XPTY0004,
    /// not an arity-resolution failure — the function is already
    /// chosen, so there is no other candidate to look for.
    public func invoke(_ arguments: [XDMSequence]) throws -> XDMSequence {
        guard arguments.count == arity else {
            throw XDMError(.XPTY0004,
                           "\(describedName) expects \(arity) argument(s), "
                           + "got \(arguments.count)")
        }
        return try apply(arguments)
    }

    /// `localName#arity` — the key the emitted signature table uses,
    /// and the same spelling a named reference is written in.
    /// Anonymous functions have none, and so have no declared
    /// signature to look up.
    public var signatureKey: String {
        name.map { "\($0.localName)#\(arity)" } ?? ""
    }

    public var describedName: String {
        name.map { "\($0.localName)#\(arity)" } ?? "anonymous#\(arity)"
    }
}

extension XDMFunction: CustomStringConvertible {
    public var description: String { describedName }
}
