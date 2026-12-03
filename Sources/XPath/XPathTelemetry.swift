import Foundation
import XDM

// The telemetry SEAM (plan-0004 S5): the engine measures and hands
// plain records to an observer; where they go is the host's business
// (selvedge-remote's consult note, swift-xc-work/telemetry-consult.md:
// "the engine reports and the transport carries"). No transport here.

/// How much one compile or evaluation reports. A parameter of the
/// CALL, so one REPL request can ask for a profile without slowing
/// every other evaluation in the app.
public enum XPathTelemetryLevel: Int, Codable, Sendable, Comparable {
    /// One record per compile and per evaluation: totals, outcome,
    /// result shape. Two clock reads and a walk of the result.
    case summary = 1
    /// Plus per-node and per-function breakdowns, aggregated. Runs a
    /// separately compiled, instrumented closure tree, built on the
    /// first profile request and kept on the query.
    case profile = 2
    /// Plus an ordered event stream, capped at `traceEventLimit`.
    case trace = 3

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Receives records, on the evaluating thread, AFTER the work they
/// describe (trace events too, in one batch). Implementations must
/// not throw into the engine and should return quickly.
public protocol XPathTelemetryObserver: AnyObject {
    func compiled(_ record: XPathCompileRecord)
    func evaluated(_ record: XPathEvaluationRecord)
    func traced(_ batch: XPathTraceBatch)
}

extension XPathTelemetryObserver {
    public func traced(_ batch: XPathTraceBatch) {}
}

/// What one call asks for. The engine never invents `requestID` or
/// `dataVersion`: it carries what the caller supplies, so the Studio's
/// request and the app's data generation join the records.
public struct XPathTelemetry {
    public var observer: any XPathTelemetryObserver
    public var level: XPathTelemetryLevel
    public var requestID: String?
    public var dataVersion: String?

    public init(observer: any XPathTelemetryObserver, level: XPathTelemetryLevel = .summary,
                requestID: String? = nil, dataVersion: String? = nil) {
        self.observer = observer
        self.level = level
        self.requestID = requestID
        self.dataVersion = dataVersion
    }
}

// MARK: - Records

/// One compile. Every field is a value; the struct is Codable so a host
/// can send it as it is.
public struct XPathCompileRecord: Codable, Sendable, Equatable {
    /// Stable for the same text in the same static context: joins this
    /// record to every evaluation of the query.
    public var expressionID: String
    public var requestID: String?
    public var startedAt: Date
    public var microseconds: Int
    public var strategy: String
    /// Nil when the compile succeeded.
    public var error: XPathStaticError?
    /// Nil when the compile failed.
    public var plan: XPathPlanShape?
    /// Nil when no cache was consulted.
    public var cacheHit: Bool?
}

/// What the compiler made of the expression.
public struct XPathPlanShape: Codable, Sendable, Equatable {
    public var nodes: Int
    public var steps: Int
    public var predicates: Int
    /// Static calls by function name (`fn:count`, `Q{uri}local`).
    public var calls: [String: Int]
    public var folded: Int
    public var constant: Bool
    /// Fallback roots by IR case: subtrees the interpreter runs.
    public var fallbacks: [String: Int]
    public var fallbackNodes: Int
}

/// One evaluation.
public struct XPathEvaluationRecord: Codable, Sendable, Equatable {
    public var expressionID: String
    public var evaluationID: String
    public var requestID: String?
    public var dataVersion: String?
    public var level: XPathTelemetryLevel
    public var strategy: String
    public var startedAt: Date
    public var microseconds: Int
    /// Nil when the evaluation returned a value.
    public var error: XPathDynamicErrorRecord?
    /// Nil when it raised.
    public var result: XPathResultShape?
    /// Profile and trace levels only, and only for a compiled query:
    /// per IR node (by its pre-order id), in id order.
    public var nodes: [XPathNodeProfile]?
    /// Profile and trace levels: calls and inclusive time by name.
    public var functions: [String: XPathFunctionProfile]?
}

public struct XPathDynamicErrorRecord: Codable, Sendable, Equatable {
    public var code: String
    public var message: String
    /// The innermost IR node that raised it, at profile level and
    /// above (the plain tree carries no instrumentation to know).
    public var nodeID: Int?
    public var nodeLabel: String?
}

public struct XPathResultShape: Codable, Sendable, Equatable {
    public var items: Int
    /// `element`, `attribute`, `xs:integer`, `map`, …
    public var kinds: [String: Int]
}

public struct XPathNodeProfile: Codable, Sendable, Equatable {
    public var nodeID: Int
    /// The IR case, `call fn:name` for a call, `step axis::test` for
    /// a path step, with ` (interpreted)` on a fallback root.
    public var label: String
    public var calls: Int
    /// Items returned, summed over calls.
    public var itemsOut: Int
    /// Inclusive time.
    public var microseconds: Int
    /// For a path step: nodes it started from and nodes it selected.
    public var inputs: Int?
    public var outputs: Int?
    public var raised: Int
}

public struct XPathFunctionProfile: Codable, Sendable, Equatable {
    public var calls: Int
    public var microseconds: Int
}

public struct XPathTraceBatch: Codable, Sendable, Equatable {
    public var expressionID: String
    public var evaluationID: String
    public var events: [XPathTraceEvent]
    /// Events stopped at the limit; the evaluation went on.
    public var truncated: Bool
}

public struct XPathTraceEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case enter, leave, raise }
    public var kind: Kind
    public var nodeID: Int
    public var label: String
    /// Items returned, on `leave`.
    public var items: Int?
}

public let traceEventLimit = 10_000

// MARK: - The sink an instrumented tree reports into

/// One evaluation's counters. Plain integer and clock arithmetic, on
/// the evaluating thread; built only at profile level and above.
final class ProfileSink: XPathCompiler.StageProbe {
    private struct Counter {
        var label: String
        var calls = 0, itemsOut = 0, nanoseconds: UInt64 = 0, raised = 0
        var inputs: Int?, outputs: Int?

        mutating func record(items: Int, _ elapsed: UInt64, raised: Bool) {
            calls += 1
            itemsOut += items
            nanoseconds += elapsed
            if raised { self.raised += 1 }
        }
    }
    private var counters: [Int: Counter] = [:]
    private(set) var raisingNode: (id: Int, label: String)?
    let tracing: Bool
    private(set) var events: [XPathTraceEvent] = []
    private(set) var truncated = false

    init(tracing: Bool) { self.tracing = tracing }

    private func event(_ kind: XPathTraceEvent.Kind, _ id: Int, _ label: String, _ items: Int? = nil) {
        guard tracing else { return }
        guard events.count < traceEventLimit else { truncated = true; return }
        events.append(XPathTraceEvent(kind: kind, nodeID: id, label: label, items: items))
    }

    /// Time `body`, count what it returns, and remember the innermost
    /// node that raised (inner nodes finish first, so the first to
    /// record a raise is the innermost).
    private func measure<T>(_ id: Int, _ label: String, _ count: (T) -> Int,
                            _ body: () throws -> T) throws -> T {
        event(.enter, id, label)
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let result = try body()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            counters[id, default: Counter(label: label)]
                .record(items: count(result), elapsed, raised: false)
            event(.leave, id, label, count(result))
            return result
        } catch {
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            counters[id, default: Counter(label: label)].record(items: 0, elapsed, raised: true)
            if raisingNode == nil { raisingNode = (id, label) }
            event(.raise, id, label)
            throw error
        }
    }

    func node(_ id: Int, _ label: String, _ body: () throws -> XDMSequence) throws -> XDMSequence {
        try measure(id, label, { $0.count }, body)
    }

    func stage(_ id: Int, _ label: String, inputs: Int,
               _ body: () throws -> [any XDMNode]) throws -> [any XDMNode] {
        let selected = try measure(id, label, { $0.count }, body)
        if var counter = counters[id] {
            counter.inputs = (counter.inputs ?? 0) + inputs
            counter.outputs = (counter.outputs ?? 0) + selected.count
            counters[id] = counter
        }
        return selected
    }

    var nodes: [XPathNodeProfile] {
        counters.sorted { $0.key < $1.key }.map { id, c in
            XPathNodeProfile(nodeID: id, label: c.label, calls: c.calls, itemsOut: c.itemsOut,
                             microseconds: Int(c.nanoseconds / 1000),
                             inputs: c.inputs, outputs: c.outputs, raised: c.raised)
        }
    }

    var functions: [String: XPathFunctionProfile] {
        var out: [String: XPathFunctionProfile] = [:]
        for c in counters.values where c.label.hasPrefix("call ") {
            let name = String(c.label.dropFirst(5))
            var f = out[name] ?? XPathFunctionProfile(calls: 0, microseconds: 0)
            f.calls += c.calls
            f.microseconds += Int(c.nanoseconds / 1000)
            out[name] = f
        }
        return out
    }
}

/// Where an instrumented tree finds the current evaluation's sink: set
/// for the length of one profiled evaluation, nil otherwise. A query is
/// not `Sendable`, so one box serves one thread.
final class ProfileBox {
    var sink: ProfileSink?
}

// MARK: - Shapes

extension XPathResultShape {
    init(_ result: XDMSequence) {
        var kinds: [String: Int] = [:]
        for item in result { kinds[Self.kind(of: item), default: 0] += 1 }
        self.init(items: result.count, kinds: kinds)
    }

    static func kind(of item: Item) -> String {
        switch item {
        case .node(let n):
            switch n.nodeKind {
            case .document: return "document-node"
            case .element: return "element"
            case .attribute: return "attribute"
            case .text: return "text"
            case .comment: return "comment"
            case .processingInstruction: return "processing-instruction"
            case .namespace: return "namespace-node"
            }
        case .map: return "map"
        case .array: return "array"
        case .function: return "function"
        // a telemetry label only, named as fn:type-of names it (F&O 4.0
        // spec:fn-40#func-type-of “fn:type-of”)
        case .jnode: return "jnode"
        case .atomic(let a):
            if let derived = a.derivedTypeName { return "xs:" + derived }
            switch a {
            case .string: return "xs:string"
            case .boolean: return "xs:boolean"
            case .number(.integer): return "xs:integer"
            case .number(.decimal): return "xs:decimal"
            case .number(.double): return "xs:double"
            case .number: return "xs:float"
            case .anyURI: return "xs:anyURI"
            case .qName: return "xs:QName"
            case .untypedAtomic: return "xs:untypedAtomic"
            case .dateTime: return "xs:dateTime"
            case .date: return "xs:date"
            case .time: return "xs:time"
            case .gregorian(let g): return "xs:" + g.kind.rawValue
            case .duration(let d): return "xs:\(d.kind)"
            default: return "xs:anyAtomicType"
            }
        }
    }
}
