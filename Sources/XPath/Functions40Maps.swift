import Foundation
import XDM

// F&O 4.0's map and array functions (plan-0046 S6), each with the draft's
// sentence (13 October 2026) it implements.

extension Functions40 {
    static func map(_ local: String, _ arities: ClosedRange<Int>, _ body: @escaping FunctionImplementation) -> [Row] {
        arities.map { Row(namespace: MapArrayLibrary.mapNamespace, localName: local, arity: .fixed($0), implementation: body) }
    }

    static func array(_ local: String, _ arities: ClosedRange<Int>, _ body: @escaping FunctionImplementation) -> [Row] {
        arities.map { Row(namespace: MapArrayLibrary.arrayNamespace, localName: local, arity: .fixed($0), implementation: body) }
    }

    static func requireMap(_ s: XDMSequence, _ who: String) throws -> XDMMap {
        guard s.count == 1, case .map(let m) = s[0] else { throw XDMError(.XPTY0004, "\(who): a map is required") }
        return m
    }

    static func requireArray(_ s: XDMSequence, _ who: String) throws -> XDMArray {
        guard s.count == 1, case .array(let a) = s[0] else { throw XDMError(.XPTY0004, "\(who): an array is required") }
        return a
    }

    /// The `duplicates' option of map:build and map:merge (spec:fn-40#func-map-build “map:build”):
    /// "reject" (FOJS0003), "use-first", "use-last", "use-any", "combine", or
    /// a function fn(item()*, item()*) as item()*; another value FOJS0005.
    static func duplicates(_ options: XDMSequence?, default value: String, _ who: String)
        throws -> (XDMSequence, XDMSequence) throws -> XDMSequence {
        let d = options.flatMap { option($0, "duplicates") }
        if let d, d.count == 1, case .function(let f) = d[0] {
            return { a, b in try call(f, [a, b], who) }
        }
        let name = d.map(string) ?? value
        switch name {
        case "reject": return { _, _ in throw XDMError(ErrorCode("FOJS0003"), "\(who): a duplicate key") }
        case "use-first", "use-any": return { a, _ in a }
        case "use-last": return { _, b in b }
        case "combine": return { a, b in a + b }
        default: throw XDMError(ErrorCode("FOJS0005"), "\(who): duplicates is not \"\(name)\"")
        }
    }

    /// Entries added in order, a duplicate key combined by COMBINE (its entry
    /// keeps the first one's position).
    static func build(_ entries: [(AtomicValue, XDMSequence)],
                      _ combine: (XDMSequence, XDMSequence) throws -> XDMSequence) throws -> XDMMap {
        var order: [AtomicValue] = []
        var values: [MapKey: XDMSequence] = [:]
        for (k, v) in entries {
            let key = MapKey(k)
            if let old = values[key] {
                values[key] = try combine(old, v)
            } else {
                order.append(k)
                values[key] = v
            }
        }
        return XDMMap(order.map { ($0, values[MapKey($0)]!) })
    }

    static let mapRows: [Row] = [
        // spec:fn-40#func-map-build “map:build”: for each item, "the $key function … to obtain a
        // sequence of key values, and the $value function to obtain an
        // associated value"; duplicates combined by default
        map("build", 1...4) { args, _ in
            let key = args.count > 1 ? try function(args[1], "map:build") : nil
            let value = args.count > 2 ? try function(args[2], "map:build") : nil
            let combine = try duplicates(args.count > 3 ? args[3] : nil, default: "combine", "map:build")
            var entries: [(AtomicValue, XDMSequence)] = []
            for (i, item) in args[0].enumerated() {
                let pos: XDMSequence = [integerItem(i + 1)]
                let keys = try (key.map { try call($0, [[item], pos], "map:build") } ?? [item]).atomized()
                let v = try value.map { try call($0, [[item], pos], "map:build") } ?? [item]
                for k in keys { entries.append((k, v)) }
            }
            return [.map(try build(entries, combine))]
        },
        // spec:fn-40#func-map-merge “map:merge” with 4.0's duplicates option (a callback too);
        // default "use-first"
        map("merge", 1...2) { args, _ in
            let combine = try duplicates(args.count > 1 ? args[1] : nil, default: "use-first", "map:merge")
            var entries: [(AtomicValue, XDMSequence)] = []
            for item in args[0] {
                guard case .map(let m) = item else { throw XDMError(.XPTY0004, "map:merge: $maps is map(*)*") }
                for (k, v) in m.entries { entries.append((k.value, v)) }
            }
            return [.map(try build(entries, combine))]
        },
        // spec:fn-40#func-map-entries “map:entries”: "a sequence of single-entry maps, in entry order"
        map("entries", 1...1) { args, _ in
            try requireMap(args[0], "map:entries").entries.map { .map(XDMMap([($0.0.value, $0.1)])) }
        },
        // spec:fn-40#func-map-items “map:items”: "the sequence concatenation of the values"
        map("items", 1...1) { args, _ in
            try requireMap(args[0], "map:items").entries.flatMap { $0.1 }
        },
        // spec:fn-40#func-map-empty “map:empty”: "map:size($map) eq 0"
        map("empty", 1...1) { args, _ in boolean(try requireMap(args[0], "map:empty").count == 0) },
        // spec:fn-40#func-map-filter “map:filter”: "calls $predicate($key, $value, $pos)"; () is false
        map("filter", 2...2) { args, _ in
            let m = try requireMap(args[0], "map:filter")
            let p = try FunctionLibrary.requireFunction(args[1], "map:filter")
            var kept: [(AtomicValue, XDMSequence)] = []
            for (i, (k, v)) in m.entries.enumerated()
                where try verdict(p, [[.atomic(k.value)], v, [integerItem(i + 1)]], "map:filter") {
                kept.append((k.value, v))
            }
            return [.map(XDMMap(kept))]
        },
        // spec:fn-40#func-map-get “map:get”: "if not, it returns the supplied $default value"
        map("get", 3...3) { args, _ in
            let m = try requireMap(args[0], "map:get")
            guard let k = try args[1].singletonAtomic() else { throw XDMError(.XPTY0004, "map:get: $key is xs:anyAtomicType") }
            return m.get(k) ?? args[2]
        },
        // spec:fn-40#func-map-for-each “map:for-each” with $pos
        map("for-each", 2...2) { args, _ in
            let m = try requireMap(args[0], "map:for-each")
            let action = try FunctionLibrary.requireFunction(args[1], "map:for-each")
            var out: XDMSequence = []
            for (i, (k, v)) in m.entries.enumerated() {
                out += try call(action, [[.atomic(k.value)], v, [integerItem(i + 1)]], "map:for-each")
            }
            return out
        },
    ].flatMap { $0 }

    static let arrayRows: [Row] = [
        // spec:fn-40#func-array-members “array:members”: "The members of the array are delivered as
        // a sequence of JNodes. The effect of the function is equivalent to the
        // expression jtree($array)/child::*" (the draft of 23 July 2026, PR
        // 2814; cl plan-0234, David's decision 351: until then each member as
        // a value record, {'value': …}, an earlier draft's); spec:fn-40#func-array-of-members “array:of-members”
        // its inverse: "Each JNode in the input produces one
        // member in the constructed array; the value of the member is the
        // ·jvalue· property of the JNode" — the input coerced to `jnode()*' by
        // the declared signature first; array:split the members as one-member
        // arrays
        array("members", 1...1) { args, _ in
            XDMJNode.root([.array(try requireArray(args[0], "array:members"))]).children.map { .jnode($0) }
        },
        array("of-members", 1...1) { args, _ in
            let members = try args[0].map { item -> XDMSequence in
                guard case .jnode(let j) = item else {
                    throw XDMError(.XPTY0004, "array:of-members: $input is jnode()*")
                }
                return j.value
            }
            return [.array(XDMArray(members))]
        },
        array("split", 1...1) { args, _ in
            try requireArray(args[0], "array:split").members.map { .array(XDMArray([$0])) }
        },
        // array:items: "the sequence concatenation of the members"
        array("items", 1...1) { args, _ in try requireArray(args[0], "array:items").members.flatMap { $0 } },
        array("empty", 1...1) { args, _ in boolean(try requireArray(args[0], "array:empty").count == 0) },
        array("foot", 1...1) { args, _ in
            let a = try requireArray(args[0], "array:foot")
            guard let last = a.members.last else { throw XDMError(ErrorCode("FOAY0001"), "array:foot: the array is empty") }
            return last
        },
        array("trunk", 1...1) { args, _ in
            let a = try requireArray(args[0], "array:trunk")
            guard !a.members.isEmpty else { throw XDMError(ErrorCode("FOAY0001"), "array:trunk: the array is empty") }
            return [.array(XDMArray(Array(a.members.dropLast())))]
        },
        // array:build: "$action applied to each item … each result a member"
        array("build", 1...2) { args, _ in
            let action = args.count > 1 ? try function(args[1], "array:build") : nil
            return [.array(XDMArray(try args[0].enumerated().map { i, item in
                try action.map { try call($0, [[item], [integerItem(i + 1)]], "array:build") } ?? [item]
            }))]
        },
        // array:slice: "$array => array:members() => slice(...) => array:of-members()"
        array("slice", 1...4) { args, _ in
            let a = try requireArray(args[0], "array:slice")
            return [.array(XDMArray(slice(a.members, try args.count > 1 ? integer(args[1], "array:slice") : nil,
                                          try args.count > 2 ? integer(args[2], "array:slice") : nil,
                                          try args.count > 3 ? integer(args[3], "array:slice") : nil)))]
        },
        // array:index-where: positions of the members the predicate is true for
        array("index-where", 2...2) { args, _ in
            let a = try requireArray(args[0], "array:index-where")
            let p = try FunctionLibrary.requireFunction(args[1], "array:index-where")
            var out: XDMSequence = []
            for (i, m) in a.members.enumerated() where try verdict(p, [m, [integerItem(i + 1)]], "array:index-where") {
                out.append(integerItem(i + 1))
            }
            return out
        },
        // array:index-of: positions of members deep-equal to $target
        array("index-of", 2...3) { args, env in
            let a = try requireArray(args[0], "array:index-of")
            let collation = try FunctionLibrary.collation(args, at: 2, env)
            var out: XDMSequence = []
            for (i, m) in a.members.enumerated() where try FunctionLibrary.deepEqual(m, args[1], collation) {
                out.append(integerItem(i + 1))
            }
            return out
        },
        // array:sort-by / array:sort-with: the members as fn:sort-by and
        // fn:sort-with order items
        array("sort-by", 2...2) { args, env in
            let a = try requireArray(args[0], "array:sort-by")
            return [.array(XDMArray(try FunctionLibrary.sortUnits(a.members, keys: sortKeys(args[1], env, "array:sort-by"),
                                                                  implicitTimezone: env.implicitTimezone, who: "array:sort-by")))]
        },
        array("sort-with", 2...2) { args, _ in
            let a = try requireArray(args[0], "array:sort-with")
            return [.array(XDMArray(try sortWith(a.members, args[1], "array:sort-with")))]
        },
        // array:get with $default: "if $position is out of bounds … returns
        // $default"
        array("get", 3...3) { args, _ in
            let a = try requireArray(args[0], "array:get")
            guard let i = try integer(args[1], "array:get") else { throw XDMError(.XPTY0004, "array:get: $position is xs:integer") }
            return i >= 1 && i <= a.count ? a.members[i - 1] : args[2]
        },
        // the 4.0 positional callbacks: array:for-each and array:filter pass
        // $pos
        array("for-each", 2...2) { args, _ in
            let a = try requireArray(args[0], "array:for-each")
            let action = try FunctionLibrary.requireFunction(args[1], "array:for-each")
            return [.array(XDMArray(try a.members.enumerated().map { i, m in
                try call(action, [m, [integerItem(i + 1)]], "array:for-each")
            }))]
        },
        array("filter", 2...2) { args, _ in
            let a = try requireArray(args[0], "array:filter")
            let p = try FunctionLibrary.requireFunction(args[1], "array:filter")
            var kept: [XDMSequence] = []
            for (i, m) in a.members.enumerated() where try verdict(p, [m, [integerItem(i + 1)]], "array:filter") {
                kept.append(m)
            }
            return [.array(XDMArray(kept))]
        },
    ].flatMap { $0 }

    /// fn:for-each, fn:filter and fn:for-each-pair with 4.0's positional
    /// callbacks: "$action($item,
    /// $pos)" and the like (spec:fn-40#basic-hofs “Basic higher-order functions”).
    static let positionalRows: [Row] = [
        fn("for-each", 2) { args, _ in
            let action = try FunctionLibrary.requireFunction(args[1], "fn:for-each")
            var out: XDMSequence = []
            for (i, item) in args[0].enumerated() { out += try call(action, [[item], [integerItem(i + 1)]], "fn:for-each") }
            return out
        },
        fn("filter", 2) { args, _ in
            let p = try FunctionLibrary.requireFunction(args[1], "fn:filter")
            var out: XDMSequence = []
            for (i, item) in args[0].enumerated() where try verdict(p, [[item], [integerItem(i + 1)]], "fn:filter") {
                out.append(item)
            }
            return out
        },
        fn("for-each-pair", 3) { args, _ in
            let f = try FunctionLibrary.requireFunction(args[2], "fn:for-each-pair")
            var out: XDMSequence = []
            for (i, (a, b)) in zip(args[0], args[1]).enumerated() {
                out += try call(f, [[a], [b], [integerItem(i + 1)]], "fn:for-each-pair")
            }
            return out
        },
    ].flatMap { $0 }

    /// The 4.0 bodies of three kept map:/array: 3.1 rows (plan-0128,
    /// plan-0122 Q1 as David decided): array:fold-left, fold-right and
    /// for-each-pair call their callback as the 4.0 rows above do (`call':
    /// a function of lower arity given the arguments' prefix, XPath 4.0
    /// spec:xpath-40#id-function-coercion “Function Coercion”), and for-each-pair passes "$pos" ("The $action callback
    /// function now accepts an optional position argument", F&O 4.0
    /// spec:fn-40#func-array-for-each-pair “array:for-each-pair”). builtins40 registers each in place of the 3.1 body in the
    /// kept 4.0 row, behind its conversion (a door too until plan-0133); 3.1
    /// keeps its bodies.
    static let keptBodies40: [String: FunctionImplementation] = [
        // "fold-left( array:members($array), $init, fn($result, $member) {
        // $action($result, jvalue($member)) } )" (spec:fn-40#func-array-fold-left “array:fold-left”)
        "array:fold-left#3": { args, _ in
            let array = try requireArray(args[0], "array:fold-left")
            let action = try FunctionLibrary.requireFunction(args[2], "array:fold-left")
            var accumulator = args[1]
            for member in array.members { accumulator = try call(action, [accumulator, member], "array:fold-left") }
            return accumulator
        },
        // "the function returns $action($m, $init)" (spec:fn-40#func-array-fold-right “array:fold-right”): member first
        "array:fold-right#3": { args, _ in
            let array = try requireArray(args[0], "array:fold-right")
            let action = try FunctionLibrary.requireFunction(args[2], "array:fold-right")
            var accumulator = args[1]
            for member in array.members.reversed() { accumulator = try call(action, [member, accumulator], "array:fold-right") }
            return accumulator
        },
        // "fn($v1, $v2, $pos) { jtree($action(jvalue($v1), jvalue($v2),
        // $pos)) }" (spec:fn-40#func-array-for-each-pair “array:for-each-pair”), the shorter array's size; $pos made only for
        // a callback that takes it (`call' drops it otherwise: +21% on
        // 100,000 pairs when it was made for every one, plan-0128 S2)
        "array:for-each-pair#3": { args, _ in
            let first = try requireArray(args[0], "array:for-each-pair")
            let second = try requireArray(args[1], "array:for-each-pair")
            let action = try FunctionLibrary.requireFunction(args[2], "array:for-each-pair")
            return [.array(XDMArray(try zip(first.members, second.members).enumerated().map { i, pair in
                try call(action, action.arity > 2 ? [pair.0, pair.1, [integerItem(i + 1)]] : [pair.0, pair.1], "array:for-each-pair")
            }))]
        },
    ]
}
