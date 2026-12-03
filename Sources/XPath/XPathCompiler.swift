import Foundation
import XDM

/// What a compiled expression is: Swift that takes the evaluation's
/// environment and returns its value. The same signature as
/// `XPathEvaluator.eval` with the IR already applied, which is what
/// lets a compiled tree and an interpreted subtree nest either way
/// (docs/xpath-closure-compiler.md).
typealias XPathClosure = (XPathEnvironment) throws -> XDMSequence

/// The closure compiler: walks an `XPathIR` ONCE and composes closures
/// whose bodies are ordinary Swift compiled into this package.
///
/// It does not re-implement XPath. The semantics — arithmetic, the
/// comparison matrix, ranges, casts, set operators, the fast paths of
/// an axis step — are the interpreter's own static functions, called
/// from both engines. What is written here is only what a compiled
/// form must decide for itself: which operand runs first, what short-
/// circuits, and what can be settled before the first evaluation.
///
/// A case it does not compile falls back to the interpreter for that
/// subtree, through the strategy seam, and is COUNTED in the report.
///
/// The technique: spec:doc-swift-evaluation#closures (implements) “The tree is compiled to closures”.
struct XPathCompiler {

    /// The space the expression was parsed against; calls are bound
    /// to its rows once (`FunctionLibrary.bind`).
    let space: FunctionSpace

    /// Set when the tree is being compiled for profiling (telemetry);
    /// nil for the ordinary tree, which then carries no
    /// instrumentation at all.
    let instrumentation: Instrumentation?

    private(set) var report = XPathCompileReport()

    /// Pre-order index of the next IR node — the node id telemetry
    /// and error attribution speak in.
    private var nextID = 0

    /// What folding evaluates constants in. Built only if something
    /// folds, since building an environment reads the clock.
    private lazy var foldEnvironment = XPathEnvironment()

    init(space: FunctionSpace, instrumentation: Instrumentation? = nil) {
        self.space = space
        self.instrumentation = instrumentation
    }

    /// One compiled node: its closure, and its value when that is
    /// known at compile time.
    struct Node {
        let run: XPathClosure
        let constant: XDMSequence?

        init(_ run: @escaping XPathClosure) {
            self.run = run
            self.constant = nil
        }

        init(constant: XDMSequence) {
            self.run = { _ in constant }
            self.constant = constant
        }
    }

    /// What a profiling compile adds: a hook around every node's
    /// closure (given the node's id and label), and where a path's
    /// stages find the probe for the evaluation in progress.
    struct Instrumentation {
        let node: (_ id: Int, _ label: String, _ run: @escaping XPathClosure) -> XPathClosure
        let probe: () -> StageProbe?
    }

    /// Told about each axis stage of a path: its step's node id, a
    /// label, and how many nodes it started from.
    protocol StageProbe: AnyObject {
        func stage(_ id: Int, _ label: String, inputs: Int,
                   _ body: () throws -> [any XDMNode]) throws -> [any XDMNode]
    }

    // MARK: - The walk

    mutating func compile(_ ir: XPathIR) -> Node {
        let id = takeID()
        let fallbacksBefore = report.fallbackNodes
        let node = compileCase(ir, id: id)
        guard let instrumentation, node.constant == nil else { return node }
        var label = ir.caseName
        if case .functionCall(let function, _) = ir {
            label = "call " + Self.displayName(space.name(of: function))
        }
        if report.fallbackNodes - fallbacksBefore == ir.nodeCount { label += " (interpreted)" }
        return Node(instrumentation.node(id, label, node.run))
    }

    /// `fn:count` for the function namespace, the lexical form when
    /// the name has a prefix, `Q{uri}local` otherwise.
    static func displayName(_ name: QName) -> String {
        if name.namespaceURI == fnNamespace { return "fn:" + name.localName }
        if name.namespaceURI == Constructors.namespaceURI { return "xs:" + name.localName }
        if !name.prefix.isEmpty || name.namespaceURI.isEmpty { return name.lexicalForm }
        return "Q{\(name.namespaceURI)}\(name.localName)"
    }

    private mutating func takeID() -> Int {
        defer { nextID += 1 }
        report.nodes += 1
        return nextID
    }

    private mutating func compileCase(_ ir: XPathIR, id: Int) -> Node {
        switch ir {

        // MARK: Primaries

        case .literal(let s):
            return Node(constant: [.atomic(.string(s))])
        case .number(let d):
            return Node(constant: [.atomic(.number(.double(d)))])
        case .integer(let i):
            return Node(constant: [.atomic(.number(.integer(BigInt(i))))])
        case .decimal(let d):
            return Node(constant: [.atomic(.number(.decimal(d)))])
        case .boolean(let b):
            return Node(constant: [.atomic(.boolean(b))])
        case .emptySequence:
            return Node(constant: [])
        case .variable(let name):
            return Node { env in
                guard let value = try env.variables[name] ?? env.globalVariables?(name) else {
                    throw XDMError(.XPST0008, "unbound variable: $\(name)")
                }
                return value
            }
        case .malformed(let description):
            let error = XDMError(ErrorCode("XPST0003"),
                                 "this expression did not parse: \(description)")
            return Node { _ in throw error }
        case .extensionExpression(let form):
            // The host's form evaluates itself; its subexpressions are
            // its own business (plan-0038 D1).
            return Node { env in try form.evaluate(env) }
        case .contextItem:
            return Node { env in
                guard let item = env.contextItem else {
                    throw XDMError(.XPDY0002, "context item is absent")
                }
                return [item]
            }

        case .withDefaultCollation(let uri, let inner):
            // Resolved once; a URI that does not resolve raises at
            // evaluation, as the interpreter raises it.
            let collation = Result { try Collation.resolve(uri) }
            let body = compile(inner).run
            return Node { env in
                var scoped = env
                scoped.defaultCollationURI = uri
                scoped.defaultCollation = try collation.get()
                return try body(scoped)
            }

        case .withXPath10Compatibility:
            // The interpreter evaluates the stamped subtree: the mode
            // changes what an operator means, which a folded constant or a
            // node built for 2.0 would not know (plan-0028 S3)
            let ir = ir
            return Node { env in try XPathEvaluator.eval(ir, env) }

        case .withStaticBase(let uri, let inner):
            let body = compile(inner).run
            return Node { env in
                var scoped = env
                scoped.staticBaseURI = uri
                return try body(scoped)
            }

        // MARK: Arithmetic (XPath 3.1 §3.5)

        case .add(let a, let b):           return arithmetic(.add, a, b)
        case .subtract(let a, let b):      return arithmetic(.subtract, a, b)
        case .multiply(let a, let b):      return arithmetic(.multiply, a, b)
        case .divide(let a, let b):        return arithmetic(.divide, a, b)
        case .integerDivide(let a, let b): return arithmetic(.integerDivide, a, b)
        case .modulo(let a, let b):        return arithmetic(.modulo, a, b)
        case .negate(let a):
            let operand = compile(a)
            let run = operand.run
            return folding([operand]) { env in
                guard let atom = try run(env).singletonAtomic() else { return [] }
                return [.atomic(.number(try XSDNumber.negate(atom.asNumberForArithmetic())))]
            }
        case .positive(let a):
            let operand = compile(a)
            let run = operand.run
            return folding([operand]) { env in
                guard let atom = try run(env).singletonAtomic() else { return [] }
                return [.atomic(.number(try atom.asNumberForArithmetic()))]
            }

        // MARK: Comparisons (XPath 3.1 §3.7)

        case .valueEqual(let a, let b):          return valueCompare(.eq, a, b)
        case .valueNotEqual(let a, let b):       return valueCompare(.ne, a, b)
        case .valueLessThan(let a, let b):       return valueCompare(.lt, a, b)
        case .valueLessOrEqual(let a, let b):    return valueCompare(.le, a, b)
        case .valueGreaterThan(let a, let b):    return valueCompare(.gt, a, b)
        case .valueGreaterOrEqual(let a, let b): return valueCompare(.ge, a, b)

        case .generalEqual(let a, let b):          return generalCompare(.eq, a, b)
        case .generalNotEqual(let a, let b):       return generalCompare(.ne, a, b)
        case .generalLessThan(let a, let b):       return generalCompare(.lt, a, b)
        case .generalLessOrEqual(let a, let b):    return generalCompare(.le, a, b)
        case .generalGreaterThan(let a, let b):    return generalCompare(.gt, a, b)
        case .generalGreaterOrEqual(let a, let b): return generalCompare(.ge, a, b)

        // MARK: Logical and conditional (XPath 3.1 §3.8, §3.12)

        case .and(let a, let b):
            let (left, right) = (compile(a), compile(b))
            let (l, r) = (left.run, right.run)
            return folding([left, right]) { env in
                if try !l(env).effectiveBooleanValue() { return [.atomic(.boolean(false))] }
                return [.atomic(.boolean(try r(env).effectiveBooleanValue()))]
            }
        case .or(let a, let b):
            let (left, right) = (compile(a), compile(b))
            let (l, r) = (left.run, right.run)
            return folding([left, right]) { env in
                if try l(env).effectiveBooleanValue() { return [.atomic(.boolean(true))] }
                return [.atomic(.boolean(try r(env).effectiveBooleanValue()))]
            }

        case .if(let c, let t, let e):
            let (condition, then, otherwise) = (compile(c), compile(t), compile(e))
            // A constant condition chooses the branch now. An EBV that
            // raises (a constant of two numbers) is left to raise at
            // evaluation.
            if let value = condition.constant,
               let chosen = try? value.effectiveBooleanValue() {
                report.folded += 1
                return chosen ? then : otherwise
            }
            let (cr, tr, er) = (condition.run, then.run, otherwise.run)
            return Node { env in
                try cr(env).effectiveBooleanValue() ? tr(env) : er(env)
            }

        // MARK: Range and sequence (XPath 3.1 §3.4.1)

        case .range(let low, let high):
            // Not folded: `1 to 1000000` is cheaper to build per
            // evaluation than to hold, and the compile stays one walk.
            let (lr, hr) = (compile(low).run, compile(high).run)
            return Node { env in
                guard let lowAtom = try lr(env).singletonAtomic(),
                      let highAtom = try hr(env).singletonAtomic() else {
                    return []
                }
                return try XPathEvaluator.range(lowAtom, highAtom)
            }

        case .sequence(let parts):
            let compiled = parts.map { compile($0) }
            let runs = compiled.map(\.run)
            return folding(compiled) { env in
                var out: XDMSequence = []
                for run in runs { out.append(contentsOf: try run(env)) }
                return out
            }

        // MARK: Bindings (XPath 3.1 §3.9, §3.10, §3.13)

        case .let(let bindings, let body):
            let values = bindings.map { ($0, compile($0.value).run) }
            let run = compile(body).run
            return Node { env in
                var scope = env
                for (binding, value) in values {
                    scope.variables[binding.name] = try binding.bind(try value(scope), in: scope.functions)
                }
                return try run(scope)
            }

        case .for(let bindings, let body):
            // One closure per binding, innermost first: the nesting the
            // interpreter's recursion builds per evaluation, built once.
            let values = bindings.map { ($0, compile($0.value).run) }
            var inner = compile(body).run
            for (binding, value) in values.reversed() {
                let next = inner
                let name = binding.name
                inner = { env in
                    var out: XDMSequence = []
                    var scope = env
                    for item in try binding.collection(try value(env), in: env.functions) {
                        scope.variables[name] = [item]
                        out.append(contentsOf: try next(scope))
                    }
                    return out
                }
            }
            return Node(inner)

        case .some(let bindings, let body):
            return quantified(some: true, bindings, body)
        case .every(let bindings, let body):
            return quantified(some: false, bindings, body)

        // MARK: Paths (XPath 3.1 §3.3, §3.2.1)

        case .path(let steps):
            return compilePath(steps, bareStepID: nil)
        case .step:
            return compilePath([ir], bareStepID: id)
        case .root:
            return Node { env in
                guard let item = env.contextItem, case .node(let n) = item else {
                    throw XDMError(.XPDY0002, "`/` with no context node")
                }
                guard n.root.nodeKind == .document else {
                    throw XDMError(.XPDY0050, "the root of the context node's tree is not a document node")
                }
                return [.node(n.root)]
            }
        case .filter(let primary, let predicates):
            let source = compile(primary).run
            let tests = predicates.map { compile($0).run }
            return Node { env in
                var items = try source(env)
                for test in tests {
                    items = try XPathEvaluator.applyPredicateToItems(items, env, test)
                }
                return items
            }

        // MARK: Node comparisons and set operators (XPath 3.1 §3.7.3, §3.4.2)

        case .nodeIs(let a, let b):       return nodeComparison(.is, a, b)
        case .nodePrecedes(let a, let b): return nodeComparison(.precedes, a, b)
        case .nodeFollows(let a, let b):  return nodeComparison(.follows, a, b)
        case .union(let a, let b):        return setOperator(.union, a, b)
        case .intersect(let a, let b):    return setOperator(.intersect, a, b)
        case .except(let a, let b):       return setOperator(.except, a, b)

        // MARK: Function calls (XPath 3.1 §3.1.5)

        case .functionCall(let id, let argumentIRs):
            // A `?` makes it a partial application, which returns a
            // function item (XPathEvaluator.partialApplication).
            if argumentIRs.contains(where: Self.isPlaceholder) {
                let arguments = compileArguments(argumentIRs)
                return Node { env in
                    try XPathEvaluator.partialApplication(
                        id, bound: try arguments.map { try $0.map { try $0(env) } }, env)
                }
            }
            let call = FunctionLibrary.bind(id, in: space)
            let arguments = argumentIRs.map { compile($0).run }
            return Node { env in
                try call(try arguments.map { try $0(env) }, env)
            }

        // MARK: Type operators (XPath 3.1 §3.14)

        case .instanceOf(let expression, let type):
            let known = Result { try type.requireKnownType() }
            let run = compile(expression).run
            return Node { env in
                try known.get()
                return [.atomic(.boolean(type.matches(try run(env), in: env.functions)))]
            }
        case .treatAs(let expression, let type):
            let known = Result { try type.requireKnownType() }
            let run = compile(expression).run
            return Node { env in
                try known.get()
                let value = try run(env)
                guard type.matches(value, in: env.functions) else {
                    throw XDMError(.XPDY0050, "treat as: value does not match the required type")
                }
                return value
            }
        case .castAs(let expression, let type):
            let target = Result { try XPathEvaluator.requireCastTarget(type) }
            let run = compile(expression).run
            return Node { env in
                try target.get()
                return try XPathEvaluator.cast(try run(env), to: type,
                                               namespaces: env.staticNamespaces)
            }
        case .castableAs(let expression, let type):
            let target = Result { try XPathEvaluator.requireCastTarget(type) }
            let run = compile(expression).run
            return Node { env in
                try target.get()
                let operand = try run(env)
                do {
                    _ = try XPathEvaluator.cast(operand, to: type,
                                                namespaces: env.staticNamespaces)
                    return [.atomic(.boolean(true))]
                } catch {
                    return [.atomic(.boolean(false))]
                }
            }

        // MARK: String concatenation and simple map (XPath 3.1 §3.6, §3.15)

        case .stringConcat(let a, let b):
            let (left, right) = (compile(a), compile(b))
            let (l, r) = (left.run, right.run)
            return folding([left, right]) { env in
                [.atomic(.string(try XPathEvaluator.concatOperand(l(env))
                                 + XPathEvaluator.concatOperand(r(env))))]
            }
        case .pipeline:
            // XPath 4.0's pipeline: the interpreter's (a sequence as the
            // context value is its alone)
            return fallback(ir)
        case .butWith:
            // XPath 4.0's `but with': the interpreter's (cl plan-0347)
            return fallback(ir)

        case .simpleMap(let a, let b):
            let (source, mapping) = (compile(a).run, compile(b).run)
            return Node { env in
                let items = try source(env)
                var out: XDMSequence = []
                var scope = env
                for (index, item) in items.enumerated() {
                    scope.contextItem = item
                    scope.contextPosition = index + 1
                    scope.contextSize = items.count
                    out.append(contentsOf: try mapping(scope))
                }
                return out
            }

        // MARK: Function items, maps and arrays (plan-0004 R3)
        //
        // Compiled since 2026-10-26: the group the interpreter ran for
        // every compiled tree, and the whole of H4's refutation. The
        // rules are XPathEvaluator's value-level functions
        // (XPathEvaluator+FunctionItems.swift), called by both engines.

        case .argumentPlaceholder:
            // Reachable only if `?` escaped an argument list.
            return Node { _ in
                throw XDMError(.XPST0003, "`?` is only an argument placeholder inside a call")
            }

        case .namedFunctionRef(let id, let arity):
            return Node { env in [.function(FunctionLibrary.functionItem(id, arity: arity, env))] }

        case .dynamicCall(let target, let argumentIRs):
            let callee = compile(target).run
            let arguments = compileArguments(argumentIRs)
            return Node { env in
                let subject = try callee(env)
                return try XPathEvaluator.dynamicCall(
                    subject, try arguments.map { try $0.map { try $0(env) } }, env)
            }

        case .mapConstructor(let entries):
            let compiled = entries.map { (key: compile($0.key).run, value: compile($0.value).run) }
            return Node { env in
                try XPathEvaluator.makeMap(try compiled.map { (key: try $0.key(env), value: try $0.value(env)) })
            }

        case .squareArray(let members):
            let runs = members.map { compile($0).run }
            return Node { env in [.array(XDMArray(try runs.map { try $0(env) }))] }

        case .curlyArray(let body):
            let run = compile(body).run
            return Node { env in [.array(XDMArray(try run(env).map { [$0] }))] }

        case .lookup(let target, let key):
            let subject = compile(target).run
            if case .expression(let keyIR) = key {
                let keys = compile(keyIR).run
                return Node { env in
                    let value = try subject(env)
                    return try XPathEvaluator.lookup(value, .keys(try keys(env).atomized()))
                }
            }
            let selector = try! XPathEvaluator.selector(key) { _ in [] }
            return Node { env in try XPathEvaluator.lookup(try subject(env), selector) }

        case .inlineFunction(let parameters, let result, let body):
            // The body is compiled once; each function item the
            // expression makes closes over the environment it was made in.
            let run = compile(body).run
            return Node { env in
                XPathEvaluator.inlineFunction(parameters, result: result, captured: env, body: run)
            }
        }
    }

    private static func isPlaceholder(_ ir: XPathIR) -> Bool {
        if case .argumentPlaceholder = ir { return true }
        return false
    }

    /// Arguments that may hold `?`: nil marks one. Each is still
    /// compiled, placeholder or not, so node ids stay the IR's pre-order.
    private mutating func compileArguments(_ irs: [XPathIR]) -> [XPathClosure?] {
        irs.map { ir in
            let run = compile(ir).run
            return Self.isPlaceholder(ir) ? nil : run
        }
    }

    // MARK: - Fallback

    /// The subtree as the interpreter runs it, through the seam,
    /// counted. Its nodes keep their ids (they are skipped, not
    /// renumbered), so ids still index the IR in pre-order.
    private mutating func fallback(_ ir: XPathIR) -> Node {
        let size = ir.nodeCount
        report.fallbacks[ir.caseName, default: 0] += 1
        report.fallbackNodes += size
        report.nodes += size - 1
        nextID += size - 1
        return Node(PreparedXPath.interpreted(ir))
    }

    // MARK: - Folding

    /// `run`, or its value when every operand is a constant and it
    /// evaluates without error. Only for operators whose result
    /// depends on nothing but their operands: no function call is
    /// folded, since many read the dynamic context. A fold that raises
    /// is not a fold — the error belongs to evaluation.
    private mutating func folding(_ operands: [Node],
                                  _ run: @escaping XPathClosure) -> Node {
        guard operands.allSatisfy({ $0.constant != nil }),
              let value = try? run(foldEnvironment) else {
            return Node(run)
        }
        report.folded += 1
        return Node(constant: value)
    }

    // MARK: - Operator families

    private mutating func arithmetic(_ op: XPathEvaluator.ArithOp,
                                     _ a: XPathIR, _ b: XPathIR) -> Node {
        let (left, right) = (compile(a), compile(b))
        let (l, r) = (left.run, right.run)
        return folding([left, right]) { env in
            // An empty operand empties the result, and the right is
            // not evaluated when the left is empty (the interpreter's
            // order; it decides which of two errors is raised).
            guard let x = try l(env).singletonAtomic(),
                  let y = try r(env).singletonAtomic() else { return [] }
            return try XPathEvaluator.arithmetic(op, x, y, implicitTimezone: env.implicitTimezone)
        }
    }

    private mutating func valueCompare(_ op: XPathEvaluator.CompareOp,
                                       _ a: XPathIR, _ b: XPathIR) -> Node {
        let (left, right) = (compile(a), compile(b))
        let (l, r) = (left.run, right.run)
        return folding([left, right]) { env in
            guard let x = try l(env).singletonAtomic(),
                  let y = try r(env).singletonAtomic() else { return [] }
            return [.atomic(.boolean(try XPathEvaluator.valueCompareAtoms(
                op, x, y, implicitTimezone: env.implicitTimezone,
                collation: env.defaultCollation)))]
        }
    }

    private mutating func generalCompare(_ op: XPathEvaluator.CompareOp,
                                         _ a: XPathIR, _ b: XPathIR) -> Node {
        // against `low to high', decided by the bounds where it can be
        // (XPathEvaluator.rangeCompare; plan-0026 S5)
        if case .range(let lowIR, let highIR) = a.isRange && !b.isRange ? a : b, a.isRange != b.isRange {
            let rangeOnLeft = a.isRange
            let (low, high, other) = (compile(lowIR).run, compile(highIR).run, compile(rangeOnLeft ? b : a).run)
            return Node { env in
                try XPathEvaluator.rangeCompare(op, rangeOnLeft: rangeOnLeft, try low(env), try high(env),
                                                try other(env), implicitTimezone: env.implicitTimezone)
            }
        }
        let (left, right) = (compile(a), compile(b))
        let (l, r) = (left.run, right.run)
        return folding([left, right]) { env in
            try XPathEvaluator.generalCompare(op, try l(env).atomized(), try r(env).atomized(),
                                              implicitTimezone: env.implicitTimezone,
                                              collation: env.defaultCollation,
                                              namespaces: env.staticNamespaces)
        }
    }

    private mutating func nodeComparison(_ comparison: XPathEvaluator.NodeComparison,
                                         _ a: XPathIR, _ b: XPathIR) -> Node {
        let (l, r) = (compile(a).run, compile(b).run)
        return Node { env in
            guard let x = try XPathEvaluator.singletonNode(try l(env)),
                  let y = try XPathEvaluator.singletonNode(try r(env)) else { return [] }
            return XPathEvaluator.compareNodes(comparison, x, y)
        }
    }

    private mutating func setOperator(_ set: XPathEvaluator.SetOperator,
                                      _ a: XPathIR, _ b: XPathIR) -> Node {
        let (l, r) = (compile(a).run, compile(b).run)
        return Node { env in
            let x = try XPathEvaluator.nodesOnly(try l(env))
            let y = try XPathEvaluator.nodesOnly(try r(env))
            return XPathEvaluator.combine(set, x, y)
        }
    }

    private mutating func quantified(some: Bool,
                                     _ bindings: [XPathIR.Binding],
                                     _ body: XPathIR) -> Node {
        let values = bindings.map { ($0, compile($0.value).run) }
        let bodyRun = compile(body).run
        var test: (XPathEnvironment) throws -> Bool = { env in
            try bodyRun(env).effectiveBooleanValue()
        }
        for (binding, value) in values.reversed() {
            let next = test
            let name = binding.name
            test = { env in
                var scope = env
                for item in try binding.collection(try value(env), in: env.functions) {
                    scope.variables[name] = [item]
                    let satisfied = try next(scope)
                    if some, satisfied { return true }
                    if !some, !satisfied { return false }
                }
                return !some
            }
        }
        let decide = test
        return Node { env in [.atomic(.boolean(try decide(env)))] }
    }

    // MARK: - Paths

    /// How a path's node set starts — the interpreter's four seeds,
    /// chosen at compile time.
    enum PathSeed {
        case none
        case root
        /// `.` first; `alone` when it is the whole path.
        case dot(alone: Bool)
        /// An axis step first, from the context item.
        case relative
        /// `$var/…`, `(expr)/…`.
        case expression(XPathClosure)
    }

    /// One stage after the seed.
    enum PathStage {
        /// `//name`, the bare descendant-or-self + child pair folded.
        case descendant(XPathEvaluator.StepName, id: Int)
        case axis(Axis, NodeTest, XPathEvaluator.StepName?, [StepPredicate], id: Int)
        /// A non-axis step, evaluated once per node with the focus set.
        case expression(XPathClosure)
    }

    struct StepPredicate {
        /// Set only for a LITERAL position in the IR, as the
        /// interpreter decides it (`literalPosition(of:)`).
        let position: Int?
        let run: XPathClosure
    }

    private mutating func compilePath(_ steps: [XPathIR], bareStepID: Int?) -> Node {
        var remaining = steps[...]
        let seed: PathSeed
        switch remaining.first {
        case .some(.root):
            _ = takeID()
            seed = .root
            remaining = remaining.dropFirst()
        case .some(.contextItem):
            _ = takeID()
            seed = .dot(alone: remaining.count == 1)
            remaining = remaining.dropFirst()
        case .some(.step):
            seed = .relative
        case .some(let head):
            seed = .expression(compile(head).run)
            remaining = remaining.dropFirst()
        case .none:
            seed = .none
        }

        var stages: [PathStage] = []
        var pending = Array(remaining)[...]
        var first = true
        while let stepIR = pending.first {
            pending = pending.dropFirst()
            // The bare step's own node was numbered by `compile`.
            let ownID = first && bareStepID != nil
            first = false
            guard case .step(let axis, let test, let predicates) = stepIR else {
                stages.append(.expression(compile(stepIR).run))
                continue
            }
            let stepID = ownID ? bareStepID! : takeID()
            if axis == .descendantOrSelf, case .anyNode = test, predicates.isEmpty,
               case .step(.child, let childTest, let childPredicates)? = pending.first,
               childPredicates.isEmpty,
               let name = XPathEvaluator.StepName(childTest) {
                _ = takeID()
                pending = pending.dropFirst()
                stages.append(.descendant(name, id: stepID))
                continue
            }
            let compiled = predicates.map {
                StepPredicate(position: XPathEvaluator.literalPosition(of: $0),
                              run: compile($0).run)
            }
            let name = axis == .child || axis == .attribute ? XPathEvaluator.StepName(test) : nil
            stages.append(.axis(axis, test, name, compiled, id: stepID))
        }
        let plan = stages
        if let probe = instrumentation?.probe {
            return Node { env in try Self.runPath(seed, plan, env, probe: probe()) }
        }
        return Node { env in try Self.runPath(seed, plan, env, probe: nil) }
    }

    static func runPath(_ seed: PathSeed,
                        _ stages: [PathStage],
                        _ env: XPathEnvironment,
                        probe: StageProbe?) throws -> XDMSequence {
        var nodes: [any XDMNode]
        switch seed {
        case .none:
            return []
        case .root:
            guard let item = env.contextItem, case .node(let n) = item else {
                throw XDMError(.XPDY0002, "absolute path with no context node")
            }
            guard n.root.nodeKind == .document else {
                throw XDMError(.XPDY0050, "the root of the context node's tree is not a document node")
            }
            nodes = [n.root]
        case .dot(let alone):
            // XPTY0019 (XPath 3.1 §3.3.2), not a leading axis step's
            // XPTY0020: see XPathEvaluator.evalPath.
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "path from `.` with no context item")
            }
            guard case .node(let n) = item else {
                if alone { return [item] }
                throw XDMError(.XPTY0019, "path step applied to a non-node")
            }
            nodes = [n]
        case .relative:
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "relative path with no context item")
            }
            guard case .node(let n) = item else {
                throw XDMError(.XPTY0020, "context item for a path step is not a node")
            }
            nodes = [n]
        case .expression(let head):
            nodes = try head(env).map { item in
                guard case .node(let n) = item else {
                    throw XDMError(.XPTY0019, "path step applied to a non-node")
                }
                return n
            }
        }

        for (offset, stage) in stages.enumerated() {
            switch stage {
            case .descendant(let name, let id):
                if let probe {
                    let origins = nodes
                    nodes = try probe.stage(id, "step descendant::\(name.local) (folded //)",
                                            inputs: origins.count) {
                        XPathEvaluator.applyDescendantNameStep(name.uri, name.local, to: origins)
                    }
                } else {
                    nodes = XPathEvaluator.applyDescendantNameStep(name.uri, name.local, to: nodes)
                }
            case .axis(let axis, let test, let name, let predicates, let id):
                if let probe {
                    let origins = nodes
                    nodes = try probe.stage(id, "step \(axis)::\(test)", inputs: origins.count) {
                        try XPathEvaluator.applyStep(axis, test, name, predicates,
                                                     to: origins, env,
                                                     position: { $0.position },
                                                     evaluate: { try $0.run($1) })
                    }
                } else {
                    nodes = try XPathEvaluator.applyStep(axis, test, name, predicates,
                                                         to: nodes, env,
                                                         position: { $0.position },
                                                         evaluate: { try $0.run($1) })
                }
            case .expression(let run):
                // The interpreter's non-axis step, rule for rule
                // (XPath 3.1 §3.3.1): every step but the last yields
                // nodes; the last yields nodes or non-nodes, not both.
                var items: [Item] = []
                var stepEnv = env
                for (index, node) in nodes.enumerated() {
                    stepEnv.contextItem = .node(node)
                    stepEnv.contextPosition = index + 1
                    stepEnv.contextSize = nodes.count
                    items.append(contentsOf: try run(stepEnv))
                }
                let isLast = offset == stages.count - 1
                let allNodes = items.allSatisfy { if case .node = $0 { return true }
                                                  else { return false } }
                if allNodes {
                    // XPath 3.1 §3.3.1.1: E1/E2's nodes, duplicates eliminated by
                    // identity, in document order (QT3 K2-Steps-15; plan-0038 S3)
                    nodes = items.compactMap { if case .node(let n) = $0 { return n }
                                               else { return nil } }.inDocumentOrder()
                    continue
                }
                guard isLast else {
                    throw XDMError(.XPTY0019,
                                   "a path step that is not the last produced a non-node")
                }
                let anyNode = items.contains { if case .node = $0 { return true }
                                               else { return false } }
                if anyNode {
                    throw XDMError(.XPTY0018,
                                   "the last step of a path produced both nodes and non-nodes")
                }
                return items
            }
        }
        return nodes.map { Item.node($0) }
    }
}

/// What compiling an expression produced, beside the closure.
public struct XPathCompileReport: Sendable, Equatable {
    /// IR nodes in the expression, fallback subtrees included.
    public var nodes = 0
    /// Fallback ROOTS by IR case name: subtrees the interpreter runs.
    public var fallbacks: [String: Int] = [:]
    /// IR nodes inside those subtrees (H4's numerator).
    public var fallbackNodes = 0
    /// Nodes replaced by their value at compile time.
    public var folded = 0
    /// The WHOLE expression is a constant: evaluating it reads nothing.
    public var constant = false

    public init() {}
}
