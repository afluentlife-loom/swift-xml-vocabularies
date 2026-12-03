import Foundation
import XDM
import XDMGenerated

/// A sequence type: what `instance of`, `treat as` and `as` match
/// against.
///
/// The subtype relation is NOT written here — it comes from
/// `AtomicTypes`, generated from the engine's type spine. That is the
/// difference between the two implementations agreeing about what
/// `xs:integer` is and merely both having opinions.
public struct SequenceType: Equatable, Sendable {
    public enum Occurrence: String, Equatable, Sendable {
        case one            // (none)
        case optional       // ?
        case zeroOrMore     // *
        case oneOrMore      // +

        /// The occurrence with zero admitted: `?` for one, `*` for `+`.
        var allowingEmpty: Occurrence {
            switch self {
            case .one, .optional: return .optional
            case .zeroOrMore, .oneOrMore: return .zeroOrMore
            }
        }

        func admits(_ count: Int) -> Bool {
            switch self {
            case .one:        return count == 1
            case .optional:   return count <= 1
            case .zeroOrMore: return true
            case .oneOrMore:  return count >= 1
            }
        }
    }

    public indirect enum ItemType: Equatable, Sendable {
        case anyItem                    // item()
        case emptySequence              // empty-sequence()
        case atomic(String)             // xs:integer, …
        case node(NodeKind?)            // element(), text(), … or node()

        /// `element(NAME)` / `attribute(NAME)` — a kind test that also
        /// constrains the NAME.
        ///
        /// A SEPARATE CASE rather than a second payload on `.node`,
        /// because `.node(nil)` is written several hundred times in
        /// FunctionSignatures.generated.swift, which is emitted from
        /// the CL engine and must not be hand-edited. Widening the
        /// existing case would have meant touching a generated file to
        /// express something the generator does not know about.
        ///
        /// Until 2026-09-14 the name was PARSED AND DISCARDED — the
        /// sequence-type parser skipped the parenthesised content with
        /// a depth counter and returned the bare kind — so
        /// `$x instance of element(zzz)` was true for any element and
        /// `as="element(foo)"` rejected nothing at all. Four W3C cases
        /// named it (si-try-003/009, sx-instance-of-003/009, where a
        /// `treat as element(BOOKLIST)*` is supposed to fail and be
        /// caught); the silent hole under every declared `as` was the
        /// larger half.
        ///
        /// The TYPE argument of `element(E, T)` is still skipped: this
        /// engine has no schema types to check it against, and
        /// pretending otherwise would be a worse answer than ignoring
        /// it. `element(*)` parses to the bare `.node(.element)` above,
        /// since a wildcard name constrains nothing.
        ///
        /// With the DOCUMENT kind it is `document-node(element(NAME))`:
        /// the name is the document element's (XPath 3.1 §2.5.5.2).
        case namedNode(NodeKind, QName)

        /// spec:xpath-40#id-jnode-types “JNode Types”, `jnode(K, T)': a JNode whose jkey
        /// is K (or any, or absent for the root selector) and whose jvalue
        /// matches T when given (plan-0053). Only a 4.0 evaluation holds a
        /// JNode; under XPath 3.1 the type is never written.
        case jnode(JNodeKey, SequenceType?)

        /// A type name the STATIC phase already rejected, carrying the
        /// code to raise when it is evaluated.
        case staticallyInvalid(ErrorCode, String)

        /// `function(*)` or `function(P…) as R`.
        ///
        /// The typed form is answered by the VARIANCE RULE against the
        /// emitted signature table. A function absent from that table
        /// still has its arity checked — that much is always known —
        /// and the boundary is declared in src/fn/signatures.lisp
        /// rather than guessed at.
        case function(FunctionTest)

        /// `map(*)` (both nil) or `map(K, V)` — K an atomic type's
        /// local name, V a sequence type (XPath 3.1 §2.5.5.8). Added
        /// 2026-09-11 for xsl:accumulator's `as`, whose declared maps
        /// are how a downstream project's folds carry their state.
        case map(key: String?, value: SequenceType?)

        /// `array(*)` (nil) or `array(T)` (XPath 3.1 §2.5.5.9).
        case array(SequenceType?)

        /// spec:xpath-40#id-choice-item-types “Choice Item Types” (plan-0051): "An item matches
        /// a ChoiceItemType if it matches any of the alternatives listed
        /// within the parentheses." Only the XPath 4.0 grammar writes one.
        case choice([ItemType])

        /// spec:xpath-40#id-enumeration-types “Enumeration Types” (plan-0051): an enumeration
        /// type with a single value E "matches an item S if and only if (a) S
        /// is an instance of xs:string, and (b) S is equal to E when compared
        /// using Unicode codepoint collation"; several values are "a union of
        /// singleton enumeration types". Only the XPath 4.0 grammar writes one.
        case enumeration([String])

        /// spec:xpath-40#id-record-test “Record Types” (plan-0051): `record(*)' (nil) or a
        /// structural `record(F1 as T1, …)'. "A record R matches a structural
        /// record type T if … For every field F in the definition of T, R
        /// contains an entry (K, V) such that K is the same key as the field
        /// name, and V matches the declared type of the field. The number of
        /// entries in R is the same as the number of fields in T"; "The syntax
        /// record(*) matches any record". A map that is no record matches none.
        case record([RecordField]?)

        /// spec:xpath-40#id-labeled-record-types “Labeled Record Types” (plan-0130): one of F&O
        /// 4.0's built-in labeled record types (Appendix C, BuiltInRecords),
        /// by its local name in the fn namespace — "An item matches a
        /// labeled record type T only if it is a record that is explicitly
        /// labeled as being an instance of T" (XDMMap.label). Only the
        /// XPath 4.0 grammar names one; under 3.1 the name is XPST0051.
        case labeledRecord(String)

        /// F&O 3.1's `none', fn:error's result (cl emitter version 5, plan-0149
        /// S2; cl plan-0218): "The type "none" is a special type defined in
        /// [XQuery 1.0 and XPath 2.0 Formal Semantics] and is not available to
        /// the user. It indicates that the function never returns" — no value
        /// matches it, not even the empty sequence, and it is a subtype of
        /// every type. Only the emitted signature tables write one.
        case noneType

        /// `map(K, V)' whose key type K is a generalized atomic type that is no
        /// atomic type's name — a choice or an enumeration, F&O 4.0's
        /// `map((xs:NCName | enum('')), xs:anyURI)' (cl emitter version 5,
        /// plan-0149 S2; cl plan-0218). `.map(key:value:)' keeps the rows whose
        /// key is an atomic type's local name. Matched as a map test is (XPath
        /// 4.0 spec:xpath-40#id-map-test “Map Types”): every key an instance of K, every value of V.
        case mapKeyed(key: ItemType, value: SequenceType)

        /// node() under XPath 4.0, a GNode — "The type node() is equivalent
        /// to the choice type jnode() | xnode()" — as the CL emitter writes it
        /// since version 5 (plan-0149 S2; cl plan-0218): this port's
        /// `.node(nil)', which already matches a JNode as well as an XNode.
        public static var gnode: ItemType { .node(nil) }

        /// `xnode()', XPath 4.0's AnyXNodeType (spec:xpath-40#id-generalized-node-types
        /// “Generalized Node Types”): an XNode of any kind and no JNode,
        /// written as the choice of the seven XNode kinds, so it is a subtype
        /// of node() and node() is not one of it (cl plan-0347).
        public static var xnode: ItemType {
            .choice([.node(.document), .node(.element), .node(.attribute), .node(.text), .node(.comment),
                     .node(.processingInstruction), .node(.namespace)])
        }

        /// `jnode()' / `jnode(*, T)' as the CL emitter writes it since version
        /// 5 (plan-0149 S2; cl plan-0218): ROOT the root selector, `jnode(())'
        /// (.root), otherwise any key (.wildcard); VALUE the jvalue's type when
        /// one is given. F&O 4.0's signatures name no constant selector.
        public static func jnode(root: Bool, value: SequenceType?) -> ItemType {
            .jnode(root ? .root : .wildcard, value)
        }

        /// A labeled record type by its expanded name, as the CL emitter writes
        /// it since version 5 (plan-0149 S2; cl plan-0218): F&O 4.0's built-in
        /// labeled records are in the fn namespace, which `.labeledRecord'
        /// names by its local name; a name in any other namespace is not one
        /// this port knows (XPST0051).
        public static func namedRecord(_ name: QName) -> ItemType {
            name.namespaceURI == fnNamespace
                ? .labeledRecord(name.localName)
                : .staticallyInvalid(.XPST0051, "Q{\(name.namespaceURI)}\(name.localName)")
        }

        /// Is this a generalized atomic type (spec:xpath-40#id-choice-item-types “Choice Item Types”, spec:xpath-40#id-enumeration-types “Enumeration Types”): an
        /// atomic type, an enumeration, or a choice of them?
        public var isGeneralizedAtomic: Bool {
            switch self {
            case .atomic, .enumeration: return true
            case .choice(let alternatives): return alternatives.allSatisfy(\.isGeneralizedAtomic)
            default: return false
            }
        }
    }

    /// A record type's field: its name and declared type ("If the type
    /// declaration for a particular field is omitted, then item()* is
    /// assumed").
    public struct RecordField: Equatable, Sendable {
        public let name: String
        public let type: SequenceType
        public init(name: String, type: SequenceType) {
            self.name = name
            self.type = type
        }
    }

    public indirect enum FunctionTest: Equatable, Sendable {
        case wildcard
        case typed(parameters: [SequenceType], result: SequenceType)
    }

    public var itemType: ItemType
    public var occurrence: Occurrence

    public init(_ itemType: ItemType, _ occurrence: Occurrence = .one) {
        self.itemType = itemType
        self.occurrence = occurrence
    }

    /// Reject a type name the spine does not know.
    ///
    /// `anyAtomicType` and the item/node kinds are structural and
    /// always known; everything else has to be in the GENERATED
    /// hierarchy, which is the single place the type lattice is
    /// stated. A name absent from it (xs:NMTOKENS, a typo, a list
    /// type this kernel does not carry) is XPST0051.
    public func requireKnownType() throws {
        if case .staticallyInvalid(let code, let name) = itemType {
            throw XDMError(code, "cannot resolve the type name \(name)")
        }
        if case .map(let key, let value) = itemType {
            if let key, key != "anyAtomicType", AtomicTypes.baseType[key] == nil {
                throw XDMError(.XPST0051, "unknown type xs:\(key)")
            }
            try value?.requireKnownType()
            return
        }
        if case .array(let member) = itemType {
            try member?.requireKnownType()
            return
        }
        if case .choice(let alternatives) = itemType {
            for a in alternatives { try SequenceType(a).requireKnownType() }
            return
        }
        if case .record(let fields?) = itemType {
            for f in fields { try f.type.requireKnownType() }
            return
        }
        // a function test's parameter and result types name types too
        // (plan-0130: `function() as fn:random-number-generator-record' is
        // XPST0051 under 3.1, `function() as xs:nosuch' at both versions,
        // as the CL engine answers)
        if case .function(.typed(let parameters, let result)) = itemType {
            for p in parameters { try p.requireKnownType() }
            try result.requireKnownType()
            return
        }
        guard case .atomic(let name) = itemType else { return }
        guard name == "anyAtomicType" || AtomicTypes.baseType[name] != nil
                || Constructors.unionTypes.contains(name) else {
            throw XDMError(.XPST0051, "unknown type xs:\(name)")
        }
    }

    /// Is a value of type TYPENAME an instance of WANTED — the spine's
    /// question, with the two union types (XPath 3.1 §2.5.1) answered here:
    /// xs:numeric holds the four numeric types and what derives from
    /// them, xs:error holds nothing.
    static func atomic(_ typeName: String, isInstanceOf wanted: String) -> Bool {
        switch wanted {
        case "numeric":
            return ["decimal", "float", "double"].contains { AtomicTypes.isSubtype(typeName, of: $0) }
        case "error":
            return false
        default:
            return AtomicTypes.isSubtype(typeName, of: wanted)
        }
    }

    /// Occurrence A ⊑ B: every cardinality A admits, B admits.
    static func occurrenceIsSubtype(_ a: Occurrence, of b: Occurrence) -> Bool {
        switch a {
        case .one:        return true
        case .optional:   return b == .optional || b == .zeroOrMore
        case .oneOrMore:  return b == .oneOrMore || b == .zeroOrMore
        case .zeroOrMore: return b == .zeroOrMore
        }
    }

    /// Sequence type A ⊑ B — every value of A is a value of B.
    public func isSubtype(of other: SequenceType) -> Bool {
        // none has no values at all, so it is within every type, and only
        // none is within it
        if case .noneType = itemType { return true }
        if case .noneType = other.itemType { return false }
        // empty-sequence() is a subtype of anything admitting zero
        // items, and a supertype of nothing else.
        if case .emptySequence = itemType {
            return other.occurrence == .optional || other.occurrence == .zeroOrMore
        }
        // xs:error has no instances (a union with no members), so a type
        // of xs:error items admits the empty sequence at most: xs:error?
        // is a subtype of empty-sequence(), and of everything that admits
        // zero items; xs:error itself of everything.
        if case .atomic("error") = itemType {
            return occurrence == .one || occurrence == .oneOrMore
                || other.occurrence == .optional || other.occurrence == .zeroOrMore
                || other.itemType == .emptySequence
        }
        if case .emptySequence = other.itemType { return false }
        guard Self.occurrenceIsSubtype(occurrence, of: other.occurrence) else { return false }
        return Self.itemTypeIsSubtype(itemType, of: other.itemType)
    }

    static func itemTypeIsSubtype(_ a: ItemType, of b: ItemType) -> Bool {
        if case .anyItem = b { return true }
        if case .anyItem = a { return false }
        // spec:xpath-40#id-enumeration-types “Enumeration Types” (plan-0051): a choice is within B when every
        // alternative is; A is within a choice when it is within an
        // alternative; an enumeration "T is a subtype of an enumeration type
        // U if the enumerated values of T are a subset of the enumerated
        // values of U", and "A singleton enumeration type whose enumerated
        // value is E is a subtype of xs:string"
        if case .choice(let alternatives) = a { return alternatives.allSatisfy { itemTypeIsSubtype($0, of: b) } }
        if case .choice(let alternatives) = b { return alternatives.contains { itemTypeIsSubtype(a, of: $0) } }
        switch (a, b) {
        case (.enumeration(let x), .enumeration(let y)):
            return Set(x).isSubset(of: Set(y))
        case (.enumeration, .atomic):
            return itemTypeIsSubtype(.atomic("string"), of: b)
        case (_, .enumeration), (.enumeration, _):
            return false
        // spec:xpath-40#id-item-subtype-simple-records “Subtyping Simple Record Types” Subtyping Structural Record Types: record(*) ⊑
        // map(xs:string, item()*); a typed record ⊑ map(K, V) when K is
        // xs:string or xs:anyAtomicType and every field's type ⊑ V; two
        // structural records when they declare the same fields, each type ⊑
        // the other's; every record ⊑ record(*), and record(*) within no
        // typed record
        case (.record(let x), .record(let y)):
            guard let y else { return true }
            guard let x, x.count == y.count else { return false }
            return x.allSatisfy { f in y.first { $0.name == f.name }.map { f.type.isSubtype(of: $0.type) } ?? false }
        case (.record(let x), .map(let k, let v)):
            guard let k, let v else { return true }
            guard itemTypeIsSubtype(.atomic("string"), of: .atomic(k)) else { return false }
            return (x ?? [RecordField(name: "", type: SequenceType(.anyItem, .zeroOrMore))]).allSatisfy { $0.type.isSubtype(of: v) }
        case (.record, .function(.wildcard)):
            return true
        // spec:xpath-40#id-item-subtype-labeled-records “Subtyping of Labeled Record Types” (plan-0130):
        // "If A and B are both references to labeled record types, then A ⊆
        // B is true if and only if A and B are references to the same
        // labeled record type"; a labeled record is a record, so within
        // record(*) and what record(*) is within (map(xs:string, item()*),
        // map(*), function(*)). A labeled type within a simple record type
        // ("if A and B define the same fields") is not answered: false.
        case (.labeledRecord(let x), .labeledRecord(let y)):
            return x == y
        case (.labeledRecord, .record(nil)), (.labeledRecord, .function(.wildcard)):
            return true
        case (.labeledRecord, .map(let k, let v)):
            guard let k, let v else { return true }
            return itemTypeIsSubtype(.atomic("string"), of: .atomic(k))
                && SequenceType(.anyItem, .zeroOrMore).isSubtype(of: v)
        case (.labeledRecord, _), (_, .labeledRecord):
            return false
        case (.record, _), (_, .record):
            return false
        // spec:xpath-40#id-item-subtype-jnodes “Subtyping JNodes” (plan-0053, as the CL
        // engine's JNODE-TYPE-SUBTYPE-P): "A is jnode() (or equivalently,
        // jnode(*)) and B is node()"; "A is jnode(C) and B is jnode(), for
        // any constant C"; "A is jnode(*, T) and B is jnode(), for any
        // sequence type T"; "A is jnode(*, T), B is jnode(*, U), and T ⊑ U";
        // "A is jnode(C, T), B is jnode(C, U), for any constant C, and T ⊑
        // U"; "A is jnode(C, T), B is jnode(*, U), for any constant C, and T
        // ⊑ U"; "A is jnode(()) and B is jnode(*)"; "A is jnode((), T), B is
        // jnode(*, U), and T ⊑ U" — and, as their meaning does, a root or a
        // constant within the same selector
        case (.jnode, .node(nil)):
            return true
        case (.jnode(let ka, let ta), .jnode(let kb, let tb)):
            if kb != .wildcard, ka != kb { return false }
            guard let tb else { return true }
            guard let ta else { return false }
            return ta.isSubtype(of: tb)
        case (.jnode, _), (_, .jnode):
            return false
        default:
            break
        }
        switch (a, b) {
        case (.atomic(let x), .atomic(let y)):
            // xs:numeric is a UNION type (XPath 3.1 §2.5.1), not a base type, so
            // membership in it is not a walk up the emitted spine —
            // the spine has no such node, and asking it would answer
            // false for every numeric.
            if y == "numeric" {
                // Reflexivity first: xs:numeric IS a subtype of
                // itself, and the membership test below cannot say so
                // because the spine has no `numeric` node to walk to.
                return x == "numeric"
                    || ["integer", "decimal", "float", "double"].contains {
                        AtomicTypes.isSubtype(x, of: $0)
                    }
            }
            // The union types are off the spine: each is a subtype of
            // itself and of xs:anyAtomicType, and xs:error (no members)
            // of every atomic type.
            if Constructors.unionTypes.contains(x) {
                return x == y || y == "anyAtomicType" || x == "error"
            }
            return AtomicTypes.isSubtype(x, of: y)
        case (.node(let x), .node(let y)):
            // node() admits every kind; distinct kinds are unrelated.
            return y == nil || x == y
        case (.namedNode(let xk, _), .node(let y)):
            // element(foo) IS an element(): dropping the name widens.
            return y == nil || xk == y
        case (.node, .namedNode):
            // element() is NOT element(foo) — the unnamed type admits
            // names the named one does not.
            return false
        case (.namedNode(let xk, let xn), .namedNode(let yk, let yn)):
            return xk == yk && xn == yn
        // map(K, V) ⊑ map(K2, V2) when K ⊑ K2 and V ⊑ V2; map(*) only of
        // itself; likewise array(T); and both are function items, of
        // function(*) (XPath 3.1 §2.5.6.2).
        case (.map(let k1, let v1), .map(let k2, let v2)):
            guard let k2, let v2 else { return true }
            guard let k1, let v1 else { return false }
            return itemTypeIsSubtype(.atomic(k1), of: .atomic(k2)) && v1.isSubtype(of: v2)
        case (.array(let m1), .array(let m2)):
            guard let m2 else { return true }
            guard let m1 else { return false }
            return m1.isSubtype(of: m2)
        // a map keyed by a choice or enumeration: the same rule, the key
        // types compared as item types
        case (.mapKeyed(let k1, let v1), .mapKeyed(let k2, let v2)):
            return itemTypeIsSubtype(k1, of: k2) && v1.isSubtype(of: v2)
        case (.mapKeyed(let k1, let v1), .map(let k2, let v2)):
            guard let k2, let v2 else { return true }
            return itemTypeIsSubtype(k1, of: .atomic(k2)) && v1.isSubtype(of: v2)
        case (.map(let k1, let v1), .mapKeyed(let k2, let v2)):
            guard let k1, let v1 else { return false }
            return itemTypeIsSubtype(.atomic(k1), of: k2) && v1.isSubtype(of: v2)
        case (.map, .function(.wildcard)), (.array, .function(.wildcard)), (.mapKeyed, .function(.wildcard)):
            return true
        // map(K, V) ⊑ function(xs:anyAtomicType) as V? ; array(T) ⊑
        // function(xs:integer) as T.
        case (.map(_, let value), .function(.typed(let parameters, let result))):
            return parameters.count == 1
                && parameters[0].isSubtype(of: SequenceType(.atomic("anyAtomicType")))
                && (value.map { SequenceType($0.itemType, $0.occurrence.allowingEmpty) }
                        ?? SequenceType(.anyItem, .zeroOrMore)).isSubtype(of: result)
        case (.array(let member), .function(.typed(let parameters, let result))):
            return parameters.count == 1
                && parameters[0].isSubtype(of: SequenceType(.atomic("integer")))
                && (member ?? SequenceType(.anyItem, .zeroOrMore)).isSubtype(of: result)
        case (.function(let x), .function(let y)):
            switch (x, y) {
            case (_, .wildcard): return true
            case (.wildcard, _): return false
            case (.typed(let xp, let xr), .typed(let yp, let yr)):
                return functionIsSubtype(parameters: xp, result: xr,
                                         ofParameters: yp, result: yr)
            }
        default:
            return false
        }
    }

    /// The rule the whole exercise turns on: RETURN types are
    /// COVARIANT and PARAMETER types are CONTRAVARIANT.
    ///
    /// Not an arbitrary asymmetry — it is the condition under which
    /// one function can stand in for another in a composition. It must
    /// accept everything the other was expected to accept (so the
    /// other's parameters must fit inside its own), and produce only
    /// what the other was allowed to produce. Arguments flow in and
    /// results flow out, so the two ends have opposite variance.
    static func functionIsSubtype(parameters: [SequenceType], result: SequenceType,
                                  ofParameters wanted: [SequenceType],
                                  result wantedResult: SequenceType) -> Bool {
        guard parameters.count == wanted.count else { return false }
        guard result.isSubtype(of: wantedResult) else { return false }        // covariant
        return zip(wanted, parameters).allSatisfy { $0.isSubtype(of: $1) }    // contravariant
    }

    /// Does SEQUENCE match this type, asking the SPACE about any
    /// function items in it?
    ///
    /// The overload exists because a function item's declared type is
    /// a property of its ROW, and rows live in a space. The
    /// parameterless `matches(_:)` below answers a row's function by
    /// arity alone — which is what a caller with no space in hand can
    /// honestly say — and an inline function by the signature it carries.
    ///
    /// This is where the `my:abs` bug is fixed. The old code looked
    /// the item's LOCAL NAME up in `FunctionSignatures`, so a
    /// stylesheet function called `my:abs` matched
    /// `function(xs:numeric?) as xs:numeric?` — `fn:abs`'s declared
    /// type, asserted about somebody else's function. An id cannot be
    /// mistaken for another function's id.
    public func matches(_ sequence: XDMSequence, in space: FunctionSpace) -> Bool {
        if case .noneType = itemType { return false }
        if case .emptySequence = itemType { return sequence.isEmpty }
        guard occurrence.admits(sequence.count) else { return false }
        return sequence.allSatisfy { matches(item: $0, space: space) }
    }

    /// SEQUENCE against this type, with the space when there is one — so
    /// a map's values and an array's members are asked the same way as
    /// the sequence holding them (plan-0026 S4, ArrayTest-064).
    func matches(_ sequence: XDMSequence, space: FunctionSpace?) -> Bool {
        space.map { matches(sequence, in: $0) } ?? matches(sequence)
    }

    /// A function item against a typed function test. An inline
    /// function is held to the signature it carries, which needs no
    /// space (inline-fn-032/033: function($a, $b) is not a
    /// function(item()*, item()*) as xs:integer; plan-0026 S4); a row's
    /// function to its row's signature when there is a space to ask; else
    /// the arity is all that can honestly be asserted.
    private func functionMatches(_ function: XDMFunction, parameters: [SequenceType],
                                 result: SequenceType, space: FunctionSpace?) -> Bool {
        guard function.arity == parameters.count else { return false }
        if function.id == nil, let declared = function.declaredSignature as? FunctionSignature {
            return Self.functionIsSubtype(parameters: declared.parameters, result: declared.result,
                                          ofParameters: parameters, result: result)
        }
        guard let space, let id = function.id,
              let declared = space.signature(of: id, arity: function.arity) else {
            // No id (an inline function) or no declared signature (the
            // sparse column): the arity above is all that can honestly
            // be asserted, which is what the property list means by a
            // column being sparse.
            return true
        }
        return Self.functionIsSubtype(parameters: declared.parameters,
                                      result: declared.result,
                                      ofParameters: parameters, result: result)
    }

    public func matches(_ sequence: XDMSequence) -> Bool {
        // empty-sequence() is a type with no occurrence indicator: it
        // matches only the empty sequence, and matches it regardless
        // of what an indicator would say. none matches nothing, not even
        // the empty sequence.
        if case .noneType = itemType { return false }
        if case .emptySequence = itemType { return sequence.isEmpty }
        guard occurrence.admits(sequence.count) else { return false }
        return sequence.allSatisfy { matches(item: $0, space: nil) }
    }

    private func matches(item: Item, space: FunctionSpace?) -> Bool {
        switch (itemType, item) {
        case (.anyItem, _):
            return true
        case (.choice(let alternatives), _):
            return alternatives.contains { SequenceType($0).matches(item: item, space: space) }
        case (.enumeration(let values), .atomic(let value)):
            return Self.atomic(value.xsdTypeName, isInstanceOf: "string")
                && values.contains(Item.atomic(value).stringValue)
        case (.enumeration, _):
            return false
        case (.record(let fields), .map(let map)):
            // a labeled map is a record (plan-0130: "record(*) matches any
            // record: that is, any map with a type annotation identifying it
            // as an instance of a labeled record type")
            guard map.isRecord || map.label != nil else { return false }
            guard let fields else { return true }
            return map.count == fields.count && fields.allSatisfy { f in
                map.get(.string(f.name)).map { f.type.matches($0, space: space) } ?? false
            }
        case (.record, _):
            return false
        case (.labeledRecord(let name), .map(let map)):
            return map.label == name
        case (.labeledRecord, _):
            return false
        case (.emptySequence, _), (.noneType, _):
            return false
        case (.mapKeyed(let key, let value), .map(let map)):
            return map.entries.allSatisfy { entry in
                SequenceType(key).matches([.atomic(entry.0.value)], space: space)
                    && value.matches(entry.1, space: space)
            }
        case (.mapKeyed, _):
            return false
        case (.staticallyInvalid, _):
            // Unreachable in practice: `requireKnownType` raises before
            // any matching happens. Answering false here would turn a
            // static error into a quiet negative if a caller ever
            // forgot that call, so it is spelled out rather than left
            // to a default.
            return false
        case (.node(let wanted), .node(let n)):
            return wanted == nil || wanted == n.nodeKind
        case (.namedNode(.document, let name), .node(let n)):
            // document-node(element(N)): "a document node containing
            // exactly one element node, optionally accompanied by one or
            // more comment and processing instruction nodes", that element
            // matching element(N) (XPath 3.1 §2.5.5.3).
            guard n.nodeKind == .document else { return false }
            let children = n.children
            let elements = children.filter { $0.nodeKind == .element }
            guard elements.count == 1, !children.contains(where: { $0.nodeKind == .text }) else {
                return false
            }
            return SequenceType(.namedNode(.element, name))
                .matches([.node(elements[0])])
        case (.namedNode(let wanted, let name), .node(let n)):
            // Kind AND name. The name is compared as an expanded name
            // — namespace URI and local part — never as a lexical
            // QName, so `p:a` and `Q{urn:p}a` are one test.
            return wanted == n.nodeKind
                && n.nodeName?.localName == name.localName
                && (n.nodeName?.namespaceURI ?? "") == name.namespaceURI
        case (.namedNode, _):
            return false
        case (.node, .atomic):
            return false
        case (.atomic, .node):
            // An untyped node is NOT an atomic value — matching would
            // require atomization, which `instance of` does not do.
            return false
        case (.atomic(let wanted), .atomic(let value)):
            return Self.atomic(value.xsdTypeName, isInstanceOf: wanted)
        // Function tests. Maps and arrays ARE function items (XPath 3.1 §2.5.5.7)
        // and match function(*) — a map is a function from key to
        // value, an array from position to member, which is exactly
        // why `$map(key)` and `$array(1)` are call syntax.
        case (.function(.wildcard), .function), (.function(.wildcard), .map),
             (.function(.wildcard), .array):
            return true
        case (.function(.typed(let parameters, let result)), .function(let f)):
            // A declared signature belongs to a ROW, asked of the space
            // when there is one. It used to look the item's LOCAL NAME
            // up in `FunctionSignatures` — which answered `fn:abs`'s type
            // for a stylesheet's `my:abs`, a wrong answer that looked right.
            return functionMatches(f, parameters: parameters, result: result, space: space)
        case (.function(.typed(let parameters, let result)), .map(let map)):
            // A map is a function from an atomic key to its value, and to
            // the empty sequence for an absent key (XPath 3.1 §2.5.6.2):
            // it matches function(A) as R when A is atomic, R admits the
            // empty sequence and every value matches R — `map{1:'A'}
            // instance of function(xs:integer) as xs:string` is false,
            // `... as xs:string?` true (plan-0019 S4, MapTest-059…066).
            guard parameters.count == 1,
                  parameters[0].isSubtype(of: SequenceType(.atomic("anyAtomicType"))),
                  result.matches([]) else { return false }
            return map.entries.allSatisfy { result.matches($0.1, space: space) }
        case (.function(.typed(let parameters, let result)), .array(let array)):
            // An array, from an integer position to its member (an
            // out-of-range position is an error, not the empty sequence).
            guard parameters.count == 1,
                  parameters[0].isSubtype(of: SequenceType(.atomic("integer"))) else { return false }
            return array.members.allSatisfy { result.matches($0, space: space) }
        case (.function, .atomic), (.function, .node):
            return false
        // (.emptySequence, _) and (.staticallyInvalid, _) answered above
        case (.atomic, .function), (.node, .function):
            return false
        case (.atomic, .map), (.atomic, .array),
             (.node, .map), (.node, .array):
            // A map or array is a function item: neither an atomic
            // value nor a node, so it matches neither kind of test.
            return false
        // Map and array tests (XPath 3.1 §2.5.5.8, §2.5.5.9): `map(*)` any map;
        // `map(K, V)` every key an instance of K and every value of V;
        // `array(T)` every member an instance of T.
        case (.map(let key, let value), .map(let map)):
            guard let key, let value else { return true }
            return map.entries.allSatisfy { entry in
                AtomicTypes.isSubtype(entry.0.value.xsdTypeName, of: key)
                    && value.matches(entry.1, space: space)
            }
        case (.array(let member), .array(let array)):
            guard let member else { return true }
            return (1...max(array.count, 1)).allSatisfy { position in
                array.count == 0 || member.matches((try? array.get(position)) ?? [], space: space)
            }
        // spec:xpath-40#id-generalized-node-types “Generalized Node Types”: "The type node() is
        // equivalent to the choice type jnode() | xnode()" — only a 4.0
        // evaluation holds a JNode (plan-0053); every other item type
        // here is an XNode, atomic, function, map or array test, which no
        // JNode matches
        case (.node(nil), .jnode):
            return true
        case (.jnode(let key, let type), .jnode(let j)):
            return Self.jnodeMatches(j, key, type)
        case (.jnode, _):
            return false
        // (.namedNode, _) answered above
        case (.node, .jnode), (.atomic, .jnode), (.function, .jnode):
            return false
        case (.map, _), (.array, _), (_, .map), (_, .array):
            return false
        }
    }
}

extension AtomicValue {
    /// The XSD type name this value carries.
    ///
    /// The names are the spine's names, so `isSubtype` can be asked
    /// about them directly — `integer` answers yes to `decimal` and
    /// to `anyAtomicType` because the emitted chain says so, not
    /// because this file knows the hierarchy.
    public var xsdTypeName: String {
        switch self {
        // TYPE space — the whole point of the annotation. Everything
        // else in the package strips it; this reports it.
        case .derived(_, let name):
            return name
        case .string:        return "string"
        case .boolean:       return "boolean"
        case .anyURI:        return "anyURI"
        case .untypedAtomic: return "untypedAtomic"
        case .qName:         return "QName"
        case .dateTime:      return "dateTime"
        case .date:          return "date"
        case .time:          return "time"
        case .gregorian(let g): return g.kind.rawValue
        case .duration(let d):  return d.kind.rawValue
        case .number(let n):
            switch n {
            case .integer: return "integer"
            case .decimal: return "decimal"
            case .double:  return "double"
            case .float:   return "float"
            }
        }
    }
}
