/// An expanded QName: namespace URI, local part, and the prefix it
/// was written with.
///
/// A QName is a TRIPLE, not a pair. The CL engine learned this the
/// expensive way (gap 46d): the prefix had been discarded at
/// construction, so `xs:QName('fn:local-name') cast as xs:string`
/// returned `"local-name"` — the lexical form of a QName includes its
/// prefix, even though the prefix carries no identity.
public struct QName: Sendable, CustomStringConvertible {
    public let namespaceURI: String
    public let localName: String

    /// Lexical only. NOT part of identity — see the `Equatable`
    /// conformance below, which is hand-written for this reason.
    public let prefix: String

    public init(namespaceURI: String = "", localName: String, prefix: String = "") {
        self.namespaceURI = namespaceURI
        self.localName = localName
        self.prefix = prefix
    }

    /// The lexical form this QName was written with, prefix included.
    public var lexicalForm: String {
        prefix.isEmpty ? localName : "\(prefix):\(localName)"
    }

    public var description: String { lexicalForm }
}

extension QName: Hashable {
    // Hand-written deliberately. Swift would synthesize `==` and
    // `hash(into:)` over ALL stored properties, which would include
    // `prefix` — and that synthesized conformance would be WRONG:
    // two QNames are equal when their namespace and local part match,
    // whatever prefixes they were written with.
    //
    // This is the first place where a lesson from the CL engine
    // translates into a language feature rather than a line of code.
    // In CL the identity rule lived in a hand-written equality
    // function that nothing forced you to write. In Swift the
    // *default* is a plausible-looking wrong answer that costs
    // nothing to accept, so the deviation has to be deliberate and
    // documented. Easier to get right; easier to get silently wrong.
    public static func == (lhs: QName, rhs: QName) -> Bool {
        lhs.namespaceURI == rhs.namespaceURI && lhs.localName == rhs.localName
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(namespaceURI)
        hasher.combine(localName)
    }
}
