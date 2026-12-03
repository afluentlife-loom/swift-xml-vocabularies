import Foundation
import XDM
import XDMGenerated

/// SUBSTANTIVE DISJOINTNESS (plan-0100 S4, the port of cl plan-0089's
/// SEQUENCE-TYPES-SUBSTANTIVELY-DISJOINT-P and its helpers in the types
/// layer of src/eval/eval.lisp). spec:xpath-40#id-implausible-coercions “Implausible Coercions”:
/// "Two sequence types are deemed to be substantively disjoint if (a)
/// neither is a subtype of the other (see 3.3.1 Subtypes of Sequence Types)
/// and (b) the only values that are instances of both types are one or more
/// of the following: The empty sequence, (). The empty map, {}. The empty
/// array, []." One judgment, asked by function coercion
/// (DisjointCoercion.refuse). It is about INSTANCES and nothing else: no
/// promotion and no untyped cast bridge two types here, so xs:integer and
/// xs:double are disjoint though a call would promote one to the other (cl
/// plan-0089 S4). Where this port cannot decide an overlap (an unread type,
/// a name the spine does not know) it answers that the types overlap: the
/// answer that does not raise.
extension SequenceType {
    /// (min, max) of the number of items an instance may hold, max nil for
    /// unbounded; nil for a type with no instance at all (xs:error and
    /// xs:error+, spec:xpath-40#id-seqtype-subtype “Subtypes of Sequence Types”'s `void'). empty-sequence(), xs:error?
    /// and xs:error* hold 0 only.
    var countBounds: (min: Int, max: Int?)? {
        if case .emptySequence = itemType { return (0, 0) }
        if case .atomic("error") = itemType {
            return occurrence == .one || occurrence == .oneOrMore ? nil : (0, 0)
        }
        switch occurrence {
        case .one: return (1, 1)
        case .optional: return (0, 1)
        case .oneOrMore: return (1, nil)
        case .zeroOrMore: return (0, nil)
        }
    }

    /// Are A and B substantively disjoint? (a) is isSubtype both ways; (b)
    /// fails when both admit one item that is not {} or [] (an overlap of the
    /// item types, SUBSTANTIVE), or two or more items of any common kind — a
    /// sequence of two empty maps is none of the three values, so
    /// map(xs:integer, node())* and map(xs:string, node())* are NOT disjoint
    /// where the exactly-one pair is (cl plan-0089 QUESTIONS Q2: the literal
    /// reading, and the one that does not raise).
    public static func substantivelyDisjoint(_ a: SequenceType, _ b: SequenceType) -> Bool {
        if a.isSubtype(of: b) || b.isSubtype(of: a) { return false }
        guard let ab = a.countBounds, let bb = b.countBounds else { return false }
        let hi = [ab.max, bb.max].compactMap { $0 }.min()
        func admitsCount(from n: Int) -> Bool { hi.map { max(n, ab.min, bb.min) <= $0 } ?? true }
        return !((admitsCount(from: 1) && itemTypesOverlap(a.itemType, b.itemType, substantive: true))
                 || (admitsCount(from: 2) && itemTypesOverlap(a.itemType, b.itemType, substantive: false)))
    }

    /// Do A and B share ANY value, (), {} and [] included? Both admit (), or
    /// both admit some count of one or more items and their item types share
    /// an instance: what a map's value, an array's member or a record's field
    /// asks. A nil end (undeclared) shares a value with everything.
    static func intersect(_ a: SequenceType?, _ b: SequenceType?) -> Bool {
        guard let a, let b else { return true }
        guard let ab = a.countBounds, let bb = b.countBounds else { return false }
        if ab.min == 0 && bb.min == 0 { return true }
        let lo = max(1, ab.min, bb.min)
        let hi = [ab.max, bb.max].compactMap { $0 }.min()
        return (hi.map { lo <= $0 } ?? true) && itemTypesOverlap(a.itemType, b.itemType, substantive: false)
    }

    /// A choice, and an enumeration of several values, are their alternatives
    /// (the subtype judgment's own reading, spec:xpath-40#id-itemtype-subtype “Subtypes of Item Types”).
    static func alternatives(_ t: ItemType) -> [ItemType] {
        switch t {
        case .choice(let alternatives): return alternatives.flatMap(Self.alternatives)
        case .enumeration(let values) where values.count > 1: return values.map { .enumeration([$0]) }
        default: return [t]
        }
    }

    /// The kind an item type is of, nil for one this reading does not know
    /// (it then overlaps everything).
    enum OverlapKind: Equatable {
        case atomic, function, map, array, node(NodeKind?), jnode
    }

    static func overlapKind(_ t: ItemType) -> OverlapKind? {
        switch t {
        case .atomic, .enumeration: return .atomic
        case .function: return .function
        case .map, .mapKeyed, .record, .labeledRecord: return .map
        case .array: return .array
        case .node(let k): return .node(k)
        case .namedNode(let k, _): return .node(k)
        case .jnode: return .jnode
        case .anyItem, .emptySequence, .staticallyInvalid, .choice, .noneType: return nil
        }
    }

    /// One kind within the other: node() holds every node kind and the
    /// JNodes (spec:xpath-40#id-generalized-node-types “Generalized Node Types”, `node() is equivalent to the choice type jnode() |
    /// xnode()').
    static func kindIsSubkind(_ a: OverlapKind, of b: OverlapKind) -> Bool {
        if a == b { return true }
        switch (a, b) {
        case (.node, .node(nil)), (.jnode, .node(nil)): return true
        default: return false
        }
    }

    /// Does ITEM-TYPE hold no instance that could be common — empty-sequence()
    /// as an item type, xs:error or none (no instance at all), or, when SUBSTANTIVE,
    /// a record type with no field, whose only instance is an empty record?
    static func uninhabited(_ t: ItemType, substantive: Bool) -> Bool {
        switch t {
        case .emptySequence, .atomic("error"), .noneType: return true
        case .record(let fields?): return substantive && fields.isEmpty
        default: return false
        }
    }

    /// Do the item types A and B share an instance — when SUBSTANTIVE, one
    /// that is neither {} nor []? item() shares one with every inhabited
    /// type; two kinds share one when one kind is within the other, and none
    /// otherwise — but a map or array is a function too (containerOverlap);
    /// same-kind pairs are sameKindOverlap's.
    static func itemTypesOverlap(_ a: ItemType, _ b: ItemType, substantive: Bool) -> Bool {
        let altsA = alternatives(a), altsB = alternatives(b)
        if altsA.count > 1 || altsB.count > 1 {
            return altsA.contains { x in altsB.contains { y in itemTypesOverlap(x, y, substantive: substantive) } }
        }
        if uninhabited(a, substantive: substantive) || uninhabited(b, substantive: substantive) { return false }
        if case .anyItem = a { return true }
        if case .anyItem = b { return true }
        guard let ka = overlapKind(a), let kb = overlapKind(b) else { return true }
        switch (ka, kb) {
        case (.function, .map), (.function, .array): return containerOverlap(b, a, substantive: substantive)
        case (.map, .function), (.array, .function): return containerOverlap(a, b, substantive: substantive)
        default: break
        }
        if ka != kb { return kindIsSubkind(ka, of: kb) || kindIsSubkind(kb, of: ka) }
        return sameKindOverlap(ka, a, b, substantive: substantive)
    }

    /// A and B of the one KIND. Atomic types by atomicOverlap; two function
    /// types by arity alone — a function whose parameters are item()* and
    /// whose result is xs:error is an instance of both; maps and records by
    /// mapOverlap; arrays by a member both admit; a document node by its
    /// element test; elements and attributes by name (this port's tests carry
    /// no type annotation); a processing instruction by name; any other kind
    /// (text(), comment(), the JNodes …) is wholly decided by its kind.
    static func sameKindOverlap(_ kind: OverlapKind, _ a: ItemType, _ b: ItemType, substantive: Bool) -> Bool {
        switch kind {
        case .atomic:
            return atomicOverlap(a, b)
        case .function:
            if case .function(.typed(let pa, _)) = a, case .function(.typed(let pb, _)) = b {
                return pa.count == pb.count
            }
            return true
        case .map:
            return mapOverlap(a, b, substantive: substantive)
        case .array:
            guard substantive, case .array(let ma?) = a, case .array(let mb?) = b else { return true }
            return intersect(ma, mb)
        case .node:
            if case .namedNode(_, let na) = a, case .namedNode(_, let nb) = b {
                return na.localName == nb.localName && na.namespaceURI == nb.namespaceURI
            }
            return true
        case .jnode:
            return true
        }
    }

    /// Do two atomic types or singleton enumerations share an instance? Two
    /// enumerations iff they permit the same value; an enumeration's value is
    /// an xs:string, so it is an instance of B iff xs:string ⊑ B; two names
    /// iff one derives from the other (an atomic item has one annotation and
    /// the atomic types form a tree), a union sharing one with a type when one
    /// of its members does. A name the spine does not know shares an
    /// instance with anything (the answer that does not raise).
    static func atomicOverlap(_ a: ItemType, _ b: ItemType) -> Bool {
        switch (a, b) {
        case (.enumeration(let x), .enumeration(let y)): return x == y
        case (.enumeration, _): return itemTypeIsSubtype(.atomic("string"), of: b)
        case (_, .enumeration): return itemTypeIsSubtype(.atomic("string"), of: a)
        case (.atomic(let x), .atomic(let y)): return atomicNamesOverlap(x, y)
        default: return true
        }
    }

    static let unionMembers: [String: [String]] = ["numeric": ["decimal", "float", "double"], "error": []]

    static func atomicNamesOverlap(_ x: String, _ y: String) -> Bool {
        func known(_ n: String) -> Bool {
            n == "anyAtomicType" || AtomicTypes.baseType[n] != nil || unionMembers[n] != nil
        }
        guard known(x), known(y) else { return true }
        if itemTypeIsSubtype(.atomic(x), of: .atomic(y)) || itemTypeIsSubtype(.atomic(y), of: .atomic(x)) {
            return true
        }
        return (unionMembers[x] ?? []).contains { atomicNamesOverlap($0, y) }
            || (unionMembers[y] ?? []).contains { atomicNamesOverlap(x, $0) }
    }

    /// Do two map or record types share an instance — a NON-EMPTY one when
    /// SUBSTANTIVE? Every map type admits {}, so two plain map types always
    /// share it; a non-empty map needs a key both key types admit and a value
    /// both value types admit, () among them: map(xs:integer, xs:string?) and
    /// map(xs:integer, xs:integer?) share {1: ()}.
    static func mapOverlap(_ a: ItemType, _ b: ItemType, substantive: Bool) -> Bool {
        switch (a, b) {
        case (.record(let fa), .record(let fb)):
            return recordsOverlap(fa, fb, substantive: substantive)
        case (.record(let fields), .map(let k, let v)), (.map(let k, let v), .record(let fields)):
            return recordMapOverlap(fields, k, v, substantive: substantive)
        case (.map(let ka, let va), .map(let kb, let vb)):
            guard substantive else { return true }
            let keys = ka == nil || kb == nil || atomicNamesOverlap(ka!, kb!)
            return keys && intersect(va, vb)
        default:
            return true
        }
    }

    /// A structural record type matches a record whose entries are exactly
    /// its fields, so two share one iff they declare the same field names
    /// with intersecting types; a record type with no field holds only an
    /// empty record; record(*) (nil) holds every record.
    static func recordsOverlap(_ fa: [RecordField]?, _ fb: [RecordField]?, substantive: Bool) -> Bool {
        switch (fa, fb) {
        case (nil, nil): return true
        case (nil, let fb?): return !substantive || !fb.isEmpty
        case (let fa?, nil): return !substantive || !fa.isEmpty
        case (let fa?, let fb?):
            guard fa.count == fb.count else { return false }
            if substantive && fa.isEmpty { return false }
            return fa.allSatisfy { f in fb.first { $0.name == f.name }.map { intersect(f.type, $0.type) } ?? false }
        }
    }

    /// A record type and a plain map type map(K, V): an empty record is an
    /// empty map, which every map type admits; a record's keys are
    /// xs:strings, so a record with a field is an instance only when
    /// xs:string ⊑ K and each field's type intersects V.
    static func recordMapOverlap(_ fields: [RecordField]?, _ k: String?, _ v: SequenceType?, substantive: Bool) -> Bool {
        if let fields, fields.isEmpty { return !substantive }
        if let k, !itemTypeIsSubtype(.atomic("string"), of: .atomic(k)) { return !substantive }
        guard let fields else { return true }
        return fields.allSatisfy { intersect($0.type, v) }
    }

    /// A map, record or array type and a function type: a map is an
    /// instance of function(P) as R when P ⊑ xs:anyAtomicType? (spec:xpath-40#id-function-coercion “Function Coercion”'s own
    /// `The map $m is an instance of function(xs:anyAtomicType?) as item()*',
    /// the wider of the draft's two spellings), R admits the empty sequence
    /// and every value is an instance of R; an array of function(P) as R when
    /// P ⊑ xs:integer and every member is an instance of R. Arity one only;
    /// function(*) holds every map and array. A record is taken as a map of
    /// any value.
    static func containerOverlap(_ container: ItemType, _ fn: ItemType, substantive: Bool) -> Bool {
        guard case .function(let test) = fn, case .typed(let parameters, let result) = test else { return true }
        guard parameters.count == 1 else { return false }
        if case .array(let member) = container {
            return parameters[0].isSubtype(of: SequenceType(.atomic("integer")))
                && (!substantive || intersect(member ?? SequenceType(.anyItem, .zeroOrMore), result))
        }
        guard parameters[0].isSubtype(of: SequenceType(.atomic("anyAtomicType"), .optional)),
              result.countBounds.map({ $0.min == 0 }) ?? true else { return false }
        if !substantive { return true }
        if case .map(_, let value) = container { return intersect(value ?? SequenceType(.anyItem, .zeroOrMore), result) }
        return true
    }
}

/// Function coercion's refusal before any call, under XPath 4.0 only (the
/// port of cl plan-0089's REFUSE-SUBSTANTIVELY-DISJOINT-COERCION). XPath
/// 4.0 spec:xpath-40#id-function-coercion “Function Coercion”: "A type error is raised [err:XPTY0004] if,
/// for any parameter type, or for the result type, the relevant type in the
/// signature of the supplied function and the relevant type in the expected
/// function type are substantively disjoint. For example, the types
/// xs:integer and xs:string are substantively disjoint, so a function with
/// signature function(xs:integer) as xs:boolean cannot be supplied where
/// the expected type is function(xs:string) as xs:boolean." XPath 3.1 has
/// no such step (§3.1.5.3: "If the result of invoking the new function
/// would necessarily result in a type error, that error may be raised
/// during function coercion. It is implementation dependent whether this
/// happens or not"), so a 3.1 run delays every check to the call.
enum DisjointCoercion {
    /// The signature the supplied ITEM is known by, nil when it is not
    /// known (it is then not refused): an inline function's own and a
    /// partial application's remaining parameters (declaredSignature, of
    /// the item's arity); a built-in's row in SPACE, when it is of the
    /// item's arity; a constructor function's, `xs:T($value as
    /// xs:anyAtomicType?) as xs:T?' (spec:fn-40#constructor-functions-for-xsd-types “Constructor functions for XML Schema built-in atomic types”); a map's
    /// function(xs:anyAtomicType?) as item()* and an array's
    /// function(xs:integer) as item()*, their result undeclared.
    static func suppliedSignature(_ item: Item, in space: FunctionSpace) -> (parameters: [SequenceType], result: SequenceType?)? {
        switch item {
        case .map:
            return ([SequenceType(.atomic("anyAtomicType"), .optional)], nil)
        case .array:
            return ([SequenceType(.atomic("integer"))], nil)
        case .function(let f):
            if let s = f.declaredSignature as? FunctionSignature, s.parameters.count == f.arity {
                return (s.parameters, s.result)
            }
            guard let id = f.id, id.raw >= 0, Int(id.raw) < space.count else { return nil }
            if let s = space.signature(of: id, arity: f.arity), s.parameters.count == f.arity {
                return (s.parameters, s.result)
            }
            let name = space.name(of: id)
            if name.namespaceURI == "http://www.w3.org/2001/XMLSchema", f.arity == 1, f.name != nil {
                return ([SequenceType(.atomic("anyAtomicType"), .optional)],
                        SequenceType(.atomic(name.localName), .optional))
            }
            return nil
        default:
            return nil
        }
    }

    /// ITEM, supplied where PARAMETERS → RESULT is expected: XPTY0004 when a
    /// parameter type or the result type of its signature and the expected
    /// one are substantively disjoint. A function of LOWER arity is widened
    /// by parameters of the expected types, which are disjoint from nothing,
    /// so only its own are compared.
    static func refuse(_ item: Item, parameters: [SequenceType], result: SequenceType,
                       in space: FunctionSpace) throws {
        guard let supplied = suppliedSignature(item, in: space) else { return }
        for (i, (have, want)) in zip(supplied.parameters, parameters).enumerated()
        where SequenceType.substantivelyDisjoint(have, want) {
            throw XDMError(.XPTY0004, "function coercion: parameter \(i + 1) of the supplied function, \(have), "
                           + "and of the expected function type, \(want), are substantively disjoint")
        }
        if let have = supplied.result, SequenceType.substantivelyDisjoint(have, result) {
            throw XDMError(.XPTY0004, "function coercion: the result type of the supplied function, \(have), "
                           + "and of the expected function type, \(result), are substantively disjoint")
        }
    }
}
