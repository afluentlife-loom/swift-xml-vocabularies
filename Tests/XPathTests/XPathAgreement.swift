import Foundation
@testable import XPath
@testable import XDM

/// What one evaluation came to, in the terms the closure compiler's
/// differential compares (plan-0004 H1): a value, or an error CODE.
/// Messages are not compared; codes are what the spec and QT3 assert.
enum XPathOutcome {
    case value(XDMSequence)
    case error(String)

    static func of(_ body: () throws -> XDMSequence) -> XPathOutcome {
        do { return .value(try body()) }
        catch let error as XDMError { return .error(error.code.value) }
        catch let diagnostic as ParseDiagnostic { return .error(diagnostic.code.value) }
        catch { return .error("non-XDM error: \(type(of: error))") }
    }

    /// Nil when the two agree; otherwise what differs, first
    /// difference only.
    static func disagreement(_ a: XPathOutcome, _ b: XPathOutcome) -> String? {
        switch (a, b) {
        case (.error(let x), .error(let y)):
            return x == y ? nil : "error \(x) vs error \(y)"
        case (.value(let x), .value(let y)):
            return sequenceDisagreement(x, y)
        case (.error(let x), .value(let y)):
            return "error \(x) vs value of \(y.count) item(s)"
        case (.value(let x), .error(let y)):
            return "value of \(x.count) item(s) vs error \(y)"
        }
    }

    /// Item by item: same kind, same atomic value AND type (by its
    /// reflection, so NaN agrees with NaN and xs:short is not
    /// xs:integer), the SAME node (identity, not equal content), and
    /// maps and arrays member by member.
    /// Two values that hold the same items in another order — the most
    /// an expression whose order is IMPLEMENTATION-DEPENDENT can be held
    /// to (map:keys, map:for-each: F&O 3.1 §17.1.6, "the order … is
    /// implementation-dependent"), since a map's entries iterate in its
    /// dictionary's own order, which two equal maps need not share.
    static func isPermutation(_ a: XPathOutcome, _ b: XPathOutcome) -> Bool {
        guard case .value(let x) = a, case .value(var y) = b, x.count == y.count else { return false }
        // Atomic values: the same multiset of values-with-types, counted.
        func key(_ item: Item) -> String? {
            if case .atomic(let value) = item { return String(reflecting: value) }
            return nil
        }
        let keysX = x.compactMap(key), keysY = y.compactMap(key)
        if keysX.count == x.count, keysY.count == y.count {
            var counts: [String: Int] = [:]
            for k in keysX { counts[k, default: 0] += 1 }
            for k in keysY { counts[k, default: 0] -= 1 }
            return counts.values.allSatisfy { $0 == 0 }
        }
        // Anything else item by item, which is quadratic, so bounded: a
        // longer value that differs is reported as it is.
        guard x.count <= 2_000 else { return false }
        for item in x {
            guard let index = y.firstIndex(where: { sequenceDisagreement([item], [$0]) == nil }) else {
                return false
            }
            y.remove(at: index)
        }
        return true
    }

    static func sequenceDisagreement(_ x: XDMSequence, _ y: XDMSequence) -> String? {
        guard x.count == y.count else { return "\(x.count) item(s) vs \(y.count)" }
        for (index, (p, q)) in zip(x, y).enumerated() {
            if let difference = itemDisagreement(p, q) {
                return "item \(index + 1): \(difference)"
            }
        }
        return nil
    }

    private static func itemDisagreement(_ p: Item, _ q: Item) -> String? {
        switch (p, q) {
        case (.atomic(let a), .atomic(let b)):
            let (ra, rb) = (String(reflecting: a), String(reflecting: b))
            return ra == rb ? nil : "\(ra) vs \(rb)"
        case (.node(let a), .node(let b)):
            if a.isSameNode(as: b) { return nil }
            // A node in a tree the EVALUATION built (fn:parse-xml,
            // fn:json-to-xml …) is new on every run, so two engines
            // cannot return the same one: such nodes agree when they are
            // deep-equal. A node of the input stays judged by identity —
            // the roots are then the same tree.
            if !a.root.isSameNode(as: b.root),
               (try? FunctionLibrary.deepEqual([.node(a)], [.node(b)], .codepoint)) == true {
                return nil
            }
            return "different nodes"
        case (.map(let a), .map(let b)):
            // By KEY, not by position: a map's entries come in its
            // dictionary's order, which depends on how it was built, so
            // two equal maps built differently (map:remove after a
            // constructor, QT3 map-remove-007) iterate differently.
            guard a.count == b.count else { return "map of \(a.count) vs \(b.count)" }
            for (key, va) in a.entries {
                guard let vb = b.get(key.value) else {
                    return "map key \(String(reflecting: key.value)) missing"
                }
                if let d = sequenceDisagreement(va, vb) { return "map value: \(d)" }
            }
            return nil
        case (.array(let a), .array(let b)):
            guard a.members.count == b.members.count else { return "array lengths differ" }
            for (ma, mb) in zip(a.members, b.members) {
                if let d = sequenceDisagreement(ma, mb) { return "array member: \(d)" }
            }
            return nil
        case (.function(let a), .function(let b)):
            return a.arity == b.arity && a.name == b.name ? nil : "different function items"
        default:
            return "different item kinds"
        }
    }
}

/// One differential set's tally: how many expressions ran, how many
/// agreed, the disagreements by name, and the compiler's report summed
/// (plan-0004 H1, H4).
struct DifferentialTally {
    let set: String
    var evaluated = 0
    var agreed = 0
    var disagreements: [String] = []
    var nodes = 0
    var fallbackNodes = 0
    var folded = 0
    var fallbacks: [String: Int] = [:]
    /// IR nodes by case name: which cases the set exercised at all.
    var cases: [String: Int] = [:]

    init(_ set: String) { self.set = set }

    private mutating func count(_ ir: XPathIR) {
        cases[ir.caseName, default: 0] += 1
        for child in ir.children { count(child) }
    }

    /// Both strategies over ONE environment (one current-dateTime);
    /// returns the interpreter's outcome, the oracle's.
    @discardableResult
    mutating func run(_ label: String, _ ir: XPathIR, _ env: XPathEnvironment,
                      count report: Bool = true, unordered: Bool = false) -> XPathOutcome {
        let compiled = ir.prepared(.compile)
        if report {
            nodes += compiled.report.nodes
            fallbackNodes += compiled.report.fallbackNodes
            folded += compiled.report.folded
            for (name, n) in compiled.report.fallbacks { fallbacks[name, default: 0] += n }
            count(ir)
        }
        let oracle = XPathOutcome.of { try XPathEvaluator.eval(ir, env) }
        let candidate = XPathOutcome.of { try compiled.evaluate(env) }
        evaluated += 1
        if let difference = XPathOutcome.disagreement(oracle, candidate),
           !(unordered && XPathOutcome.isPermutation(oracle, candidate)) {
            disagreements.append("\(label): \(difference)")
        } else {
            agreed += 1
        }
        return oracle
    }

    var summary: String {
        let share = nodes == 0 ? 0 : Double(fallbackNodes) * 100 / Double(nodes)
        var lines = ["\(set): evaluated \(evaluated), agreed \(agreed), "
                     + "disagreed \(disagreements.count); IR nodes \(nodes), "
                     + "fallback nodes \(fallbackNodes) (\(String(format: "%.2f", share))%), "
                     + "folded \(folded)"]
        for (name, n) in fallbacks.sorted(by: { $0.key < $1.key }) {
            lines.append("  fallback \(name): \(n)")
        }
        lines.append("  cases exercised: \(cases.count); "
                     + cases.sorted(by: { $0.key < $1.key })
                         .map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        for d in disagreements.prefix(40) { lines.append("  DISAGREE \(d)") }
        return lines.joined(separator: "\n")
    }

    /// `XC_CASE`: run only the cases whose label contains it — the
    /// one-case selection for a disagreement under investigation.
    static func selected(_ label: String) -> Bool {
        guard let only = ProcessInfo.processInfo.environment["XC_CASE"] else { return true }
        return label.contains(only)
    }
}
