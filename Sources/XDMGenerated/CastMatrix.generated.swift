// Casting matrix — which xs: types may cast to which.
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

/// A cast family: the equivalence class the casting rules
/// actually dispatch on, rather than the type itself.
public enum CastFamily: String, Sendable, Hashable, CaseIterable {
    case anyUri = "any-uri"
    case base64Binary = "base64-binary"
    case boolean = "boolean"
    case date = "date"
    case dateTime = "date-time"
    case dtDuration = "dt-duration"
    case duration = "duration"
    case gDay = "g-day"
    case gMonth = "g-month"
    case gMonthDay = "g-month-day"
    case gYear = "g-year"
    case gYearMonth = "g-year-month"
    case hexBinary = "hex-binary"
    case nameF = "name-f"
    case numeric = "numeric"
    case other = "other"
    case qname = "qname"
    case string = "string"
    case stringF = "string-f"
    case time = "time"
    case ymDuration = "ym-duration"
}

public enum CastMatrix {

    /// Target families reachable from each source family.
    public static let allowed: [CastFamily: Set<CastFamily>] = [
        .anyUri: [.anyUri, .nameF, .stringF],
        .base64Binary: [.base64Binary, .hexBinary, .nameF, .stringF],
        .boolean: [.boolean, .nameF, .numeric, .stringF],
        .date: [.date, .dateTime, .gDay, .gMonth, .gMonthDay, .gYear, .gYearMonth, .nameF, .stringF],
        .dateTime: [.date, .dateTime, .gDay, .gMonth, .gMonthDay, .gYear, .gYearMonth, .nameF, .stringF, .time],
        .duration: [.dtDuration, .duration, .nameF, .stringF, .ymDuration],
        .gDay: [.gDay, .nameF, .stringF],
        .gMonth: [.gMonth, .nameF, .stringF],
        .gMonthDay: [.gMonthDay, .nameF, .stringF],
        .gYear: [.gYear, .nameF, .stringF],
        .gYearMonth: [.gYearMonth, .nameF, .stringF],
        .hexBinary: [.base64Binary, .hexBinary, .nameF, .stringF],
        .numeric: [.boolean, .nameF, .numeric, .stringF],
        .other: [.anyUri, .base64Binary, .boolean, .date, .dateTime, .dtDuration, .duration, .gDay, .gMonth, .gMonthDay, .gYear, .gYearMonth, .hexBinary, .nameF, .numeric, .other, .qname, .string, .stringF, .time, .ymDuration],
        .qname: [.nameF, .qname, .stringF],
        .string: [.anyUri, .base64Binary, .boolean, .date, .dateTime, .dtDuration, .duration, .gDay, .gMonth, .gMonthDay, .gYear, .gYearMonth, .hexBinary, .nameF, .numeric, .other, .qname, .string, .stringF, .time, .ymDuration],
        .time: [.nameF, .stringF, .time],
    ]

    public static func isAllowed(from source: CastFamily,
                                 to target: CastFamily) -> Bool {
        allowed[source]?.contains(target) ?? false
    }

    /// xs: local name -> the family it casts as.
    public static let familyByTypeName: [String: CastFamily] = [
        "ENTITY": .nameF,
        "ID": .nameF,
        "IDREF": .nameF,
        "NCName": .nameF,
        "NMTOKEN": .nameF,
        "Name": .nameF,
        "QName": .qname,
        "anyURI": .anyUri,
        "base64Binary": .base64Binary,
        "boolean": .boolean,
        "byte": .numeric,
        "date": .date,
        "dateTime": .dateTime,
        "dateTimeStamp": .dateTime,
        "dayTimeDuration": .dtDuration,
        "decimal": .numeric,
        "double": .numeric,
        "duration": .duration,
        "float": .numeric,
        "gDay": .gDay,
        "gMonth": .gMonth,
        "gMonthDay": .gMonthDay,
        "gYear": .gYear,
        "gYearMonth": .gYearMonth,
        "hexBinary": .hexBinary,
        "int": .numeric,
        "integer": .numeric,
        "language": .nameF,
        "long": .numeric,
        "negativeInteger": .numeric,
        "nonNegativeInteger": .numeric,
        "nonPositiveInteger": .numeric,
        "normalizedString": .nameF,
        "positiveInteger": .numeric,
        "short": .numeric,
        "string": .stringF,
        "time": .time,
        "token": .nameF,
        "unsignedByte": .numeric,
        "unsignedInt": .numeric,
        "unsignedLong": .numeric,
        "unsignedShort": .numeric,
        "untypedAtomic": .stringF,
        "yearMonthDuration": .ymDuration,
    ]

    /// xs: local name -> whitespace facet applied before
    /// the lexical form is examined.
    public static let whitespaceFacet: [String: WhitespaceFacet] = [
        "normalizedString": .replace,
        "string": .preserve,
        "untypedAtomic": .preserve,
    ]
}

/// XSD whitespace facet (xs:whiteSpace).
public enum WhitespaceFacet: String, Sendable, Hashable, CaseIterable {
    case preserve = "preserve"
    case replace = "replace"
}
