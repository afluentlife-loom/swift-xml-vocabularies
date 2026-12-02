import Foundation
import XDM

// The Studio-facing entry point (plan-0004 S5): compile an expression
// in a static context to a handle, or to a static error with its code
// and position; evaluate the handle against a context item and
// variable values, as often as the data changes. Telemetry goes to an
// observer the caller passes (XPathTelemetry.swift).

/// What an expression is compiled in (XPath 3.1 §2.1.1).
public struct XPathStaticContext {
    /// In-scope namespaces, prefix → URI.
    public var namespaces: [String: String]
    public var defaultElementNamespace: String
    /// In-scope variables. When set, a reference to any other variable
    /// is XPST0008 at COMPILE, and evaluation requires a value for each
    /// declared variable the expression references. Nil: variables are
    /// whatever evaluation supplies, and an unbound one is XPST0008
    /// when it is reached.
    public var variables: Set<String>?
    /// The functions the expression may call.
    public var functions: FunctionSpace
    /// Which engine runs it: the seam (docs/xpath-closure-compiler.md).
    public var strategy: XPathStrategy
    /// Namespaces an unprefixed call name is looked up in before fn: —
    /// a host language's own bare-named library (XForms' instance()).
    /// Empty: XPath's rule, every unprefixed name is fn:'s.
    public var unprefixedFunctionNamespaces: [String]

    public init(namespaces: [String: String] = XPathParser.predeclaredNamespaces,
                defaultElementNamespace: String = "",
                variables: Set<String>? = nil,
                functions: FunctionSpace = .builtins,
                strategy: XPathStrategy = .standard,
                unprefixedFunctionNamespaces: [String] = []) {
        self.namespaces = namespaces
        self.defaultElementNamespace = defaultElementNamespace
        self.variables = variables
        self.functions = functions
        self.strategy = strategy
        self.unprefixedFunctionNamespaces = unprefixedFunctionNamespaces
    }
}

/// A static error, positioned for a caret: offsets are UTF-16 code
/// units into the expression text (what the parser's spans count),
/// line and column are 1-based, the column in the same units.
public struct XPathStaticError: Error, Codable, Sendable, Equatable, CustomStringConvertible {
    public var code: String
    public var message: String
    public var offset: Int
    public var length: Int
    public var line: Int
    public var column: Int

    init(code: String, message: String, span: SourceSpan, in text: String) {
        self.code = code
        self.message = message
        self.offset = span.start
        self.length = Swift.max(0, span.end - span.start)
        let before = text.utf16.prefix(span.start)
        let newlines = before.enumerated().filter { $0.element == 0x0A }
        self.line = newlines.count + 1
        self.column = span.start - (newlines.last.map { $0.offset + 1 } ?? 0) + 1
    }

    public var description: String { "\(code) at \(line):\(column): \(message)" }
}

/// A compiled expression: compile once, evaluate many.
///
/// Not `Sendable`, like the IR inside it: keep one per thread, or
/// compile one per thread from the same text.
public final class XPathQuery {
    public let expression: String
    /// Stable for the same text in the same static context.
    public let id: String
    public let context: XPathStaticContext
    public let plan: XPathPlanShape
    let ir: XPathIR
    /// Variables the expression reads that it does not bind itself.
    public let freeVariables: Set<String>
    private let prepared: PreparedXPath
    /// The instrumented tree, built on the first profile request.
    private var profiled: (PreparedXPath, ProfileBox)?
    /// Observed evaluations so far: the evaluation id is the query id
    /// and this count. A UUID string was about 0.16 µs of the 0.36 µs
    /// a summary record cost (plan-0004 H5).
    private var evaluations = 0

    private init(expression: String, id: String, context: XPathStaticContext,
                 ir: XPathIR, freeVariables: Set<String>) {
        self.expression = expression
        self.id = id
        self.context = context
        self.ir = ir
        self.freeVariables = freeVariables
        self.prepared = ir.prepared(context.strategy, in: context.functions)
        self.plan = XPathPlanShape(ir, prepared.report, context.functions)
    }

    // MARK: - Compile

    /// Compile `expression`, or throw `XPathStaticError`.
    public static func compile(_ expression: String,
                               in context: XPathStaticContext = XPathStaticContext(),
                               telemetry: XPathTelemetry? = nil,
                               cache: XPathQueryCache? = nil) throws -> XPathQuery {
        let startedAt = telemetry.map { _ in Date() }
        let start = telemetry.map { _ in DispatchTime.now().uptimeNanoseconds }
        let id = identity(expression, context)
        func report(_ query: XPathQuery?, _ error: XPathStaticError?, cacheHit: Bool?) {
            guard let telemetry, let startedAt, let start else { return }
            telemetry.observer.compiled(XPathCompileRecord(
                expressionID: id, requestID: telemetry.requestID, startedAt: startedAt,
                microseconds: Int((DispatchTime.now().uptimeNanoseconds - start) / 1000),
                strategy: context.strategy.rawValue, error: error, plan: query?.plan,
                cacheHit: cacheHit))
        }
        if let cache, let hit = cache.queries[id] {
            report(hit, nil, cacheHit: true)
            return hit
        }
        do {
            let ir: XPathIR
            do {
                ir = try XPathParser.parse(expression, namespaces: context.namespaces,
                                           defaultElementNamespace: context.defaultElementNamespace,
                                           functions: context.functions,
                                           unprefixedFunctionNamespaces: context.unprefixedFunctionNamespaces)
            } catch let diagnostic as ParseDiagnostic {
                throw XPathStaticError(code: diagnostic.code.value, message: diagnostic.message,
                                       span: diagnostic.span, in: expression)
            } catch let error as XDMError {
                // A static error raised without a span: the whole text.
                throw XPathStaticError(code: error.code.value, message: error.message,
                                       span: SourceSpan(start: 0, end: expression.utf16.count),
                                       in: expression)
            }
            let free = ir.freeVariables()
            if let declared = context.variables, let undeclared = free.subtracting(declared).min() {
                throw XPathStaticError(code: "XPST0008",
                                       message: "$\(undeclared) is not declared in the static context",
                                       span: variableSpan(undeclared, in: expression),
                                       in: expression)
            }
            let query = XPathQuery(expression: expression, id: id, context: context,
                                   ir: ir, freeVariables: free)
            cache?.queries[id] = query
            report(query, nil, cacheHit: cache.map { _ in false })
            return query
        } catch let error as XPathStaticError {
            report(nil, error, cacheHit: cache.map { _ in false })
            throw error
        }
    }

    /// FNV-1a over the text and every part of the static context that
    /// can change what the text means.
    static func identity(_ expression: String, _ context: XPathStaticContext) -> String {
        var parts = [expression, context.defaultElementNamespace, context.strategy.rawValue,
                     String(context.functions.count)]
        parts += context.namespaces.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        parts += context.variables.map { ["vars"] + $0.sorted() } ?? ["no-vars"]
        if !context.unprefixedFunctionNamespaces.isEmpty {
            parts += ["unprefixed"] + context.unprefixedFunctionNamespaces
        }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in parts.joined(separator: "\u{0}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// The first `$name` token, by the lexer, so a `$name` inside a
    /// string literal is not mistaken for it. The IR carries no spans
    /// (recommendation R2), so this is the one position a variable
    /// error can have; with the same name both bound and free, it is
    /// the first written.
    private static func variableSpan(_ name: String, in text: String) -> SourceSpan {
        var lexer = XPathLexer(text)
        let tokens = (try? lexer.tokenize()) ?? []
        return tokens.first { $0.kind == .variable(name) }?.span
            ?? SourceSpan(start: 0, end: text.utf16.count)
    }

    // MARK: - Evaluate

    /// Evaluate against `contextItem` (nil: absent) with `variables`.
    ///
    /// - Parameter environment: the rest of the dynamic context — the
    ///   host's document loader, the implicit timezone, and so on. Its
    ///   context item, variables, functions and static namespaces are
    ///   replaced by this call's.
    public func evaluate(contextItem: Item?,
                         variables: [String: XDMSequence] = [:],
                         environment: XPathEnvironment? = nil,
                         telemetry: XPathTelemetry? = nil) throws -> XDMSequence {
        var env = environment ?? XPathEnvironment()
        env.contextItem = contextItem
        env.contextPosition = contextItem == nil ? 0 : 1
        env.contextSize = contextItem == nil ? 0 : 1
        env.variables.merge(variables) { _, new in new }
        env.functions = context.functions
        env.staticNamespaces = context.namespaces
        guard let telemetry else { return try run(prepared, env) }
        return try evaluateObserved(env, telemetry)
    }

    public func evaluate(contextNode: any XDMNode,
                         variables: [String: XDMSequence] = [:],
                         telemetry: XPathTelemetry? = nil) throws -> XDMSequence {
        try evaluate(contextItem: .node(contextNode), variables: variables, telemetry: telemetry)
    }

    private func run(_ prepared: PreparedXPath, _ env: XPathEnvironment) throws -> XDMSequence {
        if context.variables != nil,
           let missing = freeVariables.first(where: { env.variables[$0] == nil }) {
            // XPath 3.1 §2.1.2: a declared variable's value is part of
            // the dynamic context; leaving it out is a missing
            // component, not an unbound name.
            throw XDMError(.XPDY0002, "no value was supplied for the declared variable $\(missing)")
        }
        // A root read borrow, as XPathDocument.query takes: reads
        // proceed, piece-document edits are refused.
        return try ReadExtent.$documentOrder.withValue(true) { try prepared.evaluate(env) }
    }

    private func evaluateObserved(_ env: XPathEnvironment,
                                  _ telemetry: XPathTelemetry) throws -> XDMSequence {
        let startedAt = Date()
        var sink: ProfileSink?
        var tree = prepared
        if telemetry.level >= .profile, context.strategy == .compile {
            let (instrumented, box) = profiledTree()
            sink = ProfileSink(tracing: telemetry.level >= .trace)
            box.sink = sink
            tree = instrumented
        }
        defer { profiled?.1.sink = nil }
        let start = DispatchTime.now().uptimeNanoseconds
        let outcome: Result<XDMSequence, Error> = Result { try run(tree, env) }
        let microseconds = Int((DispatchTime.now().uptimeNanoseconds - start) / 1000)

        evaluations += 1
        let evaluationID = "\(id)-\(evaluations)"
        var record = XPathEvaluationRecord(
            expressionID: id, evaluationID: evaluationID, requestID: telemetry.requestID,
            dataVersion: telemetry.dataVersion, level: telemetry.level,
            strategy: context.strategy.rawValue, startedAt: startedAt,
            microseconds: microseconds)
        switch outcome {
        case .success(let value):
            record.result = XPathResultShape(value)
        case .failure(let error):
            let xdm = error as? XDMError
            record.error = XPathDynamicErrorRecord(
                code: xdm?.code.value ?? "non-XDM error",
                message: xdm?.message ?? "\(error)",
                nodeID: sink?.raisingNode?.id, nodeLabel: sink?.raisingNode?.label)
        }
        if let sink {
            record.nodes = sink.nodes
            record.functions = sink.functions
        }
        telemetry.observer.evaluated(record)
        if let sink, sink.tracing {
            telemetry.observer.traced(XPathTraceBatch(expressionID: id, evaluationID: evaluationID,
                                                      events: sink.events,
                                                      truncated: sink.truncated))
        }
        return try outcome.get()
    }

    /// The instrumented closure tree, compiled once per query on first
    /// use: the ordinary tree stays free of counters.
    private func profiledTree() -> (PreparedXPath, ProfileBox) {
        if let profiled { return profiled }
        let box = ProfileBox()
        var compiler = XPathCompiler(space: context.functions, instrumentation: .init(
            node: { id, label, run in
                { env in
                    guard let sink = box.sink else { return try run(env) }
                    return try sink.node(id, label) { try run(env) }
                }
            },
            probe: { box.sink }))
        let node = compiler.compile(ir)
        let made = (PreparedXPath(strategy: .compile, report: compiler.report, run: node.run), box)
        profiled = made
        return made
    }
}

/// Compiled queries by id: the closure is meant to be compiled once,
/// and a host that keeps one of these sees its hits and misses in the
/// compile records. Not `Sendable`, like the queries it holds.
public final class XPathQueryCache {
    var queries: [String: XPathQuery] = [:]
    public init() {}
    public var count: Int { queries.count }
    public func removeAll() { queries.removeAll() }
}

// MARK: - Plan shape and free variables

extension XPathPlanShape {
    init(_ ir: XPathIR, _ report: XPathCompileReport, _ space: FunctionSpace) {
        var steps = 0, predicates = 0
        var calls: [String: Int] = [:]
        func walk(_ ir: XPathIR) {
            switch ir {
            case .step(_, _, let p): steps += 1; predicates += p.count
            case .filter(_, let p): predicates += p.count
            case .functionCall(let id, _):
                calls[XPathCompiler.displayName(space.name(of: id)), default: 0] += 1
            default: break
            }
            ir.children.forEach(walk)
        }
        walk(ir)
        self.init(nodes: report.nodes, steps: steps, predicates: predicates, calls: calls,
                  folded: report.folded, constant: report.constant,
                  fallbacks: report.fallbacks, fallbackNodes: report.fallbackNodes)
    }
}

extension XPathIR {
    /// Variable names read and not bound by an enclosing for, let,
    /// some or every. A binding's value sees the bindings before it,
    /// not itself (XPath 3.1 §3.9, §3.10, §3.13).
    func freeVariables(bound: Set<String> = []) -> Set<String> {
        switch self {
        case .variable(let name):
            return bound.contains(name) ? [] : [name]
        case .for(let bindings, let body), .let(let bindings, let body),
             .some(let bindings, let body), .every(let bindings, let body):
            var scope = bound
            var free = Set<String>()
            for binding in bindings {
                free.formUnion(binding.value.freeVariables(bound: scope))
                scope.insert(binding.name)
            }
            return free.union(body.freeVariables(bound: scope))
        default:
            return children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables(bound: bound)) }
        }
    }
}
