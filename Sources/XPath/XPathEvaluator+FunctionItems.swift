import Foundation
import XDM

/// Function items, maps and arrays as VALUE-LEVEL functions — what both
/// engines call once their operands are evaluated, so the closure
/// compiler compiles the group (plan-0004 R3) without a second copy of
/// its rules. Split out of the interpreter's cases unchanged except
/// where a comment says otherwise.
extension XPathEvaluator {

    /// `f(a, ?, c)` for a built-in: the supplied arguments bound now,
    /// the placeholders (nil) the parameters of a function item of the
    /// remaining arity. It keeps the id, but no name: "The result of
    /// partial function application is an anonymous function" (XPath 3.1
    /// §3.1.5.1), so fn:function-name answers () (QT3
    /// fn-function-name-013/021; plan-0026 S4).
    ///
    /// Its declared signature is the row's, the placeholders' parameters
    /// alone (plan-0100 S4): what function coercion's disjointness refusal
    /// reads; `instance of' asks the row by its id, as before.
    ///
    /// The fixed arguments are converted to their parameters' types HERE,
    /// when the function is applied (FunctionLibrary.convertFixed, plan-0133:
    /// XPath 3.1 §3.1.5.1, "a binding of the converted argument value to the
    /// corresponding parameter name"), so `substring(?, 'x')' is XPTY0004
    /// whether or not the item is called. Until plan-0133 they were bound as
    /// evaluated and converted only by a call.
    static func partialApplication(_ id: FunctionID, bound: [XDMSequence?],
                                   _ env: XPathEnvironment) throws -> XDMSequence {
        let bound = try FunctionLibrary.convertFixed(bound, of: id, env)
        let captured = env
        let remaining = env.functions.signature(of: id, arity: bound.count).flatMap { s in
            s.parameters.count == bound.count
                ? FunctionSignature(parameters: zip(bound, s.parameters).compactMap { $0.0 == nil ? $0.1 : nil },
                                    result: s.result)
                : nil
        }
        return [.function(XDMFunction(
            id: id,
            name: nil,
            arity: bound.filter { $0 == nil }.count,
            declaredSignature: remaining,
            apply: { supplied in
                var rest = supplied[...]
                let arguments = bound.map { $0 ?? rest.popFirst() ?? [] }
                return try FunctionLibrary.invoke(id, arguments: arguments, captured)
            }))]
    }

    /// `E(args)` once E and the arguments are evaluated (nil for `?`).
    /// A FUNCTION item is called with all of its arguments; a map or
    /// array takes exactly one, because the call syntax is its lookup.
    ///
    /// Since plan-0133 the argument of a map or an array is converted as the
    /// function it is (XPath 3.1 §2.5.5.7: "function(xs:anyAtomicType) as
    /// item()* matches any map", "function(xs:integer) as item()* matches
    /// any array"): atomized, an untypedAtomic cast, under 4.0 a whole
    /// decimal relabeled; and a partial application of a built-in's function
    /// item converts its fixed arguments then, as a static one does.
    static func dynamicCall(_ subject: XDMSequence, _ arguments: [XDMSequence?],
                            _ env: XPathEnvironment) throws -> XDMSequence {
        // XPath 3.1 §3.2.2: "If the value of the base expression is not a
        // single function item, a type error is raised [err:XPTY0004]", and
        // so is an arity that is not the number of arguments, placeholders
        // included (xqhof8/9/11, fn-function-lookup-530; plan-0026 S4).
        guard subject.count == 1 else {
            throw XDMError(.XPTY0004, "a dynamic call needs a single function item, not \(subject.count) items")
        }
        if case .function(let f) = subject.first {
            guard f.arity == arguments.count else {
                throw XDMError(.XPTY0004, "a function of arity \(f.arity) called with \(arguments.count) arguments")
            }
            if arguments.contains(where: { $0 == nil }) {
                let arguments = try f.id.map { try FunctionLibrary.convertFixed(arguments, of: $0, env) } ?? arguments
                return [.function(XDMFunction(
                    name: nil,
                    arity: arguments.filter { $0 == nil }.count,
                    apply: { supplied in
                        var rest = supplied[...]
                        return try f.invoke(arguments.map { $0 ?? rest.popFirst() ?? [] })
                    }))]
            }
            return try f.invoke(arguments.map { $0 ?? [] })
        }
        guard arguments.count == 1, let argument = arguments[0] else {
            throw XDMError(.XPTY0004, "a map or array call takes one argument")
        }
        let expected: SequenceType
        if case .array = subject.first {
            expected = SequenceType(.atomic("integer"))
        } else {
            expected = SequenceType(.atomic("anyAtomicType"))
        }
        let converted = try Coercion.convert(argument, to: expected, function: QName(localName: "dynamic-call"),
                                             position: 1, in: env.functions)
        guard converted.count == 1, case .atomic(let key) = converted[0] else {
            throw XDMError(.XPTY0004, "a map or array call needs a single value")
        }
        return try lookup(subject, .keys([key]))
    }

    /// One operand of `||`, which is fn:concat (XPath 3.1 §3.6): atomized (a function
    /// item is FOTY0013), at most one item (XPTY0004), and the empty
    /// sequence the empty string (op-concat-18; plan-0026 S4).
    static func concatOperand(_ value: XDMSequence) throws -> String {
        let atoms = try value.atomized()
        guard atoms.count <= 1 else {
            throw XDMError(.XPTY0004, "an operand of || is a sequence of \(atoms.count) items")
        }
        return atoms.first.map { Item.atomic($0).stringValue } ?? ""
    }

    /// `map { k: v, … }` from evaluated keys and values. Duplicate keys
    /// in a CONSTRUCTOR are an error, unlike in map:merge where the
    /// caller chooses a policy.
    static func makeMap(_ entries: [(key: XDMSequence, value: XDMSequence)]) throws -> XDMSequence {
        var pairs: [(AtomicValue, XDMSequence)] = []
        var seen = Set<MapKey>()
        for entry in entries {
            guard let key = try entry.key.singletonAtomic() else {
                throw XDMError(.XPTY0004, "a map key must be a single atomic value")
            }
            pairs.append((key, entry.value))
        }
        for (key, _) in pairs where !seen.insert(MapKey(key)).inserted {
            throw XDMError(.XQDY0137, "duplicate key in map constructor")
        }
        return [.map(XDMMap(pairs))]
    }

    /// What a lookup asks for, its key expression already evaluated.
    enum LookupSelector {
        case wildcard
        case name(String)
        case position(Int)
        /// A parenthesized key expression's ATOMIZED value, every key
        /// in order: XPath 3.1 §3.11.3.1 — `$m?(1, 2)` is `$m(1), $m(2)`.
        /// The interpreter took only a singleton until 2026-10-26
        /// (plan-0014: QT3 prod/Lookup and UnaryLookup), and an empty
        /// key sequence still selects nothing.
        case keys([AtomicValue])
    }

    /// The selector for a key specifier, its expression evaluated by
    /// EVALUATE — the interpreter's `eval`, or a compiled closure.
    static func selector(_ key: XPathIR.LookupKey,
                         evaluate: (XPathIR) throws -> XDMSequence) throws -> LookupSelector {
        switch key {
        case .wildcard: return .wildcard
        case .name(let name): return .name(name)
        case .position(let n): return .position(n)
        case .expression(let expression): return .keys(try evaluate(expression).atomized())
        }
    }

    /// `E?K` once E and K are evaluated: for each map or array in the
    /// subject, in order, the values for each key, in order.
    static func lookup(_ subject: XDMSequence, _ selector: LookupSelector) throws -> XDMSequence {
        var out: XDMSequence = []
        for item in subject {
            switch item {
            case .map(let map):
                // spec:xpath-40#id-record-test “Record Types” (plan-0051): "A lookup expression that
                // attempts to access an entry in R using a key that is not one
                // of the defined field names in T raises a type error" — a
                // record's keys are its fields, and only a 4.0 run makes one
                if map.isRecord, case .name(let name) = selector, !map.contains(.string(name)) {
                    throw XDMError(.XPTY0004, "the record has no field \(name)")
                }
                // a labeled record's fields are its type's (plan-0130), which
                // a record a function returned need not all hold
                if let label = map.label, case .name(let name) = selector,
                   !BuiltInRecords.hasField(label, name) {
                    throw XDMError(.XPTY0004, "the fn:\(label) has no field \(name)")
                }
                switch selector {
                case .wildcard:
                    for (_, value) in map.entries { out.append(contentsOf: value) }
                case .name(let name):
                    out.append(contentsOf: map.get(.string(name)) ?? [])
                case .position(let n):
                    out.append(contentsOf: map.get(.number(.integer(BigInt(n)))) ?? [])
                case .keys(let keys):
                    for key in keys { out.append(contentsOf: map.get(key) ?? []) }
                }
            case .array(let array):
                switch selector {
                case .wildcard:
                    for member in array.members { out.append(contentsOf: member) }
                case .position(let n):
                    out.append(contentsOf: try array.get(n))
                case .name:
                    throw XDMError(.XPTY0004, "an array is looked up by position, not name")
                case .keys(let keys):
                    for key in keys { out.append(contentsOf: try array.get(try positionOf(key))) }
                }
            default:
                throw XDMError(.XPTY0004, "lookup applies to maps and arrays only")
            }
        }
        return out
    }

    static func positionOf(_ value: AtomicValue) throws -> Int {
        // an array is a function of an xs:integer: the function conversion
        // rules cast an xs:untypedAtomic key (XPath 3.1 §3.11.3.1, QT3
        // Lookup-021; plan-0038 S3)
        if case .untypedAtomic(let text) = value {
            guard let i = BigInt(decimal: text.xmlWhitespaceTrimmed) else {
                throw XDMError(.FORG0001, "the array position \"\(text)\" is not an xs:integer")
            }
            return try positionOf(.number(.integer(i)))
        }
        guard case .number(let n) = value.primitive,
              case .integer(let i) = n else {
            throw XDMError(.XPTY0004, "an array position must be an xs:integer")
        }
        guard let position = i.intValue else {
            throw XDMError(.FOAY0001, "array position \(i) is out of range")
        }
        return position
    }

    /// `function($a as T, …) as R { body }` (XPath 3.1 §3.1.7): a
    /// function item closing over ENV, the in-scope variables where it
    /// was written. Each argument is converted to its declared type and
    /// the result to the declared result type, by the function
    /// conversion rules (§3.1.5.2); the body runs with the parameters
    /// bound and the FOCUS ABSENT — `.` inside an inline function is
    /// XPDY0002, whatever the context outside it was. BODY is the
    /// interpreter's evaluation of the body or its compiled closure.
    static func inlineFunction(_ parameters: [XPathIR.InlineParameter], result: SequenceType?,
                               captured env: XPathEnvironment,
                               body: @escaping XPathClosure) -> XDMSequence {
        let name = QName(localName: "anonymous-function")
        let signature = FunctionSignature(
            parameters: parameters.map { $0.type ?? SequenceType(.anyItem, .zeroOrMore) },
            result: result ?? SequenceType(.anyItem, .zeroOrMore))
        return [.function(XDMFunction(
            name: nil,
            arity: parameters.count,
            declaredSignature: signature,
            apply: { arguments in
                var scope = env
                scope.contextItem = nil
                scope.contextPosition = 0
                scope.contextSize = 0
                for (index, (parameter, argument)) in zip(parameters, arguments).enumerated() {
                    scope.variables[parameter.name] = try parameter.type.map {
                        try Coercion.convert(argument, to: $0, function: name,
                                             position: index + 1, in: env.functions)
                    } ?? argument
                }
                let value = try body(scope)
                return try result.map {
                    try Coercion.convert(value, to: $0, function: name, position: 0, in: env.functions)
                } ?? value
            }))]
    }
}
