/// An atomic value — the leaves of the data model.
///
/// Small on purpose. The full XSD type lattice is one of the surfaces
/// destined to be GENERATED from the CL engine's type spine
/// (`/ATOMIC-TYPES`) rather than hand-transcribed; this enum carries
/// only what the kernel itself must pattern-match on.
public indirect enum AtomicValue: Hashable, Sendable {
    case string(String)
    case boolean(Bool)
    case number(XSDNumber)
    case anyURI(String)
    case qName(QName)

    /// The type of unvalidated content. Kept as its own case rather
    /// than as a `string` with a flag: the CL engine's promotion bugs
    /// (gap 46f) all lived at the point where untypedAtomic was
    /// mistaken for a string, and a distinct case makes the exhaustive
    /// `switch` refuse to compile until each site says what it means.
    case untypedAtomic(String)

    // The date/time family. Added as distinct cases rather than as a
    // string with a type tag, so every exhaustive switch in the
    // package has to say what it means for them — which is how the
    // compiler turns "we added a type" into a checklist instead of a
    // silent fallthrough. (The July port's assessment called this out
    // as the clearest Swift win over CL's CASE, and adding these
    // proved it: the build named every site.)
    case dateTime(XSDDateTime)
    case date(XSDDate)
    case time(XSDTime)
    case gregorian(XSDGregorian)
    case duration(XSDDuration)

    /// A value whose type is DERIVED from one of the cases above —
    /// `xs:byte`, `xs:token`, `xs:positiveInteger`.
    ///
    /// The data model says every atomic value carries a type
    /// annotation, and without one `xs:byte(0)` is indistinguishable
    /// from `xs:integer(0)`: both answer "integer" when asked their
    /// type, so `instance of xs:byte` is false. That was 46 corpus
    /// failures, and no amount of matcher logic could fix it, because
    /// the information had already been thrown away at construction.
    ///
    /// Modelled as ONE annotated case rather than as a field on every
    /// case, so the value space stays exactly as it was and only two
    /// kinds of code have to care:
    ///
    ///   - VALUE-space operations (arithmetic, comparison, EBV,
    ///     lexical form) call `.primitive` and see straight through
    ///     the annotation, because an xs:byte behaves as its integer
    ///     everywhere except in its type.
    ///   - TYPE-space operations (`instance of`, `castable`) read
    ///     `.xsdTypeName`, which reports the annotation.
    ///
    /// The CL engine reaches the same shape with its `typed-value`
    /// struct, which prints as `#<xs:BYTE 0>`.
    case derived(AtomicValue, type: String)
}

extension AtomicValue {
    /// The underlying value with any derived-type annotation removed.
    /// Nested annotations collapse — a value is its primitive once,
    /// not once per level of derivation.
    public var primitive: AtomicValue {
        if case .derived(let base, _) = self { return base.primitive }
        return self
    }

    /// The annotation, when the value carries one.
    public var derivedTypeName: String? {
        if case .derived(_, let name) = self { return name }
        return nil
    }
}
