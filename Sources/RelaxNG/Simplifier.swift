// §4.17 (combine), §4.18 (grammar), §4.19 (define/ref), §4.20 (notAllowed)
// and §4.21 (empty) over the IR, then §7: the CL engine's simplify.lisp,
// second half. One Simplifier per compile owns what the CL engine kept in
// specials (*defines*, *element-defines*, *hoisted*, *counter*).

/// An element define after §4.19: every element pattern lives in one.
struct ElementDefine {
    let nameClass: NameClass
    var content: IR
}

final class Simplifier {
    /// Unique name → pattern, filled by `flatten` (§4.18).
    private var defines: [String: IR] = [:]
    /// Unique name → element define after §4.19; nil while being expanded.
    private(set) var elementDefines: [String: ElementDefine?] = [:]
    /// Element define names in creation order, so every walk over them is
    /// deterministic.
    private(set) var elementOrder: [String] = []
    /// An inline element's identity → the define it was hoisted into.
    private var hoisted: [Int: String] = [:]
    private var counter = 0

    // MARK: §4.17 combine

    /// (start, defines in first-mention order) of one grammar's components.
    private func combine(_ components: [Component]) throws -> (IR, [(String, IR)]) {
        func merge(_ items: [(String?, IR)], _ what: String) throws -> IR {
            if items.filter({ $0.0 == nil }).count > 1 {
                throw fail("4.17", "\(what) defined more than once without combine")
            }
            var combines: [String] = []
            for case let (c?, _) in items where !combines.contains(c) { combines.append(c) }
            if combines.count > 1 { throw fail("4.17", "\(what) combined both by choice and interleave") }
            let interleave = combines.first == "interleave"
            return SchemaParser.binary(items.map(\.1)) { interleave ? .interleave($0, $1) : .choice($0, $1) }
        }
        var starts: [(String?, IR)] = []
        var defs: [String: [(String?, IR)]] = [:]
        var names: [String] = []
        for c in components {
            switch c {
            case .start(let combine, let p): starts.append((combine, p))
            case .define(let name, let combine, let p):
                if defs[name] == nil { names.append(name) }
                defs[name, default: []].append((combine, p))
            }
        }
        if starts.isEmpty { throw fail("4.18", "a grammar must have a start") }
        return (try merge(starts, "start"), try names.map { ($0, try merge(defs[$0]!, $0)) })
    }

    // MARK: §4.18 grammar

    /// Rename P's refs into the flat define space. SCOPE maps this grammar's
    /// names to unique names; PARENT is the enclosing grammar's scope.
    func flatten(_ p: IR, _ scope: [String: String]?, _ parent: [String: String]?) throws -> IR {
        switch p {
        case .empty, .text, .notAllowed, .value:
            return p
        case .data(let dt, let params, let except):
            return .data(dt, params, except: try except.map { try flatten($0, scope, parent) })
        case .element(let id, let nc, let c): return .element(id: id, nc, try flatten(c, scope, parent))
        case .attribute(let nc, let c): return .attribute(nc, try flatten(c, scope, parent))
        case .group(let a, let b): return .group(try flatten(a, scope, parent), try flatten(b, scope, parent))
        case .interleave(let a, let b):
            return .interleave(try flatten(a, scope, parent), try flatten(b, scope, parent))
        case .choice(let a, let b): return .choice(try flatten(a, scope, parent), try flatten(b, scope, parent))
        case .oneOrMore(let a): return .oneOrMore(try flatten(a, scope, parent))
        case .list(let a): return .list(try flatten(a, scope, parent))
        case .ref(let name):
            guard let u = scope?[name] else { throw fail("4.18", "ref to undefined \(name)") }
            return .ref(u)
        case .parentRef(let name):
            guard let parent else { throw fail("4.18", "parentRef outside a nested grammar") }
            guard let u = parent[name] else { throw fail("4.18", "parentRef to undefined \(name)") }
            return .ref(u)
        case .grammar(let components):
            let (start, defs) = try combine(components)
            var inner: [String: String] = [:]
            for (name, _) in defs {
                counter += 1
                inner[name] = "\(name).\(counter)"
            }
            for (name, body) in defs { defines[inner[name]!] = try flatten(body, inner, scope) }
            return try flatten(start, inner, scope)
        }
    }

    // MARK: §4.19 define/ref

    private func addElementDefine(_ name: String, _ nc: NameClass, _ content: IR) throws {
        elementDefines[name] = .some(nil)   // pending: a ref back to it is a ref, not a recursion
        elementOrder.append(name)
        let expanded = try expand(content, [])
        elementDefines[name] = ElementDefine(nameClass: nc, content: expanded)
    }

    /// Inline refs to non-element defines; hoist element patterns into their
    /// own defines. SEEN are non-element defines on the current expansion
    /// path — meeting one again is §4.19's infinite expansion.
    func expand(_ p: IR, _ seen: [String]) throws -> IR {
        switch p {
        case .empty, .text, .notAllowed, .value:
            return p
        case .data(let dt, let params, let except):
            return .data(dt, params, except: try except.map { try expand($0, seen) })
        case .group(let a, let b): return .group(try expand(a, seen), try expand(b, seen))
        case .interleave(let a, let b): return .interleave(try expand(a, seen), try expand(b, seen))
        case .choice(let a, let b): return .choice(try expand(a, seen), try expand(b, seen))
        case .oneOrMore(let a): return .oneOrMore(try expand(a, seen))
        case .list(let a): return .list(try expand(a, seen))
        case .attribute(let nc, let c): return .attribute(nc, try expand(c, seen))
        // An inline element is hoisted ONCE, keyed by its identity: every
        // inlining of the define it sits in shares it. Hoisting afresh each
        // time recursed forever when a non-element define holds elements
        // whose content refers back to it — the RELAX NG schema for RELAX
        // NG's nameClass (compacttest case 3).
        case .element(let id, let nc, let c):
            if let name = hoisted[id] { return .ref(name) }
            counter += 1
            let name = "e.\(counter)"
            hoisted[id] = name
            try addElementDefine(name, nc, c)
            return .ref(name)
        case .ref(let name):
            let target = defines[name]!
            if case .element(_, let nc, let c) = target {
                let en = "d." + name
                if elementDefines[en] == nil { try addElementDefine(en, nc, c) }
                return .ref(en)
            }
            if seen.contains(name) { throw fail("4.19", "\(name) refers to itself without an element in between") }
            return try expand(target, seen + [name])
        case .parentRef, .grammar:
            preconditionFailure("flatten leaves no parentRef or grammar")
        }
    }

    // MARK: §4.20 notAllowed, §4.21 empty

    /// §4.20/§4.21 on one IR pattern, bottom-up.
    static func reduce(_ p: IR) -> IR {
        switch p {
        case .group(let a, let b): return sequence(reduce(a), reduce(b)) { .group($0, $1) }
        case .interleave(let a, let b): return sequence(reduce(a), reduce(b)) { .interleave($0, $1) }
        case .choice(let a, let b): return choice(reduce(a), reduce(b))
        case .oneOrMore(let a):
            let r = reduce(a)
            return r.isNotAllowed || r.isEmpty ? r : .oneOrMore(r)
        case .list(let a):
            let r = reduce(a)
            return r.isNotAllowed ? r : .list(r)
        case .attribute(let nc, let a):
            let r = reduce(a)
            return r.isNotAllowed ? r : .attribute(nc, r)
        case .data(let dt, let params, let except): return .data(dt, params, except: except.map(reduce))
        case .element(let id, let nc, let c): return .element(id: id, nc, reduce(c))
        default: return p
        }
    }

    /// §4.20/§4.21 for group and interleave: notAllowed absorbs, empty is the unit.
    private static func sequence(_ a: IR, _ b: IR, _ op: (IR, IR) -> IR) -> IR {
        if a.isNotAllowed || b.isNotAllowed { return .notAllowed }
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return op(a, b)
    }

    /// §4.20: notAllowed is the unit of choice; §4.21: empty moves second,
    /// and a choice of two empties is empty.
    private static func choice(_ a: IR, _ b: IR) -> IR {
        if a.isNotAllowed { return b }
        if b.isNotAllowed { return a }
        if a.isEmpty && b.isEmpty { return .empty }
        if a.isEmpty { return .choice(b, a) }
        return .choice(a, b)
    }

    static func refs(_ p: IR) -> [String] {
        switch p {
        case .ref(let name): return [name]
        case .group(let a, let b), .interleave(let a, let b), .choice(let a, let b): return refs(a) + refs(b)
        case .oneOrMore(let a), .list(let a): return refs(a)
        case .attribute(_, let a): return refs(a)
        case .data(_, _, let except): return except.map(refs) ?? []
        default: return []
        }
    }

    /// §4.20: remove element defines that normalization left unreachable.
    private func pruneUnreachable(_ start: IR) {
        var seen = Set<String>()
        var todo = Self.refs(start)
        while let r = todo.popLast() {
            guard seen.insert(r).inserted else { continue }
            if let e = elementDefines[r] ?? nil { todo += Self.refs(e.content) }
        }
        elementOrder = elementOrder.filter(seen.contains)
        elementDefines = elementDefines.filter { seen.contains($0.key) }
    }

    /// The element defines, in creation order.
    var elements: [(String, ElementDefine)] {
        elementOrder.compactMap { name in (elementDefines[name] ?? nil).map { (name, $0) } }
    }

    /// The simplified start IR of the schema whose parsed root is IR:
    /// §4 in the spec's order, then §7.
    func simplify(_ root: IR) throws -> IR {
        let grammar: IR
        if case .grammar = root { grammar = root } else { grammar = .grammar([.start(combine: nil, root)]) }
        let flat = try flatten(grammar, nil, nil)
        // THE SPEC'S ORDER, which two spectest cases pin from both sides:
        // §4.19 (and its recursion check) BEFORE §4.20's notAllowed
        // normalization — case 214 recurses without an element under
        // group(notAllowed, ref) and is incorrect — and §4.20 ends by
        // dropping defines no longer reachable, BEFORE §7 — case 336's
        // ungroupable element sits under group(notAllowed, …) and the
        // schema is correct.
        let start = Self.reduce(try expand(flat, []))
        for name in elementOrder {
            if var e = elementDefines[name] ?? nil {
                e.content = Self.reduce(e.content)
                elementDefines[name] = e
            }
        }
        // §4.20's last step: only element defines still reachable from start
        pruneUnreachable(start)
        // §7 on the start and on every element's content
        let restrictions = Restrictions(elementDefines: elementDefines)
        try restrictions.restrict(start, [.start])
        for (_, e) in elements {
            try restrictions.restrict(e.content, [])
            if Restrictions.contentType(e.content) == nil {
                throw fail("7.2", "element content mixes strings and elements")
            }
            try restrictions.checkOverlaps(e.content)
        }
        try restrictions.checkOverlaps(start)
        return start
    }
}
