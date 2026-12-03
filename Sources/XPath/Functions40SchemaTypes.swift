import Foundation
import XDM
import XDMGenerated

/// plan-0136 (plan-0130 Q2): fn:atomic-type-annotation and fn:schema-type
/// (spec:fn-40#func-atomic-type-annotation “fn:atomic-type-annotation”, spec:fn-40#func-schema-type “fn:schema-type”, the draft of 28 October 2026), and the record
/// both answer, fn:schema-type-record (spec:fn-40#schema-type-record “Record fn:schema-type-record”). This port has no schema: its
/// in-scope schema types are the built-in ones, so one builder over them makes
/// every record — the atomic types on the spine (AtomicTypes), the list types
/// (Constructors.listTypes), the union types xs:numeric and xs:error,
/// xs:anyAtomicType, xs:anySimpleType, xs:anyType and xs:untyped — as the CL
/// engine's %SCHEMA-TYPE-RECORD makes them (src/eval/fn40-schema-types.lisp,
/// 60d59096), field by field. The record is labeled fn:schema-type-record and
/// holds every field, one the draft calls absent as the empty sequence, as a
/// coercion to the labeled record gives it (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”) and CL answers.
enum BuiltInSchemaTypes {
    enum Kind {
        case atomic
        case list(item: String)
        case union(members: [String])
        /// xs:anySimpleType: a simple type of no variety.
        case anySimple
        /// xs:anyType and xs:untyped: complex, their content mixed.
        case complex
    }

    /// The built-in schema type LOCAL in the xs namespace, its kind and its
    /// base type's local name (nil for xs:anyType), or nil when there is none.
    static func type(_ local: String) -> (kind: Kind, base: String?)? {
        switch local {
        case "anyType": return (.complex, nil)
        case "untyped": return (.complex, "anyType")
        case "anySimpleType": return (.anySimple, "anyType")
        case "anyAtomicType": return (.atomic, "anySimpleType")
        case "numeric": return (.union(members: ["double", "float", "decimal"]), "anySimpleType")
        case "error": return (.union(members: []), "anySimpleType")
        default: break
        }
        if let item = Constructors.listTypes[local] { return (.list(item: item), "anySimpleType") }
        if AtomicTypes.all.contains(local) { return (.atomic, AtomicTypes.baseType[local] ?? "anyAtomicType") }
        return nil
    }

    static let xs = "http://www.w3.org/2001/XMLSchema"

    /// The fn:schema-type-record of the built-in type LOCAL (one `type`
    /// knows). spec:fn-40#schema-type-record “Record fn:schema-type-record”'s fields: name `The name of the type';
    /// is-simple; base-type `the type from which this type is derived by
    /// restriction or extension', the empty sequence for xs:anyType;
    /// primitive-type for an atomic type other than xs:anyAtomicType (an
    /// xs:untypedAtomic its own, as CL and qt4 node-type-annotation-002 have
    /// it); variety atomic, list, union, or a complex type's content variety
    /// (mixed), absent for xs:anySimpleType; members, a union's member types in
    /// order or a list's item type; matches for a generalized atomic type;
    /// constructor for a simple type that is not abstract or
    /// namespace-sensitive. Each function field is built when called.
    /// SPACE: the 4.0 function space the record is built in, in which its
    /// function fields convert their arguments (plan-0117's
    /// recordFieldArguments, as every built-in record's fields do).
    static func record(_ local: String, in space: FunctionSpace) -> Item? {
        guard let (kind, base) = type(local) else { return nil }
        let fields = BuiltInRecords.recordFields("schema-type-record")
        func signature(_ field: String) -> FunctionSignature? {
            guard case .function(.typed(let parameters, let result))? = fields.first(where: { $0.name == field })?.type.itemType
            else { return nil }
            return FunctionSignature(parameters: parameters, result: result)
        }
        func thunk(_ field: String, _ locals: [String]) -> XDMSequence {
            [.function(XDMFunction(name: nil, arity: 0, declaredSignature: signature(field), apply: { _ in
                locals.compactMap { record($0, in: space) }
            }))]
        }
        var entries: [String: XDMSequence] = [
            "name": [.atomic(.qName(QName(namespaceURI: xs, localName: local, prefix: "xs")))],
            "is-simple": [.atomic(.boolean({ if case .complex = kind { return false }; return true }()))],
            "base-type": thunk("base-type", base.map { [$0] } ?? []),
        ]
        switch kind {
        case .atomic:
            entries["variety"] = [.atomic(.string("atomic"))]
            if local != "anyAtomicType" {
                entries["primitive-type"] = thunk("primitive-type", [AtomicTypes.primitiveType[local] ?? local])
            }
        case .list(let item):
            entries["variety"] = [.atomic(.string("list"))]
            entries["members"] = thunk("members", [item])
        case .union(let members):
            entries["variety"] = [.atomic(.string("union"))]
            entries["members"] = thunk("members", members)
        case .complex:
            entries["variety"] = [.atomic(.string("mixed"))]
        case .anySimple:
            break
        }
        // matches: `Present only for generalized atomic types' — an atomic or
        // a union type; xs:anyAtomicType matches every atomic item
        let generalized: Bool
        switch kind {
        case .atomic, .union: generalized = true
        default: generalized = false
        }
        if generalized {
            entries["matches"] = [.function(XDMFunction(name: nil, arity: 1, declaredSignature: signature("matches"),
                                                        apply: { arguments in
                let arguments = try Functions40.recordFieldArguments("schema-type-record", "matches", arguments, in: space)
                guard case .atomic(let value)? = arguments.first?.first else { return [.atomic(.boolean(false))] }
                return [.atomic(.boolean(matches(value, local, kind)))]
            }))]
        }
        // constructor: `absent for complex types and for the abstract types
        // xs:anyAtomicType, xs:anySimpleType, and xs:NOTATION. It is also
        // absent for all namespace-sensitive types'
        let constructible: Bool
        switch kind {
        case .complex, .anySimple: constructible = false
        default:
            constructible = local != "anyAtomicType"
                && !SequenceType.atomic(local, isInstanceOf: "QName") && !SequenceType.atomic(local, isInstanceOf: "NOTATION")
        }
        if constructible {
            entries["constructor"] = [.function(XDMFunction(name: nil, arity: 1, declaredSignature: signature("constructor"),
                                                            apply: { arguments in
                let arguments = try Functions40.recordFieldArguments("schema-type-record", "constructor", arguments, in: space)
                return try Constructors.construct(local, arguments.first ?? [])
            }))]
        }
        var map = XDMMap(fields.map { (AtomicValue.string($0.name), entries[$0.name] ?? []) })
        map.isRecord = true
        return .map(map.labeled("schema-type-record"))
    }

    /// Is VALUE an instance of the type LOCAL of KIND?
    static func matches(_ value: AtomicValue, _ local: String, _ kind: Kind) -> Bool {
        if case .union(let members) = kind {
            return members.contains { SequenceType(.atomic($0)).matches([.atomic(value)]) }
        }
        return local == "anyAtomicType" || SequenceType(.atomic(local)).matches([.atomic(value)])
    }
}

extension Functions40 {
    static let schemaTypeRows: [Row] = [
        // spec:fn-40#func-atomic-type-annotation “fn:atomic-type-annotation”: "Given an atomic item, the function returns a
        // schema-type-record containing information about the atomic type
        // represented by its type annotation" — its $value, converted by its
        // declared xs:anyAtomicType (plan-0133), a node atomized
        fn("atomic-type-annotation", 1) { args, env in
            guard args[0].count == 1, case .atomic(let value) = args[0][0] else {
                throw XDMError(.XPTY0004, "fn:atomic-type-annotation: one atomic item is required")
            }
            let local = value.derivedTypeName ?? value.xsdTypeName
            guard let record = BuiltInSchemaTypes.record(local, in: env.functions) else {
                throw XDMError(.XPTY0004, "fn:atomic-type-annotation: no schema type xs:\(local)")
            }
            return [record]
        },
        // spec:fn-40#func-schema-type “fn:schema-type”: "If the static context (specifically, the in-scope schema
        // types) includes a schema type whose name matches $name, the function
        // returns a schema-type-record containing information about that
        // schema type. If not, it returns the empty sequence."
        fn("schema-type", 1) { args, env in
            guard args[0].count == 1, case .atomic(.qName(let name)) = args[0][0] else {
                throw XDMError(.XPTY0004, "fn:schema-type: an xs:QName is required")
            }
            guard name.namespaceURI == BuiltInSchemaTypes.xs else { return [] }
            return BuiltInSchemaTypes.record(name.localName, in: env.functions).map { [$0] } ?? []
        },
    ].flatMap { $0 }
}
