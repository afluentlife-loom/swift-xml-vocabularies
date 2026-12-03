import Foundation

/// Maps and arrays (F&O 3.1 §17).
///
/// A third and fourth kind of item, alongside atomic values and nodes.
/// Both are VALUE types: unlike nodes they have no identity, so two
/// separately-built arrays with equal members are the same array.
///
/// Members are SEQUENCES, not items — `[(1,2), 3]` is a two-member
/// array whose first member has two items. Flattening that distinction
/// is the classic array bug, and modelling members as `XDMSequence`
/// makes it unrepresentable.

// MARK: - Map keys

/// A map key, with the spec's "same key" semantics (F&O 3.1 §17.1.1).
///
/// Two subtleties that a naive `AtomicValue` key would get wrong:
///
///  - **Type annotations do not affect key identity.** `xs:byte(1)`
///    and `xs:integer(1)` are the same key, so the annotation is
///    stripped before comparing.
///  - **NaN is the same key as NaN**, even though `NaN eq NaN` is
///    false. Keys are about identity in a lookup table, not about
///    the ordering relation.
public struct MapKey: Hashable, Sendable {
    public let value: AtomicValue

    public init(_ value: AtomicValue) {
        self.value = value.primitive
    }

    /// A canonical token that equal keys share. Numbers collapse to
    /// one bucket so `1` and `1.0` hash together, which they must,
    /// because they compare equal.
    private var token: String {
        switch value {
        case .number(let n):
            if n.isNaN { return "n:NaN" }
            return "n:\(n.lexicalForm)"
        case .string(let s), .untypedAtomic(let s), .anyURI(let s):
            return "s:\(s)"
        case .boolean(let b):
            return "b:\(b)"
        case .qName(let name):
            // A QName's identity is (namespace, local name) — the
            // PREFIX carries none, and `lexicalForm` includes it. So
            // function-name(abs#1) and xs:QName("fn:abs") are the same
            // value (AtomicValue agreed they were equal) and yet
            // landed in different buckets. Fifth `default:` arm found
            // in the port to quietly absorb a case needing its own answer.
            return "q:\(name.namespaceURI)#\(name.localName)"
        // op:same-key (F&O 3.1 §17.1.1) for the date/time types: two
        // values with timezones are one key when they are one instant
        // (xs:time('17:00:00Z') and xs:time('12:00:00-05:00'): QT3
        // same-key-027, MapConstructor-042), two without when their
        // fields agree, and one of each never; each type is its own.
        case .dateTime(let v):
            return v.timezone == nil ? "dt~\(value.lexicalForm)"
                : "dt:\((try? v.timelineSeconds(implicitTimezone: 0)).map { "\($0)" } ?? value.lexicalForm)"
        case .date(let v):
            return v.timezone == nil ? "da~\(value.lexicalForm)"
                : "da:\((try? v.timelineSeconds(implicitTimezone: 0)).map { "\($0)" } ?? value.lexicalForm)"
        case .time(let v):
            return v.timezone == nil ? "ti~\(value.lexicalForm)"
                : "ti:\((try? v.timelineSeconds(implicitTimezone: 0)).map { "\($0)" } ?? value.lexicalForm)"
        case .gregorian(let g) where g.timezone != nil:
            let instant = try? XSDDateTime(year: g.year ?? 1972, month: g.month ?? (g.kind == .gDay ? 12 : 1),
                                           day: g.day ?? 1, timezone: g.timezone)
                .timelineSeconds(implicitTimezone: 0)
            return "g\(g.kind):\(instant.map { "\($0)" } ?? value.lexicalForm)"
        case .duration(let d):
            // op:duration-equal, across the subtypes: P1Y and P12M are one key.
            return "du:\(d.months):\(d.seconds)"
        default:
            return "x:\(value.lexicalForm)"
        }
    }

    public static func == (a: MapKey, b: MapKey) -> Bool {
        switch (a.value, b.value) {
        case (.number(let x), .number(let y)):
            return XSDNumber.sameKey(x, y)
        default:
            return a.token == b.token
        }
    }

    public func hash(into hasher: inout Hasher) {
        // Numbers must hash by VALUE, not by representation, or 1 and
        // 1.0 land in different buckets while comparing equal — which
        // corrupts the map silently.
        //
        // By the DOUBLE: `XSDNumber.compare` compares any pair with a
        // float or double as doubles, and two equal exact numbers have
        // one double, so equal keys share it. It went through Decimal
        // until 2026-10-26, which cannot hold INF and trapped the process
        // on `map{xs:double('INF'): 1}` (QT3 same-key-005, plan-0014).
        if case .number(let n) = value, !n.isNaN {
            hasher.combine("n")
            hasher.combine(n.asDoublePublic)
        } else {
            hasher.combine(token)
        }
    }
}

// MARK: - Map

public struct XDMMap {
    private var storage: [MapKey: XDMSequence]
    /// The keys in INSERTION order (plan-0019 S4). The order of map:keys
    /// is implementation-dependent, but it should not differ between two
    /// maps built the same way — and the dictionary's hash order did:
    /// json-doc of one file, parsed twice, listed its keys in two orders,
    /// and the closure differential read the two evaluations as
    /// disagreeing (QT3 UseCaseJSON-007).
    private var order: [MapKey]
    /// Is this map a RECORD (spec:xpath-40#id-record-test “Record Types”, plan-0051): "[Definition: A
    /// record is a map whose structure and behavior is constrained by a
    /// record type.]" Only a record matches a record type; a map becomes one
    /// by coercion to a record type. Copies keep it.
    public var isRecord = false
    /// The built-in labeled record type this map is an instance of (XPath
    /// 4.0 spec:xpath-40#id-labeled-record-types “Labeled Record Types”, plan-0130), by its local name in the fn namespace
    /// (`random-number-generator-record'), or nil: "An item matches a
    /// labeled record type T only if it is a record that is explicitly
    /// labeled as being an instance of T". Set by the function that returns
    /// it and by coercion; a map made from one by map:put or map:remove has
    /// none, as the CL engine answers.
    public var label: String?

    /// This map labeled LABEL (plan-0130).
    public func labeled(_ label: String) -> XDMMap {
        var copy = self
        copy.label = label
        return copy
    }

    public init() { storage = [:]; order = [] }

    public init(_ entries: [(AtomicValue, XDMSequence)]) {
        storage = [:]
        order = []
        for (key, value) in entries {
            let k = MapKey(key)
            if storage.updateValue(value, forKey: k) == nil { order.append(k) }
        }
    }

    public var count: Int { storage.count }
    public var keys: [AtomicValue] { order.map(\.value) }
    public var entries: [(MapKey, XDMSequence)] { order.map { ($0, storage[$0]!) } }

    public func get(_ key: AtomicValue) -> XDMSequence? { storage[MapKey(key)] }
    public func contains(_ key: AtomicValue) -> Bool { storage[MapKey(key)] != nil }

    public func put(_ key: AtomicValue, _ value: XDMSequence) -> XDMMap {
        var copy = self
        copy.set(MapKey(key), value, replacingKey: true)
        copy.label = nil
        return copy
    }

    /// VALUE under K; a new key goes last. REPLACINGKEY: an existing
    /// same key is replaced by K (map:put and use-last take the later
    /// key's type, `"abc"` replacing `xs:untypedAtomic("abc")`).
    private mutating func set(_ k: MapKey, _ value: XDMSequence, replacingKey: Bool) {
        if storage[k] != nil {
            if replacingKey, let at = order.firstIndex(of: k) {
                storage.removeValue(forKey: k)
                order[at] = k
            }
            storage[k] = value
        } else {
            storage[k] = value
            order.append(k)
        }
    }

    public func removing(_ key: AtomicValue) -> XDMMap {
        var copy = self
        copy.label = nil
        let k = MapKey(key)
        if copy.storage.removeValue(forKey: k) != nil, let at = copy.order.firstIndex(of: k) {
            copy.order.remove(at: at)
        }
        return copy
    }

    public enum DuplicatePolicy: String {
        case useFirst = "use-first"
        case useLast = "use-last"
        case reject
        case combine
    }

    public static func merge(_ maps: [XDMMap],
                             policy: DuplicatePolicy) throws -> XDMMap {
        var result = XDMMap()
        for map in maps {
            for (key, value) in map.entries {
                if let existing = result.storage[key] {
                    switch policy {
                    case .useFirst: continue
                    case .useLast:  result.set(key, value, replacingKey: true)
                    case .combine:  result.set(key, existing + value, replacingKey: false)
                    case .reject:
                        throw XDMError(.FOJS0003,
                                       "duplicate key in map:merge with duplicates=reject")
                    }
                } else {
                    result.set(key, value, replacingKey: false)
                }
            }
        }
        return result
    }
}

// MARK: - Array

public struct XDMArray {
    /// Members are SEQUENCES. `[(1,2), 3]` has two members, and the
    /// first has two items.
    public private(set) var members: [XDMSequence]

    public init(_ members: [XDMSequence] = []) { self.members = members }

    public var count: Int { members.count }

    /// 1-based, per the spec, and out of range is an ERROR rather
    /// than empty — arrays are stricter than sequences here.
    public func get(_ position: Int) throws -> XDMSequence {
        guard position >= 1, position <= members.count else {
            throw XDMError(.FOAY0001,
                           "array index \(position) is out of bounds (size \(members.count))")
        }
        return members[position - 1]
    }

    public func put(_ position: Int, _ value: XDMSequence) throws -> XDMArray {
        guard position >= 1, position <= members.count else {
            throw XDMError(.FOAY0001, "array index \(position) is out of bounds")
        }
        var copy = members
        copy[position - 1] = value
        return XDMArray(copy)
    }

    public func appending(_ value: XDMSequence) -> XDMArray {
        XDMArray(members + [value])
    }

    public func removing(_ positions: [Int]) throws -> XDMArray {
        for position in positions where position < 1 || position > members.count {
            throw XDMError(.FOAY0001, "array index \(position) is out of bounds")
        }
        let drop = Set(positions)
        return XDMArray(members.enumerated()
            .filter { !drop.contains($0.offset + 1) }
            .map(\.element))
    }

    public func inserting(_ value: XDMSequence, before position: Int) throws -> XDMArray {
        guard position >= 1, position <= members.count + 1 else {
            throw XDMError(.FOAY0001, "array index \(position) is out of bounds")
        }
        var copy = members
        copy.insert(value, at: position - 1)
        return XDMArray(copy)
    }

    public func subarray(from start: Int, length: Int) throws -> XDMArray {
        // Two DIFFERENT errors, and the order matters: a negative
        // length is FOAY0002 even when the start is also out of range,
        // because the length is rejected before the range is computed.
        guard length >= 0 else {
            throw XDMError(.FOAY0002, "array:subarray length \(length) is negative")
        }
        // the length against the members left, never start + length, which
        // a length near Int.max overflows (cl plan-0333)
        guard start >= 1, start <= members.count + 1, length <= members.count + 1 - start else {
            throw XDMError(.FOAY0001, "subarray range is out of bounds")
        }
        return XDMArray(Array(members[(start - 1)..<(start - 1 + length)]))
    }

    /// Recursively flatten: array members that are themselves arrays
    /// are flattened too, which is what distinguishes fn:array:flatten
    /// from simply concatenating the members.
    public func flattened() -> XDMSequence {
        var out: XDMSequence = []
        for member in members {
            for item in member {
                if case .array(let inner) = item {
                    out.append(contentsOf: inner.flattened())
                } else {
                    out.append(item)
                }
            }
        }
        return out
    }
}
