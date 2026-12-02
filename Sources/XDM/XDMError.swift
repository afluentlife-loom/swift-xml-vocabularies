/// Spec error codes, and the single error type XDM operations raise.
///
/// This ports a *posture*, not code. The CL engine's gap 21–24 work
/// established error-first conversion rules: every partial operation
/// becomes a total arrow into an error codomain, and the spec code
/// travels as a **value** rather than being baked into a message
/// string. Swift lands that on `throws` plus a code-carrying error —
/// which is also the shape a Wasm/edge target wants, where errors are
/// codes rather than unwindable control flow.
public struct ErrorCode: Hashable, Sendable, CustomStringConvertible {
    /// The LOCAL part, in the spec's spelling (`XTDE0640`).
    public let value: String

    /// "Error codes are QNames" (XSLT 3.0 §8.3; F&O 3.1 §3.1.1). Every
    /// code a specification defines is in `Namespaces.errors`; one raised
    /// by fn:error may be in any namespace, and xsl:catch matches the
    /// EXPANDED name, so the namespace is part of the code's identity.
    public let namespaceURI: String

    /// Lexical only, as QName's: `err` for the specs' codes, the
    /// caller's prefix for an fn:error QName. Not part of identity.
    public let prefix: String

    /// A code in the standard error namespace — every generated constant.
    public init(_ value: String) {
        self.init(namespaceURI: Namespaces.errors, localName: value, prefix: "err")
    }

    public init(namespaceURI: String, localName: String, prefix: String) {
        self.value = localName
        self.namespaceURI = namespaceURI
        self.prefix = prefix
    }

    /// The code as an xs:QName value — what `$err:code` holds.
    public var qName: QName { QName(namespaceURI: namespaceURI, localName: value, prefix: prefix) }

    /// `err:XTDE0640` for a spec code, the caller's prefix otherwise, and
    /// `Q{uri}local` when there is no prefix to write.
    public var lexical: String {
        if !prefix.isEmpty { return "\(prefix):\(value)" }
        return namespaceURI.isEmpty ? value : "Q{\(namespaceURI)}\(value)"
    }

    public static func == (a: ErrorCode, b: ErrorCode) -> Bool {
        a.value == b.value && a.namespaceURI == b.namespaceURI
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(value)
        hasher.combine(namespaceURI)
    }

    /// The local part for a spec code (how every message and test spells
    /// it), the lexical QName for any other.
    public var description: String { namespaceURI == Namespaces.errors ? value : lexical }
}

// The code CONSTANTS are generated — see SpecCodes.generated.swift in
// this target, emitted from +spec-error-codes+ in the CL engine.
//
// They were hand-written here first, and that is exactly the shape
// worth not keeping: the same forty-odd strings maintained in two
// languages, where a divergence surfaces as conformance failures
// nobody can attribute. The codes are a SHARED code space — QT3
// asserts on them, xsl:try/catch selects on them, both engines throw
// them — so they have one source, and it is the one with the
// conformance corpus attached.
//
// Codes keep their spec spelling (FORG0001, not forg0001) against
// Swift's lowerCamelCase convention for static members: these are
// checked against W3C documents, and a case transform in between is
// a place to be wrong.

/// The error every XDM operation throws.
///
/// One type, not a hierarchy. The CL side grew a condition *family*
/// (sparql-type-error / -arity-error / -cast-error …) because CL
/// dispatches on condition class; Swift catches on pattern-match over
/// a value, so the code field does that work and a hierarchy would be
/// ceremony. Discriminating by `code` keeps one arrow into one sum.
public struct XDMError: Error, Hashable, Sendable, CustomStringConvertible {
    public let code: ErrorCode
    public let message: String
    /// The error object fn:error raised it with, its third argument (F&O
    /// 3.1 §3.1.1): what XQuery's `$err:value` binds (plan-0038 S4). Not
    /// part of the error's identity.
    public var value: ErrorValue?

    public init(_ code: ErrorCode, _ message: String = "") {
        self.code = code
        self.message = message
    }

    public static func == (a: XDMError, b: XDMError) -> Bool {
        a.code == b.code && a.message == b.message
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(code)
        hasher.combine(message)
    }

    public var description: String {
        message.isEmpty ? code.description : "\(code.description): \(message)"
    }
}

/// The value an error carries (`XDMError.value`). A class so the error
/// stays a small value; `@unchecked Sendable` because items reach nodes
/// (classes): an error carries its value from a raise to the catch that
/// reads it, within one evaluation.
public final class ErrorValue: @unchecked Sendable {
    public let items: [Item]
    public init(_ items: [Item]) { self.items = items }
}
