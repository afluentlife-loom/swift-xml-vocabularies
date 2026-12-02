// XSD atomic type spine — name, base type, primitive.
//
// GENERATED — DO NOT EDIT.
//
// Emitted from cl-xml-vocabularies by tools/emit-swift.lisp
//   engine revision : 6552562a
//   emitter version : 5
//
// Both commands are run FROM THE PROJECT ROOT — the
// load is a relative pathname.
// Regenerate:  sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:emit-all)'
// Verify:      sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:check-drift)'

public enum AtomicTypes {

    /// Each type's immediate base type. Absent for
    /// xs:anyAtomicType, which is the root.
    public static let baseType: [String: String] = [
        "ENTITY": "NCName",
        "ID": "NCName",
        "IDREF": "NCName",
        "NCName": "Name",
        "NMTOKEN": "token",
        "NOTATION": "anyAtomicType",
        "Name": "token",
        "QName": "anyAtomicType",
        "anyURI": "anyAtomicType",
        "base64Binary": "anyAtomicType",
        "boolean": "anyAtomicType",
        "byte": "short",
        "date": "anyAtomicType",
        "dateTime": "anyAtomicType",
        "dateTimeStamp": "dateTime",
        "dayTimeDuration": "duration",
        "decimal": "anyAtomicType",
        "double": "anyAtomicType",
        "duration": "anyAtomicType",
        "float": "anyAtomicType",
        "gDay": "anyAtomicType",
        "gMonth": "anyAtomicType",
        "gMonthDay": "anyAtomicType",
        "gYear": "anyAtomicType",
        "gYearMonth": "anyAtomicType",
        "hexBinary": "anyAtomicType",
        "int": "long",
        "integer": "decimal",
        "language": "token",
        "long": "integer",
        "negativeInteger": "nonPositiveInteger",
        "nonNegativeInteger": "integer",
        "nonPositiveInteger": "integer",
        "normalizedString": "string",
        "positiveInteger": "nonNegativeInteger",
        "short": "int",
        "string": "anyAtomicType",
        "time": "anyAtomicType",
        "token": "normalizedString",
        "unsignedByte": "unsignedShort",
        "unsignedInt": "unsignedLong",
        "unsignedLong": "nonNegativeInteger",
        "unsignedShort": "unsignedInt",
        "untypedAtomic": "anyAtomicType",
        "yearMonthDuration": "duration",
    ]

    /// The primitive type each type reduces to.
    public static let primitiveType: [String: String] = [
        "ENTITY": "string",
        "ID": "string",
        "IDREF": "string",
        "NCName": "string",
        "NMTOKEN": "string",
        "NOTATION": "NOTATION",
        "Name": "string",
        "QName": "QName",
        "anyURI": "anyURI",
        "base64Binary": "base64Binary",
        "boolean": "boolean",
        "byte": "decimal",
        "date": "date",
        "dateTime": "dateTime",
        "dateTimeStamp": "dateTime",
        "dayTimeDuration": "duration",
        "decimal": "decimal",
        "double": "double",
        "duration": "duration",
        "float": "float",
        "gDay": "gDay",
        "gMonth": "gMonth",
        "gMonthDay": "gMonthDay",
        "gYear": "gYear",
        "gYearMonth": "gYearMonth",
        "hexBinary": "hexBinary",
        "int": "decimal",
        "integer": "decimal",
        "language": "string",
        "long": "decimal",
        "negativeInteger": "decimal",
        "nonNegativeInteger": "decimal",
        "nonPositiveInteger": "decimal",
        "normalizedString": "string",
        "positiveInteger": "decimal",
        "short": "decimal",
        "string": "string",
        "time": "time",
        "token": "string",
        "unsignedByte": "decimal",
        "unsignedInt": "decimal",
        "unsignedLong": "decimal",
        "unsignedShort": "decimal",
        "untypedAtomic": "untypedAtomic",
        "yearMonthDuration": "duration",
    ]

    /// Every declared type name.
    public static let all: Set<String> = ["ENTITY", "ID", "IDREF", "NCName", "NMTOKEN", "NOTATION", "Name", "QName", "anyAtomicType", "anyURI", "base64Binary", "boolean", "byte", "date", "dateTime", "dateTimeStamp", "dayTimeDuration", "decimal", "double", "duration", "float", "gDay", "gMonth", "gMonthDay", "gYear", "gYearMonth", "hexBinary", "int", "integer", "language", "long", "negativeInteger", "nonNegativeInteger", "nonPositiveInteger", "normalizedString", "positiveInteger", "short", "string", "time", "token", "unsignedByte", "unsignedInt", "unsignedLong", "unsignedShort", "untypedAtomic", "yearMonthDuration"]

    /// Is NAME the same as, or derived from, ANCESTOR?
    ///
    /// Walks the emitted base-type chain, so the answer comes
    /// from the engine's hierarchy rather than a second copy
    /// of it written from memory.
    public static func isSubtype(_ name: String, of ancestor: String) -> Bool {
        if name == ancestor { return true }
        var current = name
        while let base = baseType[current] {
            if base == ancestor { return true }
            current = base
        }
        return false
    }
}
