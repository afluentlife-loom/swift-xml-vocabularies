import Foundation
import XDM
import XDMGenerated

/// The function conversion rules (XPath 3.1 §3.1.5.2), for the
/// functions that declare a type.
///
/// Nothing like this existed before: built-ins are coerced by the F&O
/// ARGUMENT CONVENTIONS — a generated manifest of positions that must
/// not atomize — which is a different mechanism answering a different
/// question. The conventions say "this position wants a node"; the
/// conversion rules say "this parameter is declared `xs:double`, so
/// atomize, cast untypedAtomic, promote, and complain if what arrives
/// still does not match".
///
/// Two consumers, one implementation: a host function registered with
/// a `FunctionSignature`, and an `xsl:function` whose declaration
/// carries `as` on itself or on its `xsl:param`s.
public enum Coercion {

    /// ATBUILTIN: the arguments of a built-in row, whose body only calls a
    /// function item it is given, so a function-typed parameter that would
    /// wrap it in an identity is given it as it is (plan-0133).
    static func convert(_ arguments: [XDMSequence], to signature: FunctionSignature,
                        function: QName, in space: FunctionSpace, atBuiltin: Bool = false) throws -> [XDMSequence] {
        guard arguments.count == signature.parameters.count else {
            // Unreachable through a parsed call — the arity was
            // resolved — but a dynamic call can still arrive wrong.
            throw XDMError(.XPTY0004,
                           "\(function) takes \(signature.parameters.count) argument(s), "
                           + "given \(arguments.count)")
        }
        var converted = arguments
        for (index, parameter) in signature.parameters.enumerated() where !parameter.isAnyItems {
            converted[index] = try convert(arguments[index], to: parameter, function: function,
                                           position: index + 1, in: space, atBuiltin: atBuiltin)
        }
        return converted
    }

    static func checkResult(_ result: XDMSequence, against signature: FunctionSignature,
                            function: QName, in space: FunctionSpace) throws -> XDMSequence {
        // The RESULT is converted too, not merely checked: §3.1.5.2
        // applies the same rules to what comes back, which is what
        // makes `as="xs:double"` on a function returning an integer
        // work rather than fail.
        try convert(result, to: signature.result, function: function, position: 0, in: space)
    }

    /// One value against one declared type. Public because a HOST
    /// declares types too — xsl:accumulator's `as` converts the initial
    /// value and every rule's result by these same rules (XSLT 3.0
    /// §18.2.1: "by applying the function conversion rules").
    /// NESTED: VALUE is a member of a map or array being coerced, where a
    /// function item with a row is held to its declared signature; at the
    /// top of a parameter it is coerced on its arity (§3.1.5.3).
    public static func convert(_ value: XDMSequence, to type: SequenceType,
                        function: QName, position: Int, in space: FunctionSpace,
                        nested: Bool = false) throws
        -> XDMSequence {
        try convert(value, to: type, function: function, position: position, in: space, nested: nested,
                    atBuiltin: false)
    }

    static func convert(_ value: XDMSequence, to type: SequenceType,
                        function: QName, position: Int, in space: FunctionSpace,
                        nested: Bool = false, atBuiltin: Bool) throws
        -> XDMSequence {
        // plan-0133: item()* is every value; the conversion to it is the
        // identity, and is not done
        if type.isAnyItems { return value }
        // spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”: "If J is a JNode and does not match R, then
        // each item in the ·jvalue· of J is coerced to type R by applying
        // the coercion rules recursively" (plan-0053; only a 4.0
        // evaluation holds a JNode)
        let value = JNodeCoercion.splice(value) { SequenceType(type.itemType).matches([$0], in: space) }
        if case .choice = type.itemType {
            return try coerceGeneralized(value, to: type, function: function, position: position, in: space, nested: nested)
        }
        if case .enumeration = type.itemType {
            return try coerceGeneralized(value, to: type, function: function, position: position, in: space, nested: nested)
        }
        if case .record(let fields?) = type.itemType {
            let converted = try value.map { item -> Item in
                guard case .map(let map) = item, !SequenceType(type.itemType).matches([item], in: space) else { return item }
                return .map(try coerceToRecord(map, fields, function: function, position: position, in: space))
            }
            guard type.matches(converted, in: space) else {
                throw XDMError(.XPTY0004, describe(position: position, function: function, expected: type, got: converted))
            }
            return converted
        }
        // spec:xpath-40#id-item-coercion-rules “Item Coercion Rules” (plan-0130): "If R is the name of a labeled record
        // type, and J is a map, then J is converted to a new record N as
        // follows: The label of N is R", its fields converted as a simple
        // record type's are (coerceToRecord: an absent field the empty
        // sequence, an entry no field names XPTY0004). A map already labeled
        // R is an instance of R, kept as it is.
        if case .labeledRecord(let name) = type.itemType {
            let converted = try value.map { item -> Item in
                guard case .map(let map) = item, map.label != name else { return item }
                return .map(try coerceToRecord(map, BuiltInRecords.recordFields(name), function: function,
                                               position: position, in: space).labeled(name))
            }
            guard type.matches(converted, in: space) else {
                throw XDMError(.XPTY0004, describe(position: position, function: function, expected: type, got: converted))
            }
            return converted
        }
        var converted = value

        // 1. Atomize, when the expected item type is an atomic type.
        //    A node's typed value is what a declared `xs:string`
        //    parameter is asking for.
        //    Not inside a map or array: XPath 3.1's conversion rules
        //    apply to an argument's items, not to a map's values or an
        //    array's members, so a map member is not atomized (QT3
        //    ArrayTest-079: XPTY0004, not FOTY0013; plan-0026 S4).
        if case .atomic = type.itemType, !nested {
            converted = try converted.atomized().map { Item.atomic($0) }
        }

        // 2. Per item: cast untypedAtomic to the expected type, and
        //    promote numerics and anyURI as XPath 3.1 §B.1 allows. Nested, the
        //    untypedAtomic stays what it is (MapTest-020: a map value
        //    xs:untypedAtomic('234') is not an xs:integer).
        if case .atomic(let expected) = type.itemType {
            converted = try converted.map { item in
                guard case .atomic(let atomic) = item else { return item }
                // Nested, under 3.1 the untypedAtomic stays what it is; XPath
                // 4.0's coercion casts it: "The coercion rules now apply
                // recursively to the members of an array and the entries in a
                // map" (§3.4; plan-0135)
                if nested, case .untypedAtomic = atomic, !space.extends(.builtins40) { return item }
                // XPath 4.0's implicit casts and relabeling, in a 4.0
                // function space only (plan-0051)
                if space.extends(.builtins40), let coerced = try coerce40(atomic, to: expected) {
                    return .atomic(coerced)
                }
                return .atomic(try promote(atomic, to: expected, function: function,
                                           position: position))
            }
        }

        // 2b. Function coercion for maps and arrays (§3.1.5.3): a map
        //     against map(K, V) has its VALUES converted to V and its
        //     keys checked against K; an array against array(T) has
        //     its members converted to T. Done eagerly, which for an
        //     immutable value is exactly what the REC's wrapped
        //     function would answer on every access — and what lets an
        //     accumulator declared map(xs:string, xs:double) hold the
        //     xs:decimal a duration division produces.
        if case .map(let keyType, let valueType?) = type.itemType {
            converted = try converted.map { item in
                guard case .map(let map) = item else { return item }
                var rebuilt = XDMMap()
                for (key, value) in map.entries {
                    if let keyType,
                       !AtomicTypes.isSubtype(key.value.xsdTypeName, of: keyType) {
                        throw XDMError(.XPTY0004,
                                       "\(function): map key \(key.value.lexicalForm) is not an xs:\(keyType)")
                    }
                    rebuilt = rebuilt.put(key.value, try convert(value, to: valueType, function: function,
                                                                 position: position, in: space, nested: true))
                }
                return .map(rebuilt)
            }
        }
        if case .array(let memberType?) = type.itemType {
            converted = try converted.map { item in
                guard case .array(let array) = item else { return item }
                return .array(XDMArray(try array.members.map {
                    try convert($0, to: memberType, function: function, position: position, in: space,
                                nested: true)
                }))
            }
        }

        // 2c. Function coercion for function items (§3.1.5.3): against a
        //     typed function test a function item is accepted on its
        //     ARITY — the REC wraps it so that each call converts its
        //     arguments and result — not on whether its declared
        //     signature is a subtype, which is `instance of`'s question.
        //     Since inline functions carry their signatures (plan-0019
        //     S4), asking `matches` here refused function(element(e))
        //     for a function(item()) parameter (QT3 fold-left-008). A
        //     function with a ROW is still held to its declared signature,
        //     as before and as the CL engine does (ArrayTest-084: name#1
        //     is not a function(xs:numeric?) as xs:numeric?).
        // spec:xpath-40#id-function-coercion “Function Coercion”: "If F has higher arity than T, a type error is
        // raised"; "If F has lower arity than T, then F is wrapped in a new
        // function that declares and ignores the additional argument" — a
        // 4.0 space only (plan-0133; 3.1 §3.1.5.3 wants the same arity).
        let lowerArity = space.extends(.builtins40)
        if case .function(.typed(let parameters, let result)) = type.itemType,
           type.occurrence.admits(converted.count),
           converted.allSatisfy({ item in
               switch item {
               case .function(let f):
                   return (f.id == nil || !nested)
                       && (f.arity == parameters.count || (lowerArity && f.arity < parameters.count))
               case .map, .array: return parameters.count == 1 || (lowerArity && parameters.count > 1)
               default: return false
               }
           }) {
            // The item a function item is coerced to (§3.1.5.3): the same
            // name and arity, the expected signature, and each call's
            // arguments and result converted to it — so a double passed
            // through function(xs:double) to a function of an xs:float is
            // XPTY0004, not a promotion (QT3 hof-919, fn-function-name-024;
            // plan-0038 S6). A map or an array stays itself.
            // Under XPath 4.0 the coercion first refuses a supplied function
            // whose parameter or result type is substantively disjoint from
            // the expected one (spec:xpath-40#id-function-coercion “Function Coercion”; plan-0100 S4, cl plan-0089).
            if space.extends(.builtins40) {
                for item in converted {
                    try DisjointCoercion.refuse(item, parameters: parameters, result: result, in: space)
                }
            }
            // plan-0133: at a built-in's boundary, a wrap whose every type is
            // item()* converts nothing — the function is called with what it
            // is given and its result is passed on — and the built-in's body
            // only calls it, so the function of that arity is given as it is.
            // A host's or an xsl:function's body can ask its type, and still
            // gets the wrap.
            let identity = atBuiltin && result.isAnyItems && parameters.allSatisfy(\.isAnyItems)
            return converted.map { item in
                guard case .function(let f) = item else { return item }
                if identity && f.arity == parameters.count { return item }
                let name = f.name ?? QName(localName: "anonymous-function")
                return .function(XDMFunction(
                    name: f.name, arity: parameters.count,
                    declaredSignature: FunctionSignature(parameters: parameters, result: result),
                    apply: { arguments in
                        let coerced = try arguments.prefix(f.arity).enumerated().map { index, argument in
                            index < parameters.count
                                ? try convert(argument, to: parameters[index], function: name,
                                              position: index + 1, in: space)
                                : argument
                        }
                        return try convert(try f.invoke(Array(coerced)), to: result, function: name,
                                           position: 0, in: space)
                    }))
            }
        }

        guard type.matches(converted, in: space) else {
            throw XDMError(.XPTY0004, describe(position: position, function: function,
                                               expected: type, got: converted))
        }
        return converted
    }

    /// A value against a choice or an enumeration type (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”,
    /// plan-0051, the CL engine's COERCE-ITEM-TO-CHOICE and
    /// COERCE-ITEM-TO-ENUMERATION): "If R is a generalized atomic type …, and
    /// J is not an atomic item, then: J is atomized"; then each item.
    static func coerceGeneralized(_ value: XDMSequence, to type: SequenceType, function: QName, position: Int,
                                  in space: FunctionSpace, nested: Bool) throws -> XDMSequence {
        let items = type.itemType.isGeneralizedAtomic && !nested ? try value.atomized().map(Item.atomic) : value
        let converted = try items.map { try coerceItem($0, to: type.itemType, function: function, position: position,
                                                       in: space, nested: nested) }
        guard type.occurrence.admits(converted.count) else {
            throw XDMError(.XPTY0004, describe(position: position, function: function, expected: type, got: converted))
        }
        return converted
    }

    /// One item against a choice: "If J matches (is an instance of) one of
    /// the alternatives in R, then J is coerced to the first alternative in R
    /// that J matches"; "Otherwise, the item coercion rules … are applied to J
    /// recursively with R set to each of the alternatives …, in order, until
    /// an alternative is found that does not result in a type error; a type
    /// error is raised only if all alternatives fail. The error code used in
    /// the event of failure should be the error code arising from the first
    /// unsuccessful matching attempt." Against an enumeration: "If R is an
    /// singleton enumeration type and J is an instance of xs:untypedAtomic or
    /// xs:anyURI, then J is cast to type xs:string" — the string one the type
    /// enumerates, or the type error.
    static func coerceItem(_ item: Item, to itemType: SequenceType.ItemType, function: QName, position: Int,
                           in space: FunctionSpace, nested: Bool) throws -> Item {
        switch itemType {
        case .choice(let alternatives):
            if let matched = alternatives.first(where: { SequenceType($0).matches([item], in: space) }) {
                return try coerceItem(item, to: matched, function: function, position: position, in: space, nested: nested)
            }
            var firstError: XDMError?
            for alternative in alternatives {
                do {
                    return try coerceItem(item, to: alternative, function: function, position: position,
                                          in: space, nested: nested)
                } catch let e as XDMError where [ErrorCode.XPTY0004, .XPTY0117, .FORG0001, .FOTY0013].contains(e.code) {
                    if firstError == nil { firstError = e }
                }
            }
            throw firstError ?? XDMError(.XPTY0004, describe(position: position, function: function,
                                                             expected: SequenceType(itemType), got: [item]))
        case .enumeration(let values):
            if SequenceType(itemType).matches([item], in: space) { return item }
            if case .atomic(let a) = item {
                switch a.primitive {
                case .untypedAtomic(let s), .anyURI(let s):
                    if values.contains(s) { return .atomic(.string(s)) }
                default: break
                }
            }
            throw XDMError(.XPTY0004, describe(position: position, function: function,
                                               expected: SequenceType(itemType), got: [item]))
        default:
            let r = try convert([item], to: SequenceType(itemType), function: function, position: position,
                                in: space, nested: nested)
            guard r.count == 1 else {
                throw XDMError(.XPTY0004, describe(position: position, function: function,
                                                   expected: SequenceType(itemType), got: r))
            }
            return r[0]
        }
    }

    /// A map coerced to a structural record type (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”, plan-0051):
    /// "J is converted to a new record N as follows: The type annotation of N
    /// is R. For every field declaration F in R, N contains an entry … If J
    /// contains an entry E with the same key value as the name of F, then …
    /// the value part of E, coerced to the declared type of F by applying
    /// these coercion rules recursively. Otherwise …, an entry whose key is
    /// the name of F and whose associated value is the empty sequence; a type
    /// error occurs if the empty sequence does not match the declared type of
    /// F. If J contains an entry whose key does not match the name of any
    /// field declared in R, a type error is raised [err:XPTY0004]. The order
    /// of entries in N corresponds to the order of field declarations in R."
    static func coerceToRecord(_ map: XDMMap, _ fields: [SequenceType.RecordField], function: QName,
                               position: Int, in space: FunctionSpace) throws -> XDMMap {
        for key in map.keys {
            guard case let name = Item.atomic(key).stringValue,
                  fields.contains(where: { $0.name == name }),
                  map.get(.string(name)) != nil else {
                throw XDMError(.XPTY0004, "\(function): the key \(Item.atomic(key).stringValue) is no field of the record type")
            }
        }
        var record = XDMMap(try fields.map { f in
            (AtomicValue.string(f.name), try convert(map.get(.string(f.name)) ?? [], to: f.type, function: function,
                                                    position: position, in: space))
        })
        record.isRecord = true
        return record
    }

    /// spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”'s atomic rules beyond 3.1's promotions (plan-0051),
    /// nil when neither applies. The implicit casts: "If there is an entry
    /// (from, to) in the following table such that J is an instance of from,
    /// and to is R, then J is cast to type R" — decimal and double, decimal
    /// and float, float and double, string and anyURI, hexBinary and
    /// base64Binary, each way. RELABELING: "If R is derived from some
    /// primitive atomic type P, then J is relabeled as an instance of R if it
    /// satisfies all the following conditions: J is an instance of P. J is
    /// not an instance of R. The datum of J is within the value space of R"
    /// — "the xs:integer value 3 can be relabeled as an instance of
    /// xs:unsignedByte", but "the xs:decimal value 10.1 … cannot be relabeled
    /// as xs:integer" and " John " cannot become an xs:ID: the cast must keep
    /// the datum.
    static func coerce40(_ value: AtomicValue, to expected: String) throws -> AtomicValue? {
        let actual = value.xsdTypeName
        if case .untypedAtomic = value.primitive { return nil }
        if SequenceType.atomic(actual, isInstanceOf: expected) { return nil }
        let table: [(String, String)] = [("decimal", "double"), ("double", "decimal"), ("decimal", "float"),
                                         ("float", "decimal"), ("float", "double"), ("double", "float"),
                                         ("string", "anyURI"), ("anyURI", "string"),
                                         ("hexBinary", "base64Binary"), ("base64Binary", "hexBinary")]
        if table.contains(where: { $0.1 == expected && AtomicTypes.isSubtype(actual, of: $0.0) }) {
            guard case .atomic(let cast)? = try Constructors.construct(expected, [.atomic(value)]).first else { return nil }
            return cast
        }
        guard let primitive = AtomicTypes.primitiveType[expected], primitive != expected,
              AtomicTypes.isSubtype(actual, of: primitive),
              case .atomic(let relabeled)? = try? Constructors.construct(expected, [.atomic(value)]).first else {
            return nil
        }
        // the datum unchanged: the same number, or the same string
        switch (value.primitive, relabeled.primitive) {
        case (.number(let a), .number(let b)):
            return a.asDoublePublic == b.asDoublePublic && Item.atomic(value).stringValue == Item.atomic(relabeled).stringValue
                ? relabeled : nil
        default:
            return Item.atomic(value).stringValue == Item.atomic(relabeled).stringValue ? relabeled : nil
        }
    }

    /// The promotions XPath 3.1 §B.1 permits, plus the untypedAtomic
    /// cast §3.1.5.2 requires.
    ///
    /// `xs:decimal` → `xs:float`/`xs:double` is here in its own right,
    /// not only as a consequence of `xs:integer` being derived from
    /// it: phase C's review found the spec's list short by exactly
    /// that row (▶ docs/function-space-spec.md §6.5), and a plain decimal argument to a
    /// double parameter is the case that would have been missed.
    private static func promote(_ value: AtomicValue, to expected: String,
                                function: QName, position: Int) throws -> AtomicValue {
        // untypedAtomic is CAST, not promoted: it is unvalidated text
        // and the declared type says how to read it.
        if case .untypedAtomic(let text) = value {
            // Already an instance (xs:anyAtomicType, xs:untypedAtomic):
            // nothing to cast to.
            guard !SequenceType.atomic("untypedAtomic", isInstanceOf: expected) else { return value }
            // §3.1.5.2: "If the expected type is xs:QName or xs:NOTATION
            // ... a type error is raised [err:XPTY0117]" — an untyped
            // value has no namespace context to resolve a prefix in
            // (LocalNameFromQNameFunc015a; plan-0026 S4).
            if SequenceType.atomic(expected, isInstanceOf: "QName")
                || SequenceType.atomic(expected, isInstanceOf: "NOTATION") {
                throw XDMError(.XPTY0117, "\(function): an xs:untypedAtomic cannot become an xs:\(expected)")
            }
            return try Constructors.construct(expected, [.atomic(.string(text))])
                .first.flatMap { item -> AtomicValue? in
                    if case .atomic(let atomic) = item { return atomic }
                    return nil
                } ?? value
        }
        switch (value, expected) {
        case (.anyURI(let uri), "string"):
            return .string(uri)
        case (.number(let number), "double"):
            // integer, decimal and float all promote to double. double
            // is already one.
            switch number {
            case .integer(let value):  return .number(.double(value.doubleValue))
            case .decimal(let value):  return .number(.double((value as NSDecimalNumber).doubleValue))
            case .float(let value):    return .number(.double(Double(value)))
            case .double:              return value
            }
        case (.number(let number), "float"):
            // integer and decimal promote to float; double does NOT —
            // that is a narrowing, and `matches` refuses it below.
            switch number {
            case .integer(let value):  return .number(.float(Float(value.doubleValue)))
            case .decimal(let value):  return .number(.float((value as NSDecimalNumber).floatValue))
            case .float, .double:      return value
            }
        default:
            return value
        }
    }

    private static func describe(position: Int, function: QName,
                                 expected: SequenceType, got: XDMSequence) -> String {
        let where_ = position == 0 ? "the result of \(function)"
                                   : "argument \(position) of \(function)"
        return "\(where_) does not match its declared type: "
            + "expected \(expected), got \(got.count) item(s)"
    }
}

extension SequenceType {
    /// `item()*`, which every value matches (plan-0133: a conversion to it is
    /// the identity, and Coercion does not do it).
    var isAnyItems: Bool {
        if case .anyItem = itemType, occurrence == .zeroOrMore { return true }
        return false
    }
}

extension FunctionSignature {
    /// What a function declaring no types declares: item()* at each of its
    /// ARITY parameters and for its result (spec:xpath-40#id-eval-static-function-call “Evaluating Static Function Calls”, "defaulting to
    /// item()*"; plan-0133).
    static func undeclared(arity: Int) -> FunctionSignature {
        FunctionSignature(parameters: Array(repeating: SequenceType(.anyItem, .zeroOrMore), count: arity),
                          result: SequenceType(.anyItem, .zeroOrMore))
    }
}

extension XPathIR.Binding {
    /// VALUE bound to this binding's declared type, by the version's rule
    /// (plan-0135): in an XPath 4.0 space the coercion rules — XPath 4.0
    /// spec:xpath-40#id-let-expressions “Let Expressions”, "its value is converted to the declared type by applying the
    /// coercion rules"; spec:xpath-40#id-for-expressions “For Expressions”, "each item in the binding collection is
    /// converted to the specified type"; spec:xpath-40#id-quantified-expressions “Quantified Expressions”, "If conversion is not
    /// possible, a type error is raised [err:XPTY0004]" — and in a 3.1 one
    /// SequenceType matching (XQuery 3.1 §3.12.1: "if the value bound to the
    /// variable does not match the declared type according to the rules for
    /// SequenceType matching, a type error is raised [err:XPTY0004]"). A
    /// `let` binds its whole value; a `for`, `some` or `every` each item.
    public func bind(_ value: XDMSequence, in space: FunctionSpace) throws -> XDMSequence {
        guard let type else { return value }
        if space.extends(.builtins40) {
            do {
                return try Coercion.convert(value, to: type, function: QName(localName: "$" + name),
                                            position: 1, in: space)
            } catch let e as XDMError where e.code == .XPTY0004 {
                throw XDMError(.XPTY0004, "the variable $\(name) does not match its declared type \(type): \(e.message)")
            }
        }
        guard type.matches(value, in: space) else {
            throw XDMError(.XPTY0004, "the variable $\(name) does not match its declared type \(type)")
        }
        return value
    }

    /// A for's, some's or every's binding collection VALUE with each item
    /// bound to the declared type, every item before the first is bound to
    /// the variable — as the extension expression XQuery 3.1's quantified
    /// type was checked by, and the per-item call XPath 4.0's was coerced
    /// by, did until plan-0135.
    public func collection(_ value: XDMSequence, in space: FunctionSpace) throws -> XDMSequence {
        guard type != nil else { return value }
        var out: XDMSequence = []
        out.reserveCapacity(value.count)
        for item in value { out.append(contentsOf: try bind([item], in: space)) }
        return out
    }
}
