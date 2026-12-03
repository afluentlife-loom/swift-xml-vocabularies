import Foundation
import XDM

/// plan-0130 (plan-0122 Q3): F&O 4.0's built-in labeled record types, "always
/// available in the static context" of an XPath 4.0 expression
/// (spec:xpath-40#static_context “Static Context”, spec:xpath-40#id-labeled-record-types “Labeled Record Types”): "Some labeled record types used to define
/// the parameters or results of built-in functions use names in the fn
/// namespace … These built-in record types are defined in [Functions and
/// Operators 4.0] section C". Each field as the draft of 28 October 2026
/// declares it (export-90033b82's specs/functions-and-operators-40.xml, read
/// by docs/investigations/plan-0130/records.py; the CL engine's
/// *DERIVED-FN-RECORDS-40* holds the same 16 and the same fields), in its
/// table's order. A record a field names, `fn:matching-segment-record*',
/// `fn() as random-number-generator-record' (Appendix C: `These definitions
/// are all in the standard function namespace'), is the labeled record type
/// by name, which is what lets random-number-generator-record's `next' refer
/// to its own type.
public enum BuiltInRecords {
    static let fields: [(name: String, fields: [(name: String, type: String)])] = [
        ("array-sort-key-record", [
            ("key", "(fn($member as item()*) as xs:anyAtomicType*)?"),
            ("collation", "xs:string?"),
            ("order", "enum('ascending', 'descending')?")]),
        ("attribute-conversion-plan-record", [
            ("type", "enum('integer', 'decimal', 'double', 'boolean', 'string', 'skip')?")]),
        ("captured-group-record", [
            ("value", "xs:string"), ("position", "xs:integer"), ("nr", "xs:integer"), ("name", "xs:string?")]),
        ("compiled-regex-record", [
            ("pattern", "xs:string"),
            ("flags", "xs:string"),
            ("matches", "fn($s as xs:string) as xs:boolean"),
            ("tokenize", "fn($s as xs:string) as xs:string*"),
            ("replace", "fn($s as xs:string, $r as (xs:string | fn($m as xs:untypedAtomic, $g as map((xs:integer | xs:string), xs:untypedAtomic)) as item()?)?) as xs:string"),
            ("analyze-string", "fn($s as xs:string) as element(fn:analyze-string-result)"),
            ("matching-segments", "fn($s as xs:string) as fn:matching-segment-record*")]),
        ("dateTime-record", [
            ("year", "xs:integer?"), ("month", "xs:integer?"), ("day", "xs:integer?"), ("hours", "xs:integer?"),
            ("minutes", "xs:integer?"), ("seconds", "xs:decimal?"), ("timezone", "xs:dayTimeDuration?")]),
        ("division-record", [
            ("quotient", "xs:decimal"), ("remainder", "xs:decimal")]),
        ("element-conversion-plan-record", [
            ("layout", "enum('empty', 'empty-plus', 'simple', 'simple-plus', 'list', 'list-plus', 'record', 'sequence', 'mixed', 'xml', 'error', 'deep-skip')"),
            ("child", "xs:string?"),
            ("type", "enum('integer', 'decimal', 'double', 'boolean', 'string')?")]),
        ("load-xquery-module-record", [
            ("variables", "map(xs:QName, item()*)"),
            ("functions", "map(xs:QName, map(xs:integer, fn(*)))")]),
        ("location-record", [
            ("system-id", "xs:anyURI?"), ("public-id", "xs:string?"), ("line-number", "xs:integer?"),
            ("column-number", "xs:integer?")]),
        ("matching-segment-record", [
            ("substring", "xs:string"), ("position", "xs:integer"),
            ("groups", "map((xs:integer | xs:string), fn:captured-group-record)")]),
        ("parsed-csv-structure-record", [
            ("columns", "xs:string*"),
            ("column-index", "map(xs:string,xs:integer)?"),
            ("rows", "array(xs:string)*"),
            ("get", "fn($r as xs:integer, $c as (xs:integer | xs:string)) as xs:string")]),
        ("random-number-generator-record", [
            ("number", "xs:double"),
            ("next", "fn() as random-number-generator-record"),
            ("permute", "fn($s as item()*) as item()*"),
            ("take", "fn($count as xs:nonNegativeInteger) as xs:double*")]),
        ("schema-type-record", [
            ("name", "xs:QName?"),
            ("is-simple", "xs:boolean"),
            ("base-type", "fn() as schema-type-record?"),
            ("primitive-type", "(fn() as schema-type-record)?"),
            ("variety", "enum(\"atomic\", \"list\", \"union\", \"empty\", \"simple\", \"element-only\", \"mixed\")?"),
            ("members", "(fn() as schema-type-record*)?"),
            ("simple-content-type", "(fn() as schema-type-record)?"),
            ("matches", "(fn($v as xs:anyAtomicType) as xs:boolean)?"),
            ("constructor", "(fn($v as xs:anyAtomicType?) as xs:anyAtomicType*)?")]),
        ("sort-key-record", [
            ("key", "(fn($item as item()) as xs:anyAtomicType*)?"),
            ("collation", "xs:string?"),
            ("order", "enum('ascending', 'descending')?")]),
        ("uri-structure-record", [
            ("uri", "xs:string?"), ("scheme", "xs:string?"), ("absolute", "xs:boolean?"),
            ("hierarchical", "xs:boolean?"), ("authority", "xs:string?"), ("userinfo", "xs:string?"),
            ("host", "xs:string?"), ("port", "xs:integer?"), ("path", "xs:string?"), ("query", "xs:string?"),
            ("fragment", "xs:string?"), ("path-segments", "xs:string*"),
            ("query-parameters", "map(xs:string, xs:string*)?"), ("filepath", "xs:string?")]),
        ("validation-result-record", [
            ("is-valid", "xs:boolean"), ("typed-node", "xnode()?"), ("error-details", "map(*)*")]),
    ]

    /// The 16 local names, which an XPath 4.0 type name in the fn namespace
    /// resolves to (WireDecoder).
    public static let names: Set<String> = Set(fields.map(\.name))

    /// The field names of NAME's record, in order.
    public static func fieldNames(_ name: String) -> [String] {
        fields.first { $0.name == name }?.fields.map(\.name) ?? []
    }

    /// Is FIELD one of NAME's record's fields — a lookup's question, asked
    /// at every lookup on a labeled record, so read once into sets.
    static func hasField(_ name: String, _ field: String) -> Bool {
        fieldSets[name]?.contains(field) ?? false
    }

    private static let fieldSets: [String: Set<String>] =
        Dictionary(uniqueKeysWithValues: fields.map { ($0.name, Set($0.fields.map(\.name))) })

    /// NAME's fields as sequence types, read once (Functions40.declaredType,
    /// as the record fields' function items read theirs, plan-0117). The
    /// port's reader does not read every one, and these it reads so:
    /// `enum(…)' is the enumeration it writes; a record named in a field is
    /// read in place of a placeholder name and put back as the labeled
    /// record type; a map keyed by a choice is read keyed by
    /// xs:anyAtomicType (choiceKeyWidened, as the doors read one); a field
    /// that is still not read — a function type with a choice among its
    /// parameters, parsed-csv-structure-record's `get' and
    /// compiled-regex-record's `replace' — is read as function(*) with its
    /// occurrence: wider, so coercion may accept what the draft refuses, and
    /// never the reverse.
    static func recordFields(_ name: String) -> [SequenceType.RecordField] {
        lock.lock(); defer { lock.unlock() }
        if let done = parsed[name] { return done }
        let read = (fields.first { $0.name == name }?.fields ?? []).map {
            SequenceType.RecordField(name: $0.name, type: fieldType($0.type))
        }
        parsed[name] = read
        return read
    }

    nonisolated(unsafe) private static var parsed: [String: [SequenceType.RecordField]] = [:]
    private static let lock = NSLock()

    static func fieldType(_ text: String) -> SequenceType {
        if let read = readType(text) { return read }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let suffix = trimmed.last.map(String.init).flatMap { ["?", "*", "+"].contains($0) ? $0 : nil } ?? ""
        return SequenceType(.function(.wildcard), occurrence(suffix))
    }

    /// TEXT, an F&O 4.0 declared type, as fieldType reads it, or nil where it
    /// does not (plan-0133: F&O 4.0's parameter types the export's index
    /// leaves out are read so too, Functions40.parameterType40).
    static func readType(_ text: String) -> SequenceType? {
        if let e = try? NSRegularExpression(pattern: #"^enum\((.*)\)([?*+]?)$"#),
           let m = e.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let values = Range(m.range(at: 1), in: text), let suffix = Range(m.range(at: 2), in: text) {
            let items = text[values].split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            }
            return SequenceType(.enumeration(items), occurrence(String(text[suffix])))
        }
        // a record a field names: at most one in each field's text
        let placeholder = "xs:NOTATION"
        var named: String?
        var text = Functions40.choiceKeyWidened(text)
        for record in names {
            guard let e = try? NSRegularExpression(
                pattern: "(?<![:\\w-])(?:fn:)?\(NSRegularExpression.escapedPattern(for: record))(?![\\w-])") else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if e.firstMatch(in: text, range: range) != nil {
                named = record
                text = e.stringByReplacingMatches(in: text, range: range, withTemplate: placeholder)
            }
        }
        if let type = Functions40.declaredType(text) {
            return named.map { resolving(type, $0) } ?? type
        }
        return nil
    }

    static func occurrence(_ suffix: String) -> SequenceType.Occurrence {
        ["?": .optional, "*": .zeroOrMore, "+": .oneOrMore][suffix] ?? .one
    }

    /// TYPE with the placeholder xs:NOTATION read as the labeled record type
    /// RECORD, wherever it stands.
    static func resolving(_ type: SequenceType, _ record: String) -> SequenceType {
        func item(_ t: SequenceType.ItemType) -> SequenceType.ItemType {
            switch t {
            case .atomic("NOTATION"): return .labeledRecord(record)
            case .function(.typed(let parameters, let result)):
                return .function(.typed(parameters: parameters.map { resolving($0, record) },
                                        result: resolving(result, record)))
            case .map(let key, let value?): return .map(key: key, value: resolving(value, record))
            case .array(let member?): return .array(resolving(member, record))
            case .choice(let alternatives): return .choice(alternatives.map(item))
            default: return t
            }
        }
        return SequenceType(item(type.itemType), type.occurrence)
    }
}
