import Foundation
import XDM

/// fn:random-number-generator (F&O 3.1 §4.9.1). Declared and not
/// implemented until plan-0019 S3 (47 QT3 cases).
///
/// DETERMINISTIC, as the function is: the same seed gives the same map,
/// and so the same numbers and permutations, within an execution and
/// across them. A seed is reduced to 64 bits by FNV-1a over its type and
/// string value; with none, the execution's current dateTime is the seed,
/// which is "the same within an execution scope" (the spec's words) and
/// differs between executions. The generator is SplitMix64.
extension FunctionLibrary {

    static let randomFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "random-number-generator", minArity: 0, maxArity: 1) { args, env in
            let seedText: String
            if let seed = try args.first?.singletonAtomic() {
                seedText = seed.xsdTypeName + ":" + Item.atomic(seed).stringValue
            } else {
                seedText = "dateTime:" + env.currentDateTime.lexicalForm
            }
            // the 4.0 record has take (plan-0122 S3), the 3.1 map does not
            let space = env.functions.extends(.builtins40) ? env.functions : nil
            return [.map(RandomGenerator.map(state: RandomGenerator.fnv1a(seedText), take: space))]
        },
    ]
}

enum RandomGenerator {
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return hash
    }

    /// SplitMix64: the next state and its output.
    static func step(_ state: UInt64) -> (state: UInt64, output: UInt64) {
        let next = state &+ 0x9e37_79b9_7f4a_7c15
        var z = next
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return (next, z ^ (z >> 31))
    }

    /// 53 random bits of a SplitMix64 output as a double in [0, 1).
    static func number(_ output: UInt64) -> Double { Double(output >> 11) * 0x1.0p-53 }

    /// The map { number, next, permute } for STATE, and under 4.0, when
    /// TAKE is the 4.0 space, take (spec:fn-40#random-number-generator-record “Record fn:random-number-generator-record”, plan-0122 S3, plan-0117
    /// Q1): "A function with arity 1 (one), which takes a non-negative
    /// integer $count as its argument, and returns a sequence of $count
    /// random numbers. The first number is the value of the number entry, and
    /// every further number is the number entry of the random number
    /// generator obtained by calling the next function of the generator that
    /// delivered the previous number" — the CL engine's %RNG-TAKE, its
    /// $count converted to xs:nonNegativeInteger first (recordFieldArguments).
    static func map(state: UInt64, take space: FunctionSpace? = nil) -> XDMMap {
        let (after, output) = step(state)
        let number = number(output)
        let next = XDMFunction(name: nil, arity: 0) { _ in [.map(map(state: after, take: space))] }
        let permute = XDMFunction(name: nil, arity: 1) { arguments in
            var items = arguments[0]
            var s = after ^ 0x5851_f42d_4c95_7f2d
            // Fisher–Yates, from the end.
            var i = items.count - 1
            while i > 0 {
                let r = step(s); s = r.state
                let j = Int(r.output % UInt64(i + 1))
                items.swapAt(i, j)
                i -= 1
            }
            return items
        }
        var entries: [(AtomicValue, XDMSequence)] = [
            (.string("number"), [.atomic(.number(.double(number)))]),
            (.string("next"), [.function(next)]),
            (.string("permute"), [.function(permute)]),
        ]
        if let space {
            let take = XDMFunction(name: nil, arity: 1) { arguments in
                let a = try Functions40.recordFieldArguments("random-number-generator-record", "take", arguments, in: space)
                guard let count = try a[0].singletonAtomic(), case .number(.integer(let n)) = count.primitive,
                      let n = n.intValue, n >= 0 else {
                    throw XDMError(.XPTY0004, "random-number-generator-record?take takes one xs:nonNegativeInteger")
                }
                var s = state
                var numbers: XDMSequence = []
                numbers.reserveCapacity(n)
                for _ in 0..<n {
                    let r = step(s); s = r.state
                    numbers.append(.atomic(.number(.double(Self.number(r.output)))))
                }
                return numbers
            }
            entries.append((.string("take"), [.function(take)]))
        }
        // under 4.0 a fn:random-number-generator-record (plan-0130), a 3.1
        // map as before
        return space == nil ? XDMMap(entries) : XDMMap(entries).labeled("random-number-generator-record")
    }
}
