/// The shape of an IR tree: each case's name and its children, in the
/// order the parser wrote them.
///
/// Exhaustive switches with no `default:`, so a case added to `XPathIR`
/// fails the build here until somebody says what it is made of — the
/// closure compiler's node ids and fallback counts are only as honest
/// as this walk.
extension XPathIR {

    /// The case's Swift name, which is how the compiler's report and
    /// telemetry name it.
    public var caseName: String {
        switch self {
        case .literal: return "literal"
        case .number: return "number"
        case .integer: return "integer"
        case .decimal: return "decimal"
        case .boolean: return "boolean"
        case .variable: return "variable"
        case .contextItem: return "contextItem"
        case .emptySequence: return "emptySequence"
        case .withDefaultCollation: return "withDefaultCollation"
        case .withStaticBase: return "withStaticBase"
        case .withXPath10Compatibility: return "withXPath10Compatibility"
        case .add: return "add"
        case .subtract: return "subtract"
        case .multiply: return "multiply"
        case .divide: return "divide"
        case .integerDivide: return "integerDivide"
        case .modulo: return "modulo"
        case .negate: return "negate"
        case .positive: return "positive"
        case .valueEqual: return "valueEqual"
        case .valueNotEqual: return "valueNotEqual"
        case .valueLessThan: return "valueLessThan"
        case .valueLessOrEqual: return "valueLessOrEqual"
        case .valueGreaterThan: return "valueGreaterThan"
        case .valueGreaterOrEqual: return "valueGreaterOrEqual"
        case .generalEqual: return "generalEqual"
        case .generalNotEqual: return "generalNotEqual"
        case .generalLessThan: return "generalLessThan"
        case .generalLessOrEqual: return "generalLessOrEqual"
        case .generalGreaterThan: return "generalGreaterThan"
        case .generalGreaterOrEqual: return "generalGreaterOrEqual"
        case .and: return "and"
        case .or: return "or"
        case .if: return "if"
        case .range: return "range"
        case .sequence: return "sequence"
        case .for: return "for"
        case .let: return "let"
        case .some: return "some"
        case .every: return "every"
        case .path: return "path"
        case .step: return "step"
        case .root: return "root"
        case .filter: return "filter"
        case .nodeIs: return "nodeIs"
        case .nodePrecedes: return "nodePrecedes"
        case .nodeFollows: return "nodeFollows"
        case .union: return "union"
        case .intersect: return "intersect"
        case .except: return "except"
        case .functionCall: return "functionCall"
        case .argumentPlaceholder: return "argumentPlaceholder"
        case .mapConstructor: return "mapConstructor"
        case .squareArray: return "squareArray"
        case .curlyArray: return "curlyArray"
        case .lookup: return "lookup"
        case .dynamicCall: return "dynamicCall"
        case .namedFunctionRef: return "namedFunctionRef"
        case .inlineFunction: return "inlineFunction"
        case .instanceOf: return "instanceOf"
        case .treatAs: return "treatAs"
        case .castAs: return "castAs"
        case .castableAs: return "castableAs"
        case .stringConcat: return "stringConcat"
        case .simpleMap: return "simpleMap"
        case .pipeline: return "pipeline"
        case .butWith: return "butWith"
        case .malformed: return "malformed"
        case .extensionExpression(let form): return form.name
        }
    }

    /// The direct subexpressions, in source order.
    public var children: [XPathIR] {
        switch self {
        case .literal, .number, .integer, .decimal, .boolean, .variable,
             .contextItem, .emptySequence, .root, .argumentPlaceholder,
             .namedFunctionRef, .malformed:
            return []
        case .withDefaultCollation(_, let inner), .withStaticBase(_, let inner),
             .withXPath10Compatibility(let inner):
            return [inner]
        case .inlineFunction(_, _, let body):
            return [body]
        case .negate(let a), .positive(let a), .curlyArray(let a),
             .instanceOf(let a, _), .treatAs(let a, _), .castAs(let a, _),
             .castableAs(let a, _):
            return [a]
        case .add(let a, let b), .subtract(let a, let b), .multiply(let a, let b),
             .divide(let a, let b), .integerDivide(let a, let b), .modulo(let a, let b),
             .valueEqual(let a, let b), .valueNotEqual(let a, let b),
             .valueLessThan(let a, let b), .valueLessOrEqual(let a, let b),
             .valueGreaterThan(let a, let b), .valueGreaterOrEqual(let a, let b),
             .generalEqual(let a, let b), .generalNotEqual(let a, let b),
             .generalLessThan(let a, let b), .generalLessOrEqual(let a, let b),
             .generalGreaterThan(let a, let b), .generalGreaterOrEqual(let a, let b),
             .and(let a, let b), .or(let a, let b), .range(let a, let b),
             .nodeIs(let a, let b), .nodePrecedes(let a, let b), .nodeFollows(let a, let b),
             .union(let a, let b), .intersect(let a, let b), .except(let a, let b),
             .stringConcat(let a, let b), .simpleMap(let a, let b), .pipeline(let a, let b),
             .butWith(let a, let b):
            return [a, b]
        case .if(let c, let t, let e):
            return [c, t, e]
        case .sequence(let parts), .path(let parts), .squareArray(let parts):
            return parts
        case .for(let bindings, let body), .let(let bindings, let body),
             .some(let bindings, let body), .every(let bindings, let body):
            return bindings.map(\.value) + [body]
        case .step(_, let test, let predicates):
            if case .dynamic(let d) = test, let e = d.expression { return [e] + predicates }
            return predicates
        case .filter(let primary, let predicates):
            return [primary] + predicates
        case .functionCall(_, let arguments):
            return arguments
        case .mapConstructor(let entries):
            return entries.flatMap { [$0.key, $0.value] }
        case .lookup(let target, let key):
            if case .expression(let k) = key { return [target, k] }
            return [target]
        case .dynamicCall(let target, let arguments):
            return [target] + arguments
        case .extensionExpression(let form):
            return form.children
        }
    }

    /// Nodes in this tree, this one included.
    public var nodeCount: Int {
        children.reduce(1) { $0 + $1.nodeCount }
    }
}
