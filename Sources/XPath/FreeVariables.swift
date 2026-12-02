/// The variables an expression REFERENCES that it does not bind itself —
/// what a host language must supply (XPath 3.1 §2.1.1, in-scope
/// variables: a reference to a name not among them is XPST0008).
///
/// The binders are `for`, `let`, `some` and `every`; each binding is in
/// scope for the bindings after it and for the body, not for its own
/// value. Names are as written, the way the environment keys them.
extension XPathIR {
    public var freeVariables: Set<String> {
        var free: Set<String> = []
        collectFree(bound: [], into: &free)
        return free
    }

    private func collectFree(bound: Set<String>, into free: inout Set<String>) {
        func visit(_ ir: XPathIR, _ scope: Set<String> = bound) { ir.collectFree(bound: scope, into: &free) }
        func bindings(_ list: [Binding], _ body: XPathIR) {
            var scope = bound
            for binding in list {
                visit(binding.value, scope)
                scope.insert(binding.name)
            }
            visit(body, scope)
        }
        switch self {
        case .variable(let name):
            if !bound.contains(name) { free.insert(name) }
        case .literal, .number, .integer, .decimal, .boolean, .contextItem, .emptySequence,
             .root, .argumentPlaceholder, .namedFunctionRef, .malformed:
            return
        case .withDefaultCollation(_, let a), .withStaticBase(_, let a),
             .withXPath10Compatibility(let a), .negate(let a), .positive(let a), .curlyArray(let a),
             .instanceOf(let a, _), .treatAs(let a, _), .castAs(let a, _), .castableAs(let a, _):
            visit(a)
        case .add(let a, let b), .subtract(let a, let b), .multiply(let a, let b),
             .divide(let a, let b), .integerDivide(let a, let b), .modulo(let a, let b),
             .valueEqual(let a, let b), .valueNotEqual(let a, let b), .valueLessThan(let a, let b),
             .valueLessOrEqual(let a, let b), .valueGreaterThan(let a, let b),
             .valueGreaterOrEqual(let a, let b), .generalEqual(let a, let b),
             .generalNotEqual(let a, let b), .generalLessThan(let a, let b),
             .generalLessOrEqual(let a, let b), .generalGreaterThan(let a, let b),
             .generalGreaterOrEqual(let a, let b), .and(let a, let b), .or(let a, let b),
             .range(let a, let b), .nodeIs(let a, let b), .nodePrecedes(let a, let b),
             .nodeFollows(let a, let b), .union(let a, let b), .intersect(let a, let b),
             .except(let a, let b), .stringConcat(let a, let b), .simpleMap(let a, let b),
             .pipeline(let a, let b), .butWith(let a, let b):
            visit(a); visit(b)
        case .if(let a, let b, let c):
            visit(a); visit(b); visit(c)
        case .sequence(let list), .path(let list), .squareArray(let list):
            list.forEach { visit($0) }
        case .for(let list, let body), .let(let list, let body),
             .some(let list, let body), .every(let list, let body):
            bindings(list, body)
        case .step(_, let test, let predicates):
            // a DynamicNodeTest's `{E}' reads variables too (plan-0053)
            if case .dynamic(let d) = test, let e = d.expression { visit(e) }
            predicates.forEach { visit($0) }
        case .filter(let base, let predicates):
            visit(base); predicates.forEach { visit($0) }
        case .functionCall(_, let arguments):
            arguments.forEach { visit($0) }
        case .mapConstructor(let entries):
            for entry in entries { visit(entry.key); visit(entry.value) }
        case .lookup(let base, let key):
            visit(base)
            if case .expression(let e) = key { visit(e) }
        case .dynamicCall(let callee, let arguments):
            visit(callee); arguments.forEach { visit($0) }
        case .inlineFunction(let parameters, _, let body):
            // The parameters are bound in the body and nowhere else.
            visit(body, bound.union(parameters.map(\.name)))
        case .extensionExpression(let form):
            free.formUnion(form.freeVariables.subtracting(bound))
        }
    }
}
