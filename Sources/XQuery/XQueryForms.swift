import Foundation
import XDM
import XPath
import XQueryParser

extension WireDecoder {
    /// HEAD as an XQuery form, or nil when it is an XPath one.
    func xquery(_ h: String, _ j: JSON, _ a: [JSON]) throws -> XPathIR? {
        func form(_ f: XPathExtensionExpression) -> XPathIR { .extensionExpression(f) }
        switch h {
        case "flwor":
            return form(try flwor(a))
        case "element" where a.first.flatMap(Self.keyword) == "name":
            return form(try elementConstructor(a))
        case "attribute" where a.first.flatMap(Self.keyword) == "name":
            return form(try attributeConstructor(a, written: false))
        case "text" where a.count == 1:
            return form(TextConstructor(kind: .text, content: try decode(a[0])))
        case "comment" where a.count == 1:
            return form(TextConstructor(kind: .comment, content: try decode(a[0])))
        case "pi":
            return form(try processingInstructionConstructor(a))
        case "document" where a.first.flatMap(Self.keyword) == "content":
            return form(DocumentConstructor(content: try Self.items(a.count > 1 ? a[1] : nil).map(decode),
                                            baseURI: module.staticBaseURI))
        case "namespace" where ["prefix", "prefix-expr"].contains(a.first.flatMap(Self.keyword) ?? ""):
            guard let pl = Self.plist(a[...]) else { throw Self.unsupported("namespace") }
            let prefix = try (Self.get(pl, "prefix") ?? Self.get(pl, "prefix-expr")).map(decode) ?? .emptySequence
            let uri = try Self.get(pl, "uri").map(decode) ?? .emptySequence
            return form(NamespaceConstructor(prefix: prefix, uri: uri))
        case "typeswitch":
            return form(try typeswitch(a))
        case "switch":
            return form(try switchForm(a))
        case "try":
            return form(try tryCatch(a))
        case "extension":
            // a pragma this processor does not know: its expression (XQuery
            // 3.1 §3.20); with none, XQST0079
            guard a.count >= 2, let e = a.last else {
                throw XDMError(.XQST0079, "an extension expression without an expression")
            }
            for p in a.dropLast() {
                let name = p["name"]?.string ?? Self.text(p) ?? ""
                if !name.hasPrefix("Q{"), let colon = name.firstIndex(of: ":") {
                    let prefix = String(name[..<colon])
                    if (scope.last { $0.prefix == prefix }?.uri ?? "").isEmpty {
                        throw XDMError(.XPST0081, "the prefix \(prefix) of the pragma \(name) is not bound")
                    }
                }
            }
            return try decode(e)
        case "ordered", "unordered":
            return try a.first.map(decode) ?? .emptySequence
        case "validate":
            throw Self.unsupported("validate (schema awareness is out of scope)")
        case "xquf-replace-value" where a.count == 2:
            // cl plan-0491: XQUF 3.0 §5.3.2, the Selvedge slice (Update.swift)
            return form(ReplaceValueExpression(target: try decode(a[0]), replacement: try decode(a[1])))
        case "xquf-copy" where a.count == 1:
            // cl plan-0516: XQUF 3.0 §5.6 and §5.7 (Update.swift)
            return form(CopyExpression(source: try decode(a[0]), preservingNamespaces: module.copyNamespaces.preserve))
        case "xquf-modify" where a.count == 3:
            return form(ModifyExpression(copies: try Self.items(a[0]).map(decode),
                                         modify: try decode(a[1]), result: try decode(a[2]),
                                         revalidation: module.revalidation))
        case "xquf-focus" where a.count == 2:
            return form(FocusExpression(copy: try decode(a[0]), modify: try decode(a[1])))
        default:
            return nil
        }
    }

    // MARK: - FLWOR

    func flwor(_ clauses: [JSON]) throws -> FLWORExpression {
        var out: [FLWORExpression.Clause] = []
        var bound: [String] = []
        var returned: XPathIR?
        for c in clauses {
            guard let h = Self.head(c) else { throw Self.unsupported("a FLWOR clause") }
            let a = Self.args(c)
            switch h {
            case "for":
                guard let name = a.first?.string, let pl = Self.plist(a.dropFirst()),
                      let input = Self.get(pl, "in") else { throw Self.unsupported("for clause") }
                let variable = try Self.bindingName(name)
                let position = try Self.get(pl, "at").flatMap(Self.text).map(Self.bindingName)
                if position == variable {
                    throw XDMError(.XQST0089, "the positional variable $\(variable) has the name of its for variable")
                }
                out.append(.forClause(variable: variable, position: position,
                                      type: try declaredType(Self.get(pl, "type")),
                                      allowingEmpty: Self.isTrue(Self.get(pl, "allowing-empty")),
                                      input: try decode(input)))
                bound.append(variable)
                if let position { bound.append(position) }
            case "let":
                guard let name = a.first?.string, let pl = Self.plist(a.dropFirst()),
                      let value = Self.get(pl, "=") else { throw Self.unsupported("let clause") }
                let variable = try Self.bindingName(name)
                out.append(.letClause(variable: variable, type: try declaredType(Self.get(pl, "type")),
                                      value: try decode(value)))
                bound.append(variable)
            case "where":
                guard let e = a.first else { throw Self.unsupported("where clause") }
                out.append(.whereClause(try decode(e)))
            case "count":
                guard let name = a.first?.string else { throw Self.unsupported("count clause") }
                let variable = try Self.bindingName(name)
                out.append(.count(variable))
                bound.append(variable)
            case "order-by":
                var specs: [FLWORExpression.OrderSpec] = []
                for s in a {
                    guard let l = s.array, let e = l.first else { throw Self.unsupported("order spec") }
                    let descending = l.dropFirst().first.flatMap(Self.keyword) == "desc"
                    let pl = Self.plist(l.dropFirst(2)) ?? []
                    let empty = Self.get(pl, "empty").flatMap(Self.keyword)
                    let collation = Self.text(Self.get(pl, "collation"))
                    if let collation { try Self.requireKnownCollation(collation, module.staticBaseURI) }
                    specs.append(.init(key: try decode(e), descending: descending,
                                       emptyGreatest: empty.map { $0 == "greatest" } ?? module.orderEmptyGreatest,
                                       collation: collation))
                }
                out.append(.orderBy(specs))
            case "group-by":
                var keys: [(String, String?, SequenceType?)] = []
                for k in a {
                    let name: String, collation: String?, type: SequenceType?
                    if let l = k.array, let n = l.first?.string {
                        let pl = Self.plist(l.dropFirst()) ?? []
                        name = try Self.bindingName(n)
                        collation = Self.text(Self.get(pl, "collation"))
                        type = try declaredType(Self.get(pl, "type"))
                    } else if let n = k.string {
                        name = try Self.bindingName(n)
                        collation = nil
                        type = nil
                    } else {
                        throw Self.unsupported("group key")
                    }
                    if let collation { try Self.requireKnownCollation(collation, module.staticBaseURI) }
                    // XQuery 3.1 §3.12.7: a grouping variable is one this
                    // FLWOR binds before the clause
                    guard bound.contains(name) else {
                        throw XDMError(.XQST0094, "the grouping variable $\(name) is not bound by the FLWOR expression")
                    }
                    keys.append((name, collation, type))
                }
                out.append(.groupBy(keys: keys, bound: bound))
            case "tumbling-window", "sliding-window":
                guard let pl = Self.plist(a[...]), let v = Self.text(Self.get(pl, "var")),
                      let input = Self.get(pl, "in") else { throw Self.unsupported("window clause") }
                let variable = try Self.bindingName(v)
                let start = try Self.get(pl, "start").map(windowCondition)
                let end = try Self.get(pl, "end").map(windowCondition)
                guard let start else { throw Self.unsupported("a window without a start condition") }
                // XQuery 3.1 §3.12.4: the window's variables are distinct
                var names = [variable]
                for n in start.names + (end?.names ?? []) {
                    if names.contains(n) {
                        throw XDMError(.XQST0103, "the window variable $\(n) is bound twice")
                    }
                    names.append(n)
                }
                out.append(.window(sliding: h == "sliding-window", variable: variable,
                                   type: try declaredType(Self.get(pl, "type")),
                                   input: try decode(input), start: start, end: end))
                bound += names
            case "return":
                guard let e = a.first else { throw Self.unsupported("return clause") }
                returned = try decode(e)
            default:
                throw Self.unsupported("FLWOR clause \(h)")
            }
        }
        guard let returned else { throw Self.unsupported("a FLWOR without return") }
        return FLWORExpression(clauses: out, returned: returned)
    }

    /// A window condition: a node headed by its first key, its "a" the
    /// rest of the plist.
    func windowCondition(_ c: JSON) throws -> FLWORExpression.WindowCondition {
        guard let h = Self.head(c) else { throw Self.unsupported("window condition") }
        let flat = [JSON.object([("h", .string(h)), ("a", .array([]))])] + Self.args(c)
        guard let pl = Self.plist(flat[...]), let when = Self.get(pl, "when") else {
            throw Self.unsupported("window condition")
        }
        func name(_ k: String) throws -> String? { try Self.text(Self.get(pl, k)).map(Self.bindingName) }
        return .init(item: try name("item"), position: try name("at"), previous: try name("previous"),
                     next: try name("next"), when: try decode(when), only: Self.isTrue(Self.get(pl, "only")))
    }

    static func requireKnownCollation(_ uri: String, _ base: String?) throws {
        do {
            _ = try Collation.resolve(uri, base: base ?? "")
        } catch {
            throw XDMError(.XQST0076, "the collation \(uri) is not supported")
        }
    }

    // MARK: - Control

    func typeswitch(_ a: [JSON]) throws -> TypeswitchExpression {
        guard let operand = a.first else { throw Self.unsupported("typeswitch") }
        var cases: [([SequenceType], String?, XPathIR)] = []
        var fallback: (String?, XPathIR)?
        for c in a.dropFirst() {
            var rest = Self.args(c)[...]
            var variable: String?
            if rest.first.flatMap(Self.keyword) == "as", rest.count >= 2, let v = rest[rest.startIndex + 1].string {
                variable = try Self.bindingName(v)
                rest = rest.dropFirst(2)
            }
            switch (Self.head(c), rest.count) {
            case ("case", 2):
                let t = rest[rest.startIndex]
                let types = Self.head(t) == "type-union"
                    ? try Self.args(t).map(sequenceType) : [try sequenceType(t)]
                for type in types { try type.requireKnownType() }
                cases.append((types, variable, try decode(rest[rest.startIndex + 1])))
            case ("default", 1):
                fallback = (variable, try decode(rest[rest.startIndex]))
            default:
                throw Self.unsupported("typeswitch case")
            }
        }
        guard let fallback else { throw Self.unsupported("typeswitch default") }
        return TypeswitchExpression(operand: try decode(operand), cases: cases, fallback: fallback)
    }

    func switchForm(_ a: [JSON]) throws -> SwitchExpression {
        guard let operand = a.first else { throw Self.unsupported("switch") }
        var cases: [([XPathIR], XPathIR)] = []
        var fallback: XPathIR?
        for c in a.dropFirst() {
            let ca = Self.args(c)
            switch (Self.head(c), ca.count) {
            case ("case", 2):
                cases.append((try (ca[0].array ?? [ca[0]]).map(decode), try decode(ca[1])))
            case ("default", 1):
                fallback = try decode(ca[0])
            default:
                throw Self.unsupported("switch case")
            }
        }
        guard let fallback else { throw Self.unsupported("switch default") }
        return SwitchExpression(operand: try decode(operand), cases: cases, fallback: fallback)
    }

    func tryCatch(_ a: [JSON]) throws -> TryCatchExpression {
        guard let body = a.first else { throw Self.unsupported("try") }
        var catches: [([TryCatchExpression.NamePattern], XPathIR)] = []
        for c in a.dropFirst() {
            let ca = Self.args(c)
            guard Self.head(c) == "catch", ca.count == 2 else { throw Self.unsupported("catch") }
            let tests = ca[0].array ?? [ca[0]]
            catches.append((try tests.map(namePattern), try decode(ca[1])))
        }
        return TryCatchExpression(body: try decode(body), catches: catches)
    }

    /// A catch clause's name test: (namespace URI, nil any; local, nil any).
    func namePattern(_ t: JSON) throws -> TryCatchExpression.NamePattern {
        if Self.keyword(t) == "wildcard" { return .init(uri: nil, local: nil) }
        guard Self.head(t) == "qname-pattern", case let q = Self.args(t), q.count == 2 else {
            throw Self.unsupported("qname-pattern")
        }
        let uri: String?
        if Self.keyword(q[0]) == "any" {
            uri = nil
        } else if Self.keyword(q[0]) == "empty-sequence" {
            uri = ""
        } else if Self.head(q[0]) == "uri" {
            uri = Self.text(Self.args(q[0]).first) ?? ""
        } else if let prefix = Self.text(q[0]) {
            guard !prefix.isEmpty, let u = scope.last(where: { $0.prefix == prefix })?.uri, !u.isEmpty else {
                throw XDMError(.XPST0081, "the prefix \(prefix) is not bound")
            }
            uri = u
        } else {
            throw Self.unsupported("qname-pattern prefix")
        }
        let local: String? = Self.keyword(q[1]) == "any" ? nil : Self.text(q[1])
        if Self.keyword(q[1]) != "any" && local == nil { throw Self.unsupported("qname-pattern local") }
        return .init(uri: uri, local: local)
    }
}

/// XQuery 3.1 §3.12: the FLWOR expression. The clauses run as a stream of
/// tuples, each an environment with the clause's variables bound; order by
/// and group by are BARRIERS: the clauses before one run to completion, its
/// tuples are reordered or regrouped, and the clauses after it run once per
/// tuple of its result.
final class FLWORExpression: XPathExtensionExpression {
    struct WindowCondition {
        let item: String?, position: String?, previous: String?, next: String?
        let when: XPathIR
        let only: Bool
        var names: [String] { [item, position, previous, next].compactMap { $0 } }
    }

    struct OrderSpec {
        let key: XPathIR
        let descending: Bool
        let emptyGreatest: Bool
        let collation: String?
    }

    enum Clause {
        case forClause(variable: String, position: String?, type: SequenceType?, allowingEmpty: Bool, input: XPathIR)
        case letClause(variable: String, type: SequenceType?, value: XPathIR)
        case window(sliding: Bool, variable: String, type: SequenceType?, input: XPathIR,
                    start: WindowCondition, end: WindowCondition?)
        case whereClause(XPathIR)
        case count(String)
        case orderBy([OrderSpec])
        /// The grouping keys (variable, collation, type) and every variable
        /// the FLWOR has bound before the clause.
        case groupBy(keys: [(String, String?, SequenceType?)], bound: [String])

        var isBarrier: Bool {
            switch self {
            case .orderBy, .groupBy: return true
            default: return false
            }
        }
    }

    let clauses: [Clause]
    let returned: XPathIR

    init(clauses: [Clause], returned: XPathIR) {
        self.clauses = clauses
        self.returned = returned
    }

    var name: String { "flwor" }

    var children: [XPathIR] {
        var out: [XPathIR] = []
        for c in clauses {
            switch c {
            case .forClause(_, _, _, _, let e), .letClause(_, _, let e), .whereClause(let e): out.append(e)
            case .window(_, _, _, let input, let start, let end):
                out.append(input); out.append(start.when)
                if let end { out.append(end.when) }
            case .orderBy(let specs): out += specs.map(\.key)
            case .count, .groupBy: break
            }
        }
        return out + [returned]
    }

    var freeVariables: Set<String> {
        var free: Set<String> = []
        var bound: Set<String> = []
        func use(_ e: XPathIR, _ extra: [String] = []) {
            free.formUnion(e.freeVariables.subtracting(bound).subtracting(extra))
        }
        for c in clauses {
            switch c {
            case .forClause(let v, let p, _, _, let input):
                use(input); bound.insert(v); if let p { bound.insert(p) }
            case .letClause(let v, _, let value):
                use(value); bound.insert(v)
            case .whereClause(let e):
                use(e)
            case .count(let v):
                bound.insert(v)
            case .orderBy(let specs):
                specs.forEach { use($0.key) }
            case .groupBy(let keys, _):
                keys.forEach { bound.insert($0.0) }
            case .window(_, let v, _, let input, let start, let end):
                use(input)
                use(start.when, start.names)
                if let end { use(end.when, start.names + end.names) }
                bound.insert(v); start.names.forEach { bound.insert($0) }
                end?.names.forEach { bound.insert($0) }
            }
        }
        use(returned)
        return free
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var counters = [Int](repeating: 0, count: clauses.count)
        var tuples = [env]
        var start = 0
        for (i, c) in clauses.enumerated() where c.isBarrier {
            var next: [XPathEnvironment] = []
            for t in tuples { try run(start, i, t, &counters) { next.append($0) } }
            tuples = try barrier(c, next, env)
            start = i + 1
        }
        var out: XDMSequence = []
        for t in tuples {
            try run(start, clauses.count, t, &counters) { out.append(contentsOf: try XPathEvaluator.eval(returned, $0)) }
        }
        return out
    }

    static func bind(_ env: inout XPathEnvironment, _ name: String, _ value: XDMSequence,
                     _ type: SequenceType?, _ what: String) throws {
        if let type, !type.matches(value, in: env.functions) {
            throw XDMError(.XPTY0004, "\(what) $\(name) does not match its declared type")
        }
        env.variables[name] = value
    }

    /// Clauses I..<END over the tuple ENV, each tuple that survives them
    /// handed to SINK.
    func run(_ i: Int, _ end: Int, _ env: XPathEnvironment, _ counters: inout [Int],
             _ sink: (XPathEnvironment) throws -> Void) throws {
        if i == end { return try sink(env) }
        switch clauses[i] {
        case .forClause(let variable, let position, let type, let allowingEmpty, let input):
            let items = try XPathEvaluator.eval(input, env)
            if items.isEmpty {
                guard allowingEmpty else { return }
                var scope = env
                try Self.bind(&scope, variable, [], type, "the for variable")
                if let position { scope.variables[position] = [.atomic(.number(.integer(BigInt(0))))] }
                return try run(i + 1, end, scope, &counters, sink)
            }
            for (k, item) in items.enumerated() {
                var scope = env
                try Self.bind(&scope, variable, [item], type, "the for variable")
                if let position { scope.variables[position] = [.atomic(.number(.integer(BigInt(k + 1))))] }
                try run(i + 1, end, scope, &counters, sink)
            }
        case .letClause(let variable, let type, let value):
            var scope = env
            try Self.bind(&scope, variable, try XPathEvaluator.eval(value, env), type, "the let variable")
            try run(i + 1, end, scope, &counters, sink)
        case .whereClause(let condition):
            if try XPathEvaluator.eval(condition, env).effectiveBooleanValue() {
                try run(i + 1, end, env, &counters, sink)
            }
        case .count(let variable):
            counters[i] += 1
            var scope = env
            scope.variables[variable] = [.atomic(.number(.integer(BigInt(counters[i]))))]
            try run(i + 1, end, scope, &counters, sink)
        case .window(let sliding, let variable, let type, let input, let start, let endCondition):
            let items = try XPathEvaluator.eval(input, env)
            try window(sliding, variable, type, items, start, endCondition, env) { scope in
                try run(i + 1, end, scope, &counters, sink)
            }
        case .orderBy, .groupBy:
            preconditionFailure("a barrier ends a segment")
        }
    }

    // MARK: Windows (XQuery 3.1 §3.12.4)

    func conditionBindings(_ c: WindowCondition, _ items: XDMSequence, _ at: Int,
                           _ env: inout XPathEnvironment) {
        func one(_ k: Int) -> XDMSequence { k >= 0 && k < items.count ? [items[k]] : [] }
        if let v = c.item { env.variables[v] = one(at) }
        if let v = c.position { env.variables[v] = [.atomic(.number(.integer(BigInt(at + 1))))] }
        if let v = c.previous { env.variables[v] = one(at - 1) }
        if let v = c.next { env.variables[v] = one(at + 1) }
    }

    func window(_ sliding: Bool, _ variable: String, _ type: SequenceType?, _ items: XDMSequence,
                _ start: WindowCondition, _ end: WindowCondition?, _ env: XPathEnvironment,
                _ body: (XPathEnvironment) throws -> Void) throws {
        let n = items.count
        func starts(_ s: Int) throws -> Bool {
            var scope = env
            conditionBindings(start, items, s, &scope)
            return try XPathEvaluator.eval(start.when, scope).effectiveBooleanValue()
        }
        func ends(_ s: Int, _ e: Int, _ c: WindowCondition) throws -> Bool {
            var scope = env
            conditionBindings(start, items, s, &scope)
            conditionBindings(c, items, e, &scope)
            return try XPathEvaluator.eval(c.when, scope).effectiveBooleanValue()
        }
        func emit(_ s: Int, _ e: Int) throws {
            var scope = env
            conditionBindings(start, items, s, &scope)
            if let end { conditionBindings(end, items, e, &scope) }
            try Self.bind(&scope, variable, Array(items[s...e]), type, "the window variable")
            try body(scope)
        }
        // where a window that starts at S ends: nil when its end condition
        // never holds and `only' asks for it
        func findEnd(_ s: Int) throws -> Int? {
            if let end {
                for e in s..<n where try ends(s, e, end) { return e }
                return end.only ? nil : n - 1
            }
            // a tumbling window with no end: until the next start
            for e in (s + 1)..<max(n, s + 1) where try starts(e) { return e - 1 }
            return n - 1
        }
        if sliding {
            for s in 0..<n where try starts(s) {
                if let e = try findEnd(s) { try emit(s, e) }
            }
        } else {
            var s = 0
            while s < n {
                guard try starts(s) else { s += 1; continue }
                guard let e = try findEnd(s) else { break }
                try emit(s, e)
                s = e + 1
            }
        }
    }

    // MARK: Barriers

    func barrier(_ c: Clause, _ tuples: [XPathEnvironment], _ outer: XPathEnvironment) throws -> [XPathEnvironment] {
        switch c {
        case .orderBy(let specs):
            let collations = try specs.map { s in
                try s.collation.map { try Collation.resolve($0, base: outer.staticBaseURI) } ?? outer.defaultCollation
            }
            var keyed: [(keys: [AtomicValue?], index: Int)] = []
            for (index, t) in tuples.enumerated() {
                keyed.append((try specs.map { try Self.singleKey(XPathEvaluator.eval($0.key, t), "an order by key") }, index))
            }
            var failure: Error?
            // stable: equal keys keep their order (§3.12.8)
            keyed.sort { a, b in
                if failure != nil { return false }
                for (i, s) in specs.enumerated() {
                    do {
                        var o = try Self.orderKeys(a.keys[i], b.keys[i], s.emptyGreatest, collations[i], outer)
                        if s.descending { o = -o }
                        if o != 0 { return o < 0 }
                    } catch {
                        failure = error
                        return false
                    }
                }
                return a.index < b.index
            }
            if let failure { throw failure }
            return keyed.map { tuples[$0.index] }
        case .groupBy(let keys, let bound):
            let collations = try keys.map { k in
                try k.1.map { try Collation.resolve($0, base: outer.staticBaseURI) } ?? outer.defaultCollation
            }
            var groups: [(keys: [AtomicValue?], members: [XPathEnvironment])] = []
            for t in tuples {
                var ks: [AtomicValue?] = []
                for (name, _, type) in keys {
                    // XQuery 3.1 §3.12.7: atomized, then matched with its type
                    let atoms = (try (t.variables[name] ?? []).atomized()).map { Item.atomic($0) }
                    if let type, !type.matches(atoms, in: t.functions) {
                        throw XDMError(.XPTY0004, "the grouping key $\(name) does not match its declared type")
                    }
                    ks.append(try Self.singleKey(atoms, "a grouping key"))
                }
                if let g = try groups.firstIndex(where: { try Self.sameKeys($0.keys, ks, collations) }) {
                    groups[g].members.append(t)
                } else {
                    groups.append((ks, [t]))
                }
            }
            let grouping = Set(keys.map(\.0))
            return groups.map { group in
                var t = group.members[0]
                for name in Set(bound) where !grouping.contains(name) {
                    t.variables[name] = group.members.flatMap { $0.variables[name] ?? [] }
                }
                for ((name, _, _), k) in zip(keys, group.keys) {
                    t.variables[name] = k.map { [.atomic($0)] } ?? []
                }
                return t
            }
        default:
            preconditionFailure("only order by and group by are barriers")
        }
    }

    /// An atomized key: (), one atomic (untypedAtomic as a string), or XPTY0004.
    static func singleKey(_ value: XDMSequence, _ what: String) throws -> AtomicValue? {
        let atoms = try value.atomized()
        guard atoms.count <= 1 else { throw XDMError(.XPTY0004, "\(what) is more than one item") }
        guard let a = atoms.first else { return nil }
        if case .untypedAtomic(let s) = a { return .string(s) }
        return a
    }

    static func isNaN(_ a: AtomicValue) -> Bool {
        if case .number(let n) = a.primitive {
            switch n {
            case .double(let d): return d.isNaN
            case .float(let f): return f.isNaN
            default: return false
            }
        }
        return false
    }

    /// Two order-by keys (XQuery 3.1 §3.12.8): the empty sequence least or
    /// greatest, NaN beside it, the rest by `gt' (strings by the collation).
    static func orderKeys(_ a: AtomicValue?, _ b: AtomicValue?, _ emptyGreatest: Bool,
                          _ collation: Collation, _ env: XPathEnvironment) throws -> Int {
        func rank(_ v: AtomicValue?) -> Int {
            guard let v else { return emptyGreatest ? 2 : 0 }
            if isNaN(v) { return 1 }
            return emptyGreatest ? 0 : 2
        }
        let (ra, rb) = (rank(a), rank(b))
        if ra != rb || ra == 1 { return ra < rb ? -1 : (ra > rb ? 1 : 0) }
        guard let x = a, let y = b else { return 0 }
        if try XPathEvaluator.valueCompareAtoms(.lt, x, y, implicitTimezone: env.implicitTimezone, collation: collation) {
            return -1
        }
        if try XPathEvaluator.valueCompareAtoms(.gt, x, y, implicitTimezone: env.implicitTimezone, collation: collation) {
            return 1
        }
        return 0
    }

    /// Grouping keys equal (§3.12.7): fn:deep-equal over each pair, an
    /// empty key equal only to an empty one.
    static func sameKeys(_ a: [AtomicValue?], _ b: [AtomicValue?], _ collations: [Collation]) throws -> Bool {
        for (i, (x, y)) in zip(a, b).enumerated() {
            switch (x, y) {
            case (nil, nil): continue
            case (let x?, let y?):
                if try !FunctionLibrary.deepEqual([.atomic(x)], [.atomic(y)], collations[i]) { return false }
            default: return false
            }
        }
        return true
    }
}

/// XQuery 3.1 §3.18.2: typeswitch. The first case whose type the operand
/// matches, its variable bound to the operand; else the default.
final class TypeswitchExpression: XPathExtensionExpression {
    let operand: XPathIR
    let cases: [([SequenceType], String?, XPathIR)]
    let fallback: (String?, XPathIR)

    init(operand: XPathIR, cases: [([SequenceType], String?, XPathIR)], fallback: (String?, XPathIR)) {
        self.operand = operand
        self.cases = cases
        self.fallback = fallback
    }

    var name: String { "typeswitch" }
    var children: [XPathIR] { [operand] + cases.map(\.2) + [fallback.1] }
    var freeVariables: Set<String> {
        var free = operand.freeVariables
        for (_, v, body) in cases { free.formUnion(body.freeVariables.subtracting(v.map { [$0] } ?? [])) }
        free.formUnion(fallback.1.freeVariables.subtracting(fallback.0.map { [$0] } ?? []))
        return free
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let value = try XPathEvaluator.eval(operand, env)
        for (types, variable, body) in cases where types.contains(where: { $0.matches(value, in: env.functions) }) {
            return try XPathEvaluator.eval(body, Self.bound(env, variable, value))
        }
        return try XPathEvaluator.eval(fallback.1, Self.bound(env, fallback.0, value))
    }

    static func bound(_ env: XPathEnvironment, _ variable: String?, _ value: XDMSequence) -> XPathEnvironment {
        guard let variable else { return env }
        var scope = env
        scope.variables[variable] = value
        return scope
    }
}

/// XQuery 3.1 §3.18.1: switch. The operand and each case operand atomized
/// to at most one value, compared by fn:deep-equal in the default
/// collation.
final class SwitchExpression: XPathExtensionExpression {
    let operand: XPathIR
    let cases: [([XPathIR], XPathIR)]
    let fallback: XPathIR

    init(operand: XPathIR, cases: [([XPathIR], XPathIR)], fallback: XPathIR) {
        self.operand = operand
        self.cases = cases
        self.fallback = fallback
    }

    var name: String { "switch" }
    var children: [XPathIR] { [operand] + cases.flatMap { $0.0 + [$0.1] } + [fallback] }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let value = try FLWORExpression.singleKey(XPathEvaluator.eval(operand, env), "a switch operand")
        for (operands, body) in cases {
            for o in operands {
                let w = try FLWORExpression.singleKey(XPathEvaluator.eval(o, env), "a switch case operand")
                switch (value, w) {
                case (nil, nil):
                    return try XPathEvaluator.eval(body, env)
                case (let x?, let y?):
                    if try FunctionLibrary.deepEqual([.atomic(x)], [.atomic(y)], env.defaultCollation) {
                        return try XPathEvaluator.eval(body, env)
                    }
                default:
                    continue
                }
            }
        }
        return try XPathEvaluator.eval(fallback, env)
    }
}

/// XQuery 3.1 §3.17: try/catch. A dynamic error the body raises, matched
/// by the first catch clause whose name test accepts its code, with the
/// error's variables bound in the err namespace.
final class TryCatchExpression: XPathExtensionExpression {
    struct NamePattern {
        let uri: String?
        let local: String?

        func accepts(_ code: ErrorCode) -> Bool {
            (uri == nil || uri == code.namespaceURI) && (local == nil || local == code.value)
        }
    }

    static let errorVariables = ["code", "description", "value", "module", "line-number",
                                 "column-number", "additional"].map { "Q{\(Namespaces.errors)}\($0)" }

    let body: XPathIR
    let catches: [([NamePattern], XPathIR)]

    init(body: XPathIR, catches: [([NamePattern], XPathIR)]) {
        self.body = body
        self.catches = catches
    }

    var name: String { "try" }
    var children: [XPathIR] { [body] + catches.map(\.1) }
    var freeVariables: Set<String> {
        var free = body.freeVariables
        for (_, handler) in catches { free.formUnion(handler.freeVariables.subtracting(Self.errorVariables)) }
        return free
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        // cl plan-0491: the try clause's pending updates are dropped when a
        // catch clause is taken (XQUF 3.0 §7.5)
        let updates = PendingUpdates.current, built = updates?.primitives.count ?? 0
        do {
            let value = try XPathEvaluator.eval(body, env)
            // cl plan-0516: `If a pending update list is returned, it is
            // checked for compatibility using upd:compatibilityCheck, which
            // may also raise an error' (XQUF 3.0 §7.5) — inside the try, so
            // a catch clause can take its XUDY0017
            try updates?.compatibilityCheck(from: built)
            return value
        } catch let error as XDMError {
            for (patterns, handler) in catches where patterns.contains(where: { $0.accepts(error.code) }) {
                updates?.truncate(to: built)
                var scope = env
                let values: [XDMSequence] = [
                    [.atomic(.qName(error.code.qName))],
                    [.atomic(.string(error.message))],
                    error.value?.items ?? [], [], [], [], [],
                ]
                for (name, value) in zip(Self.errorVariables, values) { scope.variables[name] = value }
                return try XPathEvaluator.eval(handler, scope)
            }
            throw error
        }
    }
}

