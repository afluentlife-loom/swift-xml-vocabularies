import Foundation

extension Array where Element == Item {

    /// Atomization (XPath 3.1 §2.4.2): replace each node by its typed
    /// value. With no schema attached, an element's typed value is its
    /// string value as `xs:untypedAtomic` — which is why
    /// `untypedAtomic` is a distinct case rather than a `String`.
    public func atomized() throws -> [AtomicValue] {
        var out: [AtomicValue] = []
        for item in self {
            switch item {
            case .atomic(let a):
                out.append(a)
            case .node(let n):
                // XDM 3.1 §6.6.1, §6.5.1, §6.7.1: a comment's, a processing
                // instruction's and a namespace node's typed value is an
                // xs:string; the other kinds' (without a schema),
                // xs:untypedAtomic (QT3 K2-FunctionProlog-20; plan-0038 S2)
                switch n.nodeKind {
                case .comment, .processingInstruction, .namespace:
                    out.append(.string(n.stringValue))
                case .document, .element, .attribute, .text:
                    out.append(.untypedAtomic(n.stringValue))
                }
            case .array(let array):
                // F&O 3.1 §17.3: atomizing an array atomizes its flattened
                // members. Arrays are transparent to fn:data; maps are
                // not.
                out.append(contentsOf: try array.flattened().atomized())
            case .jnode(let j):
                // spec:xpath-40#id-atomization “Atomization”: "If the item is a JNode,
                // its jvalue property is atomized" (a door 4.0 widens to
                // GNode; only a 4.0 evaluation holds a JNode)
                out.append(contentsOf: try j.value.atomized())
            case .map:
                throw XDMError(.FOTY0013, "a map cannot be atomized")
            case .function(let f):
                // Same rule as a map, and for the same reason: a
                // function has no typed value. Arrays are the only
                // function item that atomizes, because F&O 3.1 §17.3 gives
                // them a typed value and the other two none.
                throw XDMError(.FOTY0013,
                               "the function \(f.describedName) cannot be atomized")
            }
        }
        return out
    }

    /// The single atomic value of this sequence, or nil when empty.
    ///
    /// Throws XPTY0004 for more than one item. Operators that are
    /// strict in *presence* (value comparisons, arithmetic) use this;
    /// the nil-for-empty result is what lets them propagate the empty
    /// sequence instead of inventing a false.
    public func singletonAtomic() throws -> AtomicValue? {
        let atoms = try atomized()
        switch atoms.count {
        case 0: return nil
        case 1: return atoms[0]
        default:
            throw XDMError(.XPTY0004,
                           "expected at most one item, got \(atoms.count)")
        }
    }
}

extension AtomicValue {

    /// Coerce to a number for arithmetic (XPath 3.1 §3.5).
    ///
    /// `xs:untypedAtomic` promotes to `xs:double` — the rule the CL
    /// engine implements in `atomize-for-arithmetic`, and the one that
    /// makes untypedAtomic worth keeping as its own case: a `String`
    /// would have to guess here.
    public func asNumberForArithmetic() throws -> XSDNumber {
        switch self {
        case .number(let n):
            return n
        case .untypedAtomic(let s):
            guard let d = Double(s.trimmingCharacters(in: .whitespaces)) else {
                throw XDMError(.FORG0001,
                               "cannot convert untypedAtomic \"\(s)\" to xs:double")
            }
            return .double(d)
        case .string, .boolean, .anyURI, .qName:
            throw XDMError(.XPTY0004,
                           "arithmetic operand is not numeric")
        case .derived(let base, _):
            // Arithmetic on an xs:byte is arithmetic on its integer,
            // and the RESULT is xs:integer, not xs:byte — the spec's
            // promotion rule, which falls out of stripping here.
            return try base.asNumberForArithmetic()
        case .dateTime, .date, .time, .gregorian, .duration:
            // Date/time arithmetic is real and typed (date - date is a
            // dayTimeDuration, date + duration is a date), but it is
            // step 2 of this family. Raising XPTY0004 is the honest
            // answer meanwhile — NOT coercing to a number, which would
            // invent an ordering that the spec does not define.
            throw XDMError(.XPTY0004,
                           "arithmetic on the date/time family is not implemented")
        }
    }
}
