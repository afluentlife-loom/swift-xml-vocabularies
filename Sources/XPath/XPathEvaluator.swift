import Foundation
import XDM

/// Evaluate compiled XPath IR against an environment.
///
/// Structure carried across from the July port — one `switch` over the
/// IR head, per-case helpers for the non-trivial dispatch — because
/// that structure was the thing that port validated. What changed is
/// underneath it:
///
///  - **Every expression returns a sequence.** The July port returned
///    a value type that had `.empty` *and* `.sequence([])` as separate
///    representations of the empty sequence, plus a `fromSequence`
///    that collapsed singletons back to bare items. Two spellings of
///    empty is the exact shape of the engine's gap-32 "leaky boolean"
///    class; here there is one spelling, and no wrap/unwrap decision
///    at any call site.
///
///  - **Errors carry spec codes.** The July port threw descriptive
///    cases (`unboundVariable`, `typeMismatch`) with no codes at all,
///    which meant it could never be differentially tested against QT3
///    — the corpus asserts on codes. Every throw here is an `XDMError`
///    with the code the spec names, so the oracle can be attached.
public enum XPathEvaluator {

    public static func eval(_ ir: XPathIR,
                            _ env: XPathEnvironment) throws -> XDMSequence {
        // a run's trees are kept for the run (`NodeArena`): the host's, or
        // one made here, as XQueryModule makes one (cl plan-0364)
        guard env.nodeArena != nil else {
            var run = env
            run.nodeArena = NodeArena()
            return try eval(ir, run)
        }
        switch ir {

        // MARK: Primaries

        case .literal(let s):
            return [.atomic(.string(s))]
        case .number(let d):
            return [.atomic(.number(.double(d)))]
        case .integer(let i):
            return [.atomic(.number(.integer(BigInt(i))))]
        case .decimal(let d):
            return [.atomic(.number(.decimal(d)))]
        case .boolean(let b):
            return [.atomic(.boolean(b))]
        case .emptySequence:
            return []
        case .variable(let name):
            guard let value = try env.variables[name] ?? env.globalVariables?(name) else {
                throw XDMError(.XPST0008, "unbound variable: $\(name)")
            }
            return value
        case .malformed(let description):
            // A recovered tree is for looking at, not for running.
            throw XDMError(ErrorCode("XPST0003"),
                           "this expression did not parse: \(description)")
        case .extensionExpression(let form):
            return try form.evaluate(env)

        case .contextItem:
            // XPath 4.0: a context value that is not one item (a pipeline's)
            if env.contextItem == nil, let value = env.contextValue { return value }
            guard let item = env.contextItem else {
                // XPath 3.1 §2.1.2: absent context item is an error, not empty.
                throw XDMError(.XPDY0002, "context item is absent")
            }
            return [item]

        case .withDefaultCollation(let uri, let inner):
            // Lexical: the stamp rebinds the default collation for its
            // subtree only; a called stylesheet function's body carries
            // its own stamps.
            var scoped = env
            scoped.defaultCollationURI = uri
            scoped.defaultCollation = try Collation.resolve(uri)
            return try eval(inner, scoped)

        case .withXPath10Compatibility(let inner):
            var scoped = env
            scoped.xpath10Compatible = true
            return try eval(inner, scoped)

        case .withStaticBase(let uri, let inner):
            // Lexical too: the base where the expression was written.
            var scoped = env
            scoped.staticBaseURI = uri
            return try eval(inner, scoped)

        // MARK: Arithmetic (XPath 3.1 §3.5)

        case .add(let a, let b):        return try arithmetic(.add, a, b, env)
        case .subtract(let a, let b):   return try arithmetic(.subtract, a, b, env)
        case .multiply(let a, let b):   return try arithmetic(.multiply, a, b, env)
        case .divide(let a, let b):     return try arithmetic(.divide, a, b, env)
        case .integerDivide(let a, let b): return try arithmetic(.integerDivide, a, b, env)
        case .modulo(let a, let b):     return try arithmetic(.modulo, a, b, env)
        case .negate(let a):
            if env.xpath10Compatible {
                return [.atomic(.number(.double(-xpath10Number(try eval(a, env)))))]
            }
            guard let atom = try eval(a, env).singletonAtomic() else { return [] }
            return [.atomic(.number(try XSDNumber.negate(atom.asNumberForArithmetic())))]
        case .positive(let a):
            // op:numeric-unary-plus: the operand's number in its own
            // (promoted) type — the same door as negation without the
            // negation. untypedAtomic becomes xs:double, an xs:short
            // becomes xs:integer, and a string or a date is XPTY0004
            // (CL `eval-pos-ir` / `check-b2-unary-arith`).
            guard let atom = try eval(a, env).singletonAtomic() else { return [] }
            return [.atomic(.number(try atom.asNumberForArithmetic()))]

        // MARK: Value comparisons (XPath 3.1 §3.7.1)

        case .valueEqual(let a, let b):          return try valueCompare(.eq, a, b, env)
        case .valueNotEqual(let a, let b):       return try valueCompare(.ne, a, b, env)
        case .valueLessThan(let a, let b):       return try valueCompare(.lt, a, b, env)
        case .valueLessOrEqual(let a, let b):    return try valueCompare(.le, a, b, env)
        case .valueGreaterThan(let a, let b):    return try valueCompare(.gt, a, b, env)
        case .valueGreaterOrEqual(let a, let b): return try valueCompare(.ge, a, b, env)

        // MARK: General comparisons (XPath 3.1 §3.7.2)

        case .generalEqual(let a, let b):          return try generalCompare(.eq, a, b, env)
        case .generalNotEqual(let a, let b):       return try generalCompare(.ne, a, b, env)
        case .generalLessThan(let a, let b):       return try generalCompare(.lt, a, b, env)
        case .generalLessOrEqual(let a, let b):    return try generalCompare(.le, a, b, env)
        case .generalGreaterThan(let a, let b):    return try generalCompare(.gt, a, b, env)
        case .generalGreaterOrEqual(let a, let b): return try generalCompare(.ge, a, b, env)

        // MARK: Logical (XPath 3.1 §3.8) — short-circuit on EBV

        case .and(let a, let b):
            if try !eval(a, env).effectiveBooleanValue() { return [.atomic(.boolean(false))] }
            return [.atomic(.boolean(try eval(b, env).effectiveBooleanValue()))]
        case .or(let a, let b):
            if try eval(a, env).effectiveBooleanValue() { return [.atomic(.boolean(true))] }
            return [.atomic(.boolean(try eval(b, env).effectiveBooleanValue()))]

        // MARK: Conditional (XPath 3.1 §3.12)

        case .if(let condition, let thenIR, let elseIR):
            return try eval(condition, env).effectiveBooleanValue()
                ? eval(thenIR, env)
                : eval(elseIR, env)

        // MARK: Range (XPath 3.1 §3.4.1)

        case .range(let lowIR, let highIR):
            guard let lowAtom = try eval(lowIR, env).singletonAtomic(),
                  let highAtom = try eval(highIR, env).singletonAtomic() else {
                return []   // empty operand => empty sequence
            }
            return try range(lowAtom, highAtom)

        // MARK: Sequence constructor (`,`)

        case .sequence(let parts):
            var out: XDMSequence = []
            for part in parts {
                out.append(contentsOf: try eval(part, env))
            }
            return out

        // MARK: Binding expressions

        case .let(let bindings, let body):
            var scope = env
            for binding in bindings {
                scope.variables[binding.name] = try binding.bind(try eval(binding.value, scope), in: scope.functions)
            }
            return try eval(body, scope)

        case .for(let bindings, let body):
            return try evaluateFor(bindings, body, env)

        case .some(let bindings, let body):
            return [.atomic(.boolean(try quantify(.some, bindings, body, env)))]
        case .every(let bindings, let body):
            return [.atomic(.boolean(try quantify(.every, bindings, body, env)))]

        // MARK: Paths, steps, predicates

        case .path(let steps):
            return try evalPath(steps, env)

        case .step:
            // A bare step is a one-step relative path.
            return try evalPath([ir], env)

        case .root:
            guard let item = env.contextItem, case .node(let n) = item else {
                throw XDMError(.XPDY0002, "`/` with no context node")
            }
            // XPath 3.1 §3.3.1.1: `/' is root() treated as a document
            // node; a parentless element's tree has none (XPDY0050, QT3
            // K2-NodeTest-28; plan-0038 S2)
            guard n.root.nodeKind == .document else {
                throw XDMError(.XPDY0050, "the root of the context node's tree is not a document node")
            }
            return [.node(n.root)]

        case .filter(let primary, let predicates):
            var items = try eval(primary, env)
            for predicate in predicates {
                items = try applyPredicateToItems(predicate, items, env)
            }
            return items

        // MARK: Node comparisons and set operators

        case .nodeIs(let a, let b), .nodePrecedes(let a, let b), .nodeFollows(let a, let b):
            return try evalNodeComparison(ir, a, b, env)

        case .union(let a, let b), .intersect(let a, let b), .except(let a, let b):
            return try evalSetOperator(ir, a, b, env)

        // MARK: Functions and the operators defined in terms of them

        case .functionCall(let id, let argumentIRs):
            // XPath 3.1 §3.1.5.1: an argument list containing `?` is not a call.
            // It is a partial application — the supplied arguments are
            // bound now, the placeholders become the parameters of a
            // function item of the remaining arity, and the item keeps
            // the id so that `fn:function-name` and a typed function
            // test still answer for it.
            if argumentIRs.contains(where: { if case .argumentPlaceholder = $0
                                             { return true } else { return false } }) {
                let bound = try argumentIRs.map { ir -> XDMSequence? in
                    if case .argumentPlaceholder = ir { return nil }
                    return try eval(ir, env)
                }
                return try partialApplication(id, bound: bound, env)
            }
            let arguments = try argumentIRs.map { try eval($0, env) }
            return try FunctionLibrary.invoke(id, arguments: arguments, env)

        case .argumentPlaceholder:
            // Reachable only if `?` escaped an argument list — the
            // parser puts it nowhere else, and inventing a value here
            // would hide that.
            throw XDMError(.XPST0003,
                           "`?` is only an argument placeholder inside a call")

        // MARK: Maps and arrays (XPath 3.1 §3.11)

        case .mapConstructor(let entries):
            return try makeMap(try entries.map { (key: try eval($0.key, env), value: try eval($0.value, env)) })

        case .squareArray(let members):
            // Each expression is ONE member, whatever its arity —
            // `[(1,2)]` is a one-member array.
            return [.array(XDMArray(try members.map { try eval($0, env) }))]

        case .curlyArray(let body):
            // Each ITEM becomes its own member.
            return [.array(XDMArray(try eval(body, env).map { [$0] }))]

        case .lookup(let target, let key):
            // spec:xpath-40#id-postfix-lookup “Postfix Lookup Expressions”: "If $V is a
            // JNode then the result (by recursive application of these
            // rules) is the value of for $v in jvalue($V) return $v?KS"
            // (plan-0053; only a 4.0 evaluation holds a JNode)
            let subject = JNodeCoercion.splice(try eval(target, env)) { _ in false }
            return try lookup(subject, try selector(key) { try eval($0, env) })

        case .inlineFunction(let parameters, let result, let body):
            return inlineFunction(parameters, result: result, captured: env) { try eval(body, $0) }

        case .namedFunctionRef(let id, let arity):
            // No check here: the reference was resolved at parse, and
            // XPath 3.1 §3.1.6's "an unresolvable reference is a static error" is
            // therefore satisfied before evaluation begins rather than
            // by raising at the reference.
            return [.function(FunctionLibrary.functionItem(id, arity: arity, env))]

        case .dynamicCall(let target, let arguments):
            // Same syntax, three item kinds: only the value decides
            // which is meant (dynamicCall).
            // spec:xpath-40#id-eval-dynamic-function-call “Evaluating Dynamic Function Calls”: "the coercion rules are applied to the
            // result with a required type of function(*)*" — a JNode, which
            // matches no function type, is its jvalue (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”; plan-0053)
            let subject = JNodeCoercion.splice(try eval(target, env)) { _ in false }
            let values = try arguments.map { ir -> XDMSequence? in
                if case .argumentPlaceholder = ir { return nil }
                return try eval(ir, env)
            }
            // spec:xpath-40#id-eval-dynamic-function-call “Evaluating Dynamic Function Calls” (plan-0051): "The result of the dynamic
            // function call is the sequence concatenation of the results of
            // applying each function item individually, retaining order" —
            // a 4.0 run only; 3.1 wants one function item
            if env.language == .xpath40, subject.count != 1 {
                return try subject.flatMap { try dynamicCall([$0], values, env) }
            }
            return try dynamicCall(subject, values, env)

        case .instanceOf(let expression, let type):
            // A type NAME that does not exist is a static error —
            // XPST0051 — not a match that happens to fail. Without the
            // check, `instance of xs:NMTOKENS` quietly answered false,
            // which is indistinguishable from a correct negative and
            // therefore the worse of the two wrong answers.
            try type.requireKnownType()
            // Type MATCHING only — no coercion, no atomization. The
            // question is what the value already is.
            // `in: env.functions` — a typed function test asks about
            // a ROW, so the question needs the space that numbered it.
            // Without it, `my:abs#1 instance of function(numeric?) as
            // numeric?` answers by arity alone.
            return [.atomic(.boolean(type.matches(try eval(expression, env),
                                                  in: env.functions)))]

        case .treatAs(let expression, let type):
            // An ASSERTION. The value is returned UNCHANGED when it
            // matches — `treat as` exists to narrow a static type, not
            // to convert anything, and converting here would make it a
            // silent `cast as`.
            try type.requireKnownType()
            let value = try eval(expression, env)
            guard type.matches(value, in: env.functions) else {
                throw XDMError(.XPDY0050, "treat as: value does not match the required type")
            }
            return value

        case .castAs(let expression, let type):
            try requireCastTarget(type)
            return try cast(try eval(expression, env), to: type, namespaces: env.staticNamespaces)

        case .castableAs(let expression, let type):
            try requireCastTarget(type)
            // The QUESTION, not the value: a failed cast here is the
            // answer `false`, not an error to propagate. Only a static
            // error (an unknown type, checked above) still raises.
            // The operand's own errors are not the question either: they
            // propagate (`concat("2007-01-3", 1 div 0) castable as xs:date`
            // is FOAR0001, not false).
            let operand = try eval(expression, env)
            do {
                _ = try cast(operand, to: type, namespaces: env.staticNamespaces)
                return [.atomic(.boolean(true))]
            } catch {
                return [.atomic(.boolean(false))]
            }

        case .stringConcat(let a, let b):
            // XPath 3.1 §3.6: `A || B` is fn:concat(A, B), and concat treats
            // the empty sequence as the empty string rather than
            // propagating it — the one place empty does NOT win.
            return [.atomic(.string(try concatOperand(eval(a, env)) + concatOperand(eval(b, env))))]

        case .simpleMap(let a, let b):
            // XPath 3.1 §3.15: evaluate B once per item of A, with that item as
            // the focus, and concatenate. Position and size come from
            // A, which is what makes `(1,2,3) ! position()` work.
            let source = try eval(a, env)
            var out: XDMSequence = []
            for (index, item) in source.enumerated() {
                var scope = env
                scope.contextItem = item
                scope.contextPosition = index + 1
                scope.contextSize = source.count
                out.append(contentsOf: try eval(b, scope))
            }
            return out

        case .pipeline(let a, let b):
            // spec:xpath-40#id-pipeline-operator “Pipeline operator”: "Expression E1 is evaluated to a sequence S.
            // S then serves in turn to provide an inner fixed focus (with the
            // context value set to S) for an evaluation of E2"; "Unlike the
            // … Simple map operator (!), the result of E1 is bound just once
            // and as a whole to the context value."
            let value = try eval(a, env)
            var scope = env
            if value.count == 1 {
                scope.contextItem = value[0]
            } else {
                scope.contextItem = nil
                scope.contextValue = value
            }
            scope.contextPosition = 1
            scope.contextSize = 1
            return try eval(b, scope)

        case .butWith(let a, let b):
            return try butWith(a, b, env)
        }
    }

    /// `A but with B`, spec:xpath-40#id-with-expression “The but with
    /// Operator”: "The required type for the left hand operand is record(*),
    /// and for the right hand operand, map(*). In both cases the supplied
    /// value will be coerced to the required type by applying the coercion
    /// rules." … "If R is the label of the left-hand operand, then the effect
    /// of the expression $A but with $B is equivalent to: let $temp as R :=
    /// map:merge(($A, $B), {'duplicates':'use-last'}) return $temp". As the
    /// CL engine's EVAL-BUT-WITH: left first, record(*) admitting a labeled
    /// record alone (a plain map is XPTY0004); B's entries replace A's, key
    /// and value; the unlabeled merge coerced to R as a let binding's value
    /// is, which labels it R and refuses with XPTY0004 a key no field of R
    /// names or a value its field's type does not admit. The engine leaves
    /// A's %fixed fields out of the merge; this port's labeled records are
    /// F&O 4.0's built-in ones, which declare none (cl plan-0347).
    static func butWith(_ a: XPathIR, _ b: XPathIR, _ env: XPathEnvironment) throws -> XDMSequence {
        let operation = QName(localName: "but with")
        let left = try Coercion.convert(try eval(a, env), to: SequenceType(.record(nil)), function: operation,
                                        position: 1, in: env.functions)
        let right = try Coercion.convert(try eval(b, env), to: SequenceType(.map(key: nil, value: nil)),
                                         function: operation, position: 2, in: env.functions)
        guard case .map(let record)? = left.first, let label = record.label, case .map(let changes)? = right.first else {
            throw XDMError(.XPTY0004, "but with: the left operand is not a labeled record")
        }
        var merged = XDMMap()
        for (key, value) in record.entries { merged = merged.put(key.value, value) }
        for (key, value) in changes.entries { merged = merged.put(key.value, value) }
        return try Coercion.convert([.map(merged)], to: SequenceType(.labeledRecord(label)), function: operation,
                                    position: 1, in: env.functions)
    }

    /// `to` over its two atomized operands (XPath 3.1 §3.4.1), once
    /// each is known to be present: both engines call this.
    static func range(_ lowAtom: AtomicValue, _ highAtom: AtomicValue) throws -> XDMSequence {
        // untypedAtomic converts to the required type rather than
        // being rejected: `xs:untypedAtomic("1") to 3` is a range,
        // not a type error. The conversion is the general rule for
        // untypedAtomic operands, and skipping it here made `to`
        // the one operator that did not follow it.
        // Bounds are BigInt: xs:integer is unbounded, and a range far
        // from zero can still be short (`1000000000000000000000 to
        // 1000000000000000000003` is four integers; QT3 RangeExpr-409).
        // Until plan-0019 S2 an endpoint past Int64 was XPDY0130.
        let low = try rangeBound(lowAtom)
        let high = try rangeBound(highAtom)
        return try materialisedRange(low, high)
    }

    /// One bound of `to`, as an xs:integer.
    static func rangeBound(_ atom: AtomicValue) throws -> BigInt {
            switch atom {
            case .number(.integer(let i)):
                return i
            case .untypedAtomic(let text):
                guard let parsed = BigInt(decimal: text.xmlWhitespaceTrimmed) else {
                    throw XDMError(.FORG0001,
                                   "untypedAtomic \"\(text)\" is not an xs:integer")
                }
                return parsed
            default:
                throw XDMError(.XPTY0004, "'to' requires xs:integer operands")
            }
    }

    /// The members of LOW to HIGH, within the materialisation limit.
    static func materialisedRange(_ low: BigInt, _ high: BigInt) throws -> XDMSequence {
        guard low <= high else { return [] }
        // The length is computed BEFORE the allocation, and in BigInt,
        // so neither it nor the allocation can overflow — a declared
        // limit, not the crash it exists to prevent.
        let limit = EvaluationLimits.maximumMaterialisedRangeLength
        guard let length = (high - low).int64Value, length < Int64(limit) else {
            throw XDMError(.XPDY0130,
                           "a range of \(low) to \(high) exceeds this "
                           + "implementation's limit of "
                           + "\(limit) "
                           + "materialised items")
        }
        if let l = low.int64Value, let h = high.int64Value {
            return (l...h).map { .atomic(.number(.integer(BigInt($0)))) }
        }
        var out: XDMSequence = []
        out.reserveCapacity(Int(length) + 1)
        var value = low
        let one = BigInt(1)
        while value <= high {
            out.append(.atomic(.number(.integer(value))))
            value = value + one
        }
        return out
    }

    /// Predicates over an arbitrary item sequence (postfix `E[p]`),
    /// as opposed to over the node list of an axis step.
    static func applyPredicateToItems(_ predicate: XPathIR,
                                      _ items: XDMSequence,
                                      _ env: XPathEnvironment) throws -> XDMSequence {
        try applyPredicateToItems(items, env) { try eval(predicate, $0) }
    }

    /// The same, with the predicate as anything that evaluates in a
    /// focus — the closure compiler's predicates come through here.
    static func applyPredicateToItems(_ items: XDMSequence,
                                      _ env: XPathEnvironment,
                                      _ predicate: (XPathEnvironment) throws -> XDMSequence)
        throws -> XDMSequence {
        var kept: XDMSequence = []
        for (index, item) in items.enumerated() {
            var scope = env
            scope.contextItem = item
            scope.contextPosition = index + 1
            scope.contextSize = items.count
            if try predicateSelects(try predicate(scope), at: index + 1, language40: env.language == .xpath40) {
                kept.append(item)
            }
        }
        return kept
    }

    // MARK: - Arithmetic

    enum ArithOp { case add, subtract, multiply, divide, integerDivide, modulo }

    /// One arithmetic entry point for both the numeric tower and the
    /// date/time family.
    ///
    /// The operation is passed as a VALUE rather than as a closure
    /// over `XSDNumber` — which is what the first version did, and it
    /// could not be extended: temporal arithmetic is not a function of
    /// two numbers. `date - date` is a duration, and the operator has
    /// to be inspectable to route it.
    static func arithmetic(_ op: ArithOp,
                           _ a: XPathIR,
                           _ b: XPathIR,
                           _ env: XPathEnvironment) throws -> XDMSequence {
        // XPath 1.0 compatibility mode (§3.5): each operand is its first
        // item as fn:number gives it — an empty one is NaN — and the
        // operation is on xs:double (backwards-015, -016, -027)
        if env.xpath10Compatible {
            let left = xpath10Number(try eval(a, env)), right = xpath10Number(try eval(b, env))
            return try arithmetic(op, .number(.double(left)), .number(.double(right)),
                                  implicitTimezone: env.implicitTimezone)
        }
        // XPath 3.1 §3.5: an empty atomized operand makes the RESULT empty.
        // Not zero, not an error — the engine reached this same rule
        // at gap 33, driven by the empty column of its law table.
        guard let left = try eval(a, env).singletonAtomic(),
              let right = try eval(b, env).singletonAtomic() else {
            return []
        }
        return try arithmetic(op, left, right, implicitTimezone: env.implicitTimezone)
    }

    /// The operation on two present operands — both engines call this.
    static func arithmetic(_ op: ArithOp,
                           _ left: AtomicValue,
                           _ right: AtomicValue,
                           implicitTimezone: TimezoneOffset) throws -> XDMSequence {
        if DateTimeComparison.isTemporal(left) || DateTimeComparison.isTemporal(right) {
            return [.atomic(try temporalArithmetic(op, left, right,
                                                   implicitTimezone: implicitTimezone))]
        }
        let result = try numericOperation(op)(try left.asNumberForArithmetic(),
                                              try right.asNumberForArithmetic())
        return [.atomic(.number(result))]
    }

    private static func numericOperation(_ op: ArithOp)
        -> (XSDNumber, XSDNumber) throws -> XSDNumber {
        switch op {
        case .add: return XSDNumber.add
        case .subtract: return XSDNumber.subtract
        case .multiply: return XSDNumber.multiply
        case .divide: return XSDNumber.divide
        case .integerDivide: return XSDNumber.integerDivide
        case .modulo: return XSDNumber.modulo
        }
    }

    /// The date/time arithmetic table (F&O 3.1 §9.7). Combinations not
    /// listed are XPTY0004 rather than a guess — `date + date` and
    /// `dateTime * 2` genuinely have no meaning.
    static func temporalArithmetic(_ op: ArithOp,
                                   _ a: AtomicValue,
                                   _ b: AtomicValue,
                                   implicitTimezone: TimezoneOffset) throws -> AtomicValue {
        // F&O 3.1 §9.4-9.7: the operators are defined on the two
        // subtypes; an xs:duration that is neither is XPTY0004 (QT3
        // cbcl-plus-002 and its kin; plan-0038 S2)
        for case .duration(let d) in [a, b] where d.kind == .duration {
            throw XDMError(.XPTY0004, "arithmetic on an xs:duration that is neither a dayTime- nor a yearMonthDuration")
        }
        switch (op, a, b) {

        // Differences yield a dayTimeDuration.
        case (.subtract, .dateTime(let x), .dateTime(let y)):
            return .duration(try DateTimeArithmetic.subtract(x, y, implicitTimezone: implicitTimezone))
        case (.subtract, .date(let x), .date(let y)):
            return .duration(try DateTimeArithmetic.subtract(
                XSDDateTime(year: x.year, month: x.month, day: x.day, timezone: x.timezone),
                XSDDateTime(year: y.year, month: y.month, day: y.day, timezone: y.timezone),
                implicitTimezone: implicitTimezone))
        case (.subtract, .time(let x), .time(let y)):
            return .duration(XSDDuration(
                kind: .dayTimeDuration,
                seconds: try x.timelineSeconds(implicitTimezone: implicitTimezone)
                    - y.timelineSeconds(implicitTimezone: implicitTimezone)))

        // Shifting a point in time by a duration.
        case (.add, .dateTime(let x), .duration(let d)),
             (.add, .duration(let d), .dateTime(let x)):
            return .dateTime(try DateTimeArithmetic.adding(d, to: x,
                                                           implicitTimezone: implicitTimezone))
        case (.subtract, .dateTime(let x), .duration(let d)):
            return .dateTime(try DateTimeArithmetic.adding(negated(d), to: x,
                                                           implicitTimezone: implicitTimezone))

        case (.add, .date(let x), .duration(let d)), (.add, .duration(let d), .date(let x)):
            return .date(try shiftDate(x, by: d, implicitTimezone: implicitTimezone))
        case (.subtract, .date(let x), .duration(let d)):
            return .date(try shiftDate(x, by: negated(d), implicitTimezone: implicitTimezone))

        case (.add, .time(let x), .duration(let d)), (.add, .duration(let d), .time(let x)):
            return .time(try shiftTime(x, by: d))
        case (.subtract, .time(let x), .duration(let d)):
            return .time(try shiftTime(x, by: negated(d)))

        // Duration algebra.
        case (.add, .duration(let x), .duration(let y)):
            return .duration(try DateTimeArithmetic.add(x, y))
        case (.subtract, .duration(let x), .duration(let y)):
            return .duration(try DateTimeArithmetic.subtract(x, y))
        case (.multiply, .duration(let d), .number(let n)),
             (.multiply, .number(let n), .duration(let d)):
            return .duration(try DateTimeArithmetic.multiply(d, by: n))
        case (.divide, .duration(let d), .number(let n)):
            return .duration(try DateTimeArithmetic.divide(d, by: n))
        case (.divide, .duration(let x), .duration(let y)):
            return .number(try DateTimeArithmetic.divide(x, by: y))

        default:
            throw XDMError(.XPTY0004,
                           "this arithmetic is not defined for the date/time family")
        }
    }

    private static func negated(_ d: XSDDuration) -> XSDDuration {
        XSDDuration(kind: d.kind, months: -d.months, seconds: -d.seconds)
    }

    private static func shiftDate(_ date: XSDDate,
                                  by duration: XSDDuration,
                                  implicitTimezone: TimezoneOffset) throws -> XSDDate {
        try DateTimeArithmetic.adding(
            duration,
            to: XSDDateTime(year: date.year, month: date.month, day: date.day,
                            timezone: date.timezone),
            implicitTimezone: implicitTimezone).asDate
    }

    /// Adding to a time WRAPS within the day — 23:00 + PT2H is 01:00,
    /// not a date. There is no day to carry into.
    private static func shiftTime(_ time: XSDTime, by duration: XSDDuration) throws -> XSDTime {
        guard duration.months == 0 else {
            throw XDMError(.XPTY0004, "cannot add a yearMonth duration to xs:time")
        }
        return try DateTimeArithmetic.addingSeconds(
            duration.seconds,
            to: XSDDateTime(year: 1972, month: 12, day: 31,
                            hour: time.hour, minute: time.minute, second: time.second,
                            timezone: time.timezone)).asTime
    }

    // MARK: - Comparisons

    public enum CompareOp { case eq, ne, lt, le, gt, ge }

    /// Value comparison: strict in presence and in cardinality.
    /// Either operand empty => the empty sequence (`xs:boolean?`),
    /// never false. More than one item => XPTY0004.
    private static func valueCompare(_ op: CompareOp,
                                     _ a: XPathIR,
                                     _ b: XPathIR,
                                     _ env: XPathEnvironment) throws -> XDMSequence {
        guard let left = try eval(a, env).singletonAtomic(),
              let right = try eval(b, env).singletonAtomic() else {
            return []
        }
        return [.atomic(.boolean(try valueCompareAtoms(op, left, right,
                                                       implicitTimezone: env.implicitTimezone,
                                                       collation: env.defaultCollation,
                                                       allTypesOrdered: env.language == .xpath40)))]
    }

    /// A value comparison's operands (XPath 3.1 §3.7.1): an xs:untypedAtomic
    /// is compared as an xs:string — so against a number it is XPTY0004,
    /// not the promotion compareAtoms lends to its other callers (plan-0019
    /// S4, K-ValCompTypeChecking-16…29).
    public static func valueCompareAtoms(_ op: CompareOp, _ a: AtomicValue, _ b: AtomicValue,
                                  implicitTimezone: TimezoneOffset,
                                  collation: Collation = .codepoint,
                                  allTypesOrdered: Bool = false) throws -> Bool {
        func asString(_ v: AtomicValue) -> AtomicValue {
            if case .untypedAtomic(let s) = v { return .string(s) }
            return v
        }
        return try compareAtoms(op, asString(a), asString(b), implicitTimezone: implicitTimezone,
                                collation: collation, allTypesOrdered: allTypesOrdered)
    }

    /// A general comparison's pair (XPath 3.1 §3.7.2): an xs:untypedAtomic
    /// against a number is cast to xs:double, against another untypedAtomic
    /// or a string compared as a string, and against anything else cast to
    /// that operand's dynamic type — `xs:untypedAtomic("false") = false()`
    /// is true, `xs:untypedAtomic("1999") = xs:yearMonthDuration("P1999Y")`
    /// is FORG0001.
    /// NAMESPACES resolve a prefix when an xs:untypedAtomic is cast to an
    /// xs:QName (the static context's; QT3 GenCompEq-22; plan-0038 S6).
    static func generalOperands(_ a: AtomicValue, _ b: AtomicValue,
                                namespaces: [String: String] = [:]) throws -> (AtomicValue, AtomicValue) {
        func convert(_ untyped: String, against other: AtomicValue) throws -> AtomicValue {
            // The binary types are carried as annotated strings: by name first.
            if let binary = other.derivedTypeName, binary == "hexBinary" || binary == "base64Binary",
               case .atomic(let v)? = try Constructors.construct(binary, [.atomic(.untypedAtomic(untyped))]).first {
                return v
            }
            switch other.primitive {
            case .untypedAtomic, .string: return .string(untyped)
            case .number: return try Constructors.construct("double", [.atomic(.untypedAtomic(untyped))]).first
                .flatMap { if case .atomic(let v) = $0 { return v } else { return nil } } ?? .untypedAtomic(untyped)
            default:
                guard case .atomic(let v)? = try Constructors.construct(other.xsdTypeName, [.atomic(.untypedAtomic(untyped))],
                                                                        namespaces: namespaces).first else {
                    return .untypedAtomic(untyped)
                }
                return v
            }
        }
        switch (a, b) {
        case (.untypedAtomic(let x), .untypedAtomic(let y)): return (.string(x), .string(y))
        case (.untypedAtomic(let x), _): return (try convert(x, against: b), b)
        case (_, .untypedAtomic(let y)): return (a, try convert(y, against: a))
        default: return (a, b)
        }
    }

    /// General comparison: existential over the Cartesian product, in
    /// order; the first pair that raises raises.
    private static func generalCompare(_ op: CompareOp,
                                       _ a: XPathIR,
                                       _ b: XPathIR,
                                       _ env: XPathEnvironment) throws -> XDMSequence {
        if env.xpath10Compatible {
            return [.atomic(.boolean(try xpath10Compare(op, try eval(a, env), try eval(b, env),
                                                         env)))]
        }
        if case .range(let low, let high) = a, !b.isRange {
            return try rangeCompare(op, rangeOnLeft: true, try eval(low, env), try eval(high, env), try eval(b, env),
                                    implicitTimezone: env.implicitTimezone, collation: env.defaultCollation)
        }
        if case .range(let low, let high) = b, !a.isRange {
            return try rangeCompare(op, rangeOnLeft: false, try eval(low, env), try eval(high, env), try eval(a, env),
                                    implicitTimezone: env.implicitTimezone, collation: env.defaultCollation)
        }
        return try generalCompare(op, try eval(a, env).atomized(), try eval(b, env).atomized(),
                                  implicitTimezone: env.implicitTimezone, collation: env.defaultCollation,
                                  namespaces: env.staticNamespaces, allTypesOrdered: env.language == .xpath40)
    }

    /// A general comparison between `LOW to HIGH` and OTHER: one xs:integer
    /// against a non-empty range is decided by the range's bounds, the
    /// existential's extreme member — the CL engine's
    /// %RANGE-GENERAL-COMPARE and %INTEGER-VS-BOUNDS (QT3 RangeExpr-409d:
    /// an integer against a range of 5×10^11, past the materialisation
    /// limit; plan-0026 S5). Anything else takes the general path, the
    /// range materialised as before. Both engines call this.
    static func rangeCompare(_ op: CompareOp, rangeOnLeft: Bool, _ lowValue: XDMSequence, _ highValue: XDMSequence,
                             _ other: XDMSequence, implicitTimezone: TimezoneOffset,
                             collation: Collation = .codepoint) throws -> XDMSequence {
        guard let lowAtom = try lowValue.singletonAtomic(), let highAtom = try highValue.singletonAtomic() else {
            return try generalCompare(op, [], try other.atomized(), implicitTimezone: implicitTimezone, collation: collation)
        }
        let low = try rangeBound(lowAtom), high = try rangeBound(highAtom)
        let atoms = try other.atomized()
        if low <= high, atoms.count == 1, case .number(.integer(let v)) = atoms[0].primitive {
            // with the range on the LEFT, `i op v' is `v (mirror op) i'
            let mirrored: CompareOp
            switch op {
            case .lt: mirrored = rangeOnLeft ? .gt : .lt
            case .le: mirrored = rangeOnLeft ? .ge : .le
            case .gt: mirrored = rangeOnLeft ? .lt : .gt
            case .ge: mirrored = rangeOnLeft ? .le : .ge
            default: mirrored = op
            }
            let holds: Bool
            switch mirrored {
            case .eq: holds = low <= v && v <= high
            case .ne: holds = low < high || v != low
            case .lt: holds = v < high
            case .le: holds = v <= high
            case .gt: holds = v > low
            case .ge: holds = v >= low
            }
            return [.atomic(.boolean(holds))]
        }
        let members = try materialisedRange(low, high).atomized()
        return rangeOnLeft
            ? try generalCompare(op, members, atoms, implicitTimezone: implicitTimezone, collation: collation)
            : try generalCompare(op, atoms, members, implicitTimezone: implicitTimezone, collation: collation)
    }

    /// The existential over two atomized operands — both engines call
    /// this.
    static func generalCompare(_ op: CompareOp,
                               _ lefts: [AtomicValue],
                               _ rights: [AtomicValue],
                               implicitTimezone: TimezoneOffset,
                               collation: Collation = .codepoint,
                               namespaces: [String: String] = [:],
                               allTypesOrdered: Bool = false) throws -> XDMSequence {
        // XPath 3.1 §3.7.2 lets a pair that compares TRUE mask an error raised by
        // some other pair — an existential is satisfied by one witness,
        // and the spec makes the order implementation-dependent. It
        // does NOT let the error disappear when there is no witness.
        //
        // `try?` in the loop condition did exactly that: every failure
        // became "this pair does not match", so comparing dates beyond
        // the declared year range answered FALSE where FODT0001 was
        // required, and a genuine XPTY0004 between incomparable types
        // would have been swallowed the same way. An error held and
        // re-raised only if nothing matched kept the permitted masking
        // and dropped the impermissible kind.
        //
        // Now the pairs are taken IN ORDER, left by left, and the first
        // error is raised as it occurs, as the CL engine does: a true
        // pair found first still answers true (`(1, "x") = 1`), but a
        // later one no longer hides an earlier XPTY0004 (QT3
        // K-GenCompEq-23, whose only accepted answer is the error;
        // plan-0026 S4).
        for left in lefts {
            for right in rights {
                let (x, y) = try generalOperands(left, right, namespaces: namespaces)
                if try compareAtoms(op, x, y, implicitTimezone: implicitTimezone, collation: collation,
                                    allTypesOrdered: allTypesOrdered) {
                    return [.atomic(.boolean(true))]
                }
            }
        }
        return [.atomic(.boolean(false))]
    }

    /// Internal rather than private since 2026-09-11: fn:sort and
    /// array:sort are defined by `lt` on their keys (F&O 3.1 §16.2.6,
    /// F&O 3.1 §17.3.17) and must refuse the same incomparable pairs the
    /// operator refuses, so they ask this door rather than keep a
    /// second opinion about what is comparable.
    ///
    /// COLLATION compares the strings (XPath 3.1 §3.7.1: "the default
    /// collation" — what an `[xsl:]default-collation` stamp binds; the
    /// codepoint collation unless one is declared). Comparisons ignored it
    /// until plan-0028 S3 (collations-0108, -0121).
    // MARK: - XPath 1.0 compatibility mode

    /// fn:number of a value's first item (XPath 3.1 §3.5, §3.1.5.2 in
    /// compatibility mode): NaN for an empty value or one that is not a
    /// number's lexical form.
    public static func xpath10Number(_ value: XDMSequence) -> Double {
        guard let first = value.first, let atom = try? [first].atomized().first else { return .nan }
        switch atom.primitive {
        case .number(let n): return n.asDoublePublic
        case .boolean(let b): return b ? 1 : 0
        default:
            let text = Item.atomic(atom).stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            switch text {
            case "INF": return .infinity
            case "-INF": return -.infinity
            default:
                guard !text.isEmpty, text.allSatisfy({ "0123456789.-+eE".contains($0) }) else { return .nan }
                return Double(text) ?? .nan
            }
        }
    }

    /// A general comparison in compatibility mode (XPath 2.0 §3.5.2, as
    /// XPath 3.1 §3.7.2 keeps it): a single boolean makes the other operand its
    /// effective boolean value; then, over the atomized operands, `<` `<=`
    /// `>` `>=` compare as numbers, and `=` `!=` as numbers when either
    /// value is numeric, else as strings (or untypedAtomic cast to the
    /// other's type, as in 2.0).
    static func xpath10Compare(_ op: CompareOp, _ left: XDMSequence, _ right: XDMSequence,
                               _ env: XPathEnvironment) throws -> Bool {
        func singleBoolean(_ value: XDMSequence) -> Bool? {
            if value.count == 1, case .atomic(.boolean(let b)) = value[0] { return b }
            return nil
        }
        if let b = singleBoolean(left) {
            return try compareAtoms(op, .boolean(b), .boolean(try right.effectiveBooleanValue()),
                                    implicitTimezone: env.implicitTimezone)
        }
        if let b = singleBoolean(right) {
            return try compareAtoms(op, .boolean(try left.effectiveBooleanValue()), .boolean(b),
                                    implicitTimezone: env.implicitTimezone)
        }
        let lefts = try left.atomized(), rights = try right.atomized()
        let ordering = [CompareOp.lt, .le, .gt, .ge].contains(op)
        for x in lefts {
            for y in rights {
                func numeric(_ v: AtomicValue) -> Bool { if case .number = v.primitive { return true }; return false }
                if ordering || numeric(x) || numeric(y) {
                    let p = xpath10Number([.atomic(x)]), q = xpath10Number([.atomic(y)])
                    if try compareAtoms(op, .number(.double(p)), .number(.double(q)),
                                        implicitTimezone: env.implicitTimezone) { return true }
                    continue
                }
                let (a, b) = try generalOperands(x, y)
                if (try? compareAtoms(op, a, b, implicitTimezone: env.implicitTimezone,
                                      collation: env.defaultCollation)) == true { return true }
            }
        }
        return false
    }

    /// Two atomic values in `lt`'s order under COLLATION — `orderedSame`
    /// where `eq` holds — for a host's sort (xsl:sort, XSLT 3.0 §13.1.3:
    /// "the values are compared using the lt operator"). XPTY0004 where
    /// `lt` cannot compare them; the host names its own error.
    public static func order(_ a: AtomicValue, _ b: AtomicValue, collation: Collation,
                             implicitTimezone: TimezoneOffset = 0) throws -> ComparisonResult {
        if try compareAtoms(.eq, a, b, implicitTimezone: implicitTimezone, collation: collation) {
            return .orderedSame
        }
        return try compareAtoms(.lt, a, b, implicitTimezone: implicitTimezone, collation: collation)
            ? .orderedAscending : .orderedDescending
    }

    /// Two strings under COLLATION: the codepoint collation by code point
    /// (plan-0026 S4: Swift's String == and < are canonical equivalence and
    /// NFC order), or the collation's own.
    public static func ordering(_ x: String, _ y: String, _ collation: Collation) -> ComparisonResult {
        guard collation != .codepoint else { return Collation.codepointOrder(x, y) }
        let c = collation.compare(x, y)
        return c == 0 ? .orderedSame : (c < 0 ? .orderedAscending : .orderedDescending)
    }

    static func compareAtoms(_ op: CompareOp,
                                     _ a: AtomicValue,
                                     _ b: AtomicValue,
                                     implicitTimezone: TimezoneOffset,
                                     collation: Collation = .codepoint,
                                     allTypesOrdered: Bool = false) throws -> Bool {
        // VALUE space: strip type annotations first. xs:byte(1) and
        // xs:integer(1) are the same value and compare equal; only
        // `instance of` cares which type they carry.
        //
        // This switch has a `default:` arm, so adding the annotated
        // case produced NO compile error, unlike the arms without
        // defaults — annotated values just fell quietly into
        // "incomparable" and cost 20 corpus cases. A default arm turns
        // an exhaustiveness check into a silent behaviour change.
        //
        // The binary types BEFORE the annotation is stripped: carried as
        // annotated strings, they would otherwise compare as strings —
        // case-sensitively, and against plain strings too. They compare
        // by octets (F&O 3.1 §11.1, op:binary-less-than), and only with
        // their own type (plan-0019 S2).
        let binaryA = a.derivedTypeName.flatMap { $0 == "hexBinary" || $0 == "base64Binary" ? $0 : nil }
        let binaryB = b.derivedTypeName.flatMap { $0 == "hexBinary" || $0 == "base64Binary" ? $0 : nil }
        if binaryA != nil || binaryB != nil {
            // untypedAtomic against a binary casts to it, as it promotes
            // against a number below.
            if case .untypedAtomic = a, let type = binaryB,
               case .atomic(let cast)? = try Constructors.construct(type, [.atomic(a)]).first {
                return try compareAtoms(op, cast, b, implicitTimezone: implicitTimezone)
            }
            if case .untypedAtomic = b, let type = binaryA,
               case .atomic(let cast)? = try Constructors.construct(type, [.atomic(b)]).first {
                return try compareAtoms(op, a, cast, implicitTimezone: implicitTimezone)
            }
            guard binaryA == binaryB, let x = XSDBinary.octets(of: a), let y = XSDBinary.octets(of: b) else {
                throw XDMError(.XPTY0004, "xs:\(binaryA ?? binaryB!) compares only with xs:\(binaryA ?? binaryB!)")
            }
            let ordering: ComparisonResult = x == y ? .orderedSame
                : (x.lexicographicallyPrecedes(y) ? .orderedAscending : .orderedDescending)
            return satisfies(op, ordering)
        }
        let a = a.primitive
        let b = b.primitive
        // The date/time family first: it is the only comparison that
        // needs the implicit timezone, and routing it here rather than
        // in the type switch below keeps that dependency in one place.
        // Durations first: equality and ordering are different
        // questions for them, and only the operator says which is
        // being asked.
        if case .duration(let x) = a, case .duration(let y) = b {
            switch op {
            case .eq, .ne:
                let equal = DateTimeComparison.durationsEqual(x, y)
                return op == .eq ? equal : !equal
            default:
                if allTypesOrdered {
                    // spec:xpath-40#id-value-comparisons “Value Comparisons”, by spec:fn-40#func-compare “fn:compare”: "Let
                    // $C be fn:compare($M1, $M2). If $C is non-zero, return
                    // $C. Otherwise, return fn:compare($S1, $S2)" — the
                    // months, then the seconds (plan-0053)
                    let months: ComparisonResult = x.months == y.months ? .orderedSame
                        : (x.months < y.months ? .orderedAscending : .orderedDescending)
                    if months != .orderedSame { return satisfies(op, months) }
                    return satisfies(op, x.seconds == y.seconds ? .orderedSame
                                         : (x.seconds < y.seconds ? .orderedAscending : .orderedDescending))
                }
                guard let ordering = DateTimeComparison.durationOrdering(x, y) else {
                    throw XDMError(.XPTY0004,
                                   "xs:duration has no ordering relation; only "
                                   + "xs:yearMonthDuration and xs:dayTimeDuration are ordered")
                }
                return satisfies(op, ordering)
            }
        }
        // The gregorian types have equality and no ordering (F&O 3.1
        // §9.4.13–17): `ne` answers, `lt` is a type error.
        if case .gregorian(let x) = a, case .gregorian(let y) = b,
           let equal = try DateTimeComparison.gregorianEqual(x, y, implicitTimezone: implicitTimezone) {
            switch op {
            case .eq: return equal
            case .ne: return !equal
            default:
                if allTypesOrdered, x.kind == y.kind {
                    // spec:xpath-40#id-value-comparisons “Value Comparisons”, by spec:fn-40#func-compare “fn:compare”: "Any
                    // absent components, other than the timezone, are
                    // substituted with the corresponding components of the
                    // xs:dateTime value 1972-01-01T00:00:00", the timezone
                    // with the implicit timezone (plan-0053)
                    func instant(_ g: XSDGregorian) throws -> Decimal {
                        try XSDDateTime(year: g.year ?? 1972, month: g.month ?? 1, day: g.day ?? 1, timezone: g.timezone)
                            .timelineSeconds(implicitTimezone: implicitTimezone)
                    }
                    let (p, q) = (try instant(x), try instant(y))
                    return satisfies(op, p == q ? .orderedSame : (p < q ? .orderedAscending : .orderedDescending))
                }
                throw XDMError(.XPTY0004, "xs:\(x.kind.rawValue) has no ordering relation")
            }
        }
        if DateTimeComparison.isTemporal(a) || DateTimeComparison.isTemporal(b) {
            guard let ordering = try DateTimeComparison.compare(
                    a, b, implicitTimezone: implicitTimezone) else {
                // Genuinely incomparable — durations of mixed halves,
                // a temporal against a non-temporal. XPTY0004 rather
                // than false: the spec defines no ordering here, and
                // answering false would answer a question nobody asked.
                throw XDMError(.XPTY0004,
                               "these date/time operands are not comparable")
            }
            return satisfies(op, ordering)
        }
        switch (a, b) {
        case (.number(let x), .number(let y)):
            guard let ordering = XSDNumber.compare(x, y) else {
                // NaN is unordered: every comparison is false except
                // `ne`, which is true.
                return op == .ne
            }
            return satisfies(op, ordering)

        case (.string(let x), .string(let y)),
             (.anyURI(let x), .anyURI(let y)),
             (.untypedAtomic(let x), .untypedAtomic(let y)):
            return satisfies(op, Self.ordering(x, y, collation))

        case (.boolean(let x), .boolean(let y)):
            let ordering: ComparisonResult = x == y ? .orderedSame
                                                    : (!x ? .orderedAscending : .orderedDescending)
            return satisfies(op, ordering)

        case (.qName(let x), .qName(let y)):
            // QNames support eq/ne only — there is no ordering on
            // names, and the equality is the prefix-blind one the
            // kernel defines.
            switch op {
            case .eq: return x == y
            case .ne: return x != y
            default:
                // spec:xpath-40#id-value-comparisons “Value Comparisons”: "An ordering is now defined for all data
                // types" — the value comparison is fn:compare's, which for
                // two xs:QName values compares "their namespace URIs" and
                // then "their local names" by the codepoint collation (F&O
                // 4.0 spec:fn-40#func-compare “fn:compare”); under the 4.0 language only (plan-0053)
                guard allTypesOrdered else { throw XDMError(.XPTY0004, "xs:QName is not ordered") }
                return satisfies(op, Self.qnameOrdering(x, y))
            }

        // untypedAtomic against a typed operand promotes; the numeric
        // case is the one that matters for arithmetic-adjacent tests.
        case (.untypedAtomic, .number), (.number, .untypedAtomic):
            return try compareAtoms(op,
                                    .number(try a.asNumberForArithmetic()),
                                    .number(try b.asNumberForArithmetic()),
                                    implicitTimezone: implicitTimezone)

        case (.untypedAtomic(let x), .string(let y)),
             (.string(let x), .untypedAtomic(let y)),
             (.untypedAtomic(let x), .anyURI(let y)),
             (.anyURI(let x), .untypedAtomic(let y)),
             (.string(let x), .anyURI(let y)),
             (.anyURI(let x), .string(let y)):
            return satisfies(op, Self.ordering(x, y, collation))

        default:
            throw XDMError(.XPTY0004,
                           "incomparable operand types in value comparison")
        }
    }

    private static func satisfies(_ op: CompareOp, _ ordering: ComparisonResult) -> Bool {
        switch op {
        case .eq: return ordering == .orderedSame
        case .ne: return ordering != .orderedSame
        case .lt: return ordering == .orderedAscending
        case .le: return ordering != .orderedDescending
        case .gt: return ordering == .orderedDescending
        case .ge: return ordering != .orderedAscending
        }
    }

    // MARK: - Binding expressions

    private static func evaluateFor(_ bindings: [XPathIR.Binding],
                                    _ body: XPathIR,
                                    _ env: XPathEnvironment) throws -> XDMSequence {
        guard let head = bindings.first else {
            return try eval(body, env)
        }
        let tail = Array(bindings.dropFirst())
        var out: XDMSequence = []
        for item in try head.collection(try eval(head.value, env), in: env.functions) {
            let scope = env.with(bindings: [(head.name, [item])])
            out.append(contentsOf: try evaluateFor(tail, body, scope))
        }
        return out
    }

    private enum QuantOp { case some, every }

    private static func quantify(_ op: QuantOp,
                                 _ bindings: [XPathIR.Binding],
                                 _ body: XPathIR,
                                 _ env: XPathEnvironment) throws -> Bool {
        guard let head = bindings.first else {
            return try eval(body, env).effectiveBooleanValue()
        }
        let tail = Array(bindings.dropFirst())
        for item in try head.collection(try eval(head.value, env), in: env.functions) {
            let scope = env.with(bindings: [(head.name, [item])])
            let satisfied = try quantify(op, tail, body, scope)
            switch op {
            case .some:  if satisfied { return true }
            case .every: if !satisfied { return false }
            }
        }
        return op == .every
    }

    /// `cast as` (XPath 3.1 §3.14.2): atomize, then convert the single value.
    ///
    /// The occurrence indicator is part of the target type: `xs:integer?`
    /// accepts the empty sequence and returns it, and `xs:integer` does
    /// not — which is why this reads the occurrence rather than
    /// assuming exactly one.
    /// Conservative by design: only types whose canonical form
    /// round-trips exactly — the date/time family and boolean. The
    /// numeric tower's cross-type subtleties (xs:integer vs
    /// xs:decimal inside one representation) stay on the parse path.
    static func retainedMatches(_ kept: AtomicValue, _ localName: String) -> Bool {
        switch (kept, localName) {
        case (.date, "date"), (.dateTime, "dateTime"), (.time, "time"),
             (.duration, "duration"), (.boolean, "boolean"):
            return true
        default:
            return false
        }
    }

    /// A cast's target: any type a SequenceType may name, and ALSO the three
    /// built-in list types (XPath 3.1 §3.14.2: "the target type ... must be
    /// a generalized atomic type, or a list or union type" — xs:NMTOKENS,
    /// xs:IDREFS, xs:ENTITIES), which no SequenceType may name. The cast
    /// itself is the list constructor's (Constructors.listTypes).
    /// ATOM cast to a choice of generalized atomic types or an enumeration,
    /// over its alternatives in order — an enumeration's are its singletons
    /// (the CL engine's CAST-ATOM-TO-ALTERNATIVES). spec:fn-40#casting-to-union “Casting to union types”,
    /// which a choice of atomic types follows: a value "that
    /// is an instance of one of the atomic types in the transitive membership
    /// of the union type" is unchanged unless it is "A value of type
    /// xs:string or xs:untypedAtomic", cast as from a string; any other value
    /// "is cast to each atomic type … in turn … until one of these casts is
    /// successful; if none of them is successful, a dynamic error occurs
    /// [err:FORG0001]". An enumeration (spec:xpath-40#casting-to-atomic “Casting to a Generalized Atomic Type”): "If $x is an
    /// instance of xs:string, the expression returns $x unchanged if it is
    /// one of the permitted strings, and raises a dynamic error otherwise; In
    /// other cases, the expression first casts $x to xs:string, and then
    /// proceeds as above."
    static func castToAlternatives(_ atom: AtomicValue, _ target: SequenceType.ItemType,
                                   namespaces: [String: String]) throws -> AtomicValue {
        func flat(_ t: SequenceType.ItemType) -> [SequenceType.ItemType] {
            switch t {
            case .choice(let alternatives): return alternatives.flatMap(flat)
            case .enumeration(let values): return values.map { .enumeration([$0]) }
            default: return [t]
            }
        }
        let alternatives = flat(target)
        let fromString = SequenceType.atomic(atom.xsdTypeName, isInstanceOf: "string")
            || { if case .untypedAtomic = atom.primitive { return true } else { return false } }()
        if !fromString, alternatives.contains(where: { SequenceType($0).matches([.atomic(atom)]) }) {
            return atom
        }
        for alternative in alternatives {
            switch alternative {
            case .enumeration(let values):
                let string = SequenceType.atomic(atom.xsdTypeName, isInstanceOf: "string")
                    ? atom : (try? Constructors.construct("string", [.atomic(atom)]))?.first.flatMap {
                        if case .atomic(let a) = $0 { return a } else { return nil } }
                if let string, values.contains(Item.atomic(string).stringValue) { return string }
            case .atomic(let local):
                if let r = try? Constructors.construct(local, [.atomic(atom)], namespaces: namespaces).first,
                   case .atomic(let a) = r {
                    return a
                }
            default: break
            }
        }
        throw XDMError(.FORG0001, "cast: \(Item.atomic(atom).stringValue) can be cast to no alternative of the target type")
    }

    /// spec:xpath-40#casting-to-array “Casting to an Array Type”-7 (plan-0051): a cast to an array, map or record
    /// type. The input "is first coerced to the required type array(*) or
    /// array(*)?" (map(*), map(*)?); "If A0 is the empty sequence then the
    /// cast expression returns the empty sequence"; array(*), map(*) return
    /// it as it is. An ARRAY's members, each "by applying the rules of
    /// 4.19.2.4 Casting to a Sequence Type"; a MAP's keys "If K0 matches TK,
    /// then K1 is K0. Otherwise, if TK is a valid CastTarget, then K1 is K0
    /// cast as TK", its values cast to TV, "If the effect of casting is to
    /// generate duplicate keys, then a dynamic error is raised
    /// [err:XQDY0137]"; a RECORD built field by field: "If map:contains(M0,
    /// K0) is true … If V0 matches ST, then V0; Otherwise, the result of
    /// casting V0 to the required type ST", an absent field the empty
    /// sequence, and the map's other entries not carried; record(*) asserts
    /// that the input is a record.
    static func castComposite(_ value: XDMSequence, to type: SequenceType,
                              namespaces: [String: String]) throws -> XDMSequence {
        if value.isEmpty {
            guard type.occurrence.admits(0) else { throw XDMError(.XPTY0004, "cast as: empty sequence for a required type") }
            return []
        }
        guard value.count == 1 else { throw XDMError(.XPTY0004, "cast as: more than one item") }
        switch (type.itemType, value[0]) {
        case (.array(let member), .array(let a)):
            guard let member else { return value }
            return [.array(XDMArray(try a.members.map { try castToSequenceType($0, member, namespaces: namespaces) }))]
        case (.map(let keyType, let valueType), .map(let m)):
            guard let keyType, let valueType else { return value }
            var out = XDMMap()
            for (k, v) in m.entries {
                let key = SequenceType.atomic(k.value.xsdTypeName, isInstanceOf: keyType) ? k.value
                    : try cast([.atomic(k.value)], to: SequenceType(.atomic(keyType)), namespaces: namespaces).first
                        .flatMap { if case .atomic(let a) = $0 { return a } else { return nil } } ?? k.value
                guard !out.contains(key) else {
                    throw XDMError(.XQDY0137, "casting the map gives two entries the same key")
                }
                out = out.put(key, try castToSequenceType(v, valueType, namespaces: namespaces))
            }
            return [.map(out)]
        case (.record(nil), .map):
            // spec:xpath-40#casting-to-record “Casting to a Record Type”: "the input is coerced to the required type record(*)"
            // — which a labeled record matches (plan-0130), and a plain map not
            guard SequenceType(.record(nil)).matches(value) else {
                throw XDMError(.XPTY0004, "cast as record(*): the value is not a record")
            }
            return value
        case (.record(let fields?), .map(let m)):
            // spec:xpath-40#casting-to-record “Casting to a Record Type”: "R1 is a map without a label: the retained entries of
            // M0 appear in their original order, followed by the added fields
            // in the order of their declarations" (plan-0136; field order
            // until then)
            let cast = try castFields(m, fields, namespaces: namespaces)
            let retained = m.keys.compactMap { key -> (AtomicValue, XDMSequence)? in
                guard case let name = Item.atomic(key).stringValue, let v = cast[name] else { return nil }
                return (AtomicValue.string(name), v)
            }
            let added = fields.filter { m.get(.string($0.name)) == nil }.map { (AtomicValue.string($0.name), cast[$0.name]!) }
            var record = XDMMap(retained + added)
            record.isRecord = true
            return [.map(record)]
        case (.labeledRecord(let name), .map(let m)):
            // spec:xpath-40#casting-to-record “Casting to a Record Type”, a labeled record type: each field as a simple
            // record's, and "If the the target record type is a labeled record
            // type, R1 is labeled with that record type" — its fields in their
            // declared order, as coercion orders a labeled record's (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”;
            // plan-0136). A map already labeled R is an instance of R.
            if m.label == name { return value }
            let fields = BuiltInRecords.recordFields(name)
            let cast = try castFields(m, fields, namespaces: namespaces)
            var record = XDMMap(fields.map { (AtomicValue.string($0.name), cast[$0.name]!) })
            record.isRecord = true
            return [.map(record.labeled(name))]
        default:
            throw XDMError(.XPTY0004, "cast as: the value is not a \(type)")
        }
    }

    /// spec:xpath-40#casting-to-record “Casting to a Record Type”'s field rule, for each field F of a record type: "If
    /// map:contains(M0, K0) is true, let V0 be map:get(M0, K0): … If V0
    /// matches ST, then V0; Otherwise, the result of casting V0 to the
    /// required type ST by applying the rules of 4.19.2.4 Casting to a
    /// Sequence Type. Otherwise: … the empty sequence; a type error
    /// [err:XPTY0004] is raised if the empty sequence is not an instance of
    /// ST." Surplus entries are discarded.
    static func castFields(_ m: XDMMap, _ fields: [SequenceType.RecordField],
                           namespaces: [String: String]) throws -> [String: XDMSequence] {
        var out: [String: XDMSequence] = [:]
        for f in fields {
            if let v = m.get(.string(f.name)) {
                out[f.name] = f.type.matches(v) ? v : try castToSequenceType(v, f.type, namespaces: namespaces)
            } else {
                guard f.type.matches([]) else {
                    throw XDMError(.XPTY0004, "cast as a record type: the map has no entry for the required field \(f.name)")
                }
                out[f.name] = []
            }
        }
        return out
    }

    /// spec:xpath-40#casting-to-sequence-type “Casting to a Sequence Type”: each item "If J matches
    /// T, then deliver J unchanged. Otherwise, if T is a valid CastTarget,
    /// replace J by the value of J cast as T . Otherwise a type error
    /// [err:XPTY0004] is raised"; then the occurrence.
    static func castToSequenceType(_ value: XDMSequence, _ type: SequenceType,
                                   namespaces: [String: String]) throws -> XDMSequence {
        if case .emptySequence = type.itemType {
            guard value.isEmpty else { throw XDMError(.XPTY0004, "cast: a value where empty-sequence() is required") }
            return []
        }
        let one = SequenceType(type.itemType)
        let out = try value.flatMap { item -> XDMSequence in
            if one.matches([item]) { return [item] }
            switch type.itemType {
            case .atomic, .choice, .enumeration, .array, .map, .record, .labeledRecord:
                return try cast([item], to: one, namespaces: namespaces)
            default:
                throw XDMError(.XPTY0004, "cast: an item that is not an instance of \(type)")
            }
        }
        guard type.occurrence.admits(out.count) else {
            throw XDMError(.XPTY0004, "cast: \(out.count) items where \(type) is required")
        }
        return out
    }

    static func requireCastTarget(_ type: SequenceType) throws {
        // spec:xpath-40#id-choice-item-types “Choice Item Types”: a choice "can be used as the target of a cast
        // expression" only when every alternative is a generalized atomic
        // type (plan-0051); each alternative that names a type is a cast
        // target's name
        if case .choice(let alternatives) = type.itemType {
            guard type.itemType.isGeneralizedAtomic else {
                throw XDMError(.XPST0080, "a choice item type with an alternative that is not a generalized atomic type is not a permitted target type for cast or castable")
            }
            for a in alternatives { try requireCastTarget(SequenceType(a)) }
            return
        }
        if case .enumeration = type.itemType { return }
        if case .atomic(let name) = type.itemType, Constructors.listTypes[name] != nil { return }
        // XPath 3.1 §3.14.2: "If the target type of a cast expression is
        // xs:NOTATION or xs:anyAtomicType, a static error is raised
        // [err:XPST0080]" — both are abstract.
        if case .atomic(let name) = type.itemType, name == "NOTATION" || name == "anyAtomicType" {
            throw XDMError(.XPST0080, "xs:\(name) is abstract and cannot be a cast target")
        }
        try type.requireKnownType()
    }

    static func cast(_ value: XDMSequence, to type: SequenceType,
                     namespaces: [String: String] = [:]) throws -> XDMSequence {
        // CACHE MODE for retained types: a piece-table node built from
        // a single atomic KEPT that value, and by the fidelity rule
        // the value wrote the node's lexical form — so casting the
        // node to the SAME type must produce the same result parsing
        // would, and the parse is skipped. Nothing else consults the
        // retained value; comparison semantics are untouched.
        if value.count == 1, case .node(let node) = value[0],
           let piece = node as? PieceNode,
           let kept = piece.retainedAtomic,
           case .atomic(let target) = type.itemType,
           retainedMatches(kept, target) {
            return [.atomic(kept)]
        }
        // A composite target (spec:xpath-40#casting-to-array “Casting to an Array Type”-.7) takes its operand as it
        // is: "the input to the cast expression is first coerced to the
        // required type map(*) or map(*)?" — not atomized, which made every
        // map FOTY0013 here until plan-0136
        switch type.itemType {
        case .array, .map, .record, .labeledRecord:
            return try castComposite(value, to: type, namespaces: namespaces)
        default:
            break
        }
        let atomized = try value.atomized()
        switch type.itemType {
        case .choice, .enumeration:
            // spec:xpath-40#casting-to-atomic “Casting to a Generalized Atomic Type”
            // (plan-0051): a choice or an enumeration
            if atomized.isEmpty {
                guard type.occurrence.admits(0) else {
                    throw XDMError(.XPTY0004, "cast as: empty sequence for a required type")
                }
                return []
            }
            guard atomized.count == 1 else { throw XDMError(.XPTY0004, "cast as: more than one item") }
            return [.atomic(try castToAlternatives(atomized[0], type.itemType, namespaces: namespaces))]
        default:
            break
        }
        guard case .atomic(let localName) = type.itemType else {
            throw XDMError(.XPST0080, "cast as requires an atomic type")
        }
        if atomized.isEmpty {
            guard type.occurrence.admits(0) else {
                throw XDMError(.XPTY0004, "cast as: empty sequence for a required type")
            }
            return []
        }
        guard atomized.count == 1 else {
            throw XDMError(.XPTY0004, "cast as: more than one item")
        }
        return try Constructors.construct(localName, [.atomic(atomized[0])], namespaces: namespaces)
    }
}

extension XPathEvaluator {
    /// spec:fn-40#func-compare “fn:compare” for two xs:QName values: "Let $C be
    /// fn:compare($N1, $N2, $CPC). If $C is non-zero, return $C. Otherwise,
    /// return fn:compare($L1, $L2, $CPC)" — the namespace URIs, then the
    /// local names, by codepoint (plan-0053).
    static func qnameOrdering(_ x: QName, _ y: QName) -> ComparisonResult {
        func codepoints(_ a: String, _ b: String) -> ComparisonResult {
            let p = Array(a.unicodeScalars).map(\.value), q = Array(b.unicodeScalars).map(\.value)
            if p == q { return .orderedSame }
            return p.lexicographicallyPrecedes(q) ? .orderedAscending : .orderedDescending
        }
        let n = codepoints(x.namespaceURI, y.namespaceURI)
        return n != .orderedSame ? n : codepoints(x.localName, y.localName)
    }
}

extension XPathIR {
    /// Is this `a to b'? (A general comparison against one is decided by
    /// its bounds: XPathEvaluator.rangeCompare.)
    var isRange: Bool {
        if case .range = self { return true }
        return false
    }

}
