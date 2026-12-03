/// An item: the element of every sequence.
///
/// Not `Equatable`, deliberately. Atomic values compare by value and
/// nodes compare by identity, so a single `==` over `Item` would have
/// to pick one and be wrong for the other half. The specs keep these
/// as different operators (`eq` vs `is`); so does this type, by
/// declining to offer the ambiguous one.
public enum Item {
    case atomic(AtomicValue)
    case node(any XDMNode)
    /// Maps and arrays are FUNCTION ITEMS in 3.1 — a third kind of
    /// item, neither atomic nor node, with value semantics.
    case map(XDMMap)
    case array(XDMArray)
    /// A function proper. Maps and arrays above are function items
    /// too — XPath 3.1 §2.5.5.7 says so, and `function(*)` matches all three —
    /// but they have value semantics and their own accessors, so they
    /// stay distinct cases rather than being folded in here.
    case function(XDMFunction)
    /// A JNode (spec:xdm-40#id-JNodes “JNodes”): a GNode that is not an XNode, the value of
    /// a map entry or array member in its tree of maps and arrays. Design
    /// (B) of plan-0053: its own case, admitted only by the doors XPath
    /// 4.0 widens to "GNode", under the 4.0 language; no XPath 3.1, XQuery
    /// 3.1 or XSLT 3.0 evaluation constructs one (XDMJNode).
    case jnode(XDMJNode)
}

/// A sequence is an ordered collection of zero or more items.
///
/// A plain `Array`, with no distinction between an item and a
/// singleton sequence — which is the data model's own rule, and the
/// same representation xrust chose. Everything that follows (laziness,
/// streaming) is an optimisation *behind* this type, not a change to
/// it.
public typealias XDMSequence = [Item]

/// Limits this implementation declares rather than discovers.
///
/// A sequence here is an ARRAY, so every value is materialised. The
/// CL engine is not built that way — it carries ranges and lazy
/// sequences as their own kinds of value and materialises only at the
/// boundaries that need it, which is why `count(1 to 3000000000)`
/// answers instantly there and would need 3 billion `Item`s here.
///
/// Until that laziness is ported, the honest thing is to DECLARE the
/// limit and raise the error the spec provides for exactly this
/// situation — XPDY0130, "implementation-defined limit exceeded" —
/// rather than allocate until the process dies. The corpus agrees
/// with that reading: the cases that build billion-item ranges accept
/// either the exact answer or XPDY0130.
///
/// This is the first place the corpus has asked for streaming, and it
/// marks where that work starts.
public enum EvaluationLimits {
    /// Chosen ABOVE the largest range the corpus expects a real answer
    /// for (`fn:count(1 to 10000000)`), so the limit refuses only what
    /// cannot be represented, never what is merely large.
    public static let maximumMaterialisedRangeLength = 50_000_000
}

extension Array where Element == Item {
    /// Effective boolean value (F&O §7.3.1, XPath 3.1 §2.4.3).
    ///
    /// Total: every sequence either has an EBV or raises FORG0006.
    ///
    /// The CL engine reached this as a *repair* — gap 32, the
    /// "leaky boolean" class, where the empty sequence and boolean
    /// false had become confusable, plus three separate dispatch
    /// sites that had to be unified. Here the confusion is not
    /// available to make: `[]` and `[.atomic(.boolean(false))]` are
    /// different values of the type, and only this one function turns
    /// either into a `Bool`.
    public func effectiveBooleanValue() throws -> Bool {
        guard let first = self.first else {
            return false   // the empty sequence
        }

        // "If the first item is a node, the EBV is true" — checked
        // before the singleton rule, because it holds for sequences
        // of any length.
        if case .node = first {
            return true
        }
        // spec:fn-40#func-boolean “fn:boolean”: "If $input is a sequence whose first
        // item is a GNode, fn:boolean returns true" — a JNode too (a door
        // XPath 4.0 widens to GNode; only a 4.0 evaluation holds a JNode)
        if case .jnode = first {
            return true
        }

        guard count == 1 else {
            throw XDMError(
                .FORG0006,
                "effective boolean value is undefined for a sequence of \(count) atomic items")
        }

        // F&O 3.1 §7.3.1 lists the item types that HAVE an effective boolean
        // value, and function items — maps and arrays included — are
        // not among them. `else { return true }` treated them as
        // "present, therefore true", so `boolean([true()])` answered
        // true where the spec requires FORG0006.
        guard case .atomic(let value) = first else {
            throw XDMError(.FORG0006,
                           "effective boolean value is undefined for a function item")
        }

        switch value {
        case .boolean(let b):
            return b
        case .string(let s), .untypedAtomic(let s), .anyURI(let s):
            return !s.isEmpty
        case .number(let n):
            return !(n.isNaN || n.isZero)
        case .qName:
            throw XDMError(
                .FORG0006,
                "effective boolean value is undefined for xs:QName")
        case .derived(_, let type) where ["hexBinary", "base64Binary"].contains(type):
            // F&O 3.1 §7.3.1 again: the binary types are not in the list, so
            // they have no EBV even though they are carried as derived
            // strings. Delegating to the base would have answered
            // "non-empty, therefore true".
            throw XDMError(.FORG0006,
                           "effective boolean value is undefined for xs:\(type)")
        case .derived(let base, _):
            // Value space: an xs:byte has the effective boolean value
            // of its integer. The annotation is a type-space fact and
            // does not change what the value IS. Delegating to the
            // base terminates because each step strips one level.
            return try [Item.atomic(base)].effectiveBooleanValue()
        case .dateTime, .date, .time, .gregorian, .duration:
            // F&O 3.1 §7.3.1 lists exactly which types have an EBV, and the
            // date/time family is not among them. Falling back to
            // "non-empty means true" would make `if ($someDate)` quietly
            // succeed where the spec requires an error.
            throw XDMError(
                .FORG0006,
                "effective boolean value is undefined for the date/time family")
        }
    }
}
