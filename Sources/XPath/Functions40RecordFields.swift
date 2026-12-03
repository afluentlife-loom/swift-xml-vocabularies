import Foundation
import XDM

/// plan-0117 (cl plan-0112): a built-in record's function field items
/// convert their own arguments to the field's declared parameter types. A
/// dynamic call converts "each argument value … to the corresponding
/// parameter type in FI's signature by applying the coercion rules" (XPath
/// 4.0 spec:xpath-40#id-eval-dynamic-function-call “Evaluating Dynamic Function Calls”), and an item whose body is Swift is called by
/// XDMFunction.invoke, which checks the arity alone; so the items the port
/// builds for a record do it themselves, by the one conversion every
/// declared type here goes through (Coercion.convert), before the body runs.
/// Until plan-0117 each body checked by hand, and refused what the rules
/// cast, relabel or atomize: parse-csv('a,b')?get(xs:untypedAtomic('1'), 2)
/// was XPTY0004 where "b" is due, get(1, xs:untypedAtomic('2')) FOCV0004,
/// and a node as a compiled regex's $s or $r XPTY0004 (plan-0117 S1, 14
/// cells).
extension Functions40 {
    /// The function fields of the built-in records this port builds, each
    /// as F&O 4.0 declares it (spec:fn-40#random-number-generator-record “Record fn:random-number-generator-record” random-number-generator-record, spec:fn-40#compiled-regex-record “Record fn:compiled-regex-record”
    /// compiled-regex-record, spec:fn-40#parsed-csv-structure-record “Record fn:parsed-csv-structure-record” parsed-csv-structure-record; the draft
    /// of 28 October 2026, plan-0117/s1-census.txt; take since plan-0122
    /// S3, the 4.0 generator's; schema-type-record's two fields with a
    /// parameter since plan-0136, spec:fn-40#schema-type-record “Record fn:schema-type-record”, fn:schema-type and
    /// fn:atomic-type-annotation implemented). Not here: the caller's sort
    /// keys, and a loaded module's functions, whose items convert by their
    /// declared signature (FunctionLibrary.invoke).
    static let recordFields: [String: [String: String]] = [
        "random-number-generator-record": [
            "next": "fn() as random-number-generator-record",
            "permute": "fn($s as item()*) as item()*",
            "take": "fn($count as xs:nonNegativeInteger) as xs:double*",
        ],
        "compiled-regex-record": [
            "matches": "fn($s as xs:string) as xs:boolean",
            "tokenize": "fn($s as xs:string) as xs:string*",
            "replace": "fn($s as xs:string, $r as (xs:string | fn($m as xs:untypedAtomic, $g as map((xs:integer | xs:string), xs:untypedAtomic)) as item()?)?) as xs:string",
            "analyze-string": "fn($s as xs:string) as element(fn:analyze-string-result)",
            "matching-segments": "fn($s as xs:string) as fn:matching-segment-record*",
        ],
        "parsed-csv-structure-record": [
            "get": "fn($r as xs:integer, $c as (xs:integer | xs:string)) as xs:string",
        ],
        "schema-type-record": [
            "matches": "fn($v as xs:anyAtomicType) as xs:boolean",
            "constructor": "fn($v as xs:anyAtomicType?) as xs:anyAtomicType*",
        ],
    ]

    /// One declared parameter of a field: its type, and the door when the
    /// type holds a function test (replace's $r).
    struct RecordFieldParameter {
        let type: SequenceType
        let door: FunctionParameter?
    }

    /// Every field's parameters, read once from recordFields' text: the
    /// text between the outer `fn(' and its `)', split at the commas outside
    /// parentheses, each `$name as' dropped, read by declaredType (a map
    /// keyed by a choice read as keyed by xs:anyAtomicType, as
    /// functionParameter reads it).
    static let recordFieldParameters: [String: [String: [RecordFieldParameter]]] =
        recordFields.mapValues { fields in
            fields.mapValues { text in
                parameterTexts(text).enumerated().map { position, p in
                    guard let type = declaredType(choiceKeyWidened(p)) else {
                        preconditionFailure("plan-0117: a record field's parameter type is not read: \(p)")
                    }
                    return RecordFieldParameter(type: type, door: functionParameter(position, p))
                }
            }
        }

    /// The parameter types of a function type's text `fn(…) as R', each
    /// without its `$name as'.
    static func parameterTexts(_ text: String) -> [String] {
        guard text.hasPrefix("fn(") else { return [] }
        var depth = 0, current = "", out: [String] = []
        for c in text.dropFirst(3) {
            if c == "(" { depth += 1 }
            if c == ")" {
                if depth == 0 { break }
                depth -= 1
            }
            if c == ",", depth == 0 { out.append(current); current = ""; continue }
            current.append(c)
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { out.append(current) }
        return out.map { p in
            p.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^\$[A-Za-z_][A-Za-z0-9_.-]*\s+as\s+"#, with: "", options: .regularExpression)
        }
    }

    /// ARGUMENTS, a call's arguments to FIELD of the built-in record RECORD,
    /// each converted to the parameter type the field declares: by the
    /// coercion rules (Coercion.convert, in SPACE, the 4.0 space the record
    /// was built in), and a function item, map or array at a parameter whose
    /// type holds a function test held to the door (refuse) and passed as it
    /// is, as the port's 4.0 rows hold a callback (Functions40.call calls it).
    /// The item is anonymous, so the error names the field.
    static func recordFieldArguments(_ record: String, _ field: String, _ arguments: [XDMSequence],
                                     in space: FunctionSpace) throws -> [XDMSequence] {
        guard let parameters = recordFieldParameters[record]?[field] else {
            preconditionFailure("plan-0117: \(record)'s \(field) is not in recordFields")
        }
        let name = QName(namespaceURI: fnNamespace, localName: "\(record)?\(field)")
        return try zip(arguments, parameters).enumerated().map { index, pair in
            let (value, parameter) = pair
            if let door = parameter.door, value.contains(where: { if case .atomic = $0 { return false }
                                                                 if case .node = $0 { return false }
                                                                 return true }) {
                for item in value { try refuse(item, door, space) }
                return value
            }
            return try Coercion.convert(value, to: parameter.type, function: name, position: index + 1, in: space)
        }
    }

    /// A map keyed by a choice, `map((xs:integer | xs:string), …)', which
    /// SequenceType has no case for, read as keyed by xs:anyAtomicType.
    static func choiceKeyWidened(_ text: String) -> String {
        text.replacingOccurrences(of: #"map\(\([^()]*\)\s*,"#, with: "map(xs:anyAtomicType,", options: .regularExpression)
    }
}
