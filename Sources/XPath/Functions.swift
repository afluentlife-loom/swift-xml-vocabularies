import Foundation
import XDM

/// The F&O functions this implementation carries.
///
/// Grouped by the section of F&O they come from. Each entry declares
/// its arity; the ARGUMENT handling is not here — it is the row's
/// declared signature, applied by `FunctionLibrary.call` before any of
/// these bodies run (the generated conventions table until plan-0133).
/// That is why, for instance, `count` below can simply count: its
/// `item()*` parameter is not atomized.
extension FunctionLibrary {

    static let allFunctions: [FunctionEntry] = accessors + sequences + strings + normalizationFunctions
        + numerics + booleans + context + cardinality + temporal + regexFunctions
        + nodeAndQNameFunctions + sequenceAndURIFunctions + jsonFunctions + ietfDateFunctions
        + serializeFunctions + randomFunctions + analyzeStringFunctions
        + environmentFunctions + collectionFunctions
        + collationKeyFunctions + transformFunctions + loadXQueryModuleFunctions

    // MARK: - F&O 3.1 §2 Accessors (node-shaped: conventions say :node)

    private static let accessors: [FunctionEntry] = [
        // fn:data IS the atomizer, so it must receive items — the
        // conventions table now says so. It was missing entirely,
        // which the function-item tests found by asking for FOTY0013
        // and getting XPST0017.
        FunctionEntry(localName: "data", minArity: 0, maxArity: 1) { args, env in
            let source: XDMSequence
            if let given = args.first {
                source = given
            } else {
                guard let item = env.contextItem else {
                    throw XDMError(.XPDY0002, "fn:data() with no context item")
                }
                source = [item]
            }
            return try source.atomized().map { Item.atomic($0) }
        },
        FunctionEntry(localName: "string", minArity: 0, maxArity: 1) { args, env in
            // stringValueOrThrow, not stringValue: a map, an array or a
            // function has NO string value, and F&O 3.1 §2.3 says asking for
            // one is FOTY0014. The convenience accessor answers a
            // placeholder instead, which would make fn:string the one
            // place those types quietly acquire a value.
            if let argument = args.first {
                guard let item = argument.first else { return [.atomic(.string(""))] }
                guard argument.count == 1 else {
                    throw XDMError(.XPTY0004, "fn:string takes at most one item")
                }
                return [.atomic(.string(try item.stringValueOrThrow))]
            }
            guard let item = env.contextItem else {
                throw XDMError(.XPDY0002, "fn:string has no context item")
            }
            return [.atomic(.string(try item.stringValueOrThrow))]
        },
        // An EXPLICIT empty argument is the empty string (or, for root,
        // the empty sequence) — F&O 3.1 §2.1 — not "use the context item",
        // which is what the zero-argument form means (plan-0019 S4:
        // name(()) raised XPDY0002 with no focus).
        FunctionEntry(localName: "local-name", minArity: 0, maxArity: 1) { args, env in
            if args.count == 1, args[0].isEmpty { return [.atomic(.string(""))] }
            let node = try requireNode(args.first ?? [], env, "local-name")
            return [.atomic(.string(node.nodeName?.localName ?? ""))]
        },
        FunctionEntry(localName: "namespace-uri", minArity: 0, maxArity: 1) { args, env in
            if args.count == 1, args[0].isEmpty { return [.atomic(.anyURI(""))] }
            let node = try requireNode(args.first ?? [], env, "namespace-uri")
            return [.atomic(.anyURI(node.nodeName?.namespaceURI ?? ""))]
        },
        FunctionEntry(localName: "name", minArity: 0, maxArity: 1) { args, env in
            if args.count == 1, args[0].isEmpty { return [.atomic(.string(""))] }
            let node = try requireNode(args.first ?? [], env, "name")
            return [.atomic(.string(node.nodeName?.lexicalForm ?? ""))]
        },
        FunctionEntry(localName: "root", minArity: 0, maxArity: 1) { args, env in
            if args.count == 1, args[0].isEmpty { return [] }
            // spec:fn-40#func-root “fn:root”: "The function can be applied both to
            // XNodes and to JNodes" (plan-0053)
            if let j = Functions40.jnodeFocus(args, env) { return [.jnode(j.root)] }
            let node = try requireNode(args.first ?? [], env, "root")
            return [.node(node.root)]
        },
        FunctionEntry(localName: "path", minArity: 0, maxArity: 1) { args, env in
            if args.count == 1, args[0].isEmpty { return [] }
            if let j = Functions40.jnodeFocus(args, env) { return [.atomic(.string(try Functions40.jnodePath(j, origin: nil)))] }
            return [.atomic(.string(nodePath(try requireNode(args.first ?? [], env, "path"))))]
        },
    ]

    /// F&O 3.1 §13.6 fn:path: "a path expression that can be used to
    /// select the supplied node relative to the root of its containing
    /// document" — every step an EQName with its position among the
    /// siblings that step would also select, so the answer is the same
    /// whatever prefixes the document used. A root that is not a document
    /// node starts the path with `Q{…xpath-functions}root()`.
    static func nodePath(_ node: any XDMNode) -> String {
        func position(_ node: any XDMNode, among siblings: [any XDMNode],
                      _ same: (any XDMNode) -> Bool) -> Int {
            var n = 0
            for sibling in siblings where same(sibling) {
                n += 1
                if sibling.isSameNode(as: node) { break }
            }
            return n
        }
        func eqName(_ name: QName?) -> String {
            "Q{\(name?.namespaceURI ?? "")}\(name?.localName ?? "")"
        }
        func step(_ node: any XDMNode, _ parent: any XDMNode) -> String {
            let siblings = parent.children
            switch node.nodeKind {
            case .element:
                let name = node.nodeName
                let n = position(node, among: siblings) {
                    $0.nodeKind == .element && $0.nodeName?.namespaceURI == name?.namespaceURI
                        && $0.nodeName?.localName == name?.localName
                }
                return "\(eqName(name))[\(n)]"
            case .attribute:
                let name = node.nodeName
                return (name?.namespaceURI ?? "").isEmpty
                    ? "@\(name?.localName ?? "")" : "@\(eqName(name))"
            case .text:
                return "text()[\(position(node, among: siblings) { $0.nodeKind == .text })]"
            case .comment:
                return "comment()[\(position(node, among: siblings) { $0.nodeKind == .comment })]"
            case .processingInstruction:
                let target = node.nodeName?.localName ?? ""
                let n = position(node, among: siblings) {
                    $0.nodeKind == .processingInstruction && $0.nodeName?.localName == target
                }
                return "processing-instruction(\(target))[\(n)]"
            case .namespace:
                let prefix = node.nodeName?.localName ?? ""
                return prefix.isEmpty
                    ? "namespace::*[Q{\(fnNamespace)}local-name()=\"\"]"
                    : "namespace::\(prefix)"
            case .document:
                return ""
            }
        }
        var steps: [String] = []
        var current = node
        while let parent = current.parent {
            steps.append(step(current, parent))
            current = parent
        }
        let path = steps.reversed().joined(separator: "/")
        if current.nodeKind == .document { return "/" + path }
        let root = "Q{\(fnNamespace)}root()"
        return path.isEmpty ? root : root + "/" + path
    }

    // MARK: - F&O 3.1 §14 Sequences (conventions say :item* — identity survives)

    private static let sequences: [FunctionEntry] = [
        FunctionEntry(localName: "count", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.number(.integer(BigInt(args[0].count))))]
        },
        FunctionEntry(localName: "empty", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.boolean(args[0].isEmpty))]
        },
        FunctionEntry(localName: "exists", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.boolean(!args[0].isEmpty))]
        },
        FunctionEntry(localName: "head", minArity: 1, maxArity: 1) { args, _ in
            args[0].first.map { [$0] } ?? []
        },
        FunctionEntry(localName: "tail", minArity: 1, maxArity: 1) { args, _ in
            Array(args[0].dropFirst())
        },
        FunctionEntry(localName: "reverse", minArity: 1, maxArity: 1) { args, _ in
            args[0].reversed()
        },
        FunctionEntry(localName: "remove", minArity: 2, maxArity: 2) { args, _ in
            // F&O 3.1 §14.1.6: an out-of-range position removes NOTHING and
            // is not an error — the same clamp-rather-than-fail
            // posture as subsequence.
            // spec:fn-40#func-remove “fn:remove” declares `$positions as xs:integer*': "all the
            // items of $input except those at specified positions" — under
            // 4.0 the conversion passes several (plan-0133), under 3.1 its
            // xs:integer at most one.
            var targets = Set<Int>()
            for atom in try args[1].atomized() {
                // Compared in double space, like subsequence, so NaN and
                // the infinities cannot trap on the Int conversion.
                let target = roundHalfToEven(try atom.asNumberForArithmetic())
                if target.isFinite, target >= 1, target <= Double(args[0].count) { targets.insert(Int(target)) }
            }
            guard !targets.isEmpty else { return args[0] }
            return args[0].enumerated().filter { !targets.contains($0.offset + 1) }.map(\.element)
        },
        FunctionEntry(localName: "subsequence", minArity: 2, maxArity: 3) { args, _ in
            // F&O 3.1 §14.1.8: positions are xs:double and rounded, and the
            // range is clamped rather than an error — out-of-bounds
            // yields fewer items, never a failure.
            // fn:round, as F&O 3.1 §14.1.8 defines it — half toward +INF, so a
            // length of 2.5 is 3 (cbcl-subsequence-026; plan-0026 S4).
            func round(_ x: XSDNumber) -> Double { (x.asDoublePublic + 0.5).rounded(.down) }
            guard let startNumber = try optionalNumber(args[1]) else { return [] }
            // spec:fn-40#func-subsequence “fn:subsequence” types the positions xs:numeric, and fn:round of
            // an xs:integer is itself: integer bounds are exact, where in
            // doubles -9223372036854775805 + 9223372036854775807 is 0, not 2
            // (qt4 subsequence-40-011, -014; cl plan-0333)
            if case .integer(let first) = startNumber {
                var end: BigInt?
                if args.count > 2 {
                    guard let lengthNumber = try optionalNumber(args[2]) else { return [] }
                    if case .integer(let length) = lengthNumber { end = first + length }
                }
                if end != nil || args.count < 3 {
                    let lo = first < BigInt(1) ? 1 : (first.intValue ?? Int.max)
                    let hi = end.map { $0 < BigInt(1) ? 1 : ($0.intValue ?? Int.max) } ?? Int.max
                    guard lo < hi, lo <= args[0].count else { return [] }
                    return Array(args[0][(lo - 1)..<min(hi - 1, args[0].count)])
                }
            }
            let start = round(startNumber)
            // ABSENT and INFINITE are different lengths, and this is
            // the rare place where the difference is observable.
            //
            // With no length the sequence runs to its end. With an
            // explicit INF length and a -INF start, `start + length` is
            // NaN, every comparison against it is false, and the result
            // is EMPTY — which is exactly what the corpus asserts.
            // Collapsing the two (defaulting the absent length to INF)
            // gets one of the pair wrong whichever way it is written.
            var length: Double?
            if args.count > 2 {
                guard let lengthNumber = try optionalNumber(args[2]) else { return [] }
                length = round(lengthNumber)
            }
            // Selection is defined by a comparison on positions, and it
            // is done here in DOUBLE space rather than by converting to
            // Int. The corpus passes NaN and the infinities as
            // positions, and `Int(someDouble)` traps on both — a crash
            // found by QT3 within a minute of first contact. Comparing
            // directly is also just the spec's own wording: keep item p
            // where start <= p < start + length.
            let upperBound = length.map { start + $0 } ?? .infinity
            return args[0].enumerated().compactMap { index, item in
                let p = Double(index + 1)
                return (p >= start && p < upperBound) ? item : nil
            }
        },
    ]

    // MARK: - F&O 3.1 §5 Strings

    private static let strings: [FunctionEntry] = [
        FunctionEntry(localName: "concat", minArity: 2, maxArity: nil) { args, _ in
            // F&O 3.1 §5.4.1: every argument is xs:anyAtomicType? — AT MOST
            // one item. Joining a multi-item argument silently is the
            // difference between "abc" and a required type error, and
            // the corpus checks exactly that (K2-ConcatFunc-1..3).
            for (index, argument) in args.enumerated() where argument.count > 1 {
                throw XDMError(.XPTY0004,
                               "fn:concat argument \(index + 1) has \(argument.count) items; "
                               + "each argument must be a single atomic value")
            }
            return [.atomic(.string(args.map { stringOrEmpty($0) }.joined()))]
        },
        FunctionEntry(localName: "string-join", minArity: 1, maxArity: 2) { args, _ in
            // The separator defaults to "" in 3.1's one-argument form.
            let separator = args.count > 1 ? stringOrEmpty(args[1]) : ""
            return [.atomic(.string(args[0].map(\.stringValue).joined(separator: separator)))]
        },
        FunctionEntry(localName: "string-length", minArity: 0, maxArity: 1) { args, env in
            let text = try args.first.map { stringOrEmpty($0) } ?? contextString(env, "fn:string-length")
            // Characters in XPath's sense are code points: a Swift
            // Character is a grapheme, and "\r\n" is ONE of those
            // (fn-unparsed-text-049..052 read 399 for 400; plan-0026 S4).
            return [.atomic(.number(.integer(BigInt(text.unicodeScalars.count))))]
        },
        FunctionEntry(localName: "normalize-space", minArity: 0, maxArity: 1) { args, env in
            let text = try args.first.map { stringOrEmpty($0) } ?? contextString(env, "fn:normalize-space")
            // XML's whitespace only (#x20 | #x9 | #xD | #xA), by scalar:
            // Character.isWhitespace also takes NBSP, U+0085 and U+2028.
            let collapsed = text.unicodeScalars
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
                .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
            return [.atomic(.string(collapsed))]
        },
        FunctionEntry(localName: "upper-case", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.string(stringOrEmpty(args[0]).uppercased()))]
        },
        FunctionEntry(localName: "lower-case", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.string(stringOrEmpty(args[0]).lowercased()))]
        },
        // Each of these takes an OPTIONAL third argument: a collation
        // URI. Accepting the arity and then reporting FOCH0002 for a
        // collation we do not implement is a different answer from
        // XPST0017 ("no such function") — the function exists, it is
        // the collation that is unavailable, and the corpus can tell
        // the difference.
        // F&O 3.1 §5.3.7: equal codepoint for codepoint; empty if either
        // argument is. By scalars — Swift's String == is canonical
        // equivalence, under which "e\u{301}" equals "é".
        FunctionEntry(localName: "codepoint-equal", minArity: 2, maxArity: 2) { args, _ in
            guard let a = optionalString(args[0]), let b = optionalString(args[1]) else { return [] }
            return [.atomic(.boolean(a.unicodeScalars.elementsEqual(b.unicodeScalars)))]
        },
        FunctionEntry(localName: "compare", minArity: 2, maxArity: 3) { args, env in
            // F&O §7.3.2: -1, 0 or 1 under the collation; empty if
            // either argument is. Not implemented in this port until
            // 2026-09-11 — the default-collation cells were the first
            // to ask for it.
            guard let a = optionalString(args[0]), let b = optionalString(args[1]) else { return [] }
            let result = try collation(args, at: 2, env).compare(a, b)
            return [.atomic(.number(.integer(BigInt(result))))]
        },
        FunctionEntry(localName: "contains", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            return [.atomic(.boolean(collation.contains(stringOrEmpty(args[0]),
                                                        stringOrEmpty(args[1]))))]
        },
        FunctionEntry(localName: "starts-with", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            return [.atomic(.boolean(collation.hasPrefix(stringOrEmpty(args[0]),
                                                         stringOrEmpty(args[1]))))]
        },
        FunctionEntry(localName: "ends-with", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            return [.atomic(.boolean(collation.hasSuffix(stringOrEmpty(args[0]),
                                                         stringOrEmpty(args[1]))))]
        },
        FunctionEntry(localName: "substring-before", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            let split = collation.split(stringOrEmpty(args[0]), around: stringOrEmpty(args[1]))
            return [.atomic(.string(split?.before ?? ""))]
        },
        FunctionEntry(localName: "substring-after", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            let haystack = stringOrEmpty(args[0])
            let needle = stringOrEmpty(args[1])
            if needle.isEmpty { return [.atomic(.string(haystack))] }
            let split = collation.split(haystack, around: needle)
            return [.atomic(.string(split?.after ?? ""))]
        },
        FunctionEntry(localName: "codepoints-to-string", minArity: 1, maxArity: 1) { args, env in
            var text = ""
            for atom in try args[0].atomized() {
                // A Char of the environment's XML version: 1.1 (XML 1.1 §2.2)
                // [#x1-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]; 1.0
                // also refuses the C0 controls but tab, newline and return.
                // The QT3 bridge sets it from a case's xml-version
                // dependency (version-3 export, plan-0026 S2).
                guard case .number(.integer(let code)) = atom.primitive,
                      let codepoint = code.intValue,
                      (0x1...0xD7FF).contains(codepoint) || (0xE000...0xFFFD).contains(codepoint)
                        || (0x10000...0x10FFFF).contains(codepoint),
                      env.xmlVersion != "1.0" || codepoint >= 0x20
                        || codepoint == 0x9 || codepoint == 0xA || codepoint == 0xD,
                      let scalar = Unicode.Scalar(UInt32(codepoint)) else {
                    throw XDMError(.FOCH0001, "not a valid XML codepoint: \(atom.lexicalForm)")
                }
                text.append(Character(scalar))
            }
            return [.atomic(.string(text))]
        },
        FunctionEntry(localName: "string-to-codepoints", minArity: 1, maxArity: 1) { args, _ in
            stringOrEmpty(args[0]).unicodeScalars.map {
                Item.atomic(.number(.integer(BigInt(Int($0.value)))))
            }
        },
        FunctionEntry(localName: "translate", minArity: 3, maxArity: 3) { args, _ in
            // F&O 3.1 §5.4.6. Two rules that are easy to get backwards: a
            // character with no counterpart in TO is REMOVED, and where
            // FROM repeats a character the FIRST occurrence wins.
            let from = Array(stringOrEmpty(args[1]))
            let to = Array(stringOrEmpty(args[2]))
            var mapping: [Character: Character?] = [:]
            for (index, character) in from.enumerated() where mapping[character] == nil {
                mapping[character] = index < to.count ? to[index] : Character?.none
            }
            var out = ""
            for character in stringOrEmpty(args[0]) {
                if let replacement = mapping[character] {
                    if let replacement { out.append(replacement) }
                } else {
                    out.append(character)
                }
            }
            return [.atomic(.string(out))]
        },
        FunctionEntry(localName: "substring", minArity: 2, maxArity: 3) { args, _ in
            // F&O 3.1 §5.4.3, and the classic trap: positions are DOUBLES,
            // rounded half-to-even, and the range is clamped. So
            // substring("hello", 0) is "hello", not an error, and
            // substring("hello", 1.5) starts at character 2.
            let text = Array(stringOrEmpty(args[0]))
            guard let startNumber = try optionalNumber(args[1]) else {
                return [.atomic(.string(""))]
            }
            let start = roundHalfToEven(startNumber)
            var length = Double.infinity
            if args.count > 2 {
                guard let lengthNumber = try optionalNumber(args[2]) else {
                    return [.atomic(.string(""))]
                }
                length = roundHalfToEven(lengthNumber)
            }
            // Same double-space comparison as fn:subsequence, and for
            // the same reason: NaN and infinite positions are ordinary
            // inputs here, and every NaN comparison being false gives
            // the empty string for free.
            let selected = text.enumerated().compactMap { index, character -> Character? in
                let p = Double(index + 1)
                return (p >= start && p < start + length) ? character : nil
            }
            return [.atomic(.string(String(selected)))]
        },
    ]

    // MARK: - F&O 3.1 §4 Numerics

    private static let numerics: [FunctionEntry] = [
        FunctionEntry(localName: "number", minArity: 0, maxArity: 1) { args, env in
            // The 0-arity form reads the CONTEXT ITEM, and an absent
            // context item is XPDY0002 — an error, not an empty
            // string. Defaulting to "" here turned three corpus cases
            // that assert the error into quiet wrong answers.
            let source: XDMSequence
            if let given = args.first {
                source = given
            } else {
                guard let item = env.contextItem else {
                    throw XDMError(.XPDY0002, "fn:number() with no context item")
                }
                source = [item]
            }
            guard let atom = try source.singletonAtomic() else {
                return [.atomic(.number(.double(.nan)))]
            }
            // F&O 3.1 §4.5.1: fn:number CASTS to xs:double and yields NaN when
            // the cast fails. That is a different rule from the one
            // arithmetic uses, and the difference is the point:
            // `asNumberForArithmetic` rejects xs:string, because
            // "42" + 1 is a type error — while fn:number("42") is 42.
            // Routing this through the arithmetic coercion made every
            // string argument NaN.
            return [.atomic(.number(castToDouble(atom)))]
        },
        FunctionEntry(localName: "abs", minArity: 1, maxArity: 1) { args, _ in
            guard let n = try optionalNumber(args[0]) else { return [] }
            return [.atomic(.number(try absolute(n)))]
        },
        FunctionEntry(localName: "ceiling", minArity: 1, maxArity: 1) { args, _ in
            guard let n = try optionalNumber(args[0]) else { return [] }
            return [.atomic(.number(rounding(n, rule: .up)))]
        },
        FunctionEntry(localName: "floor", minArity: 1, maxArity: 1) { args, _ in
            guard let n = try optionalNumber(args[0]) else { return [] }
            return [.atomic(.number(rounding(n, rule: .down)))]
        },
        FunctionEntry(localName: "round", minArity: 1, maxArity: 2) { args, _ in
            guard let n = try optionalNumber(args[0]) else { return [] }
            var precision = 0.0
            if args.count > 1 {
                guard let given = try optionalNumber(args[1]) else { return [] }
                precision = roundHalfToEven(given)
            }
            guard precision.isFinite else { return [.atomic(.number(n))] }
            return [.atomic(.number(roundHalfTowardPositiveInfinity(n, precision: precision)))]
        },
        FunctionEntry(localName: "round-half-to-even", minArity: 1, maxArity: 2) { args, _ in
            // Banker's rounding: halves go to the EVEN neighbour, so
            // 0.5 rounds to 0 and 1.5 rounds to 2. Distinct from
            // fn:round, which is half toward +INF — the pair is worth
            // keeping visibly separate at the call site even though
            // they share the scaling.
            guard let n = try optionalNumber(args[0]) else { return [] }
            var precision = 0.0
            if args.count > 1 {
                guard let given = try optionalNumber(args[1]) else { return [] }
                precision = roundHalfToEven(given)
            }
            guard precision.isFinite else { return [.atomic(.number(n))] }
            return [.atomic(.number(roundHalfTowardPositiveInfinity(n, precision: precision,
                                                                    halfToEven: true)))]
        },
        FunctionEntry(localName: "min", minArity: 1, maxArity: 2) { args, env in
            try extremum(args[0], smallest: true,
                         collation: try collation(args, at: 1, env),
                         implicitTimezone: env.implicitTimezone)
        },
        FunctionEntry(localName: "max", minArity: 1, maxArity: 2) { args, env in
            try extremum(args[0], smallest: false,
                         collation: try collation(args, at: 1, env),
                         implicitTimezone: env.implicitTimezone)
        },
        FunctionEntry(localName: "avg", minArity: 1, maxArity: 1) { args, _ in
            // F&O 3.1 §14.4.2: sum div count, over numbers (untypedAtomic cast
            // to xs:double, the B.2 promotion of the sum) or over one
            // kind of duration; anything else FORG0006.
            let atoms = try args[0].atomized().map(aggregateOperand)
            guard !atoms.isEmpty else { return [] }
            if case .duration(let first) = atoms[0] {
                var total = first
                for atom in atoms.dropFirst() {
                    // One subtype throughout: a yearMonth and a dayTime
                    // duration have no average (FORG0006, cbcl-avg-005).
                    guard case .duration(let next) = atom, next.kind == first.kind else {
                        throw XDMError(.FORG0006, "fn:avg over a mix of durations and non-durations")
                    }
                    total = try DateTimeArithmetic.add(total, next)
                }
                return [.atomic(.duration(try DateTimeArithmetic.divide(
                    total, by: .integer(BigInt(atoms.count)))))]
            }
            let numbers = try atoms.map { atom -> XSDNumber in
                guard case .number(let n) = atom.primitive else {
                    throw XDMError(.FORG0006, "fn:avg over a value that is neither numeric nor a duration")
                }
                return n
            }
            var total = numbers[0]
            for next in numbers.dropFirst() { total = try XSDNumber.add(total, next) }
            return [.atomic(.number(try XSDNumber.divide(total, .integer(BigInt(numbers.count)))))]
        },
        FunctionEntry(localName: "sum", minArity: 1, maxArity: 2) { args, _ in
            let atoms = try args[0].atomized()
            guard !atoms.isEmpty else {
                // F&O 3.1 §14.4.5: the empty sequence sums to the zero given as
                // the second argument, or xs:integer 0 by default.
                return args.count > 1 ? args[1] : [.atomic(.number(.integer(0)))]
            }
            // fn:sum is defined over durations as well as numbers —
            // summing a sequence of durations is a duration, and
            // routing everything through the numeric coercion made
            // that a type error.
            // A single item is returned AS IT IS, so the annotation
            // survives: sum(xs:unsignedShort("1")) is an
            // xs:unsignedShort, not the xs:integer that adding it to
            // anything would produce.
            if atoms.count == 1, case .derived = atoms[0] {
                return [.atomic(atoms[0])]
            }
            if case .duration(let first) = atoms[0] {
                // Only the two SUBTYPES add. A bare xs:duration has a
                // months part and a seconds part that cannot be
                // combined, which is why the type exists separately at
                // all.
                guard first.kind != .duration else {
                    throw XDMError(.FORG0006,
                                   "fn:sum over xs:duration, which is not additive")
                }
                var total = first
                for atom in atoms.dropFirst() {
                    guard case .duration(let next) = atom else {
                        throw XDMError(.FORG0006, "fn:sum over a mix of durations and non-durations")
                    }
                    total = try DateTimeArithmetic.add(total, next)
                }
                return [.atomic(.duration(total))]
            }
            // F&O 3.1 §14.4.5: fn:sum over something that is neither numeric nor
            // a duration is FORG0006, not the XPTY0004 that plain
            // arithmetic raises. Same operands, different function,
            // different code — and the corpus asserts the code.
            let numbers = try atoms.map { atom -> XSDNumber in
                do { return try atom.asNumberForArithmetic() }
                catch let error as XDMError where error.code == .XPTY0004 {
                    throw XDMError(.FORG0006,
                                   "fn:sum over a value that is neither numeric "
                                   + "nor a duration")
                }
            }
            var total = numbers[0]
            for next in numbers.dropFirst() { total = try XSDNumber.add(total, next) }
            return [.atomic(.number(total))]
        },
    ]

    // MARK: - Cardinality and identity

    private static let cardinality: [FunctionEntry] = [
        FunctionEntry(localName: "zero-or-one", minArity: 1, maxArity: 1) { args, _ in
            guard args[0].count <= 1 else {
                throw XDMError(.FORG0003, "fn:zero-or-one got \(args[0].count) items")
            }
            return args[0]
        },
        FunctionEntry(localName: "one-or-more", minArity: 1, maxArity: 1) { args, _ in
            guard !args[0].isEmpty else {
                throw XDMError(.FORG0004, "fn:one-or-more got the empty sequence")
            }
            return args[0]
        },
        FunctionEntry(localName: "exactly-one", minArity: 1, maxArity: 1) { args, _ in
            guard args[0].count == 1 else {
                throw XDMError(.FORG0005, "fn:exactly-one got \(args[0].count) items")
            }
            return args[0]
        },
        FunctionEntry(localName: "index-of", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            guard let needle = try args[1].singletonAtomic() else { return [] }
            return try args[0].atomized().enumerated().compactMap { index, candidate in
                itemsEqual(candidate, needle, collation)
                    ? Item.atomic(.number(.integer(BigInt(index + 1))))
                    : nil
            }
        },
        FunctionEntry(localName: "distinct-values", minArity: 1, maxArity: 2) { args, env in
            let collation = try collation(args, at: 1, env)
            // Linear through SameKeyIndex: this was `kept.contains`, every
            // value against every value kept, which ran unicode-90's
            // distinct-values for minutes and ~4 GB in the W3C survey.
            var seen = SameKeyIndex(collation: collation)
            return try args[0].atomized().compactMap { atom in
                seen.insert(atom) ? .atomic(atom) : nil
            }
        },
        FunctionEntry(localName: "error", minArity: 0, maxArity: 3) { args, _ in
            // F&O 3.1 §3.1.1: fn:error ALWAYS raises; the arguments only choose
            // the code and message. Absent entirely from the library
            // before, so `error()` raised XPST0017 — the right shape of
            // answer (an error) for the wrong reason, which is exactly
            // the kind of accidental near-pass a code-asserting corpus
            // catches and an eyeball does not.
            var code = ErrorCode("FOER0000")
            if let first = args.first, let atom = try first.singletonAtomic(),
               case .qName(let name) = atom {
                // The whole QName: a code in the caller's own namespace
                // is a different code from err:'s of the same local name.
                code = ErrorCode(namespaceURI: name.namespaceURI, localName: name.localName,
                                 prefix: name.prefix)
            }
            let description = args.count > 1
                ? stringOrEmpty(args[1])
                : "fn:error() called"
            var error = XDMError(code, description)
            if args.count > 2 { error.value = ErrorValue(args[2]) }
            throw error
        },
        // MARK: F&O 3.1 §16 Higher-order functions
        //
        // These are the reason function items exist as a value kind:
        // every one takes a function and applies it, which is exactly
        // the composition the type system's variance rule describes.
        FunctionEntry(localName: "function-arity", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.number(.integer(BigInt(try requireFunction(args[0], "fn:function-arity").arity))))]
        },
        FunctionEntry(localName: "function-name", minArity: 1, maxArity: 1) { args, _ in
            // The empty sequence for an anonymous function — an inline
            // function has no name, and NaN-style sentinels would be a
            // worse answer than absence.
            guard let name = try requireFunction(args[0], "fn:function-name").name else {
                return []
            }
            return [.atomic(.qName(name))]
        },
        FunctionEntry(localName: "for-each", minArity: 2, maxArity: 2) { args, _ in
            let action = try requireFunction(args[1], "fn:for-each")
            var out: XDMSequence = []
            for item in args[0] { out += try action.invoke([[item]]) }
            return out
        },
        FunctionEntry(localName: "filter", minArity: 2, maxArity: 2) { args, _ in
            let predicate = try requireFunction(args[1], "fn:filter")
            var out: XDMSequence = []
            for item in args[0] {
                let verdict = try predicate.invoke([[item]])
                // F&O 3.1 §16.2.2 requires an xs:boolean, NOT an effective
                // boolean value — `filter(1 to 5, string#1)` is a type
                // error rather than "everything is true". The function
                // conversion rules apply to it: an xs:untypedAtomic (a
                // node's) is cast (QT3 filter-006; plan-0038 S4).
                guard let keep = try booleanVerdict(verdict) else {
                    throw XDMError(.XPTY0004,
                                   "fn:filter's predicate must return xs:boolean")
                }
                if keep { out.append(item) }
            }
            return out
        },
        FunctionEntry(localName: "fold-left", minArity: 3, maxArity: 3) { args, _ in
            let combine = try requireFunction(args[2], "fn:fold-left")
            var accumulator = args[1]
            for item in args[0] { accumulator = try combine.invoke([accumulator, [item]]) }
            return accumulator
        },
        FunctionEntry(localName: "sort", minArity: 1, maxArity: 3) { args, env in
            // F&O 3.1 §16.2.6: one item at a time; the key function takes ONE
            // item (function(item())), the default key is fn:data#1.
            let collation = try collation(args, at: 1, env)
            let key = args.count > 2 ? try requireFunction(args[2], "fn:sort") : nil
            return try sortUnits(args[0].map { [$0] }, collation: collation, key: key,
                                 implicitTimezone: env.implicitTimezone, who: "fn:sort")
                .flatMap { $0 }
        },
        FunctionEntry(localName: "fold-right", minArity: 3, maxArity: 3) { args, _ in
            // The argument ORDER is the difference from fold-left, not
            // just the direction: the item comes first here.
            let combine = try requireFunction(args[2], "fn:fold-right")
            var accumulator = args[1]
            for item in args[0].reversed() { accumulator = try combine.invoke([[item], accumulator]) }
            return accumulator
        },
        FunctionEntry(localName: "for-each-pair", minArity: 3, maxArity: 3) { args, _ in
            let combine = try requireFunction(args[2], "fn:for-each-pair")
            var out: XDMSequence = []
            // Stops at the SHORTER sequence — no padding, no error.
            for (left, right) in zip(args[0], args[1]) {
                out += try combine.invoke([[left], [right]])
            }
            return out
        },
        FunctionEntry(localName: "apply", minArity: 2, maxArity: 2) { args, env in
            let function = try requireFunction(args[0], "fn:apply")
            guard args.count > 1, case .array(let arguments) = args[1].first,
                  args[1].count == 1 else {
                throw XDMError(.XPTY0004, "fn:apply takes an array of arguments")
            }
            // spec:fn-40#func-apply “fn:apply”: "The arity of the supplied function $function
            // must be less than or equal to the size of the array
            // $arguments"; "excess arguments are ignored", FOAP0001 only "if
            // the arity … is greater than the size of the array" (plan-0122
            // S4, plan-0117 Q2; the CL engine's). 3.1's equal arity stands.
            if env.functions.extends(.builtins40), arguments.count > function.arity {
                return try function.invoke(Array(arguments.members.prefix(function.arity)))
            }
            guard arguments.count == function.arity else {
                // FOAP0001 is the code for exactly this mismatch, and
                // it is distinct from calling the function wrongly by
                // hand.
                throw XDMError(.FOAP0001,
                               "fn:apply: \(function.describedName) cannot take "
                               + "\(arguments.count) argument(s)")
            }
            return try function.invoke(arguments.members)
        },
        FunctionEntry(localName: "deep-equal", minArity: 2, maxArity: 3) { args, env in
            let collation = try collation(args, at: 2, env)
            return [.atomic(.boolean(try deepEqual(args[0], args[1], collation)))]
        },
    ]

    /// F&O rule 1 for the aggregates (§14.4): an xs:untypedAtomic
    /// operand is cast to xs:double, and a failed cast is FORG0001 —
    /// the CL engine's `%cast-untyped-for-aggregate`.
    static func aggregateOperand(_ atom: AtomicValue) throws -> AtomicValue {
        guard case .untypedAtomic = atom else { return atom }
        return .number(try atom.asNumberForArithmetic())
    }

    /// fn:min / fn:max (F&O 3.1 §14.4.4, §14.4.3): the items are one
    /// comparable family or the call is FORG0006; numbers promote to
    /// their common type (XPath 3.1 §B.1) and NaN wins; strings compare under
    /// the collation; dates, times, dateTimes and durations by their
    /// own orderings; booleans false < true. The CL engine's
    /// `xpath-min-max-impl` is the reference for each rule.
    static func extremum(_ input: XDMSequence, smallest: Bool,
                         collation: Collation,
                         implicitTimezone: TimezoneOffset) throws -> XDMSequence {
        let who = smallest ? "fn:min" : "fn:max"
        let atoms = try input.atomized().map(aggregateOperand)
        guard let first = atoms.first else { return [] }
        enum Family { case numeric, string, boolean, duration, temporal }
        func family(_ atom: AtomicValue) throws -> Family {
            switch atom.primitive {
            case .number: return .numeric
            case .string, .anyURI, .untypedAtomic: return .string
            case .boolean: return .boolean
            case .duration: return .duration
            case .dateTime, .date, .time, .gregorian: return .temporal
            case .qName, .derived:
                throw XDMError(.FORG0006, "\(who): \(atom.lexicalForm) belongs to no orderable type")
            }
        }
        let kind = try family(first)
        for atom in atoms.dropFirst() where try family(atom) != kind {
            throw XDMError(.FORG0006, "\(who): the sequence's items are not all comparable to each other")
        }
        func pick(_ ordering: ComparisonResult) -> Bool {
            smallest ? ordering == .orderedAscending : ordering == .orderedDescending
        }
        switch kind {
        case .numeric:
            let numbers = atoms.map { atom -> XSDNumber in
                if case .number(let n) = atom.primitive { return n }
                return .integer(0)
            }
            // The result carries the sequence's COMMON promoted type
            // (XPath 3.1 §B.1), so max((1, 2.5)) is a decimal and max((1, 2e0)) a
            // double; NaN, if present, IS the result in that type.
            var target = 0  // 0 integer, 1 decimal, 2 float, 3 double
            for n in numbers {
                switch n {
                case .integer: break
                case .decimal: target = max(target, 1)
                case .float: target = max(target, 2)
                case .double: target = max(target, 3)
                }
            }
            func promoted(_ n: XSDNumber) -> XSDNumber {
                switch target {
                case 3: return .double(n.asDoublePublic)
                case 2: if case .float = n { return n }; return .float(Float(n.asDoublePublic))
                case 1: if case .integer(let i) = n { return .decimal(Decimal(string: i.description) ?? 0) }; return n
                default: return n
                }
            }
            if numbers.contains(where: \.isNaN) {
                return [.atomic(.number(target == 2 ? .float(.nan) : .double(.nan)))]
            }
            var best = 0
            for (index, n) in numbers.enumerated().dropFirst() {
                if let ordering = XSDNumber.compare(n, numbers[best]), pick(ordering) { best = index }
            }
            // The item itself when no promotion reaches it, so a derived
            // type survives (F&O 3.1 §14.4.3: max((xs:positiveInteger(123),
            // xs:unsignedShort(124))) is the xs:unsignedShort, an instance
            // of their least common type; fn-max-14/15, K2-SeqMAXFunc-7).
            let promotedBest = promoted(numbers[best])
            return [.atomic(promotedBest == numbers[best] ? atoms[best] : .number(promotedBest))]
        case .string:
            var best = atoms[0]
            for atom in atoms.dropFirst() {
                let order = collation.compare(atom.lexicalForm, best.lexicalForm)
                if smallest ? order < 0 : order > 0 { best = atom }
            }
            // xs:anyURI promotes to xs:string when the two meet (XPath 3.1 §B.1;
            // fn-max-16: max((xs:anyURI(…), "…")) is an xs:string).
            if case .anyURI(let uri) = best.primitive,
               atoms.contains(where: { if case .string = $0.primitive { return true }; return false }) {
                return [.atomic(.string(uri))]
            }
            return [.atomic(best)]
        case .boolean:
            let values = atoms.compactMap { atom -> Bool? in
                if case .boolean(let b) = atom.primitive { return b }
                return nil
            }
            return [.atomic(.boolean(smallest ? !values.contains(false) : values.contains(true)))]
        case .duration:
            // Only the two totally ordered subtypes are comparable: a
            // plain xs:duration is FORG0006, even alone (fn-max-9).
            for atom in atoms {
                guard case .duration(let d) = atom.primitive, d.kind != .duration else {
                    throw XDMError(.FORG0006, "\(who): xs:duration values are not ordered")
                }
            }
            var best = atoms[0]
            for atom in atoms.dropFirst() {
                guard case .duration(let x) = atom, case .duration(let y) = best,
                      let ordering = DateTimeComparison.durationOrdering(x, y) else {
                    throw XDMError(.FORG0006, "\(who): durations of different kinds are not comparable")
                }
                if pick(ordering) { best = atom }
            }
            return [.atomic(best)]
        case .temporal:
            var best = atoms[0]
            for atom in atoms.dropFirst() {
                guard let ordering = try DateTimeComparison.compare(
                        atom, best, implicitTimezone: implicitTimezone) else {
                    throw XDMError(.FORG0006, "\(who): the sequence's items are not all comparable to each other")
                }
                if pick(ordering) { best = atom }
            }
            return [.atomic(best)]
        }
    }

    /// Value equality for atomic values, collation-aware for strings.
    ///
    /// Cross-TYPE comparison is false rather than an error here:
    /// fn:index-of and fn:deep-equal are defined to return false for
    /// operands that are not comparable, unlike the `eq` operator
    /// which raises. Same values, different rule — the kind of
    /// distinction that gets flattened if one shared helper serves
    /// both.
    /// `fn:doc` and friends: resolve the URI against the static base,
    /// then ask the host.
    static func loadDocument(_ argument: XDMSequence,
                             _ env: XPathEnvironment) throws -> XDMSequence {
        guard let href = try argument.singletonAtomic()?.lexicalForm else { return [] }
        guard let lookup = env.documentLookup else {
            throw XDMError(.FODC0002,
                           "no document resolver: fn:doc needs a host that can "
                               + "say where documents come from")
        }
        // FODC0005 for a string that is no URI reference: a colon before
        // any "/", "?" or "#" must end a scheme (RFC 3986 §3.1), so ":/"
        // is neither absolute nor relative (K2-SeqDocFunc-14; plan-0026 S4).
        if let colon = href.firstIndex(of: ":"),
           !href[..<colon].contains(where: { "/?#".contains($0) }) {
            let scheme = href[..<colon]
            guard let first = scheme.first, first.isASCII, first.isLetter,
                  scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
                throw XDMError(.FODC0005, "\(href) is not a valid URI reference")
            }
        }
        let resolved = resolveURI(href, against: env.staticBaseURI) ?? href
        // F&O 3.1 §14.6.1: FODC0002 also "if the resource cannot be parsed
        // successfully as XML" — the loader's FODC0006 is parse-xml's code
        // (plan-0026 S2: fn-doc-35, whose file the version-3 export carries).
        let found: (any XDMNode)?
        do { found = try lookup(resolved) } catch let error as XDMError where error.code == .FODC0006 {
            throw XDMError(.FODC0002, "\(resolved) is not a well-formed document: \(error.message)")
        }
        guard let document = found else {
            throw XDMError(.FODC0002, "document not available: \(resolved)")
        }
        return [.node(document)]
    }

    /// fn:unparsed-text's text, or nil for an empty $href (F&O 3.1
    /// §14.6.5): "If the URI is a relative URI reference, then it is
    /// resolved relative to the static base URI" — through the one RFC
    /// 3986 resolver. FOUT1170 "if $href contains a fragment identifier,
    /// or if it cannot be resolved to an absolute URI ..., or if it cannot
    /// be used to retrieve the string representation of a resource". The
    /// bytes are decoded by `TextResource.decode`, the one owner of the
    /// encoding rules.
    static func unparsedText(_ args: [XDMSequence], _ env: XPathEnvironment,
                             xmlCharacters: Bool = true) throws -> String? {
        guard let href = try args[0].singletonAtomic()?.lexicalForm else { return nil }
        let requested = args.count > 1 ? try args[1].singletonAtomic()?.lexicalForm : nil
        guard !href.contains("#") else {
            throw XDMError(.FOUT1170, "fn:unparsed-text: \(href) has a fragment identifier")
        }
        let absolute: String
        if URIReference.hasScheme(href) {
            absolute = URIReference.resolve(href, against: "")
        } else if !env.staticBaseURI.isEmpty {
            absolute = URIReference.resolve(href, against: env.staticBaseURI)
        } else {
            throw XDMError(.FOUT1170, "fn:unparsed-text: no base URI to resolve \(href) against")
        }
        guard let loader = env.textResources else {
            throw XDMError(.FOUT1170, "fn:unparsed-text: no text resources are available "
                           + "(the host supplies them)")
        }
        let resource: TextResource?
        do { resource = try loader(absolute) } catch {
            throw XDMError(.FOUT1170, "fn:unparsed-text: \(absolute) could not be read: \(error)")
        }
        guard let resource else {
            throw XDMError(.FOUT1170, "fn:unparsed-text: no resource at \(absolute)")
        }
        return try resource.decode(requested: requested, xmlCharacters: xmlCharacters)
    }

    /// XSLT 3.0 §20.1 fn:document. Each URI reference is resolved
    /// through the package's one RFC 3986 resolver against — "If
    /// $base-node is supplied ... the base URI of $base-node" — else,
    /// for a string, "the static base URI", and for a node, "the base
    /// URI of the node that contained it". "Any fragment identifier ...
    /// is removed, and the resulting absolute URI is ... passed to the
    /// doc function"; the fragment then selects nodes of that document
    /// (`FragmentIdentifier`, which raises XTDE1160 for one it cannot
    /// interpret). A relative reference with no base is XTDE1162. "The
    /// sequence of nodes returned by the function is in document order,
    /// with no duplicates": documents in first-seen order (their relative
    /// order is implementation-dependent), each document's nodes in its
    /// own order, each node once.
    static func xsltDocument(_ args: [XDMSequence], _ env: XPathEnvironment) throws -> XDMSequence {
        var baseNodeURI: String?? = .none
        if args.count > 1 {
            guard args[1].count == 1, case .node(let node) = args[1][0] else {
                throw XDMError(.XPTY0004, "fn:document: $base-node must be a single node")
            }
            baseNodeURI = .some(baseURI(of: node))
        }
        var references: [(href: String, base: String?)] = []
        func reference(_ atom: AtomicValue, base: String?) throws {
            switch atom.primitive {
            case .string, .anyURI, .untypedAtomic:
                references.append((atom.lexicalForm, baseNodeURI ?? base))
            default:
                throw XDMError(.XPTY0004, "fn:document: a URI reference must be a string, "
                               + "xs:anyURI or untypedAtomic")
            }
        }
        for item in args[0] {
            switch item {
            case .atomic(let atom):
                try reference(atom, base: env.staticBaseURI.isEmpty ? nil : env.staticBaseURI)
            case .node(let node):
                for atom in try [Item.node(node)].atomized() { try reference(atom, base: baseURI(of: node)) }
            default:
                throw XDMError(.XPTY0004, "fn:document: a function item is not a URI reference")
            }
        }
        // Per document, in first-seen order: the nodes its references select.
        var selected: [(document: ObjectIdentifier, nodes: [any XDMNode])] = []
        for (reference, base) in references {
            // "#" delimits the fragment in every URI reference (RFC 3986 §3.5)
            let hash = reference.firstIndex(of: "#")
            let href = hash.map { String(reference[..<$0]) } ?? reference
            let fragment = hash.map { String(reference[reference.index(after: $0)...]) }
            let absolute: String
            if URIReference.hasScheme(href) {
                absolute = URIReference.resolve(href, against: "")
            } else if let base, !base.isEmpty {
                absolute = URIReference.resolve(href, against: base)
            } else {
                throw XDMError(.XTDE1162, "fn:document: no base URI to resolve \(href) against")
            }
            for item in try loadDocument([.atomic(.string(absolute))], env) {
                guard case .node(let document) = item else { continue }
                let nodes = try fragment.map { try FragmentIdentifier.select($0, in: document) }
                    ?? [document]
                let key = ObjectIdentifier(document as AnyObject)
                if let at = selected.firstIndex(where: { $0.document == key }) {
                    selected[at].nodes += nodes
                } else {
                    selected.append((key, nodes))
                }
            }
        }
        return selected.flatMap { $0.nodes.inDocumentOrder().map(Item.node) }
    }

    /// Public because XSLT's `xsl:for-each-group` needs exactly this
    /// relation. A second equality over there would drift from the one
    /// `fn:distinct-values` applies, and the disagreement would show up
    /// as a group that silently splits in two.
    public static func itemsEqual(_ a: AtomicValue,
                                  _ b: AtomicValue,
                                  _ collation: Collation) -> Bool {
        // Durations compare by their (months, seconds) pair, which is
        // why xs:yearMonthDuration("P0Y") and xs:dayTimeDuration("P0D")
        // are EQUAL — both are the zero duration. Comparing the cases
        // structurally instead made fn:distinct-values keep both.
        if case .duration(let x) = a, case .duration(let y) = b {
            return DateTimeComparison.durationsEqual(x, y)
        }
        // Value space — see the note in compareAtoms. Same default-arm
        // hazard, same fix.
        switch (a.primitive, b.primitive) {
        case (.number(let x), .number(let y)):
            return XSDNumber.compare(x, y) == .orderedSame
        case (.boolean(let x), .boolean(let y)):
            return x == y
        case (.qName(let x), .qName(let y)):
            return x == y
        case (.string(let x), .string(let y)),
             (.anyURI(let x), .anyURI(let y)),
             (.untypedAtomic(let x), .untypedAtomic(let y)),
             (.string(let x), .untypedAtomic(let y)),
             (.untypedAtomic(let x), .string(let y)),
             (.string(let x), .anyURI(let y)),
             (.anyURI(let x), .string(let y)),
             // untypedAtomic is compared as a string, and anyURI
             // promotes to string (K-SeqIndexOfFunc-17; plan-0026 S4)
             (.untypedAtomic(let x), .anyURI(let y)),
             (.anyURI(let x), .untypedAtomic(let y)):
            return collation.equal(x, y)
        // The date/time family: equal when `eq` would say so — on the
        // timeline, a value with no timezone read in the implicit one
        // (zero here: this relation has no dynamic context to ask).
        // Missing until 2026-10-26, so two equal dates were unequal to
        // fn:deep-equal, fn:index-of and the assertions built on them
        // (QT3: fn/insert-before, fn/unordered, fn/deep-equal; plan-0014).
        case (.dateTime, .dateTime), (.date, .date), (.time, .time), (.gregorian, .gregorian):
            return (try? DateTimeComparison.compare(a.primitive, b.primitive, implicitTimezone: 0))
                == .orderedSame
        default:
            return false
        }
    }

    /// fn:distinct-values's relation: `itemsEqual`, and NaN is its own
    /// duplicate (though `NaN eq NaN` is false: the function is defined
    /// on the "same key" relation, the one maps use, not on eq).
    static func distinctValuesEqual(_ a: AtomicValue, _ b: AtomicValue,
                                    _ collation: Collation) -> Bool {
        if case .number(let x) = a, case .number(let y) = b, x.isNaN, y.isNaN { return true }
        return itemsEqual(a, b, collation)
    }

    /// fn:deep-equal over two sequences.
    ///
    /// Nodes compare by STRUCTURE, not identity — which is the whole
    /// point of the function, and the opposite of what `is` does.
    /// The sort both fn:sort (F&O 3.1 §16.2.6) and array:sort (F&O 3.1 §17.3.17) are
    /// defined by, over UNITS — one item each for fn:sort, one member
    /// each for array:sort. A unit's key is KEY applied to it, or its
    /// typed value; keys are sequences compared by the REC's
    /// deep-less-than: an empty key precedes any non-empty one; the
    /// first differing position decides; two deep-equal keys keep
    /// their input order (stable); NaN precedes every other numeric
    /// value; two strings (xs:string, xs:anyURI, xs:untypedAtomic)
    /// compare under COLLATION; any other pair by `lt`, whose
    /// refusal of an incomparable pair is the XPTY0004 the REC names.
    /// The CL engine's `fn:|sort|` / `sort-key-item-less-p` is the
    /// reference, including its B.2-guarded fallback: this port's
    /// `compareAtoms` IS that guard.
    static func sortUnits(_ units: [XDMSequence],
                          collation: Collation,
                          key: XDMFunction?,
                          implicitTimezone: TimezoneOffset,
                          who: String) throws -> [XDMSequence] {
        try sortUnits(units, keys: [(collation, key, false)], implicitTimezone: implicitTimezone, who: who)
    }

    /// One sort key definition: its collation, its key function (nil:
    /// fn:data#1) and whether its order is descending — spec:fn-40#func-sort “fn:sort”
    /// fn:sort-by's sort key record (plan-0046 S6). fn:sort is the one key,
    /// ascending.
    typealias SortKeyDefinition = (collation: Collation, key: XDMFunction?, descending: Bool)

    /// UNITS stably sorted by KEYS, major to minor: "When a pair of
    /// corresponding sort key values of $A and $B are found to be not equal,
    /// then $A precedes $B … if … less than … and the order direction …
    /// ascending" (spec:fn-40#func-sort “fn:sort”), the comparison fn:sort's.
    static func sortUnits(_ units: [XDMSequence],
                          keys: [SortKeyDefinition],
                          implicitTimezone: TimezoneOffset,
                          who: String) throws -> [XDMSequence] {
        func deepLessThan(_ a: ArraySlice<AtomicValue>, _ b: ArraySlice<AtomicValue>,
                          _ collation: Collation) throws -> Bool {
            try sortKeyLessThan(a, b, collation: collation, implicitTimezone: implicitTimezone)
        }
        let keyed: [(index: Int, unit: XDMSequence, keys: [[AtomicValue]])] =
            try units.enumerated().map { index, unit in
                (index, unit, try keys.map { k in
                    let raw = try k.key.map { try $0.invoke([unit]) } ?? unit
                    // deep-less-than compares with `lt`, and a value
                    // comparison casts xs:untypedAtomic to xs:string
                    // (XPath 3.1 §3.7.1) — so `sort((1, xs:untypedAtomic('2')))` is
                    // the XPTY0004 of an integer against a string, not a
                    // numeric sort. Cast here, once, so every arm below
                    // sees the string the operator would see.
                    return try raw.atomized().map { atom -> AtomicValue in
                        if case .untypedAtomic(let text) = atom { return .string(text) }
                        return atom
                    }
                })
            }
        // The comparator cannot throw inside `sorted`; the first
        // refusal is kept and raised after, and the input order is the
        // tie-break so the sort is stable whatever the algorithm.
        var failure: Error?
        let sorted = keyed.sorted { p, q in
            if failure != nil { return p.index < q.index }
            do {
                for (n, k) in keys.enumerated() {
                    let (a, b) = k.descending ? (q.keys[n], p.keys[n]) : (p.keys[n], q.keys[n])
                    if try deepLessThan(a[...], b[...], k.collation) { return true }
                    if try deepLessThan(b[...], a[...], k.collation) { return false }
                }
            } catch {
                failure = XDMError(.XPTY0004,
                                   "\(who): sort keys are not comparable using the lt operator "
                                   + "(\(error))")
            }
            return p.index < q.index
        }
        if let failure { throw failure }
        return sorted.map(\.unit)
    }

    /// fn:sort's deep-less-than of two sort keys (F&O 3.1 §16.2.6), under
    /// COLLATION: the first pair that is not equal decides, NaN below every
    /// other value and equal to NaN, strings by the collation, the rest by
    /// `lt'.
    static func sortKeyLessThan(_ a: ArraySlice<AtomicValue>, _ b: ArraySlice<AtomicValue>,
                                collation: Collation, implicitTimezone: TimezoneOffset) throws -> Bool {
        func isString(_ value: AtomicValue) -> Bool {
            switch value.primitive {
            case .string, .anyURI, .untypedAtomic: return true
            default: return false
            }
        }
        func isNaN(_ value: AtomicValue) -> Bool {
            if case .number(let n) = value.primitive { return n.asDoublePublic.isNaN }
            return false
        }
        guard let x = a.first else { return !b.isEmpty }
        guard let y = b.first else { return false }
        // Equal as deep-equal has it, where NaN is equal to NaN — or
        // [NaN, 1] and [NaN, 2] were each less than the other
        // (fn-sort-17, array-sort-021; plan-0026 S4).
        if itemsEqual(x, y, collation) || (isNaN(x) && isNaN(y)) {
            return try sortKeyLessThan(a.dropFirst(), b.dropFirst(), collation: collation,
                                       implicitTimezone: implicitTimezone)
        }
        if isNaN(x) { return true }
        if isNaN(y) { return false }
        if isString(x) && isString(y) {
            return collation.compare(x.lexicalForm, y.lexicalForm) < 0
        }
        return try XPathEvaluator.compareAtoms(.lt, x, y, implicitTimezone: implicitTimezone)
    }

    /// A predicate's result coerced to `xs:boolean' by the function
    /// conversion rules (XPath 3.1 §3.1.5.2): one item, atomized, an
    /// xs:untypedAtomic cast; nil when it is not one.
    static func booleanVerdict(_ verdict: XDMSequence) throws -> Bool? {
        guard verdict.count == 1 else { return nil }
        let atoms = try verdict.atomized()
        guard atoms.count == 1 else { return nil }
        switch atoms[0].primitive {
        case .boolean(let b): return b
        case .untypedAtomic(let text):
            switch text.xmlWhitespaceTrimmed {
            case "true", "1": return true
            case "false", "0": return false
            default: throw XDMError(.FORG0001, "\"\(text)\" is not an xs:boolean")
            }
        default: return nil
        }
    }

    public static func deepEqual(_ a: XDMSequence,
                          _ b: XDMSequence,
                          _ collation: Collation) throws -> Bool {
        guard a.count == b.count else { return false }
        for (left, right) in zip(a, b) {
            switch (left, right) {
            // F&O 3.1 §14.2.3: atomic items by the same-key relation, under which
            // NaN is equal to NaN (`NaN eq NaN` is false; deep-equal is
            // not eq).
            case (.atomic(let x), .atomic(let y)):
                if !distinctValuesEqual(x, y, collation) { return false }
            case (.node(let x), .node(let y)):
                if !deepEqualNodes(x, y, collation) { return false }

            // F&O 3.1 §14.2.3. Maps compare by KEY, not position: two maps
            // built in different orders are deep-equal, so this cannot
            // zip the entries. Keys match by map-key identity (which
            // ignores type annotation) while the VALUES go back
            // through deep-equal with the collation.
            case (.map(let x), .map(let y)):
                guard x.count == y.count else { return false }
                for (key, value) in x.entries {
                    guard let counterpart = y.get(key.value),
                          try deepEqual(value, counterpart, collation) else { return false }
                }

            // Arrays compare by POSITION, and member-wise — members are
            // sequences, so this recurses rather than comparing items.
            case (.array(let x), .array(let y)):
                guard x.count == y.count else { return false }
                for (left, right) in zip(x.members, y.members)
                where !(try deepEqual(left, right, collation)) { return false }

            // Written out rather than left to `default:`. A default arm
            // here is what made every one of these ten corpus cases
            // answer `false` in silence: maps and arrays fell into it
            // the moment they became items, and nothing complained.
            // Spelled this way, a fifth kind of item will not compile
            // until it is considered.
            // F&O 3.1 §14.2.3: comparing FUNCTION items with fn:deep-equal is
            // FOTY0015 — not false. There is no equality on functions
            // to appeal to, and answering false would claim one.
            case (.function(let f), _), (_, .function(let f)):
                throw XDMError(.FOTY0015,
                               "fn:deep-equal cannot compare the function "
                               + f.describedName)
            // spec:fn-40#func-deep-equal “fn:deep-equal”: "$i1 is a JNode. $i2 is a JNode. The jvalue
            // property of $i1 is deep-equal to the jvalue property of
            // $i2" — "The other properties of the two JNodes, such as
            // jparent and jkey, are ignored" (only a 4.0 evaluation holds
            // a JNode, plan-0053)
            case (.jnode(let x), .jnode(let y)):
                if !(try deepEqual(x.value, y.value, collation)) { return false }
            case (.atomic, _), (.node, _), (.map, _), (.array, _), (.jnode, _):
                return false
            }
        }
        return true
    }

    private static func deepEqualNodes(_ a: any XDMNode,
                                       _ b: any XDMNode,
                                       _ collation: Collation) -> Bool {
        guard a.nodeKind == b.nodeKind, a.nodeName == b.nodeName else { return false }
        switch a.nodeKind {
        case .text, .comment, .attribute, .processingInstruction, .namespace:
            return collation.equal(a.stringValue, b.stringValue)
        case .element, .document:
            // Attributes compare as an unordered set, by EXPANDED name: each
            // of A's has one of B's of its name and value (F&O 3.1 §13.3).
            // Sorted by local name and zipped, `xml:lang' and `lang' could
            // meet each other (QT3 extvardeclwithtype-23; plan-0038 S6).
            guard a.attributes.count == b.attributes.count else { return false }
            for x in a.attributes {
                guard let y = b.attributes.first(where: { $0.nodeName == x.nodeName }),
                      deepEqualNodes(x, y, collation) else { return false }
            }
            // F&O 3.1 §13.3: comment and processing-instruction children
            // are ignored (QT3 K2-SeqDeepEqualFunc-14; plan-0038 S3)
            func compared(_ n: any XDMNode) -> [any XDMNode] {
                n.children.filter { $0.nodeKind != .comment && $0.nodeKind != .processingInstruction }
            }
            let (left, right) = (compared(a), compared(b))
            guard left.count == right.count else { return false }
            for (x, y) in zip(left, right) where !deepEqualNodes(x, y, collation) {
                return false
            }
            return true
        }
    }

    // MARK: - F&O 3.1 §7 Booleans (conventions say :item* — EBV needs raw items)

    private static let booleans: [FunctionEntry] = [
        FunctionEntry(localName: "boolean", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.boolean(try args[0].effectiveBooleanValue()))]
        },
        FunctionEntry(localName: "not", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.boolean(!(try args[0].effectiveBooleanValue())))]
        },
        FunctionEntry(localName: "true", minArity: 0, maxArity: 0) { _, _ in
            [.atomic(.boolean(true))]
        },
        FunctionEntry(localName: "false", minArity: 0, maxArity: 0) { _, _ in
            [.atomic(.boolean(false))]
        },
    ]

    // MARK: - Context

    private static let context: [FunctionEntry] = [
        FunctionEntry(localName: "default-collation", minArity: 0, maxArity: 0) { _, env in
            // F&O 3.1 §5.3.5 / XSLT 3.0 §3.7.1: the URI as DECLARED — a UCA URI
            // this engine honours best-effort is still the URI the
            // stylesheet named.
            [.atomic(.string(env.defaultCollationURI))]
        },
        FunctionEntry(localName: "format-number", minArity: 2, maxArity: 3) { args, env in
            // The decimal format by its EXPANDED name (F&O 3.1 §4.7.2: an
            // EQName, a lexical QName resolved in the static context, or
            // an NCName in no namespace; whitespace trimmed), which is how
            // the QT3 export keys them; then as written, which is how the
            // XSLT compiler does (plan-0014 R5).
            let written = args.count > 2 ? stringOrEmpty(args[2]).xmlWhitespaceTrimmed : ""
            var expanded = written
            if !written.isEmpty, !written.hasPrefix("Q{") {
                if let colon = written.firstIndex(of: ":") {
                    let prefix = String(written[..<colon])
                    guard let uri = env.staticNamespaces[prefix] else {
                        throw XDMError(.FODF1280, "the prefix of the decimal format \(written) is not bound")
                    }
                    expanded = "Q{\(uri)}" + written[written.index(after: colon)...]
                } else {
                    expanded = "Q{}" + written
                }
            }
            guard let format = env.decimalFormats[expanded] ?? env.decimalFormats[written] else {
                throw XDMError(.FODF1280, "no decimal format named \(written)")
            }
            // An empty value formats as if it were NaN (F&O 3.1 §4.7.4) rather
            // than yielding empty: the picture's prefix and suffix are
            // still written, which is what a column of figures needs.
            let value = try args[0].singletonAtomic()
                .flatMap { atom -> XSDNumber? in
                    if case .number(let n) = atom.primitive { return n }
                    return Double(atom.lexicalForm).map { .double($0) } ?? .double(.nan)
                } ?? .double(.nan)
            return [.atomic(.string(try FormatNumber.format(
                value, picture: stringOrEmpty(args[1]), format)))]
        },
        FunctionEntry(localName: "key", minArity: 2, maxArity: 3) { args, env in
            guard let lookup = env.keyLookup else {
                throw XDMError(.XPST0017,
                               "fn:key is defined only in XSLT, where a stylesheet "
                                   + "declares the keys")
            }
            // The third argument names a DOCUMENT to search, by giving
            // a node in it; without it, the document containing the
            // context node.
            let origin: Item?
            if args.count > 2 { origin = args[2].first } else { origin = env.contextItem }
            guard case .node(let node)? = origin else {
                throw XDMError(.XPTY0004, "fn:key needs a node to identify the document")
            }
            return try lookup(stringOrEmpty(args[0]), try args[1].atomized(), node)
                .map { .node($0) }
        },
        FunctionEntry(localName: "copy-of", minArity: 0, maxArity: 1) { args, env in
            // XSLT 3.0 §18.3: "a deep copy of the sequence supplied as
            // the $input argument, or of the context item if the
            // argument is absent". Each node is copied as the root of a
            // tree of its own; any other item is returned as it is. The
            // streaming sets use it to take a node out of a streamed
            // input. With xsl:source-document compiling, 644 of their
            // stylesheets reached it and found it missing.
            let input: XDMSequence
            if args.isEmpty {
                guard let context = env.contextItem else {
                    throw XDMError(.XPDY0002, "fn:copy-of() with no context item")
                }
                input = [context]
            } else {
                input = args[0]
            }
            return input.map { item in
                guard case .node(let node) = item else { return item }
                return .node(TreeNode.deepCopy(of: node))
            }
        },
        FunctionEntry(localName: "snapshot", minArity: 0, maxArity: 1) { args, env in
            // XSLT 3.0 §18.4: "snapshot($input) is equivalent to $input !
            // internal:snapshot-item(.)", the context item when absent; an
            // atomic value or function item "returns that item unchanged".
            let input: XDMSequence
            if args.isEmpty {
                guard let context = env.contextItem else {
                    throw XDMError(.XPDY0002, "fn:snapshot() with no context item")
                }
                input = [context]
            } else {
                input = args[0]
            }
            return input.map { item in
                guard case .node(let node) = item else { return item }
                guard let (copy, root) = snapshot(of: node) else { return item }
                env.nodeArena?.keep(root)
                return .node(copy)
            }
        },
        FunctionEntry(localName: "accumulator-before", minArity: 1, maxArity: 1) { args, env in
            try accumulatorValue(args, env, after: false)
        },
        FunctionEntry(localName: "accumulator-after", minArity: 1, maxArity: 1) { args, env in
            try accumulatorValue(args, env, after: true)
        },
        FunctionEntry(localName: "regex-group", minArity: 1, maxArity: 1) { args, env in
            guard let atom = try args[0].singletonAtomic(),
                  case .number(let n) = atom else { return [.atomic(.string(""))] }
            // A group number beyond Int's range names no group; it must
            // not trap. Int(exactly:) refuses instead of crashing.
            let index = Int(exactly: n.asDoublePublic) ?? -1
            // A group that did not participate is "", not an error and
            // not empty — XSLT 3.0 §17.2 is explicit, and a UI reading group 2
            // of an optional alternation must not have to test first.
            guard index >= 0, index < env.regexGroups.count else {
                return [.atomic(.string(""))]
            }
            return [.atomic(.string(env.regexGroups[index]))]
        },
        FunctionEntry(localName: "generate-id", minArity: 0, maxArity: 1) { args, env in
            if args.isEmpty, env.contextItem == nil {
                throw XDMError(.XPDY0002, "fn:generate-id() with no context item")
            }
            let item = args.isEmpty ? env.contextItem : args[0].first
            guard let item else { return [.atomic(.string(""))] }
            // spec:fn-40#func-generate-id “fn:generate-id” over a GNode: the same string for
            // the same JNode (its tree and route, spec:xdm-40#id-JNodes “JNodes”), different
            // for different ones, alphanumeric (plan-0053)
            if case .jnode(let j) = item {
                return [.atomic(.string("j\(j.tree)" + j.path.map { "x\($0)" }.joined()))]
            }
            guard case .node(let node) = item else {
                throw XDMError(.XPTY0004, "fn:generate-id requires a node")
            }
            // Reference identity, spelled as a name: the id must be the
            // same for the same node within one execution and different
            // for different nodes, which is precisely what the object
            // identifier already is. Deriving it from the node's
            // POSITION would be stable too — and would collide across
            // two documents in the same transform.
            return [.atomic(.string("d" + String(UInt(bitPattern: ObjectIdentifier(node).hashValue),
                                                 radix: 36)))]
        },
        // XSLT 3.0 §20.4.5: "the names of the system properties recognized by
        // the processor" — the rows of `SystemProperties.xslt`, the one table
        // fn:system-property answers from, so the two cannot disagree. The
        // order is the table's sorted keys; the prefix is `xsl`.
        FunctionEntry(localName: "available-system-properties", minArity: 0, maxArity: 0) { _, _ in
            SystemProperties.xslt.keys.sorted().map {
                .atomic(.qName(QName(namespaceURI: xsltNamespace, localName: $0, prefix: "xsl")))
            }
        },
        FunctionEntry(localName: "doc", minArity: 1, maxArity: 1) { args, env in
            try loadDocument(args[0], env)
        },
        // F&O 3.1 §14.7.1-2, through `ParseXML`. "If $arg is the empty
        // sequence, the function returns the empty sequence."
        FunctionEntry(localName: "parse-xml", minArity: 1, maxArity: 1) { args, env in
            guard let text = try args[0].singletonAtomic() else { return [] }
            let document = try ParseXML.document(ParseXML.suppliedExternalEntities(
                Item.atomic(text).stringValue, base: env.staticBaseURI, env.textResources))
            document.baseURI = env.staticBaseURI.isEmpty ? nil : env.staticBaseURI
            return [.node(document)]
        },
        FunctionEntry(localName: "parse-xml-fragment", minArity: 1, maxArity: 1) { args, env in
            guard let text = try args[0].singletonAtomic() else { return [] }
            let document = try ParseXML.fragment(Item.atomic(text).stringValue)
            document.baseURI = env.staticBaseURI.isEmpty ? nil : env.staticBaseURI
            return [.node(document)]
        },
        FunctionEntry(localName: "document", minArity: 1, maxArity: 2) { args, env in
            try xsltDocument(args, env)
        },
        // F&O 3.1 §14.6.5-7, through `unparsedText` and TextResource.decode.
        FunctionEntry(localName: "unparsed-text", minArity: 1, maxArity: 2) { args, env in
            try unparsedText(args, env).map { [.atomic(.string($0))] } ?? []
        },
        FunctionEntry(localName: "unparsed-text-lines", minArity: 1, maxArity: 2) { args, env in
            // "the same as the result of the expression
            // fn:tokenize(fn:unparsed-text($href), '\r\n|\r|\n')
            // [not(position()=last() and .='')]"
            guard let text = try unparsedText(args, env) else { return [] }
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.last == "" { lines.removeLast() }
            return lines.map { .atomic(.string($0)) }
        },
        FunctionEntry(localName: "unparsed-text-available", minArity: 1, maxArity: 2) { args, env in
            // "returns true if and only if the function call
            // fn:unparsed-text($href, $encoding) would return a non-error
            // result" (F&O 3.1 §14.6.7)
            let available = ((try? unparsedText(args, env)) ?? nil) != nil
            return [.atomic(.boolean(available))]
        },
        FunctionEntry(localName: "doc-available", minArity: 1, maxArity: 1) { args, env in
            // The QUESTION, so a failure is `false` rather than an
            // error — the whole reason to call it instead of fn:doc.
            let available = (try? loadDocument(args[0], env))?.isEmpty == false
            return [.atomic(.boolean(available))]
        },
        FunctionEntry(localName: "lang", minArity: 1, maxArity: 2) { args, env in
            let wanted = (try args[0].singletonAtomic()?.lexicalForm ?? "").lowercased()
            // F&O 3.1 §13.4: the context item, and with none XPDY0002
            // (QT3 fn-lang-1; plan-0038 S4)
            if args.count == 1, env.contextItem == nil {
                throw XDMError(.XPDY0002, "fn:lang with no context item")
            }
            let item = args.count > 1 ? args[1].first : env.contextItem
            guard case .node(let node)? = item else {
                throw XDMError(.XPTY0004, "fn:lang requires a node")
            }
            // The NEAREST xml:lang up the tree, and a match is either
            // equality or the wanted tag followed by "-": `lang("en")`
            // is true for `en-AU`, which is the whole point of the
            // function and the part an equality test gets wrong.
            var current: (any XDMNode)? = node
            while let here = current {
                if let declared = here.attributes.first(where: {
                    $0.nodeName?.localName == "lang"
                        && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace"
                }) {
                    let actual = declared.stringValue.lowercased()
                    return [.atomic(.boolean(actual == wanted
                                             || actual.hasPrefix(wanted + "-")))]
                }
                current = here.parent
            }
            return [.atomic(.boolean(false))]
        },
        FunctionEntry(localName: "static-base-uri", minArity: 0, maxArity: 0) { _, env in
            env.staticBaseURI.isEmpty ? [] : [.atomic(.anyURI(env.staticBaseURI))]
        },
        FunctionEntry(localName: "base-uri", minArity: 0, maxArity: 1) { args, env in
            // F&O 3.1 §2.5: the context item, and with none XPDY0002 (QT3
            // fn-base-uri-42, in a declared function; plan-0038 S2)
            if args.isEmpty, env.contextItem == nil {
                throw XDMError(.XPDY0002, "fn:base-uri() with no context item")
            }
            let item = args.isEmpty ? env.contextItem : args[0].first
            guard let item else { return [] }
            guard case .node(let node) = item else {
                throw XDMError(.XPTY0004, "fn:base-uri requires a node")
            }
            guard let uri = baseURI(of: node) else { return [] }
            return [.atomic(.anyURI(uri))]
        },
        FunctionEntry(localName: "document-uri", minArity: 0, maxArity: 1) { args, env in
            // F&O 3.1 §2.6: the document-uri property of a DOCUMENT
            // node, and the empty sequence for any other node or for a
            // document that came from no URI. Unlike base-uri, xml:base
            // plays no part.
            let item = args.isEmpty ? env.contextItem : args[0].first
            guard let item else {
                if args.isEmpty {
                    throw XDMError(.XPDY0002, "fn:document-uri() with no context item")
                }
                return []
            }
            guard case .node(let node) = item else {
                throw XDMError(.XPTY0004, "fn:document-uri requires a node")
            }
            // a live piece document's is the one its host set (cl
            // plan-0516, decision 847)
            guard node.nodeKind == .document,
                  let uri = (node as? TreeNode)?.documentURI ?? (node as? PieceNode)?.document.documentURI
            else { return [] }
            return [.atomic(.anyURI(uri))]
        },
        FunctionEntry(localName: "resolve-uri", minArity: 1, maxArity: 2) { args, env in
            guard let relative = try args[0].singletonAtomic()?.lexicalForm else { return [] }
            let base = args.count > 1
                ? (try args[1].singletonAtomic()?.lexicalForm ?? "")
                : env.staticBaseURI
            // FORG0002 (F&O 3.1 §6.1): $relative must be a valid URI
            // reference, and a base that is needed must be an ABSOLUTE
            // URI with no fragment and well-formed escapes (plan-0019 S4).
            func malformedEscape(_ text: String) -> Bool {
                let scalars = Array(text.unicodeScalars)
                for (i, c) in scalars.enumerated() where c == "%" {
                    guard i + 2 < scalars.count, scalars[i + 1].properties.isASCIIHexDigit,
                          scalars[i + 2].properties.isASCIIHexDigit else { return true }
                }
                return false
            }
            func invalidScheme(_ text: String) -> Bool {
                guard let colon = text.firstIndex(of: ":"),
                      !text[..<colon].contains(where: { "/?#".contains($0) }) else { return false }
                let scheme = text[..<colon]
                guard let first = scheme.first, first.isASCII, first.isLetter else { return true }
                return !scheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
            }
            if invalidScheme(relative) || malformedEscape(relative) {
                throw XDMError(.FORG0002, "fn:resolve-uri: \"\(relative)\" is not a valid URI reference")
            }
            if !URIReference.hasScheme(relative), !base.isEmpty,
               !URIReference.hasScheme(base) || base.contains("#") || invalidScheme(base) || malformedEscape(base) {
                throw XDMError(.FORG0002, "fn:resolve-uri: the base \"\(base)\" is not an absolute URI without a fragment")
            }
            // An ABSOLUTE relative-part needs no base at all — which is
            // why the base being empty is only an error when it is
            // actually needed.
            if let resolved = resolveURI(relative, against: base) {
                return [.atomic(.anyURI(resolved))]
            }
            throw XDMError(.FONS0005,
                           "fn:resolve-uri: no base URI to resolve \"\(relative)\" against")
        },
        FunctionEntry(localName: "current", minArity: 0, maxArity: 0) { _, env in
            // Outside a template rule there is no current node and the
            // context item stands in — which is what the XSLT spec
            // says an expression outside a rule sees.
            if let item = env.currentItem { return [item] }
            if let node = env.currentNode { return [.node(node)] }
            return env.contextItem.map { [$0] } ?? []
        },
        // XSLT 3.0 §18.1.3: true when the resource can be retrieved and is
        // well-formed "at least as far as the end of the first element
        // start tag"; the empty sequence is false. The CL engine's rule
        // (fn:|stream-available|): the octets up to that tag, closed, are
        // parsed (plan-0028 S3).
        FunctionEntry(localName: "stream-available", minArity: 1, maxArity: 1) { args, env in
            guard let atom = try args[0].singletonAtomic(), let loader = env.textResources else {
                return [.atomic(.boolean(false))]
            }
            let uri = resolveURI(Item.atomic(atom).stringValue, against: env.staticBaseURI)
                ?? Item.atomic(atom).stringValue
            guard let resource = try? loader(uri), let text = try? resource.decode(requested: nil) else {
                return [.atomic(.boolean(false))]
            }
            return [.atomic(.boolean(streamablePrefixParses(text)))]
        },
        // XSLT 3.0 §20.4.2-3: the unparsed entity NAME of the document
        // holding $doc (else the context node), its system identifier
        // resolved against the document's base URI, or its public id; ""
        // for no such entity. XTDE1370 with no node to find the document
        // from, XTDE1380 when its root is not a document (plan-0028 S3).
        FunctionEntry(localName: "unparsed-entity-uri", minArity: 1, maxArity: 2) { args, env in
            guard let (entity, document) = try unparsedEntity(args, env) else { return [.atomic(.anyURI(""))] }
            let resolved = baseURI(of: document).flatMap { resolveURI(entity.systemID, against: $0) }
                ?? entity.systemID
            return [.atomic(.anyURI(resolved))]
        },
        FunctionEntry(localName: "unparsed-entity-public-id", minArity: 1, maxArity: 2) { args, env in
            guard let (entity, _) = try unparsedEntity(args, env) else { return [.atomic(.string(""))] }
            return [.atomic(.string(entity.publicID ?? ""))]
        },
        // XSLT 3.0 §25.3.1: the current output URI, the empty sequence
        // when it is absent; XSLT's, not XPath's (plan-0028 S3)
        FunctionEntry(localName: "current-output-uri", minArity: 0, maxArity: 0) { _, env in
            guard env.isXSLT else {
                throw XDMError(.XPST0017, "fn:current-output-uri is XSLT's (XSLT 3.0 §25.3.1), "
                               + "not in an XPath static context")
            }
            return env.currentOutputURI.map { [.atomic(.anyURI($0))] } ?? []
        },
        FunctionEntry(localName: "current-group", minArity: 0, maxArity: 0) { _, env in
            env.currentGroup
        },
        FunctionEntry(localName: "current-grouping-key", minArity: 0, maxArity: 0) { _, env in
            env.currentGroupingKey
        },
        // XSLT 3.0 §15.6.1-2: the current merge group, all of it or one
        // named source's part, and the current merge key
        FunctionEntry(localName: "current-merge-group", minArity: 0, maxArity: 1) { args, env in
            guard let group = env.currentMergeGroup else {
                throw XDMError(ErrorCode("XTDE3480"), "fn:current-merge-group: there is no current merge group")
            }
            guard let name = args.first else { return group.flatMap(\.items) }
            let wanted = name.map(\.stringValue).joined()
            let parts = group.filter { $0.source == wanted }
            guard !parts.isEmpty || env.currentMergeSourceNames.contains(wanted) else {
                throw XDMError(ErrorCode("XTDE3490"),
                               "fn:current-merge-group: \"\(wanted)\" names no merge source of this xsl:merge")
            }
            return parts.flatMap(\.items)
        },
        FunctionEntry(localName: "current-merge-key", minArity: 0, maxArity: 0) { _, env in
            guard let key = env.currentMergeKey else {
                throw XDMError(ErrorCode("XTDE3510"), "fn:current-merge-key: there is no current merge key")
            }
            return key.map(Item.atomic)
        },
        FunctionEntry(localName: "xml-to-json", minArity: 1, maxArity: 2) { args, _ in
            guard let first = args[0].first else { return [] }
            guard case .node(let node) = first else {
                throw XDMError(.FOJS0006, "fn:xml-to-json expects a node")
            }
            return [.atomic(.string(try XMLToJSON.convert(
                node, options: try OptionMap(args.count > 1 ? args[1] : nil))))]
        },
        // F&O 3.1 §9.8.4, the date formatting functions, and §4.6.1: one
        // body each, the pictures read by DateTimePicture / IntegerPicture.
        FunctionEntry(localName: "format-dateTime", minArity: 2, maxArity: 5) { args, env in
            try formatDateTime(args, .dateTime, env)
        },
        FunctionEntry(localName: "format-date", minArity: 2, maxArity: 5) { args, env in
            try formatDateTime(args, .date, env)
        },
        FunctionEntry(localName: "format-time", minArity: 2, maxArity: 5) { args, env in
            try formatDateTime(args, .time, env)
        },
        FunctionEntry(localName: "format-integer", minArity: 2, maxArity: 3) { args, _ in
            // "If $value is an empty sequence, the function returns a
            // zero-length string." $lang chooses the words' language.
            let picture = try IntegerPicture.parse(optionalString(args[1]) ?? "")
            guard let first = args[0].first, case .atomic(.number(.integer(let value))) = first else {
                return [.atomic(.string(""))]
            }
            let requested = args.count > 2 ? optionalString(args[2]) : nil
            if case .words(let wordCase) = picture.token, let words = cldrWords(value, picture, wordCase, requested) {
                return [.atomic(.string(words))]
            }
            let language = NumberingLanguages.named(requested).language
            return [.atomic(.string(picture.render(value, language: language)))]
        },
        // F&O 3.1 §14.5.2-§14.5.4, over the loaders' dm:is-id / dm:is-idrefs.
        FunctionEntry(localName: "id", minArity: 1, maxArity: 2) { args, env in
            IDLookup.elements(withIDs: IDLookup.candidateIDREFs(args[0]),
                              in: try IDLookup.targetDocument(args, env, "id")).map(Item.node)
        },
        FunctionEntry(localName: "element-with-id", minArity: 1, maxArity: 2) { args, env in
            IDLookup.elements(withIDs: IDLookup.candidateIDREFs(args[0]),
                              in: try IDLookup.targetDocument(args, env, "element-with-id"),
                              elementIDOwnedByParent: true).map(Item.node)
        },
        FunctionEntry(localName: "idref", minArity: 1, maxArity: 2) { args, env in
            IDLookup.referencing(args[0], in: try IDLookup.targetDocument(args, env, "idref"))
                .map(Item.node)
        },
        FunctionEntry(localName: "json-to-xml", minArity: 1, maxArity: 2) { args, env in
            // F&O 3.1 §17.5.3. "If $json-text is an empty sequence, the
            // function returns the empty sequence." The document's base URI
            // is "taken from the static base URI of the function call".
            guard let text = try args[0].singletonAtomic() else { return [] }
            let document = try JSONToXML.convert(
                Item.atomic(text).stringValue,
                try JSONToXML.Options(try OptionMap(args.count > 1 ? args[1] : nil)))
            document.baseURI = env.staticBaseURI.isEmpty ? nil : env.staticBaseURI
            return [.node(document)]
        },
        FunctionEntry(localName: "system-property", minArity: 1, maxArity: 1) { args, env in
            guard let atom = try args[0].singletonAtomic() else {
                throw XDMError(.XTDE1390,
                               "fn:system-property requires one atomic argument")
            }
            // The argument is a lexical QName resolved against the
            // STATIC context (XSLT 3.0 §20.4.4). Q{uri}local is accepted too —
            // the suite uses it for vendor-private properties, which
            // answer "" here as every unknown property does.
            let (uri, local) = try staticQName(Item.atomic(atom).stringValue, env,
                                               defaultNamespace: "", error: .XTDE1390,
                                               function: "system-property")
            guard uri == xsltNamespace else { return [.atomic(.string(""))] }
            return [.atomic(.string(SystemProperties.xslt[local] ?? ""))]
        },
        // XSLT 3.0 §20.2.2 (function-available): "true if and only if
        // there is an available function whose name matches the value of
        // the $function-name argument" (and, with $arity, whose arity is
        // $arity). A function the engine declares without implementing
        // is not available (`arities` keeps implemented rows only); in a
        // static expression the space is the built-ins, as §9.7 says.
        // An unprefixed name is in the default function namespace.
        FunctionEntry(localName: "function-available", minArity: 1, maxArity: 2) { args, env in
            guard let atom = try args[0].singletonAtomic() else {
                throw XDMError(ErrorCode("XTDE1400"),
                               "fn:function-available requires one atomic argument")
            }
            let (uri, local) = try staticQName(Item.atomic(atom).stringValue, env,
                                               defaultNamespace: fnNamespace,
                                               error: ErrorCode("XTDE1400"),
                                               function: "function-available")
            let arities = env.functions.arities(namespace: uri, localName: local)
            guard args.count == 2 else { return [.atomic(.boolean(!arities.isEmpty))] }
            guard let wanted = try args[1].singletonAtomic(),
                  case .number(.integer(let n)) = wanted, let arity = n.intValue else {
                throw XDMError(.XPTY0004, "fn:function-available: $arity must be an xs:integer")
            }
            return [.atomic(.boolean(arities.contains { $0.accepts(arity) }))]
        },
        // F&O 3.1 §16.1.1: "Returns the function having a given name and
        // arity, if there is one"; "Otherwise ... the function returns the
        // empty sequence." The item is the one `NAME#ARITY` evaluates to:
        // the same resolution, the same `functionItem`, so the two cannot
        // differ on which functions exist.
        FunctionEntry(localName: "function-lookup", minArity: 2, maxArity: 2) { args, env in
            guard let name = try args[0].singletonAtomic(), case .qName(let q) = name else {
                throw XDMError(.XPTY0004, "fn:function-lookup: $name must be one xs:QName")
            }
            guard let wanted = try args[1].singletonAtomic(),
                  case .number(.integer(let n)) = wanted, let arity = n.intValue else {
                throw XDMError(.XPTY0004, "fn:function-lookup: $arity must be an xs:integer")
            }
            guard let id = env.functions.resolve(namespace: q.namespaceURI,
                                                 localName: q.localName, arity: arity) else {
                return []
            }
            return [.function(FunctionLibrary.functionItem(id, arity: arity, env))]
        },
        // XSLT 3.0 §24.2.2 (element-available): an XSLT-namespace name is
        // available iff `XSLTElements` has an implemented row for it; "If
        // the expanded QName has a null namespace URI, the element-available
        // function will return false"; this engine has no extension
        // instructions, so any other namespace is false. An unprefixed name
        // is in the default (element) namespace: "If there is a default
        // namespace in scope, then it is used". XTDE1440 for a string that
        // is not an EQName or a prefix not in scope.
        FunctionEntry(localName: "element-available", minArity: 1, maxArity: 1) { args, env in
            guard let atom = try args[0].singletonAtomic() else {
                throw XDMError(.XTDE1440, "fn:element-available requires one atomic argument")
            }
            let (uri, local) = try staticQName(Item.atomic(atom).stringValue, env,
                                               defaultNamespace: env.staticNamespaces[""] ?? "",
                                               error: .XTDE1440, function: "element-available")
            return [.atomic(.boolean(uri == xsltNamespace && XSLTElements.role(local) != nil))]
        },
        // With no focus (no context item: top level, or inside an inline
        // function) there is no position or size: XPDY0002.
        FunctionEntry(localName: "position", minArity: 0, maxArity: 0) { _, env in
            guard env.contextItem != nil else { throw XDMError(.XPDY0002, "fn:position() with no focus") }
            return [.atomic(.number(.integer(BigInt(env.contextPosition))))]
        },
        FunctionEntry(localName: "last", minArity: 0, maxArity: 0) { _, env in
            guard env.contextItem != nil else { throw XDMError(.XPDY0002, "fn:last() with no focus") }
            return [.atomic(.number(.integer(BigInt(env.contextSize))))]
        },
    ]

    /// A lexical QName or EQName given as a STRING (the XSLT functions'
    /// name arguments), resolved against the static namespaces; an
    /// unprefixed name is in DEFAULTNAMESPACE. ERROR when a prefix is
    /// not in scope or the string is not a name.
    static func staticQName(_ lexical: String, _ env: XPathEnvironment,
                            defaultNamespace: String, error: ErrorCode,
                            function: String) throws -> (uri: String, local: String) {
        let name = lexical.trimmingCharacters(in: .whitespacesAndNewlines)
        // "does not evaluate to a string that is a valid EQName" (XTDE1390,
        // XTDE1400, XTDE1440 alike): every part an NCName, judged here
        // before any lookup (extension-functions-0103: `test:foo?`)
        func refuse() -> XDMError {
            XDMError(error, "fn:\(function): \"\(lexical)\" is not an EQName")
        }
        if name.hasPrefix("Q{"), let close = name.firstIndex(of: "}") {
            let local = String(name[name.index(after: close)...])
            guard XMLNameChars.isNCName(local) else { throw refuse() }
            return (String(name[name.index(name.startIndex, offsetBy: 2)..<close]), local)
        }
        let parts = name.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.allSatisfy({ XMLNameChars.isNCName(String($0)) }) else { throw refuse() }
        guard let colon = name.firstIndex(of: ":") else { return (defaultNamespace, name) }
        let prefix = String(name[name.startIndex..<colon])
        // the environment's bindings over the predeclared ones, as the
        // parser binds them (an environment built without a stylesheet
        // carries none of its own)
        guard let bound = env.staticNamespaces[prefix]
                ?? XPathParser.predeclaredNamespaces[prefix] else {
            throw XDMError(error, "fn:\(function): prefix \(prefix) is not in scope")
        }
        return (bound, String(name[name.index(after: colon)...]))
    }

    /// The collation URI at POSITION, when supplied.
    static func collationURI(_ args: [XDMSequence], at position: Int) -> String? {
        guard args.count > position else { return nil }
        return optionalString(args[position])
    }

    /// The collation a function call uses: the $collation argument
    /// when given and non-empty, else the DEFAULT collation of the
    /// static context the call was written in (`env.defaultCollation`,
    /// codepoint unless a stamp says otherwise). F&O 3.1 §5.3.5:
    /// "explicit else default", decided once here.
    static func collation(_ args: [XDMSequence], at position: Int,
                          _ env: XPathEnvironment) throws -> Collation {
        guard let uri = collationURI(args, at: position), !uri.isEmpty else {
            return env.defaultCollation
        }
        return try Collation.resolve(uri, base: env.staticBaseURI)
    }

    // MARK: - F&O 3.1 §9 and §8 Date, time and duration

    private static let temporal: [FunctionEntry] = [
        // The three current-* functions read the CONTEXT, never the
        // clock: F&O requires every call in one execution to agree,
        // and the value was captured when the environment was made.
        FunctionEntry(localName: "current-dateTime", minArity: 0, maxArity: 0) { _, env in
            [.atomic(.dateTime(env.currentDateTime))]
        },
        FunctionEntry(localName: "current-date", minArity: 0, maxArity: 0) { _, env in
            [.atomic(.date(env.currentDateTime.asDate))]
        },
        FunctionEntry(localName: "current-time", minArity: 0, maxArity: 0) { _, env in
            [.atomic(.time(env.currentDateTime.asTime))]
        },
        FunctionEntry(localName: "implicit-timezone", minArity: 0, maxArity: 0) { _, env in
            [.atomic(.duration(XSDDuration(kind: .dayTimeDuration,
                                           seconds: Decimal(env.implicitTimezone * 60))))]
        },

        // F&O 3.1 §9.6 adjust-*-to-timezone. Three cases, and the third is
        // the one that surprises people:
        //   - no second argument  -> use the implicit timezone
        //   - second argument ()  -> REMOVE the timezone, keeping the
        //                            local value unchanged
        //   - otherwise           -> convert to that timezone, so the
        //                            value denotes the same instant
        // Attaching a timezone to a value that had none does NOT
        // shift it; converting one that had a timezone does.
        adjust("adjust-dateTime-to-timezone") { value, tz in
            guard case .dateTime(let v) = value else { return nil }
            return .dateTime(try adjusted(v, to: tz))
        },
        adjust("adjust-date-to-timezone") { value, tz in
            guard case .date(let v) = value else { return nil }
            let asDateTime = XSDDateTime(year: v.year, month: v.month, day: v.day,
                                         timezone: v.timezone)
            return .date(try adjusted(asDateTime, to: tz).asDate)
        },
        adjust("adjust-time-to-timezone") { value, tz in
            guard case .time(let v) = value else { return nil }
            let onReferenceDay = XSDDateTime(year: 1972, month: 12, day: 31,
                                             hour: v.hour, minute: v.minute,
                                             second: v.second, timezone: v.timezone)
            return .time(try adjusted(onReferenceDay, to: tz).asTime)
        },

        // Component extractors. Each returns the EMPTY SEQUENCE for an
        // empty argument rather than raising — the pervasive optional
        // rule for this family.
        component("year-from-dateTime") { .integer(BigInt($0.year)) },
        component("month-from-dateTime") { .integer(BigInt($0.month)) },
        component("day-from-dateTime") { .integer(BigInt($0.day)) },
        component("hours-from-dateTime") { .integer(BigInt($0.hour)) },
        component("minutes-from-dateTime") { .integer(BigInt($0.minute)) },
        component("seconds-from-dateTime") { .decimal($0.second) },

        dateComponent("year-from-date") { .integer(BigInt($0.year)) },
        dateComponent("month-from-date") { .integer(BigInt($0.month)) },
        dateComponent("day-from-date") { .integer(BigInt($0.day)) },

        timeComponent("hours-from-time") { .integer(BigInt($0.hour)) },
        timeComponent("minutes-from-time") { .integer(BigInt($0.minute)) },
        timeComponent("seconds-from-time") { .decimal($0.second) },

        // timezone-from-* returns a dayTimeDuration, or empty when the
        // value has no timezone — which is why absent had to be a
        // distinct state rather than zero.
        FunctionEntry(localName: "timezone-from-dateTime", minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .dateTime(let v) = atom.primitive else {
                throw XDMError(.XPTY0004, "fn:timezone-from-dateTime requires xs:dateTime")
            }
            return timezoneDuration(v.timezone)
        },
        FunctionEntry(localName: "timezone-from-date", minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .date(let v) = atom else {
                throw XDMError(.XPTY0004, "fn:timezone-from-date requires xs:date")
            }
            return timezoneDuration(v.timezone)
        },
        FunctionEntry(localName: "timezone-from-time", minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .time(let v) = atom else {
                throw XDMError(.XPTY0004, "fn:timezone-from-time requires xs:time")
            }
            return timezoneDuration(v.timezone)
        },

        // Duration component extractors. The sign belongs to the
        // duration as a whole, so every component carries it.
        durationComponent("years-from-duration") { abs($0.months) / 12 * ($0.isNegative ? -1 : 1) },
        durationComponent("months-from-duration") { abs($0.months) % 12 * ($0.isNegative ? -1 : 1) },
        // Whole seconds through `wholePartAsInt`, not Int(truncating:): a
        // quotient like 1339199 / 86400 has 38 digits, and
        // NSDecimalNumber's Int answers 0 past about 18 (plan-0019 S4:
        // days-from-duration was 0 for every duration).
        durationComponent("days-from-duration") {
            ((abs($0.seconds).wholePartAsInt ?? 0) / 86_400) * ($0.isNegative ? -1 : 1)
        },
        durationComponent("hours-from-duration") {
            ((abs($0.seconds).wholePartAsInt ?? 0) % 86_400 / 3600) * ($0.isNegative ? -1 : 1)
        },
        durationComponent("minutes-from-duration") {
            ((abs($0.seconds).wholePartAsInt ?? 0) % 3600 / 60) * ($0.isNegative ? -1 : 1)
        },
    ]

    /// Builds one adjust-*-to-timezone entry. The three differ only
    /// in which value type they accept and return.
    private static func adjust(
        _ name: String,
        _ apply: @escaping @Sendable (AtomicValue, TimezoneOffset?) throws -> AtomicValue?
    ) -> FunctionEntry {
        FunctionEntry(localName: name, minArity: 1, maxArity: 2) { args, env in
            guard let value = try args[0].singletonAtomic() else { return [] }
            let timezone: TimezoneOffset?
            if args.count > 1 {
                // An EMPTY second argument means "remove the
                // timezone", which is why this cannot be an optional
                // with a default — absent and empty differ.
                if args[1].isEmpty {
                    timezone = nil
                } else {
                    guard let atom = try args[1].singletonAtomic(),
                          case .duration(let d) = atom else {
                        throw XDMError(.XPTY0004,
                                       "fn:\(name) timezone must be an xs:dayTimeDuration")
                    }
                    timezone = try timezoneMinutes(from: d)
                }
            } else {
                timezone = env.implicitTimezone
            }
            guard let result = try apply(value, timezone) else {
                throw XDMError(.XPTY0004, "fn:\(name) applied to the wrong type")
            }
            return [.atomic(result)]
        }
    }

    /// A timezone offset from a dayTimeDuration, validated.
    private static func timezoneMinutes(from duration: XSDDuration) throws -> TimezoneOffset {
        let seconds = NSDecimalNumber(decimal: duration.seconds).doubleValue
        guard duration.months == 0,
              seconds.truncatingRemainder(dividingBy: 60) == 0,
              abs(seconds) <= 14 * 3600 else {
            throw XDMError(.FODT0003,
                           "timezone must be a whole number of minutes within ±PT14H")
        }
        return Int(seconds / 60)
    }

    /// Attach, convert, or remove — see the comment at the call sites.
    private static func adjusted(_ value: XSDDateTime,
                                 to timezone: TimezoneOffset?) throws -> XSDDateTime {
        guard let timezone else {
            var stripped = value
            stripped.timezone = nil          // local value unchanged
            return stripped
        }
        guard let existing = value.timezone else {
            var attached = value
            attached.timezone = timezone     // no shift: it had none
            return attached
        }
        var shifted = try DateTimeArithmetic.addingSeconds(
            Decimal((timezone - existing) * 60), to: value)
        shifted.timezone = timezone
        return shifted
    }

    private static func timezoneDuration(_ offset: TimezoneOffset?) -> XDMSequence {
        guard let offset else { return [] }
        return [.atomic(.duration(XSDDuration(kind: .dayTimeDuration,
                                              seconds: Decimal(offset * 60))))]
    }

    private static func component(_ name: String,
                                  _ extract: @escaping @Sendable (XSDDateTime) -> XSDNumber)
        -> FunctionEntry {
        FunctionEntry(localName: name, minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .dateTime(let value) = atom.primitive else {
                throw XDMError(.XPTY0004, "fn:\(name) requires xs:dateTime")
            }
            return [.atomic(.number(extract(value)))]
        }
    }

    private static func dateComponent(_ name: String,
                                      _ extract: @escaping @Sendable (XSDDate) -> XSDNumber)
        -> FunctionEntry {
        FunctionEntry(localName: name, minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .date(let value) = atom else {
                throw XDMError(.XPTY0004, "fn:\(name) requires xs:date")
            }
            return [.atomic(.number(extract(value)))]
        }
    }

    private static func timeComponent(_ name: String,
                                      _ extract: @escaping @Sendable (XSDTime) -> XSDNumber)
        -> FunctionEntry {
        FunctionEntry(localName: name, minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .time(let value) = atom else {
                throw XDMError(.XPTY0004, "fn:\(name) requires xs:time")
            }
            return [.atomic(.number(extract(value)))]
        }
    }

    private static func durationComponent(_ name: String,
                                          _ extract: @escaping @Sendable (XSDDuration) -> Int)
        -> FunctionEntry {
        FunctionEntry(localName: name, minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .duration(let value) = atom else {
                throw XDMError(.XPTY0004, "fn:\(name) requires a duration")
            }
            return [.atomic(.number(.integer(BigInt(extract(value)))))]
        }
    }

    // MARK: - Numeric helpers

    /// The lenient cast fn:number performs: anything that looks like a
    /// double becomes one, everything else becomes NaN. Never raises.
    private static func castToDouble(_ value: AtomicValue) -> XSDNumber {
        switch value {
        case .number(let n):
            // A CAST, not a pass-through. fn:number returns xs:double
            // for every input, so an xs:int argument comes back as
            // -2.147483648E9 rather than -2147483648 — and answers
            // `instance of xs:double` with true, which three corpus
            // cases ask directly.
            return .double(n.asDoublePublic)
        case .boolean(let b):
            return .double(b ? 1 : 0)
        case .anyURI:
            // xs:anyURI is NOT in the cast-to-double lattice, so the
            // cast fails and fn:number is NaN — even for xs:anyURI("1"),
            // which looks numeric and is not. Treating it as a string
            // made this the one type where fn:number invented a value.
            return .double(.nan)
        case .string(let s), .untypedAtomic(let s):
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            // XSD spells the infinities without a sign word; Swift's
            // Double parser accepts "inf" but not "INF".
            switch trimmed {
            case "INF": return .double(.infinity)
            case "-INF": return .double(-.infinity)
            case "NaN": return .double(.nan)
            default: return .double(Double(trimmed) ?? .nan)
            }
        case .derived(let base, _):
            return castToDouble(base)
        case .qName, .dateTime, .date, .time, .gregorian, .duration:
            // fn:number casts to xs:double; none of these has such a
            // cast, so NaN — which is fn:number's answer to every
            // failed cast, not a special case for them.
            return .double(.nan)
        }
    }

    /// Number words from CLDR's rules (CLDRRBNF) for any language CLDR has
    /// them for but English, as the CL engine's INT-WORDS-IN-LANGUAGE
    /// chooses: English WITHOUT a private-use code keeps its own table
    /// (the catalogues' "one hundred and one", not CLDR's), and a language
    /// with no CLDR rules is answered by the caller. The rule set from the
    /// modifier's detail (o(-er), o(%spellout-ordinal-masculine)), a Saxon
    /// code (`it-x-som'), or the default; cased by the token (plan-0026 S4).
    ///
    /// |value| is taken from the Int64, not as `value.magnitude.int64Value':
    /// swiftc 6.2.3 -O (ConditionForwarding) moves the switch on the
    /// temporary BigInt's storage past the temporary's end and aborts the
    /// build (plan-0068 F1; plan-0071 S3, its reproducer beside the record).
    /// The same answer for every value: a BigInt that is no Int64 has no
    /// Int64 magnitude, and Int64.min's (2^63) is no Int.
    static func cldrWords(_ value: BigInt, _ picture: IntegerPicture, _ wordCase: IntegerPicture.WordCase,
                          _ language: String?) -> String? {
        guard let language, !language.isEmpty, let n = value.int64Value.flatMap({ Int(exactly: $0.magnitude) })
        else { return nil }
        let (locale, code) = CLDRRBNF.locale(for: language)
        guard let locale, code != nil || !language.lowercased().hasPrefix("en"),
              let set = CLDRRBNF.ruleSet(for: locale, ordinal: picture.ordinal, detail: picture.detail, code: code),
              let words = CLDRRBNF.format(n, locale: locale, ruleSet: set) else { return nil }
        let cased: String
        switch wordCase {
        case .lower: cased = words
        case .upper: cased = CLDRRBNF.upcased(words)
        case .title: cased = CLDRRBNF.titleCased(words)
        }
        return (value.isNegative ? "-" : "") + cased
    }

    /// fn:format-dateTime / -date / -time (F&O 3.1 §9.8.4): "If $value is
    /// the empty sequence, the function returns the empty sequence. Calling
    /// the two-argument form ... is equivalent to calling the five-argument
    /// form with each of the last three arguments set to an empty sequence."
    /// The argument conventions have already checked the value's type. $place
    /// is an IANA zone of DateTimePicture.places, or the default place.
    static func formatDateTime(_ args: [XDMSequence], _ kind: DateTimePicture.Moment.Kind,
                               _ env: XPathEnvironment) throws -> XDMSequence {
        guard let first = args[0].first, case .atomic(let value) = first else { return [] }
        let picture = stringOrEmpty(args[1])
        let language = args.count > 2 ? optionalString(args[2]) : nil
        let calendar = args.count > 3 ? optionalString(args[3]) : nil
        let place = args.count > 4 ? optionalString(args[4]) : nil
        return [.atomic(.string(try DateTimePicture.format(
            value, as: kind, picture: picture, language: language, calendar: calendar,
            place: place, namespaces: env.staticNamespaces)))]
    }

    /// A single function item, or XPTY0004.
    ///
    /// Maps and arrays ARE function items and are callable, so they
    /// are accepted here and wrapped — `fn:for-each($seq, $map)` is
    /// legal and looks each item up.
    static func requireFunction(_ argument: XDMSequence,
                                _ who: String) throws -> XDMFunction {
        guard argument.count == 1 else {
            throw XDMError(.XPTY0004, "\(who) requires a single function item")
        }
        switch argument[0] {
        case .function(let f):
            return f
        case .map(let m):
            return XDMFunction(name: nil, arity: 1) { arguments in
                guard let key = arguments[0].first, case .atomic(let atom) = key else {
                    throw XDMError(.XPTY0004, "a map key must be an atomic value")
                }
                return m.get(atom) ?? []
            }
        case .array(let a):
            return XDMFunction(name: nil, arity: 1) { arguments in
                guard let position = try arguments[0].singletonAtomic(),
                      case .number(.integer(let index)) = position.primitive,
                      let offset = index.intValue else {
                    throw XDMError(.XPTY0004, "an array position must be an xs:integer")
                }
                return try a.get(offset)
            }
        default:
            throw XDMError(.XPTY0004, "\(who) requires a function item")
        }
    }

    /// The context item as a string, or XPDY0002.
    static func contextString(_ env: XPathEnvironment, _ who: String) throws -> String {
        guard let item = env.contextItem else {
            throw XDMError(.XPDY0002, "\(who)() with no context item")
        }
        return item.stringValue
    }

    /// fn:round, F&O 3.1 §4.4.4.
    ///
    /// Halves go toward POSITIVE INFINITY — "if two such values are
    /// equally near, the one whose value is larger" — which is NOT the
    /// same as away from zero. fn:round(-2.5) is -2, while Swift's
    /// .toNearestOrAwayFromZero answers -3.
    ///
    /// Exact types also stay exact. The previous version returned a
    /// decimal unchanged whenever the precision was non-negative, so
    /// fn:round(35.425, 2) answered 35.425 — the precision argument
    /// only did anything for floating point and for negative
    /// precisions.
    /// `halfToEven` selects round-half-to-even instead. The two
    /// FUNCTIONS stay separate at their call sites — they are
    /// genuinely different rules — but the PRECISION scaling is the
    /// same arithmetic, and duplicating it is how round-half-to-even
    /// kept the exact-decimal bug after fn:round was fixed.
    static func roundHalfTowardPositiveInfinity(_ n: XSDNumber,
                                                precision: Double,
                                                halfToEven: Bool = false,
                                                mode: String? = nil) -> XSDNumber {
        func halfUp(_ x: Double) -> Double {
            if let mode { return rounded(x, mode: mode) }
            return halfToEven ? x.rounded(.toNearestOrEven) : (x + 0.5).rounded(.down)
        }
        func halfUp(_ x: Decimal) -> Decimal {
            if let mode { return rounded(x, mode: mode) }
            var input = halfToEven ? x : x + Decimal(string: "0.5")!
            var result = Decimal()
            NSDecimalRound(&result, &input, 0, halfToEven ? .bankers : .down)
            return result
        }
        /// Scale by a power of ten EXACTLY, which is the whole reason
        /// the decimal path cannot borrow the double one.
        func scaled(_ value: Decimal, by power: Int) -> Decimal {
            var input = value, result = Decimal()
            NSDecimalMultiplyByPowerOf10(&result, &input, Int16(clamping: power), .plain)
            return result
        }
        // F&O 3.1 §4.4.4 again: for float and double, "if the value is
        // negative zero, or negative and greater than -0.5, the result
        // is negative zero". floor(x + 0.5) is the right half rule but
        // it computes +0 for both, and the corpus asserts the SIGN —
        // round(-0.101) is -0. Rounding half toward +INF and keeping
        // the sign of a zero result are two separate rules, and doing
        // only the first cost 49 cases that had been passing.
        func signedZero(_ result: Double, from original: Double) -> Double {
            (result == 0 && original.sign == .minus) ? -0.0 : result
        }

        let exponent = Int(min(max(precision, -32768), 32767))
        /// D at PRECISION. Past 2^53 after scaling there are no fractional
        /// digits left to round, and a scale that overflows (10^4294967296:
        /// cbcl-round-half-to-even-001 read NaN) or underflows is answered
        /// without it: D itself, or a zero of D's sign.
        func roundedDouble(_ d: Double) -> Double {
            // an explicit 4.0 $mode rounds the double's EXACT value, as the
            // CL engine's rational does: its decimal expansion to 38
            // significant digits decides an exact half where the scaled
            // binary product cannot (-0.015 is below the half)
            if mode != nil, Swift.abs(precision) <= 300,
               let exact = Decimal(string: String(format: "%.37e", d)) {
                let r = scaled(halfUp(scaled(exact, by: exponent)), by: -exponent)
                return signedZero(Double("\(r)") ?? d, from: d)
            }
            let scale = pow(10.0, precision)
            if scale == 0 { return signedZero(0, from: d) }
            let product = d * scale
            if !product.isFinite || Swift.abs(product) >= 9_007_199_254_740_992 { return d }
            return signedZero(halfUp(product) / scale, from: d)
        }

        switch n {
        case .double(let d):
            guard d.isFinite else { return n }
            return .double(roundedDouble(d))
        case .float(let f):
            guard f.isFinite else { return n }
            return .float(Float(roundedDouble(Double(f))))
        case .decimal(let d):
            // A precision at or past the value's own fractional digits
            // changes nothing — and 10^4294967296 overflows Decimal
            // (cbcl-round-half-to-even-012: NaN; plan-0026 S4).
            if precision >= Double(max(0, -Int(d.exponent))) { return n }
            if precision < -40 { return .decimal(0) }
            return .decimal(scaled(halfUp(scaled(d, by: exponent)), by: -exponent))
        case .integer(let i):
            // A non-negative precision cannot change an integer, and a
            // negative one rounds to a multiple of a power of ten.
            guard exponent < 0 else { return n }
            let base = i.exactDecimal ?? Decimal(i.doubleValue)
            let rounded = scaled(halfUp(scaled(base, by: exponent)), by: -exponent)
            return .integer(BigInt(decimal: "\(rounded)") ?? i)
        }
    }

    /// spec:fn-40#func-round “fn:round”'s $mode, the nine rules: "floor … ceiling …
    /// toward-zero … away-from-zero" for every value, and "half-to-floor …
    /// half-to-ceiling … half-toward-zero … half-away-from-zero …
    /// half-to-even", which differ only where the value is exactly midway
    /// and otherwise go to the nearest integer (plan-0046 S6).
    static func rounded(_ x: Double, mode: String) -> Double {
        let half = x - x.rounded(.down) == 0.5
        switch mode {
        case "floor": return x.rounded(.down)
        case "ceiling": return x.rounded(.up)
        case "toward-zero": return x.rounded(.towardZero)
        case "away-from-zero": return x.rounded(.awayFromZero)
        case "half-to-floor": return half ? x.rounded(.down) : x.rounded(.toNearestOrAwayFromZero)
        case "half-toward-zero": return half ? x.rounded(.towardZero) : x.rounded(.toNearestOrAwayFromZero)
        case "half-away-from-zero": return x.rounded(.toNearestOrAwayFromZero)
        case "half-to-even": return x.rounded(.toNearestOrEven)
        default: return half ? x.rounded(.up) : x.rounded(.toNearestOrAwayFromZero)
        }
    }

    static func rounded(_ x: Decimal, mode: String) -> Decimal {
        func round(_ v: Decimal, _ m: NSDecimalNumber.RoundingMode) -> Decimal {
            var input = v, result = Decimal()
            NSDecimalRound(&result, &input, 0, m)
            return result
        }
        let floor = round(x, .down)
        let half = x - floor == Decimal(string: "0.5")!
        let negative = x < 0
        switch mode {
        case "floor": return floor
        case "ceiling": return round(x, .up)
        case "toward-zero": return round(x, negative ? .up : .down)
        case "away-from-zero": return round(x, negative ? .down : .up)
        case "half-to-floor": return half ? floor : round(x, .plain)
        case "half-toward-zero": return half ? round(x, negative ? .up : .down) : round(x, .plain)
        case "half-away-from-zero": return round(x, .plain)
        case "half-to-even": return round(x, .bankers)
        default: return half ? round(x, .up) : round(x, .plain)
        }
    }

    private static func absolute(_ n: XSDNumber) throws -> XSDNumber {
        switch n {
        case .integer(let i): return .integer(i < 0 ? -i : i)
        case .decimal(let d): return .decimal(d < 0 ? -d : d)
        case .double(let d): return .double(Swift.abs(d))
        case .float(let f): return .float(Swift.abs(f))
        }
    }

    private static func rounding(_ n: XSDNumber,
                                 rule: FloatingPointRoundingRule) -> XSDNumber {
        switch n {
        case .integer:
            return n   // already integral
        case .decimal(let d):
            var result = Decimal()
            var input = d
            NSDecimalRound(&result, &input, 0,
                           rule == .up ? .up : (rule == .down ? .down : .plain))
            return .decimal(result)
        case .double(let d):
            return d.isNaN || d.isInfinite ? n : .double(d.rounded(rule))
        case .float(let f):
            return f.isNaN || f.isInfinite ? n : .float(f.rounded(rule))
        }
    }

    /// Half-to-even, which is what F&O 3.1 §5.4.3 and §14.1.8 use for
    /// positional arguments — distinct from `fn:round`'s half-up.
    static func roundHalfToEven(_ n: XSDNumber) -> Double {
        switch n {
        case .integer(let i): return i.doubleValue
        case .decimal(let d): return NSDecimalNumber(decimal: d).doubleValue.rounded(.toNearestOrEven)
        case .double(let d): return d.isFinite ? d.rounded(.toNearestOrEven) : d
        case .float(let f): return Double(f).rounded(.toNearestOrEven)
        }
    }
}

/// The two accumulator functions share one door (XSLT 3.0 §18.2.6,
/// §18.2.7): the argument names an accumulator, the value asked for
/// is the CONTEXT node's, and the host owns both the declarations and
/// the walk that labels every node. XTTE3360 is the REC's code for a
/// context item that is not a node; the host answers the rest —
/// XTDE3340 (no such accumulator), XTDE3362 (not applicable to this
/// tree), XTDE3350 (no value at this node), XTDE3400 (a cycle).
private func accumulatorValue(_ args: [XDMSequence], _ env: XPathEnvironment,
                              after: Bool) throws -> XDMSequence {
    let function = "fn:accumulator-\(after ? "after" : "before")"
    guard let lookup = env.accumulatorLookup else {
        throw XDMError(.XPST0017,
                       "\(function) is defined only in XSLT, where a stylesheet "
                       + "declares the accumulators")
    }
    guard case .node(let node)? = env.contextItem else {
        throw XDMError(.XTTE3360, "\(function): the context item is not a node")
    }
    return try lookup(args[0].map(\.stringValue).joined(), after, node)
}

extension FunctionLibrary {
    /// A SNAPSHOT of NODE (XSLT 3.0 §18.4): "a deep copy of N, as produced
    /// by the xsl:copy-of instruction with copy-namespaces set to yes ...
    /// with the additional property that for every ancestor of N, the copy
    /// also has a corresponding ancestor whose name, node-kind, and base
    /// URI are the same as the corresponding ancestor of N, and that has
    /// copies of the attributes, namespaces ... of the corresponding
    /// ancestor of N. But the ancestor ... has no children other than the
    /// child that is a copy of N or one of its ancestors." Declared and not
    /// implemented until plan-0028 S3 (61 XSLT30TS cases); the CL engine's
    /// %SNAPSHOT-NODE (src/fn/context.lisp) built the same spine. Nil for a
    /// namespace node, which is returned as it is. Accumulator values are
    /// not carried (copy-accumulators). The copy and its tree's root, which
    /// the caller must keep (`NodeArena`).
    static func snapshot(of node: any XDMNode) -> (copy: any XDMNode, root: TreeNode)? {
        guard node.nodeKind != .namespace else { return nil }
        var ancestors: [any XDMNode] = []
        var up = node.parent
        while let ancestor = up { ancestors.append(ancestor); up = ancestor.parent }
        // N itself: deep for anything with content; an attribute is its
        // copied parent's attribute of the same name, below
        var below: TreeNode? = node.nodeKind == .attribute
            ? nil : TreeNode.deepCopy(of: node, sealed: false)
        var copied = below
        var top = below
        for ancestor in ancestors {           // innermost first
            let shell: TreeNode
            if ancestor.nodeKind == .document {
                shell = TreeNode(kind: .document)
                shell.documentURI = (ancestor as? TreeNode)?.documentURI ?? baseURI(of: ancestor)
            } else {
                shell = TreeNode(kind: .element, name: ancestor.nodeName)
                for (prefix, uri) in ancestor.inScopeNamespaces where prefix != "xml" {
                    shell.namespaceDeclarations[prefix] = uri
                }
                for attribute in ancestor.attributes {
                    shell.addAttribute(TreeNode(kind: .attribute, name: attribute.nodeName,
                                                content: attribute.stringValue))
                }
            }
            if let below {
                shell.appendChild(below)
            } else if node.nodeKind == .attribute {
                copied = shell.attributeNodes.first {
                    $0.nodeName?.localName == node.nodeName?.localName
                        && $0.nodeName?.namespaceURI == node.nodeName?.namespaceURI
                }
            }
            below = shell
            top = shell
        }
        guard let copied, let top else { return nil }
        top.sealDocumentOrder()
        return (copied, top)
    }
}

/// The roots of trees a run's functions built and returned a node INSIDE
/// of (fn:snapshot), held for as long as the run: a TreeNode's parent link
/// is weak, so a returned inner node does not keep its ancestors alive.
/// A class, one per run, shared by every environment of it, like
/// `RegexCache`.
///
/// A tree is kept here, not by its nodes: a node that held its root while
/// the root held the node would be a strong cycle, never freed (cl
/// plan-0364 measured it: every tree built, leaked). So a node keeps its
/// tree's root alive for as long as the run that built it.
public final class NodeArena: @unchecked Sendable {
    private var roots: [TreeNode] = []
    private var kept = Set<ObjectIdentifier>()
    private let lock = NSLock()
    public init() {}
    public func keep(_ root: TreeNode) {
        lock.lock(); defer { lock.unlock() }
        if kept.insert(ObjectIdentifier(root)).inserted { roots.append(root) }
    }

    /// The root of every node of RESULT whose tree was sealed since MARK
    /// (`TreeNode.sealMark`, read before the call that returned it): what a
    /// function built and returned, or returned a node inside of —
    /// fn:parse-xml's document, whose `/a/b` would otherwise outlive it
    /// (cl plan-0364; plan-0355's fn-update-xnode-026, -075, -078).
    func keepRoots(of result: XDMSequence, sealedSince mark: Int) {
        for item in result {
            guard case .node(let node) = item, node.documentPosition >= mark else { continue }
            var top: any XDMNode = node
            while let up = top.parent { top = up }
            if let root = top as? TreeNode { keep(root) }
        }
    }
}

extension FunctionLibrary {
    /// TEXT up to the end of its first element start tag, that tag
    /// closed, parses as XML (fn:stream-available's test).
    static func streamablePrefixParses(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        var i = 0
        func starts(_ s: String) -> Bool {
            let t = Array(s.unicodeScalars)
            return i + t.count <= scalars.count && Array(scalars[i..<i + t.count]) == t
        }
        while i < scalars.count {
            if scalars[i] != "<" { i += 1; continue }
            if starts("<?") {
                while i < scalars.count, !starts("?>") { i += 1 }; i += 2; continue
            }
            if starts("<!--") {
                while i < scalars.count, !starts("-->") { i += 1 }; i += 3; continue
            }
            if starts("<!") {
                var depth = 0
                while i < scalars.count {
                    if scalars[i] == "[" { depth += 1 }
                    if scalars[i] == "]" { depth -= 1 }
                    if scalars[i] == ">" && depth <= 0 { break }
                    i += 1
                }
                i += 1; continue
            }
            // the first element start tag
            let nameStart = i + 1
            var j = nameStart
            while j < scalars.count, !" \t\r\n/>".unicodeScalars.contains(scalars[j]) { j += 1 }
            var quote: Unicode.Scalar?
            var k = j
            while k < scalars.count {
                if let q = quote { if scalars[k] == q { quote = nil } }
                else if scalars[k] == "\"" || scalars[k] == "'" { quote = scalars[k] }
                else if scalars[k] == ">" { break }
                k += 1
            }
            guard k < scalars.count else { return false }
            var prefix = String(String.UnicodeScalarView(scalars[0...k]))
            if scalars[k - 1] != "/" {
                prefix += "</" + String(String.UnicodeScalarView(scalars[nameStart..<j])) + ">"
            }
            return (try? XMLLoader.load(string: prefix)) != nil
        }
        return false
    }
}

extension FunctionLibrary {
    /// The entity fn:unparsed-entity-uri / -public-id ask for, with its
    /// document, or nil when that document declares none of that name.
    static func unparsedEntity(_ args: [XDMSequence], _ env: XPathEnvironment) throws
        -> ((systemID: String, publicID: String?), any XDMNode)? {
        guard env.isXSLT else {
            throw XDMError(.XPST0017, "the unparsed-entity functions are XSLT's (XSLT 3.0 §20.4), "
                           + "not in an XPath static context")
        }
        let name = args[0].map(\.stringValue).joined()
        let origin: Item?
        if args.count > 1 { origin = args[1].first } else { origin = env.contextItem }
        guard case .node(let node)? = origin else {
            throw XDMError(ErrorCode("XTDE1370"), "unparsed-entity: there is no node to find the document from")
        }
        var root: any XDMNode = node
        while let parent = root.parent { root = parent }
        guard root.nodeKind == .document else {
            throw XDMError(ErrorCode("XTDE1380"), "unparsed-entity: the node is not in a document")
        }
        guard let entity = (root as? TreeNode)?.unparsedEntities[name] else { return nil }
        return (entity, root)
    }
}
