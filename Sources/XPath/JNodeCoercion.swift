import Foundation
import XDM

/// The coercion row for a JNode (plan-0053): spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”,
/// "If J is a JNode and does not match R, then each item in the
/// ·jvalue· of J is coerced to type R by applying the coercion rules
/// recursively" — its note: "The first argument of map:size does not
/// accept a JNode directly, but it does (in effect) accept a JNode that
/// encapsulates a map". The CL engine's %SPLICE-JNODES-FOR-ITEM-TYPE. Only a
/// 4.0 evaluation holds a JNode, so a 3.1 call pays one scan of its
/// arguments and finds none.
enum JNodeCoercion {
    static func holdsJNode(_ value: XDMSequence) -> Bool {
        value.contains { if case .jnode = $0 { return true } else { return false } }
    }

    /// VALUE with each JNode that ADMITS refuses replaced by its jvalue's
    /// items, recursively.
    static func splice(_ value: XDMSequence, admits: (Item) -> Bool) -> XDMSequence {
        guard holdsJNode(value) else { return value }
        var out: XDMSequence = []
        for item in value {
            if case .jnode(let j) = item, !admits(item) {
                out += splice(j.value, admits: admits)
            } else {
                out.append(item)
            }
        }
        return out
    }

    /// The arguments of a call to the built-in NAME, each JNode its declared
    /// parameter type does not admit replaced by its jvalue. The types are
    /// F&O 4.0's as the draft writes them (FunctionSignatures40): a JNode
    /// matches item(), node() (spec:xpath-40#id-generalized-node-types “Generalized Node Types”: "The type node() is
    /// equivalent to the choice type jnode() | xnode()") and jnode(…), and no
    /// other declared type (an atomic type, a map, array, function, element
    /// or record type).
    static func arguments(_ arguments: [XDMSequence], of name: QName) -> [XDMSequence] {
        guard arguments.contains(where: holdsJNode) else { return arguments }
        guard let types = declaredTypes[Key(namespace: name.namespaceURI, localName: name.localName,
                                            arity: arguments.count)] else { return arguments }
        return zip(arguments, types).map { argument, admitsJNode in
            admitsJNode ? argument : splice(argument) { _ in false }
        } + arguments.dropFirst(types.count)
    }

    private struct Key: Hashable {
        let namespace: String, localName: String, arity: Int
    }

    /// For each F&O 4.0 signature at each arity it can be called with:
    /// whether each parameter's declared type admits a JNode.
    private static let declaredTypes: [Key: [Bool]] = {
        var table: [Key: [Bool]] = [:]
        for s in FunctionSignatures40.all {
            let admits = s.parameters.map { admitsJNode($0.type) }
            let required = s.parameters.firstIndex { $0.defaultValue != nil } ?? s.parameters.count
            for arity in required...s.parameters.count {
                table[Key(namespace: s.namespace, localName: s.localName, arity: arity)] = Array(admits.prefix(arity))
            }
        }
        return table
    }()

    /// A choice admits a JNode when one of its alternatives does — fn:update's
    /// `$value as (node() | map(*) | array(*))', whose JNode is the origin
    /// itself, not its jvalue (cl plan-0355; the only F&O 4.0 choice with
    /// node() among its alternatives).
    static func admitsJNode(_ type: String) -> Bool {
        var t = type.trimmingCharacters(in: .whitespaces)
        if let last = t.last, "?*+".contains(last) { t.removeLast() }
        if t.hasPrefix("("), t.hasSuffix(")"), t.contains("|") {
            return t.dropFirst().dropLast().split(separator: "|").contains { admitsJNode(String($0)) }
        }
        return t == "item()" || t == "node()" || t == "gnode()" || t.hasPrefix("jnode(")
    }
}
