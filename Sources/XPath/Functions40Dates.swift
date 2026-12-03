import Foundation
import XDM

// F&O 4.0's Gregorian components, node sets, decimals and type names
// (plan-0046 S6), each with the draft's sentence (13 October 2026).

extension Functions40 {
    /// The seven components of a Gregorian value, nil where absent:
    /// (year, month, day, hours, minutes, seconds, timezone).
    typealias Parts = (year: Int?, month: Int?, day: Int?, hours: Int?, minutes: Int?, seconds: Decimal?, timezone: TimezoneOffset?)

    static func parts(_ v: AtomicValue) -> Parts? {
        switch v.primitive {
        case .dateTime(let d): return (d.year, d.month, d.day, d.hour, d.minute, d.second, d.timezone)
        case .date(let d): return (d.year, d.month, d.day, nil, nil, nil, d.timezone)
        case .time(let t): return (nil, nil, nil, t.hour, t.minute, t.second, t.timezone)
        case .gregorian(let g): return (g.year, g.month, g.day, nil, nil, nil, g.timezone)
        default: return nil
        }
    }

    static func gregorian(_ s: XDMSequence, _ who: String) throws -> Parts? {
        guard let atom = try s.singletonAtomic() else { return nil }
        guard let p = parts(atom) else {
            throw XDMError(.XPTY0004, "\(who): $value is (xs:dateTime | xs:date | xs:time | xs:gYear | xs:gYearMonth | xs:gMonth | xs:gMonthDay | xs:gDay)?")
        }
        return p
    }

    static func timezoneDuration(_ minutes: TimezoneOffset) -> Item {
        .atomic(.duration(XSDDuration(kind: .dayTimeDuration, seconds: Decimal(minutes * 60))))
    }

    /// 4.0's component accessors take any Gregorian value: "the value of
    /// fn:year-from-dateTime($value)" (spec:fn-40#func-parts-of-dateTime “fn:parts-of-dateTime”), the empty sequence for an
    /// absent component.
    static func component(_ local: String, _ pick: @escaping @Sendable (Parts) -> Item?) -> [Row] {
        fn(local, 1) { args, _ in
            guard let p = try gregorian(args[0], "fn:\(local)") else { return [] }
            return pick(p).map { [$0] } ?? []
        }
    }

    static let dateRows: [Row] = [
        component("year-from-dateTime") { $0.year.map(integerItem) },
        component("month-from-dateTime") { $0.month.map(integerItem) },
        component("day-from-dateTime") { $0.day.map(integerItem) },
        component("hours-from-dateTime") { $0.hours.map(integerItem) },
        component("minutes-from-dateTime") { $0.minutes.map(integerItem) },
        component("seconds-from-dateTime") { $0.seconds.map { .atomic(.number(.decimal($0))) } },
        component("timezone-from-dateTime") { $0.timezone.map(timezoneDuration) },
        // spec:fn-40#func-parts-of-dateTime “fn:parts-of-dateTime”: a record of the seven fields, "If a
        // particular component is not present in the value, the
        // corresponding field in the returned record will be the empty
        // sequence"
        fn("parts-of-dateTime", 1) { args, _ in
            guard let p = try gregorian(args[0], "fn:parts-of-dateTime") else { return [] }
            func field(_ v: Item?) -> XDMSequence { v.map { [$0] } ?? [] }
            return [.map(XDMMap([
                (.string("year"), field(p.year.map(integerItem))),
                (.string("month"), field(p.month.map(integerItem))),
                (.string("day"), field(p.day.map(integerItem))),
                (.string("hours"), field(p.hours.map(integerItem))),
                (.string("minutes"), field(p.minutes.map(integerItem))),
                (.string("seconds"), field(p.seconds.map { .atomic(.number(.decimal($0))) })),
                (.string("timezone"), field(p.timezone.map(timezoneDuration))),
            ]).labeled("dateTime-record"))]
        },
        // spec:fn-40#func-build-dateTime “fn:build-dateTime”: the Gregorian value whose parts are the
        // record's; "err:FODT0005 if the set of fields that are non-empty in
        // $value is not one of the sets" the eight types have
        fn("build-dateTime", 1) { args, _ in
            guard case .map(let m)? = args[0].first else { return [] }
            func int(_ k: String) throws -> Int? {
                guard let v = m.get(.string(k)), let a = try v.singletonAtomic() else { return nil }
                guard case .number(.integer(let n)) = a.primitive, let i = n.intValue else {
                    throw XDMError(.XPTY0004, "fn:build-dateTime: \(k) is xs:integer?")
                }
                return i
            }
            let year = try int("year"), month = try int("month"), day = try int("day")
            let hours = try int("hours"), minutes = try int("minutes")
            var seconds: Decimal?
            if let v = m.get(.string("seconds")), let a = try v.singletonAtomic() {
                switch a.primitive {
                case .number(.integer(let n)): seconds = n.exactDecimal ?? Decimal(n.doubleValue)
                case .number(.decimal(let d)): seconds = d
                default: throw XDMError(.XPTY0004, "fn:build-dateTime: seconds is xs:decimal?")
                }
            }
            var timezone: TimezoneOffset?
            if let v = m.get(.string("timezone")), let a = try v.singletonAtomic() {
                guard case .duration(let d) = a.primitive, d.months == 0 else {
                    throw XDMError(.XPTY0004, "fn:build-dateTime: timezone is xs:dayTimeDuration?")
                }
                timezone = NSDecimalNumber(decimal: d.seconds).intValue / 60
            }
            let present = [year != nil, month != nil, day != nil, hours != nil, minutes != nil, seconds != nil]
            let lexical: (String, String)
            func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
            func yyyy(_ y: Int) -> String {
                var digits = String(abs(y))
                while digits.count < 4 { digits = "0" + digits }
                return y < 0 ? "-" + digits : digits
            }
            let secs = seconds.map { s -> String in
                let text = "\(s)"
                return s < 10 ? "0" + text : text
            }
            switch present {
            case [true, true, true, true, true, true]:
                lexical = ("dateTime", "\(yyyy(year!))-\(two(month!))-\(two(day!))T\(two(hours!)):\(two(minutes!)):\(secs!)")
            case [true, true, true, false, false, false]: lexical = ("date", "\(yyyy(year!))-\(two(month!))-\(two(day!))")
            case [false, false, false, true, true, true]: lexical = ("time", "\(two(hours!)):\(two(minutes!)):\(secs!)")
            case [true, false, false, false, false, false]: lexical = ("gYear", yyyy(year!))
            case [true, true, false, false, false, false]: lexical = ("gYearMonth", "\(yyyy(year!))-\(two(month!))")
            case [false, true, false, false, false, false]: lexical = ("gMonth", "--\(two(month!))")
            case [false, true, true, false, false, false]: lexical = ("gMonthDay", "--\(two(month!))-\(two(day!))")
            case [false, false, true, false, false, false]: lexical = ("gDay", "---\(two(day!))")
            default:
                throw XDMError(ErrorCode("FODT0005"), "fn:build-dateTime: the record's fields are not those of one Gregorian type")
            }
            var text = lexical.1
            if let tz = timezone {
                text += tz == 0 ? "Z" : (tz < 0 ? "-" : "+") + two(abs(tz) / 60) + ":" + two(abs(tz) % 60)
            }
            return try Constructors.construct(lexical.0, [.atomic(.string(text))])
        },
        // spec:fn-40#func-siblings “fn:siblings”: "If $node is a child of some parent GNode P,
        // the function returns all the children of P (including $node), in
        // document order … Otherwise … the function returns $node"
        fn("siblings", 0...1) { args, env in
            let value: XDMSequence
            if args.isEmpty {
                // the context value, which a pipeline may make a sequence,
                // the empty one included (plan-0053, QT4 fn-siblings-106)
                if let item = env.contextItem { value = [item] }
                else if let v = env.contextValue { value = v }
                else { throw XDMError(.XPDY0002, "fn:siblings: no context value") }
            } else {
                value = args[0]
            }
            guard let first = value.first else { return [] }
            // "If $node is a child of some parent GNode P" — a non-root JNode
            // is a child of its jparent (plan-0053), but the item axis's J,
            // which "is not a child of G" (spec:xpath-40#axes “Axes”): J
            // alone, as the CL's FN:SIBLINGS asks it (JAxes-395; cl plan-0347)
            if value.count == 1, case .jnode(let j) = first {
                guard let p = j.parent, j.path.last != XDMJNode.itemStep else { return [first] }
                return p.children.map { .jnode($0) }
            }
            guard value.count == 1, case .node(let n) = first else { throw XDMError(.XPTY0004, "fn:siblings: $node is node()?") }
            guard n.nodeKind != .attribute, n.nodeKind != .namespace, let p = n.parent else { return [first] }
            return p.children.map { .node($0) }
        },
        // spec:fn-40#func-distinct-ordered-nodes “fn:distinct-ordered-nodes”: "duplicate GNodes … discarded …
        // returned in document order"
        fn("distinct-ordered-nodes", 1) { args, _ in
            if JNodeCoercion.holdsJNode(args[0]) {
                guard args[0].allSatisfy(GNode.isGNode) else { throw XDMError(.XPTY0004, "fn:distinct-ordered-nodes: $nodes is node()*") }
                return args[0].gnodesInDocumentOrder()
            }
            let nodes = try args[0].map { item -> any XDMNode in
                guard case .node(let n) = item else { throw XDMError(.XPTY0004, "fn:distinct-ordered-nodes: $nodes is node()*") }
                return n
            }
            return nodes.inDocumentOrder().map { .node($0) }
        },
        // spec:fn-40#func-divide-decimals “fn:divide-decimals”: the quotient a multiple of 10^-$precision
        // furthest from zero whose product with $divisor does not exceed
        // $value, the sign of the quotient's; "err:FOAR0001 if $divisor is
        // zero"
        fn("divide-decimals", 2...3) { args, _ in
            guard let v = try FunctionLibrary.optionalNumber(args[0]), let d = try FunctionLibrary.optionalNumber(args[1]) else {
                throw XDMError(.XPTY0004, "fn:divide-decimals: $value and $divisor are xs:decimal")
            }
            let (x, y) = (decimal(v), decimal(d))
            guard y != 0 else { throw XDMError(.FOAR0001, "fn:divide-decimals: division by zero") }
            let precision = max(-30, min(30, args.count > 2 ? try integer(args[2], "fn:divide-decimals") ?? 0 : 0))
            var q = x / y
            var scaled = Decimal(), rounded = Decimal()
            NSDecimalMultiplyByPowerOf10(&scaled, &q, Int16(precision), .plain)
            NSDecimalRound(&rounded, &scaled, 0, scaled < 0 ? .up : .down)
            var quotient = Decimal()
            NSDecimalMultiplyByPowerOf10(&quotient, &rounded, Int16(-precision), .plain)
            let remainder = x - quotient * y
            return [.map(XDMMap([(.string("quotient"), [.atomic(.number(.decimal(quotient)))]),
                                 (.string("remainder"), [.atomic(.number(.decimal(remainder)))])]).labeled("division-record"))]
        },
        // spec:fn-40#func-type-of “fn:type-of”: "xs:local" for an atomic item's type, the node
        // kinds' tests, "map(*)", "array(*)", "fn(*)"; distinct types joined
        // by "|" in parentheses; "+" for more than one item
        fn("type-of", 1) { args, _ in
            guard !args[0].isEmpty else { return [.atomic(.string("empty-sequence()"))] }
            var seen: [String] = []
            for item in args[0] {
                let t: String
                switch item {
                case .atomic(let a): t = "xs:" + a.xsdTypeName
                case .map: t = "map(*)"
                case .array: t = "array(*)"
                case .function: t = "fn(*)"
                // spec:fn-40#func-type-of “fn:type-of”: a JNode's type is written "jnode()", as the CL
                // engine writes it (src/fn/fn40.lisp)
                case .jnode: t = "jnode()"
                case .node(let n):
                    switch n.nodeKind {
                    case .document: t = "document-node()"
                    case .element: t = "element()"
                    case .attribute: t = "attribute()"
                    case .text: t = "text()"
                    case .processingInstruction: t = "processing-instruction()"
                    case .comment: t = "comment()"
                    case .namespace: t = "namespace-node()"
                    }
                }
                if !seen.contains(t) { seen.append(t) }
            }
            let one = seen.count == 1 ? seen[0] : "(" + seen.joined(separator: "|") + ")"
            return [.atomic(.string(one + (args[0].count > 1 ? "+" : "")))]
        },
    ].flatMap { $0 }
}
