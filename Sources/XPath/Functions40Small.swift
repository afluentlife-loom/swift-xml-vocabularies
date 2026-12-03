import Foundation
import XDM

/// Small F&O 4.0 additions (plan-0051 S3), each with the draft's sentence.
extension Functions40 {
    static let mathNamespace = "http://www.w3.org/2005/xpath-functions/math"

    static func math(_ local: String, _ arity: Int, _ body: @escaping FunctionImplementation) -> [Row] {
        [Row(namespace: mathNamespace, localName: local, arity: .fixed(arity), implementation: body)]
    }

    /// A math function of one xs:double? argument: "If $value is the empty
    /// sequence, the function returns the empty sequence."
    static func mathOfDouble(_ local: String, _ f: @escaping @Sendable (Double) -> Double) -> [Row] {
        math(local, 1) { args, _ in
            guard let x = try MathLibrary.operand(args[0], "math:\(local)", position: 1) else { return [] }
            return [.atomic(.number(.double(f(x))))]
        }
    }

    static let smallRows: [Row] = [
        // spec:fn-40#func-math-e “math:e”: "Returns the value of the mathematical
        // constant e" — "math:e() returns 2.718281828459045e0"
        math("e", 0) { _, _ in [.atomic(.number(.double(M_E)))] },
        // spec:fn-40#func-math-cosh “math:cosh”, spec:fn-40#func-math-sinh “math:sinh”, spec:fn-40#func-math-tanh “math:tanh”: "the hyperbolic cosine (sine,
        // tangent) of the argument", the result "as defined in [IEEE 754-2019]"
        // (closures, not the C functions themselves: an imported C function
        // is not a @Sendable value, a closure that captures nothing is)
        mathOfDouble("cosh") { Foundation.cosh($0) },
        mathOfDouble("sinh") { Foundation.sinh($0) },
        mathOfDouble("tanh") { Foundation.tanh($0) },
        // spec:fn-40#func-concat “fn:concat”($values as xs:anyAtomicType* := (), ...):
        // "The function accepts any number of arguments (including zero or
        // one)"; "returns the xs:string that is the concatenation of the
        // values of its arguments after conversion to xs:string" — each
        // argument a sequence, atomized
        [Row(namespace: fnNamespace, localName: "concat", arity: .variadic(minimum: 0)) { args, _ in
            [.atomic(.string(try args.map { try $0.atomized().map { Item.atomic($0).stringValue }.joined() }.joined()))]
        }],
        // spec:fn-40#func-in-scope-namespaces “fn:in-scope-namespaces”($element as element()) as
        // map(union(xs:NCName, enum('')), xs:anyURI): "the in-scope namespaces
        // of an element node, as a map" — the default namespace under the
        // zero-length string, `xml' always present
        fn("in-scope-namespaces", 1) { args, _ in
            guard args[0].count == 1, case .node(let element) = args[0][0], element.nodeKind == .element else {
                throw XDMError(.XPTY0004, "fn:in-scope-namespaces requires one element")
            }
            let bindings = FunctionLibrary.namespaceBindings(of: element)
            return [.map(XDMMap(bindings.keys.sorted().compactMap { p in
                guard let u = bindings[p], !u.isEmpty else { return nil }
                return (.string(p), [.atomic(.anyURI(u))])
            }))]
        },
    ].flatMap { $0 }

    /// The groups map of a match (spec:fn-40#matching-segment-record “Record fn:matching-segment-record”): each captured group that
    /// participated, "The key for a group that is a named capturing group is
    /// its name, supplied as an xs:string", else its number; "A numbered
    /// key is also absent if the corresponding group did not participate in
    /// the match". ENTRY makes the value from (value, start, nr, name).
    static func capturedGroups(_ input: String, _ match: RegexMatch, _ names: [Int: String],
                               _ entry: (String, Int, Int, String?) -> XDMSequence) -> XDMMap {
        var out: [(AtomicValue, XDMSequence)] = []
        for nr in match.groups.indices.dropFirst() {
            guard let r = match.groups[nr] else { continue }
            let start = input.unicodeScalars.distance(from: input.unicodeScalars.startIndex, to: r.lowerBound)
            let name = names[nr]
            out.append((name.map { .string($0) } ?? .number(.integer(BigInt(nr))),
                        entry(String(input[r]), start, nr, name)))
        }
        return XDMMap(out)
    }

    static func groupNames(_ compiled: XPathRegex.Compiled) -> [Int: String] {
        var names: [Int: String] = [:]
        for g in compiled.heddle?.groupNames ?? [] { names[g.group] = g.name }
        return names
    }

    /// spec:fn-40#func-matching-segments “fn:matching-segments”: "If $value is the empty
    /// sequence, it is interpreted as the zero-length string"; "a sequence
    /// of records of type matching-segment-record, one for each of the
    /// disjoint matching segments of $value that matches the regular
    /// expression … sorted in order of ascending position" — substring,
    /// position, groups (fn:captured-group-record: value, position, nr, name).
    static func matchingSegments(_ args: [XDMSequence], _ env: XPathEnvironment) throws -> XDMSequence {
        try stringParameter(args[0], "fn:matching-segments", optional: true)
        try stringParameter(args[1], "fn:matching-segments", optional: false)
        if args.count > 2 { try stringParameter(args[2], "fn:matching-segments", optional: true) }
        let input = FunctionLibrary.stringOrEmpty(args[0])
        let compiled = try FunctionLibrary.compileRegex(args, patternIndex: 1, flagsIndex: 2, env)
        let names = groupNames(compiled)
        return try compiled.allMatches(in: input).map { m in
            let start = input.unicodeScalars.distance(from: input.unicodeScalars.startIndex, to: m.range.lowerBound)
            let groups = capturedGroups(input, m, names) { value, start, nr, name in
                [.map(XDMMap([(.string("value"), [.atomic(.string(value))]),
                              (.string("position"), [integerItem(start + 1)]),
                              (.string("nr"), [integerItem(nr)]),
                              (.string("name"), name.map { [.atomic(.string($0))] } ?? [])]).labeled("captured-group-record"))]
            }
            return .map(XDMMap([(.string("substring"), [.atomic(.string(String(input[m.range])))]),
                                (.string("position"), [integerItem(start + 1)]),
                                (.string("groups"), [.map(groups)])]).labeled("matching-segment-record"))
        }
    }

    /// spec:fn-40#func-replace “fn:replace”($value as xs:string?, $pattern as
    /// xs:string, $replacement as (xs:string | fn($match as xs:untypedAtomic,
    /// $groups as map((xs:integer | xs:string), xs:untypedAtomic)) as
    /// item()?)? := "", $flags as xs:string? := "") as xs:string. "It is now
    /// permitted for the regular expression to match a zero-length string."
    /// A function F: "R is obtained by calling F, and then applying the
    /// function fn:string to the result", with "$match … provided as
    /// xs:untypedAtomic" and "$groups … keyed by its name if it is a named
    /// capturing subexpression, and by its group number otherwise"; "the
    /// function actually supplied for F may be an arity-1 function". A
    /// string: with the q flag "R is the value of $replacement"; otherwise its
    /// variable markers $N and $<name> and its escapes \$ and \\.
    /// An `xs:string' (OPTIONAL: `xs:string?') parameter by the coercion
    /// rules: atomized, xs:untypedAtomic cast and xs:anyURI promoted to
    /// xs:string; anything else, or a wrong count, XPTY0004.
    static func stringParameter(_ s: XDMSequence, _ who: String, optional: Bool) throws {
        let atoms = try s.atomized()
        guard atoms.count == 1 || (optional && atoms.isEmpty) else {
            throw XDMError(.XPTY0004, "\(who): expected xs:string\(optional ? "?" : ""), got \(atoms.count) items")
        }
        if let a = atoms.first, ElementMap.text(a) == nil {
            throw XDMError(.XPTY0004, "\(who): expected xs:string, got xs:\(a.xsdTypeName)")
        }
    }

    static func replace40(_ args: [XDMSequence], _ env: XPathEnvironment) throws -> XDMSequence {
        try stringParameter(args[0], "fn:replace", optional: true)
        try stringParameter(args[1], "fn:replace", optional: false)
        if args.count > 3 { try stringParameter(args[3], "fn:replace", optional: true) }
        let input = FunctionLibrary.stringOrEmpty(args[0])
        let compiled = try FunctionLibrary.compileRegex(args, patternIndex: 1, flagsIndex: 3, env)
        let replacement = args.count > 2 ? args[2] : []
        let names = groupNames(compiled)
        let byName = Dictionary(names.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        let matches = try compiled.allMatches(in: input)
        var out = ""
        var cursor = input.startIndex
        func untyped(_ s: String) -> XDMSequence { [.atomic(.untypedAtomic(s))] }
        // a map is a function item too (spec:xpath-40#id-map-test “Map Types”, "A map is also a
        // function item"), of arity 1, its entry for $match looked up: the
        // CL engine's answer, aXc for replace('abc', 'b', map{ 'b': 'X' })
        // (plan-0122 S1, plan-0115 Q1). An array is not: against the choice
        // it is XPTY0004, as there.
        if replacement.count == 1, let f: XDMFunction = {
            switch replacement[0] {
            case .function(let f): return f
            case .map: return try? FunctionLibrary.requireFunction(replacement, "fn:replace")
            default: return nil
            }
        }() {
            for m in matches {
                out += input[cursor..<m.range.lowerBound]
                let groups = capturedGroups(input, m, names) { value, _, _, _ in untyped(value) }
                let r = try call(f, [untyped(String(input[m.range])), [.map(groups)]], "fn:replace")
                guard r.count <= 1 else { throw XDMError(.XPTY0004, "fn:replace: the replacement function returned more than one item") }
                if let item = r.first {
                    if case .map = item { throw XDMError(.FOTY0014, "fn:replace: the string value of a map") }
                    if case .array = item { throw XDMError(.FOTY0014, "fn:replace: the string value of an array") }
                    if case .function = item { throw XDMError(.FOTY0014, "fn:replace: the string value of a function") }
                    out += item.stringValue
                }
                cursor = m.range.upperBound
            }
            return [.atomic(.string(out + input[cursor...]))]
        }
        guard replacement.count <= 1 else { throw XDMError(.XPTY0004, "fn:replace: $replacement is one string or a function") }
        if let r = replacement.first {
            guard case .atomic(let a) = r, ElementMap.text(a) != nil else {
                throw XDMError(.XPTY0004, "fn:replace: $replacement is a string or a function")
            }
        }
        let template = Array(FunctionLibrary.stringOrEmpty(replacement).unicodeScalars)
        // the template's parts: a literal run, group N, or a named group
        enum Part { case text(String), group(Int), named(String) }
        var parts: [Part] = []
        if compiled.literal {
            parts = [.text(String(String.UnicodeScalarView(template)))]
        } else {
            let s = compiled.groupCount
            var i = 0
            var run = String.UnicodeScalarView()
            func flush() { if !run.isEmpty { parts.append(.text(String(run))); run = .init() } }
            while i < template.count {
                let c = template[i]
                if c == "\\" {
                    guard i + 1 < template.count, template[i + 1] == "\\" || template[i + 1] == "$" else {
                        throw XDMError(.FORX0004, "fn:replace: a backslash in the replacement is not part of \\\\ or \\$")
                    }
                    run.append(template[i + 1]); i += 2
                } else if c == "$" {
                    if i + 1 < template.count, template[i + 1] == "<" {
                        guard let close = template[(i + 2)...].firstIndex(of: ">"),
                              case let name = String(String.UnicodeScalarView(template[(i + 2)..<close])),
                              byName[name] != nil else {
                            throw XDMError(.FORX0004, "fn:replace: $< in the replacement does not name a named capturing group")
                        }
                        flush(); parts.append(.named(name)); i = close + 1
                    } else {
                        var j = i + 1
                        while j < template.count, ("0"..."9").contains(template[j]) { j += 1 }
                        guard j > i + 1 else {
                            throw XDMError(.FORX0004, "fn:replace: a $ in the replacement is not followed by a digit or <")
                        }
                        // "if N>S and N>9, the last digit of N is taken to be a
                        // literal character … and the rules are reapplied"
                        var digits = Array(template[(i + 1)..<j])
                        var tail = String.UnicodeScalarView()
                        while digits.count > 1, let n = Int(String(String.UnicodeScalarView(digits))), n > s, n > 9 {
                            tail.insert(digits.removeLast(), at: tail.startIndex)
                        }
                        flush()
                        parts.append(.group(Int(String(String.UnicodeScalarView(digits))) ?? 0))
                        run = tail
                        i = j
                    }
                } else {
                    run.append(c); i += 1
                }
            }
            flush()
        }
        for m in matches {
            out += input[cursor..<m.range.lowerBound]
            for p in parts {
                switch p {
                case .text(let t): out += t
                case .group(let n): if n < m.groups.count, let r = m.groups[n] { out += input[r] }
                case .named(let name): if let n = byName[name], n < m.groups.count, let r = m.groups[n] { out += input[r] }
                }
            }
            cursor = m.range.upperBound
        }
        return [.atomic(.string(out + input[cursor...]))]
    }

    static let regexRows: [Row] = [
        fn("replace", 2...4) { args, env in try replace40(args, env) },
        fn("matching-segments", 2...3) { args, env in try matchingSegments(args, env) },
        // spec:fn-40#func-regex “fn:regex”($pattern as xs:string, $flags as xs:string?
        // := "") as fn:compiled-regex-record: "a record, whose fields are
        // function items that can be used to evaluate the regular expression
        // in various ways" (spec:fn-40#compiled-regex-record “Record fn:compiled-regex-record”): pattern, flags ("the zero-length string
        // if no flags were supplied"), matches, tokenize, replace,
        // analyze-string and matching-segments, each the function of that name
        // with R?pattern and R?flags. The pattern and flags are judged now.
        fn("regex", 1...2) { args, env in
            try stringParameter(args[0], "fn:regex", optional: false)
            if args.count > 1 { try stringParameter(args[1], "fn:regex", optional: true) }
            let pattern = FunctionLibrary.stringOrEmpty(args[0])
            let flags = args.count > 1 ? FunctionLibrary.stringOrEmpty(args[1]) : ""
            _ = try FunctionLibrary.compileRegex([[.atomic(.string(pattern))], [.atomic(.string(pattern))], [.atomic(.string(flags))]],
                                                 patternIndex: 1, flagsIndex: 2, env)
            let space = env.functions
            func item(_ local: String, _ arity: Int) -> Item {
                .function(XDMFunction(name: nil, arity: arity) { a in
                    // every argument converted to the field's declared type
                    // first (plan-0117, cl plan-0112): "fn($s as xs:string
                    // …)", one string, a node atomized and an untyped value
                    // cast; replace's $r to its choice, a function held to
                    // the door (plan-0100 S4)
                    let a = try recordFieldArguments("compiled-regex-record", local, a, in: space)
                    guard a[0].count == 1, case .atomic(let v) = a[0][0], ElementMap.text(v) != nil else {
                        throw XDMError(.XPTY0004, "a compiled regex's function takes one xs:string")
                    }
                    let all = [a[0], [.atomic(.string(pattern))]] + (local == "replace" ? [a[1]] : [])
                        + [[.atomic(.string(flags))]]
                    if local == "matching-segments" { return try matchingSegments(all, env) }
                    guard let id = space.resolve(namespace: fnNamespace, localName: local, arity: all.count) else {
                        throw XDMError(.XPST0017, "fn:\(local)#\(all.count)")
                    }
                    return try FunctionLibrary.invoke(id, arguments: all, env)
                })
            }
            // a compiled-regex-record (spec:fn-40#compiled-regex-record “Record fn:compiled-regex-record”): a record, so a lookup of a key
            // that is no field of it is a type error
            var record = XDMMap([(.string("pattern"), [.atomic(.string(pattern))]),
                                 (.string("flags"), [.atomic(.string(flags))]),
                                 (.string("matches"), [item("matches", 1)]),
                                 (.string("tokenize"), [item("tokenize", 1)]),
                                 (.string("replace"), [item("replace", 2)]),
                                 (.string("analyze-string"), [item("analyze-string", 1)]),
                                 (.string("matching-segments"), [item("matching-segments", 1)])])
            record.isRecord = true
            record.label = "compiled-regex-record"
            return [.map(record)]
        },
    ].flatMap { $0 }

    /// spec:fn-40#func-partial-apply “fn:partial-apply”($function as fn(*), $arguments as
    /// map(xs:positiveInteger, item()*)) as fn(*) (the CL engine's): the
    /// function with the arguments at the map's keys bound to its values;
    /// "the result has the remaining parameters, in order", keys above the
    /// arity ignored, an empty map the function itself.
    static func partialApply(_ args: [XDMSequence]) throws -> XDMSequence {
        guard args[0].count == 1, let f = try? FunctionLibrary.requireFunction(args[0], "fn:partial-apply") else {
            throw XDMError(.XPTY0004, "fn:partial-apply: $function is fn(*)")
        }
        guard args[1].count == 1, case .map(let m) = args[1][0] else {
            throw XDMError(.XPTY0004, "fn:partial-apply: $arguments is a map")
        }
        if m.count == 0 { return args[0] }
        // $arguments as map(xs:integer, item()*) since the draft of 28 October
        // 2026 (cl plan-0080; xs:positiveInteger before): "Any entries in
        // $arguments whose keys are less than one, or greater than the arity
        // of $function, are ignored" (plan-0082 S3)
        var bound: [Int: XDMSequence] = [:]
        for (k, v) in m.entries {
            guard case .number(.integer(let n)) = k.value.primitive else {
                throw XDMError(.XPTY0004, "fn:partial-apply: a key of $arguments is xs:integer")
            }
            if let i = n.intValue, i >= 1, i <= f.arity { bound[i] = v }
        }
        let arity = f.arity
        return [.function(XDMFunction(name: nil, arity: arity - bound.count) { missing in
            var rest = missing[...]
            return try f.invoke((1...max(arity, 1)).prefix(arity).map { bound[$0] ?? rest.popFirst() ?? [] })
        })]
    }

    /// spec:fn-40#func-path “fn:path”'s $options (the CL engine's %PATH-OPTIONS and
    /// its step writers): `lexical' (names as fn:name gives them), `indexes'
    /// ("The suffix [position] is omitted if the indexes option is present
    /// with the value false"), `namespaces' (a prefix the map binds to a
    /// name's namespace, "If there is more than one such prefix, then one of
    /// them is chosen arbitrarily": the first), `origin' (the path relative
    /// to it: "If the value of the origin option is a node that is not an
    /// ancestor of $node … dynamic error [err:FOPA0001]").
    static func path40(_ args: [XDMSequence], _ env: XPathEnvironment) throws -> XDMSequence {
        guard let first = args[0].first else { return [] }
        if args[0].count == 1, case .jnode(let j) = first {
            var origin: XDMJNode?
            if case .map(let m)? = args[1].first, let o = m.get(.string("origin")), !o.isEmpty {
                guard o.count == 1, case .jnode(let oj) = o[0] else {
                    throw XDMError(ErrorCode("FOPA0001"), "fn:path: the origin is not an ancestor of the node")
                }
                origin = oj
            }
            return [.atomic(.string(try jnodePath(j, origin: origin)))]
        }
        guard args[0].count == 1, case .node(let node) = first else {
            throw XDMError(.XPTY0004, "fn:path: $node is node()?")
        }
        var lexical = false, indexes = true
        var namespaces: [(String, String)]?
        var origin: (any XDMNode)?
        if let o = args[1].first {
            guard args[1].count == 1, case .map(let m) = o else { throw XDMError(.XPTY0004, "fn:path: the options are not a map") }
            try checkDescribed(m, ["origin", "lexical", "namespaces", "indexes"], "fn:path")
            func boolean(_ name: String, _ fallback: Bool) throws -> Bool {
                guard let v = m.get(.string(name)), !v.isEmpty else { return fallback }
                guard v.count == 1, case .atomic(let a) = v[0], case .boolean(let b) = a.primitive else {
                    throw XDMError(.XPTY0004, "fn:path: the option \(name) must be an xs:boolean")
                }
                return b
            }
            lexical = try boolean("lexical", false)
            indexes = try boolean("indexes", true)
            if let v = m.get(.string("namespaces")), !v.isEmpty {
                guard v.count == 1, case .map(let ns) = v[0] else { throw XDMError(.XPTY0004, "fn:path: the option namespaces must be a map") }
                namespaces = ns.entries.map { (Item.atomic($0.0.value).stringValue, $0.1.map(\.stringValue).joined()) }
            }
            if let v = m.get(.string("origin")), !v.isEmpty {
                guard v.count == 1, case .node(let n) = v[0] else { throw XDMError(.XPTY0004, "fn:path: the option origin must be a node") }
                origin = n
            }
        }
        func prefix(for uri: String, nonEmpty: Bool = true) -> String? {
            namespaces?.first { $0.1 == uri && ($0.0.isEmpty != nonEmpty) }?.0
        }
        func fnCall(_ local: String) -> String {
            if lexical { return "fn:\(local)()" }
            if let p = prefix(for: fnNamespace) { return "\(p):\(local)()" }
            if prefix(for: fnNamespace, nonEmpty: false) != nil { return "\(local)()" }
            return "Q{\(fnNamespace)}\(local)()"
        }
        func uri(_ n: any XDMNode) -> String { n.nodeName?.namespaceURI ?? "" }
        func local(_ n: any XDMNode) -> String { n.nodeName?.localName ?? "" }
        func index(_ n: any XDMNode) -> String {
            guard indexes, let parent = n.parent else { return indexes ? "[1]" : "" }
            var k = 0
            for sibling in parent.children {
                let like = sibling.nodeKind == n.nodeKind
                    && (![.element, .processingInstruction].contains(n.nodeKind)
                        || (local(sibling) == local(n) && uri(sibling) == uri(n)))
                if like { k += 1 }
                if sibling.isSameNode(as: n) { break }
            }
            return "[\(k)]"
        }
        func step(_ n: any XDMNode) -> String {
            switch n.nodeKind {
            case .document: return ""
            case .element:
                let u = uri(n), l = local(n)
                let name: String
                if lexical { name = n.nodeName?.lexicalForm ?? l }
                else if namespaces != nil, !u.isEmpty, let p = prefix(for: u) { name = "\(p):\(l)" }
                else if namespaces != nil, prefix(for: u, nonEmpty: false) != nil
                            || (u.isEmpty && !(namespaces ?? []).contains { $0.0.isEmpty }) { name = l }
                else { name = "Q{\(u)}\(l)" }
                return name + index(n)
            case .attribute:
                let u = uri(n), l = local(n)
                if lexical { return "@" + (n.nodeName?.lexicalForm ?? l) }
                if u.isEmpty { return "@" + l }
                if let p = prefix(for: u) { return "@\(p):\(l)" }
                return "@Q{\(u)}\(l)"
            case .text: return "text()" + index(n)
            case .comment: return "comment()" + index(n)
            case .processingInstruction: return "processing-instruction(\(local(n)))" + index(n)
            case .namespace:
                let p = local(n)
                return p.isEmpty ? "namespace::*[\(fnCall("local-name"))=\"\"]" : "namespace::\(p)"
            }
        }
        var chain: [any XDMNode] = [node]
        while let parent = chain.last?.parent { chain.append(parent) }
        chain.reverse()
        if let origin {
            guard let at = chain.dropLast().firstIndex(where: { $0.isSameNode(as: origin) }) else {
                throw XDMError(ErrorCode("FOPA0001"), "fn:path: the origin is not an ancestor of the node")
            }
            return [.atomic(.string(chain[(at + 1)...].map(step).joined(separator: "/")))]
        }
        let root = chain[0].nodeKind == .document ? "" : fnCall("root")
        let p = root + chain.dropFirst().map { "/" + step($0) }.joined()
        return [.atomic(.string(p.isEmpty ? "/" : p))]
    }

    static let pathRows: [Row] = [
        fn("partial-apply", 2) { args, _ in try partialApply(args) },
        fn("path", 2) { args, env in try path40(args, env) },
    ].flatMap { $0 }
}
