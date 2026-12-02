/// A RELAX NG schema that is not correct: thrown by every rejection the
/// compiler makes, naming the section it enforces — §3 (full syntax), §4.x
/// (simplification), §7.x (restrictions), or `compact N` for the compact
/// syntax's own sections. The CL engine's SCHEMA-ERROR, with the same
/// sections, so the two can be compared case for case.
public struct RelaxNGSchemaError: Error, Sendable, CustomStringConvertible {
    /// The section of the RELAX NG specification (or "compact N" of the
    /// compact syntax specification) the schema violates.
    public let section: String
    public let message: String

    public init(section: String, message: String) {
        self.section = section
        self.message = message
    }

    public var description: String { "RELAX NG §\(section): \(message)" }
}

/// The one way the compiler refuses a schema.
func fail(_ section: String, _ message: String) -> RelaxNGSchemaError {
    RelaxNGSchemaError(section: section, message: message)
}

/// Why an instance is not valid: the FIRST point at which no pattern could
/// match any more (the derivative became notAllowed), the node there, and
/// the RELAX NG §6 section whose inference rule could not be applied.
public struct RelaxNGValidationError: Error, Sendable, CustomStringConvertible {
    public enum Step: String, Sendable {
        /// The element's name is not allowed here (§6.2.7).
        case startTag
        /// An attribute is not allowed, or its value does not match (§6.2.7).
        case attribute
        /// A required attribute is missing (§6.2.7).
        case missingAttribute
        /// Text that no pattern allows here, or a value or data pattern
        /// the text does not match (§6.2.8–§6.2.10).
        case text
        /// The element's content ended before its pattern was satisfied (§6.2.7).
        case endTag
        /// The document ended before the start pattern was satisfied (§6.3).
        case document
    }

    public let step: Step
    /// The RELAX NG section of the rule that failed.
    public let section: String
    /// A path to the node, `/a[1]/b[2]` for an element and `/a[1]/@x` for an attribute.
    public let location: String
    public let message: String

    public var description: String { "\(location): \(message) (RELAX NG §\(section))" }
}

/// The outcome of validating one instance.
public enum RelaxNGValidationResult: Sendable {
    case valid
    case invalid(RelaxNGValidationError)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}
