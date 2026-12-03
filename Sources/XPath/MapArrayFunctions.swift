import Foundation
import XDM

/// The `map:` and `array:` function libraries (F&O 3.1 §17.1, F&O 3.1 §17.3).
///
/// Kept in their own namespaces rather than folded into `fn:`, because
/// that is where the spec puts them and because the exporter has to
/// route by prefix anyway — collapsing them would make `map:size` and
/// a hypothetical `fn:size` indistinguishable.
public enum MapArrayLibrary {

    public static let mapNamespace = "http://www.w3.org/2005/xpath-functions/map"
    public static let arrayNamespace = "http://www.w3.org/2005/xpath-functions/array"

    public static func call(namespaceURI: String,
                            localName: String,
                            arguments: [XDMSequence],
                            _ env: XPathEnvironment) throws -> XDMSequence {
        switch namespaceURI {
        case mapNamespace:   return try callMap(localName, arguments, env)
        case arrayNamespace: return try callArray(localName, arguments, env)
        default:
            throw XDMError(.XPST0017, "not a map or array function")
        }
    }

    // MARK: - Argument helpers

    private static func requireMap(_ argument: XDMSequence, _ name: String) throws -> XDMMap {
        guard argument.count == 1, case .map(let map) = argument[0] else {
            throw XDMError(.XPTY0004, "map:\(name) requires a map")
        }
        return map
    }

    private static func requireArray(_ argument: XDMSequence, _ name: String) throws -> XDMArray {
        guard argument.count == 1, case .array(let array) = argument[0] else {
            throw XDMError(.XPTY0004, "array:\(name) requires an array")
        }
        return array
    }

    private static func requireKey(_ argument: XDMSequence, _ name: String) throws -> AtomicValue {
        guard let key = try argument.singletonAtomic() else {
            throw XDMError(.XPTY0004, "map:\(name) requires a key")
        }
        return key
    }

    private static func requireInteger(_ argument: XDMSequence,
                                       _ name: String) throws -> Int {
        guard let atom = try argument.singletonAtomic(),
              case .number(let n) = atom.primitive,
              case .integer(let i) = n else {
            throw XDMError(.XPTY0004, "\(name) requires an xs:integer")
        }
        // An array position beyond a machine word is necessarily out
        // of bounds — the array cannot have that many members — so it
        // is FOAY0001 rather than a conversion failure.
        guard let position = i.intValue else {
            throw XDMError(.FOAY0001, "\(name): position \(i) is out of range")
        }
        return position
    }

    // MARK: - map:

    private static func callMap(_ name: String,
                                _ args: [XDMSequence],
                                _ env: XPathEnvironment) throws -> XDMSequence {
        switch (name, args.count) {
        case ("size", 1):
            return [.atomic(.number(.integer(BigInt(try requireMap(args[0], name).count))))]

        case ("get", 2):
            let map = try requireMap(args[0], name)
            // Absent key gives the EMPTY SEQUENCE, not an error —
            // unlike array:get, where out of range raises. The two
            // look symmetrical and are not.
            return map.get(try requireKey(args[1], name)) ?? []

        case ("contains", 2):
            let map = try requireMap(args[0], name)
            return [.atomic(.boolean(map.contains(try requireKey(args[1], name))))]

        case ("keys", 1):
            return try requireMap(args[0], name).keys.map { Item.atomic($0) }

        case ("put", 3):
            let map = try requireMap(args[0], name)
            return [.map(map.put(try requireKey(args[1], name), args[2]))]

        case ("remove", 2):
            var map = try requireMap(args[0], name)
            // The key argument is a SEQUENCE of keys, and removing an
            // absent key is not an error.
            for key in try args[1].atomized() { map = map.removing(key) }
            return [.map(map)]

        case ("entry", 2):
            return [.map(XDMMap([(try requireKey(args[0], name), args[1])]))]

        // The higher-order pair (F&O 3.1 §17.1.11, §17.1.10), missing
        // until plan-0019 S3.
        case ("for-each", 2):
            let map = try requireMap(args[0], name)
            let action = try FunctionLibrary.requireFunction(args[1], "map:for-each")
            var out: XDMSequence = []
            for key in map.keys {
                out += try action.invoke([[.atomic(key)], map.get(key) ?? []])
            }
            return out

        case ("find", 2):
            // Every value under KEY in any map reachable through maps and
            // arrays in the input, depth first, in order.
            let key = try requireKey(args[1], name)
            var found: [XDMSequence] = []
            func search(_ items: XDMSequence) {
                for item in items {
                    switch item {
                    case .map(let map):
                        if let value = map.get(key) { found.append(value) }
                        for k in map.keys { search(map.get(k) ?? []) }
                    case .array(let array):
                        for member in array.members { search(member) }
                    default:
                        break
                    }
                }
            }
            search(args[0])
            return [.array(XDMArray(found))]

        case ("merge", 1), ("merge", 2):
            var maps: [XDMMap] = []
            for item in args[0] {
                guard case .map(let map) = item else {
                    throw XDMError(.XPTY0004, "map:merge takes a sequence of maps")
                }
                maps.append(map)
            }
            var policy = XDMMap.DuplicatePolicy.useFirst
            if args.count > 1 {
                let options = try requireMap(args[1], name)
                if let requested = options.get(.string("duplicates")),
                   let text = try requested.singletonAtomic()?.lexicalForm {
                    // "use-any": "an implementation-dependent choice" among
                    // the entries (F&O 3.1 §17.1.1) — this one takes the
                    // first (map-merge-006d; plan-0026 S4).
                    guard let parsed = XDMMap.DuplicatePolicy(rawValue: text == "use-any" ? "use-first" : text) else {
                        throw XDMError(.FOJS0005, "unknown duplicates option: \(text)")
                    }
                    policy = parsed
                }
            }
            return [.map(try XDMMap.merge(maps, policy: policy))]

        default:
            throw XDMError(.XPST0017,
                           "no function map:\(name) with \(args.count) argument(s)")
        }
    }

    // MARK: - array:

    private static func callArray(_ name: String,
                                  _ args: [XDMSequence],
                                  _ env: XPathEnvironment) throws -> XDMSequence {
        switch (name, args.count) {
        case ("size", 1):
            return [.atomic(.number(.integer(BigInt(try requireArray(args[0], name).count))))]

        case ("sort", 1), ("sort", 2), ("sort", 3):
            // F&O 3.1 §17.3.17: the members are the units, the key function
            // takes a whole member (function(item()*)); the same
            // deep-less-than as fn:sort, over the same door.
            let array = try requireArray(args[0], name)
            let collation = args.count > 1
                ? try FunctionLibrary.collation(args, at: 1, env) : env.defaultCollation
            let key = args.count > 2
                ? try FunctionLibrary.requireFunction(args[2], "array:sort") : nil
            return [.array(XDMArray(try FunctionLibrary.sortUnits(
                array.members, collation: collation, key: key,
                implicitTimezone: env.implicitTimezone, who: "array:sort")))]

        case ("get", 2):
            let array = try requireArray(args[0], name)
            return try array.get(try requireInteger(args[1], "array:get"))

        case ("put", 3):
            let array = try requireArray(args[0], name)
            return [.array(try array.put(try requireInteger(args[1], "array:put"), args[2]))]

        case ("append", 2):
            return [.array(try requireArray(args[0], name).appending(args[1]))]

        case ("head", 1):
            return try requireArray(args[0], name).get(1)

        case ("tail", 1):
            let array = try requireArray(args[0], name)
            guard array.count >= 1 else {
                throw XDMError(.FOAY0001, "array:tail of an empty array")
            }
            return [.array(try array.subarray(from: 2, length: array.count - 1))]

        case ("reverse", 1):
            return [.array(XDMArray(try requireArray(args[0], name).members.reversed()))]

        case ("subarray", 2), ("subarray", 3):
            let array = try requireArray(args[0], name)
            let start = try requireInteger(args[1], "array:subarray")
            // F&O 3.1 §17.3.5: a start past the end is FOAY0001, whatever
            // length the two-argument form would compute (QT3 d1e76078)
            if start < 1 || start > array.count + 1 {
                throw XDMError(.FOAY0001, "array:subarray start \(start) is out of bounds")
            }
            // spec:fn-40#func-array-subarray “array:subarray”, `$length as xs:integer? := ()': an empty
            // length is to the end (under 4.0 the conversion passes it,
            // plan-0133; under 3.1 its xs:integer refuses it)
            let length = args.count > 2 && !args[2].isEmpty
                ? try requireInteger(args[2], "array:subarray")
                : array.count - start + 1
            return [.array(try array.subarray(from: start, length: length))]

        case ("remove", 2):
            let array = try requireArray(args[0], name)
            let positions = try args[1].atomized().map { atom -> Int in
                guard case .number(.integer(let i)) = atom.primitive else {
                    throw XDMError(.XPTY0004, "array:remove takes integer positions")
                }
                guard let position = i.intValue else {
                    throw XDMError(.FOAY0001, "array:remove: position \(i) is out of range")
                }
                return position
            }
            return [.array(try array.removing(positions))]

        case ("insert-before", 3):
            let array = try requireArray(args[0], name)
            return [.array(try array.inserting(
                args[2], before: try requireInteger(args[1], "array:insert-before")))]

        case ("flatten", 1):
            // Flattens NESTED arrays too, which is what distinguishes
            // it from concatenating the members.
            var out: XDMSequence = []
            for item in args[0] {
                if case .array(let array) = item {
                    out.append(contentsOf: array.flattened())
                } else {
                    out.append(item)
                }
            }
            return out

        // The higher-order five (F&O 3.1 §17.3.14–17.3.18), missing
        // until plan-0019 S3; each is its fn: counterpart over MEMBERS.
        case ("for-each", 2):
            let array = try requireArray(args[0], name)
            let action = try FunctionLibrary.requireFunction(args[1], "array:for-each")
            return [.array(XDMArray(try array.members.map { try action.invoke([$0]) }))]

        case ("filter", 2):
            let array = try requireArray(args[0], name)
            let predicate = try FunctionLibrary.requireFunction(args[1], "array:filter")
            return [.array(XDMArray(try array.members.filter { member in
                // An xs:boolean, not an effective boolean value (F&O 3.1 §17.3.13).
                let verdict = try predicate.invoke([member])
                guard let keep = try FunctionLibrary.booleanVerdict(verdict) else {
                    throw XDMError(.XPTY0004, "array:filter's predicate must return xs:boolean")
                }
                return keep
            }))]

        case ("fold-left", 3):
            let array = try requireArray(args[0], name)
            let combine = try FunctionLibrary.requireFunction(args[2], "array:fold-left")
            var accumulator = args[1]
            for member in array.members { accumulator = try combine.invoke([accumulator, member]) }
            return accumulator

        case ("fold-right", 3):
            let array = try requireArray(args[0], name)
            let combine = try FunctionLibrary.requireFunction(args[2], "array:fold-right")
            var accumulator = args[1]
            for member in array.members.reversed() { accumulator = try combine.invoke([member, accumulator]) }
            return accumulator

        case ("for-each-pair", 3):
            let first = try requireArray(args[0], name)
            let second = try requireArray(args[1], name)
            let combine = try FunctionLibrary.requireFunction(args[2], "array:for-each-pair")
            return [.array(XDMArray(try zip(first.members, second.members).map {
                try combine.invoke([$0, $1])
            }))]

        case ("join", 1):
            var members: [XDMSequence] = []
            for item in args[0] {
                guard case .array(let array) = item else {
                    throw XDMError(.XPTY0004, "array:join takes a sequence of arrays")
                }
                members.append(contentsOf: array.members)
            }
            return [.array(XDMArray(members))]

        default:
            throw XDMError(.XPST0017,
                           "no function array:\(name) with \(args.count) argument(s)")
        }
    }
}
