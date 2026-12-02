import Foundation
import XDM
import XPath

// The device engine (plan-0011 S2): what a phone's form runtime asks of
// the port — compile an expression in a model's static context, evaluate
// it against the model's instances, a context node and variables — with
// every argument and every answer a JSON string, so the host side (JNI
// and Kotlin today; any FFI tomorrow) passes text and integer handles
// only, and a different engine (plan-0012's Rust) could stand behind the
// same strings.
//
// The JSON shapes are the oracle's (plan-0011 S3), so a device result
// and a CL result are compared as they stand:
//   item, atomic   {"type": "xs:integer", "value": "<fn:string of it>"}
//   item, node     {"type": "element()", "name": "local" | "Q{uri}local", "value": "<string value>"}
//   item, other    {"type": "map(*)" | "array(*)" | "function(*)"}
//   success        {"result": [item, …], "ns": <evaluation time>}
//   error          {"error": {"code": "XPTY0004", "message": "…", "line": 1, "column": 3}}

/// The XForms namespace: where the bare-named XForms functions live, and
/// the namespace an unprefixed call is looked up in before fn:.
public let xformsNamespace = "http://www.w3.org/2002/xforms"

// MARK: - JSON shapes

public struct DeviceItem: Codable, Equatable, Sendable {
    public var type: String
    public var name: String?
    public var value: String?
}

public struct DeviceError: Codable, Equatable, Sendable {
    public var code: String
    public var message: String
    public var line: Int?
    public var column: Int?
}

/// One answer: a result or an error, never both.
public struct DeviceAnswer: Codable, Equatable, Sendable {
    public var id: String?
    public var result: [DeviceItem]?
    public var error: DeviceError?
    public var ns: Int?
}

public struct DeviceInstance: Codable, Sendable {
    public var id: String
    public var xml: String
}

public struct DeviceValue: Codable, Sendable {
    public var type: String
    public var value: String
}

/// A case of the oracle's file (plan-0011 S3).
public struct DeviceCase: Codable, Sendable {
    public var id: String
    public var expression: String
    public var instances: [DeviceInstance]?
    public var context: String?
    public var variables: [String: DeviceValue]?
}

// MARK: - Instances

/// One model's instances by id, the first the default. A class because
/// the model's instance() closure holds it and the host replaces an
/// instance's document as the data changes; locked because that closure
/// must be Sendable.
final class InstanceSet: @unchecked Sendable {
    private let lock = NSLock()
    private var order: [String] = []
    private var documents: [String: any XDMNode] = [:]

    func set(_ id: String, _ document: any XDMNode) {
        lock.lock(); defer { lock.unlock() }
        if documents[id] == nil { order.append(id) }
        documents[id] = document
    }

    /// The document node of `id`; nil or "" is the default instance.
    func document(_ id: String?) -> (any XDMNode)? {
        lock.lock(); defer { lock.unlock() }
        guard let id, !id.isEmpty else { return order.first.flatMap { documents[$0] } }
        return documents[id]
    }

    /// XForms 1.1 §7.11.1: the root element of the named instance, or of
    /// the default one when the id is omitted or empty; an id that names
    /// no instance gives the empty node-set.
    func rootElement(_ id: String?) -> (any XDMNode)? {
        document(id)?.children.first { $0.nodeKind == .element }
    }
}

// MARK: - A model

/// A static context and its instances: what every query of one form is
/// compiled in.
final class DeviceModel {
    let instances = InstanceSet()
    let context: XPathStaticContext

    init() {
        var builder = FunctionSpace.Builder()
        let instances = self.instances
        // instance() is the one XForms function the address form calls;
        // the rest of XForms 1.1 §7 is not here (plan-0011 finding).
        _ = try! builder.register(namespace: xformsNamespace, localName: "instance",
                                  arities: 0...1) { arguments, _ in
            let id = arguments.first.map { $0.first?.stringValue ?? "" }
            return instances.rootElement(id).map { [.node($0)] } ?? []
        }
        context = XPathStaticContext(functions: builder.build(),
                                     unprefixedFunctionNamespaces: [xformsNamespace])
    }
}

// MARK: - The engine

/// Handles to models and compiled queries, for a host that holds
/// integers. One per process (`shared`), locked: the JNI calls may come
/// from any thread, though one query is evaluated by one at a time.
public final class DeviceEngine: @unchecked Sendable {
    public static let shared = DeviceEngine()

    private let lock = NSLock()
    private var next: Int64 = 0
    private var models: [Int64: DeviceModel] = [:]
    private var queries: [Int64: (query: XPathQuery, model: DeviceModel)] = [:]

    public init() {}

    private func handle() -> Int64 { next += 1; return next }

    // MARK: Models and instances

    /// `[{"id": …, "xml": …}, …]` → `{"model": n}`, or an error.
    public func createModel(instancesJSON: String) -> String {
        do {
            let instances = try decode([DeviceInstance].self, instancesJSON)
            let model = DeviceModel()
            for instance in instances {
                model.instances.set(instance.id, try XMLLoader.load(string: instance.xml))
            }
            lock.lock(); defer { lock.unlock() }
            let id = handle()
            models[id] = model
            return encodeObject(["model": id])
        } catch {
            return encode(answer(error))
        }
    }

    /// Replace (or add) one instance's document: the data changed.
    public func setInstance(model: Int64, id: String, xml: String) -> String {
        guard let model = withLock({ models[model] }) else { return encode(noSuch("model", model)) }
        do {
            model.instances.set(id, try XMLLoader.load(string: xml))
            return encodeObject(["ok": 1])
        } catch {
            return encode(answer(error))
        }
    }

    // MARK: Compile, evaluate, release

    /// `{"query": n, "free": [names]}`, or a static error with its line
    /// and column.
    public func compile(model: Int64, expression: String) -> String {
        guard let model = withLock({ models[model] }) else { return encode(noSuch("model", model)) }
        do {
            let query = try XPathQuery.compile(expression, in: model.context)
            let id = withLock { () -> Int64 in
                let id = handle()
                queries[id] = (query, model)
                return id
            }
            let free = query.freeVariables.sorted()
            let data = try JSONSerialization.data(withJSONObject: ["query": id, "free": free],
                                                  options: [.sortedKeys])
            return String(decoding: data, as: UTF8.self)
        } catch {
            return encode(answer(error))
        }
    }

    /// Evaluate a compiled query. `context` is an XPath selecting one
    /// node from the default instance's document node (nil: the default
    /// instance's root element, or no context item when the model has no
    /// instances); `variablesJSON` is `{"name": {"type", "value"}}`.
    public func evaluate(query: Int64, context: String?, variablesJSON: String?) -> String {
        guard let (query, model) = withLock({ queries[query] }) else {
            return encode(noSuch("query", query))
        }
        do {
            let item = try contextItem(context, in: model)
            let variables = try variableValues(variablesJSON)
            let start = DispatchTime.now().uptimeNanoseconds
            let value = try query.evaluate(contextItem: item, variables: variables)
            let ns = Int(DispatchTime.now().uptimeNanoseconds - start)
            return encode(DeviceAnswer(result: value.map(Self.item), ns: ns))
        } catch {
            return encode(answer(error))
        }
    }

    public func release(_ handle: Int64) {
        withLock {
            if queries.removeValue(forKey: handle) == nil { models.removeValue(forKey: handle) }
        }
    }

    /// Evaluate `iterations` times after `warmup`, timing each inside
    /// Swift: `{"n", "medianNs", "p95Ns", "minNs", "maxNs"}`. What the
    /// host's own clock adds (JNI, strings, JSON) is the host's to time.
    public func bench(query: Int64, context: String?, variablesJSON: String?,
                      warmup: Int, iterations: Int) -> String {
        guard let (query, model) = withLock({ queries[query] }) else {
            return encode(noSuch("query", query))
        }
        do {
            let item = try contextItem(context, in: model)
            let variables = try variableValues(variablesJSON)
            for _ in 0..<warmup { _ = try query.evaluate(contextItem: item, variables: variables) }
            var times: [UInt64] = []
            times.reserveCapacity(iterations)
            for _ in 0..<iterations {
                let start = DispatchTime.now().uptimeNanoseconds
                _ = try query.evaluate(contextItem: item, variables: variables)
                times.append(DispatchTime.now().uptimeNanoseconds - start)
            }
            times.sort()
            func at(_ q: Double) -> UInt64 { times[min(times.count - 1, Int(Double(times.count) * q))] }
            return encodeObject(["n": Int64(times.count), "medianNs": Int64(at(0.5)),
                                 "p95Ns": Int64(at(0.95)), "minNs": Int64(times.first ?? 0),
                                 "maxNs": Int64(times.last ?? 0)])
        } catch {
            return encode(answer(error))
        }
    }

    // MARK: The oracle's loop

    /// One case, by the same calls a host makes: a model of its
    /// instances, compile, evaluate, release.
    public func run(_ c: DeviceCase) -> DeviceAnswer {
        let instances = (try? String(decoding: JSONEncoder().encode(c.instances ?? []), as: UTF8.self)) ?? "[]"
        let made = createModel(instancesJSON: instances)
        guard let model = (try? decode([String: Int64].self, made))?["model"] else {
            var failed = (try? decode(DeviceAnswer.self, made)) ?? DeviceAnswer()
            failed.id = c.id
            return failed
        }
        defer { release(model) }
        let compiled = compile(model: model, expression: c.expression)
        guard let data = compiled.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = (object["query"] as? NSNumber)?.int64Value else {
            var failed = (try? decode(DeviceAnswer.self, compiled)) ?? DeviceAnswer()
            failed.id = c.id
            return failed
        }
        defer { release(query) }
        let variables = c.variables.flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) }
        var result = (try? decode(DeviceAnswer.self, evaluate(query: query, context: c.context,
                                                              variablesJSON: variables)))
            ?? DeviceAnswer(error: DeviceError(code: "bridge", message: "undecodable answer"))
        result.id = c.id
        result.ns = nil
        return result
    }

    /// A file of cases → the file of answers, in order.
    public func runCases(_ casesJSON: String) -> String {
        do {
            let cases = try decode([DeviceCase].self, casesJSON)
            return encode(cases.map(run))
        } catch {
            return encode(answer(error))
        }
    }

    // MARK: - Pieces

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func contextItem(_ path: String?, in model: DeviceModel) throws -> Item? {
        guard let path else { return model.instances.rootElement(nil).map { .node($0) } }
        guard let document = model.instances.document(nil) else {
            throw BridgeError("a context path needs an instance to select from")
        }
        let selected = try XPathQuery.compile(path, in: model.context).evaluate(contextNode: document)
        guard selected.count == 1, case .node = selected[0] else {
            throw BridgeError("the context path \(path) selects \(selected.count) items, not one node")
        }
        return selected[0]
    }

    /// Variable values built by the engine's own constructor functions
    /// (`xs:integer("3")`), so a lexical form means what XPath says.
    private func variableValues(_ json: String?) throws -> [String: XDMSequence] {
        guard let json, !json.isEmpty else { return [:] }
        let values = try decode([String: DeviceValue].self, json)
        var out: [String: XDMSequence] = [:]
        for (name, value) in values {
            out[name] = try XPathQuery.compile("\(value.type)(.)")
                .evaluate(contextItem: .atomic(.string(value.value)))
        }
        return out
    }

    static func item(_ item: Item) -> DeviceItem {
        switch item {
        case .atomic(let a):
            return DeviceItem(type: "xs:" + a.xsdTypeName, value: a.lexicalForm)
        case .node(let n):
            let type: String
            switch n.nodeKind {
            case .document: type = "document-node()"
            case .element: type = "element()"
            case .attribute: type = "attribute()"
            case .text: type = "text()"
            case .comment: type = "comment()"
            case .processingInstruction: type = "processing-instruction()"
            case .namespace: type = "namespace-node()"
            }
            let name = n.nodeName.map { $0.namespaceURI.isEmpty ? $0.localName
                                                                : "Q{\($0.namespaceURI)}\($0.localName)" }
            return DeviceItem(type: type, name: name, value: n.stringValue)
        case .map: return DeviceItem(type: "map(*)")
        case .array: return DeviceItem(type: "array(*)")
        case .function: return DeviceItem(type: "function(*)")
        }
    }

    private func answer(_ error: Error) -> DeviceAnswer {
        switch error {
        case let e as XPathStaticError:
            return DeviceAnswer(error: DeviceError(code: e.code, message: e.message,
                                                   line: e.line, column: e.column))
        case let e as XDMError:
            return DeviceAnswer(error: DeviceError(code: e.code.value, message: e.message))
        case let e as BridgeError:
            return DeviceAnswer(error: DeviceError(code: "bridge", message: e.message))
        default:
            return DeviceAnswer(error: DeviceError(code: "non-XDM error", message: "\(error)"))
        }
    }

    private func noSuch(_ kind: String, _ handle: Int64) -> DeviceAnswer {
        DeviceAnswer(error: DeviceError(code: "bridge", message: "no \(kind) \(handle)"))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(json.utf8))
        } catch {
            throw BridgeError("malformed JSON argument: \(error)")
        }
    }

    private func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(value), as: UTF8.self))
            ?? #"{"error":{"code":"bridge","message":"unencodable answer"}}"#
    }

    private func encodeObject(_ object: [String: Int64]) -> String { encode(object) }
}

struct BridgeError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
