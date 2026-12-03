import Foundation
import XDM
import XDMGenerated

/// Every function an expression may call, each with an id.
///
/// The point of this type is that a function's identity is decided
/// ONCE — when the expression is parsed — and everything afterwards
/// is an array index. Before it, every call hashed its local name
/// twice (`FunctionLibrary.byName` and `ArgConventions.byFunctionName`),
/// scanned the entries of that name for one accepting its arity, and
/// — for an `xsl:function` — scanned the stylesheet's declarations
/// comparing two `String`s per candidate, on every call, at every
/// recursion level.
///
/// Three tiers fill the rows and never interleave:
///
/// - **tier 0**, the built-ins, numbered by the CL emitter
///   (`FunctionTable.generated.swift`) because the CL side is the one
///   that knows the vocabulary;
/// - **tier 1**, functions a host registers through `Builder` before
///   anything is parsed;
/// - **tier 2**, `xsl:function` declarations, appended by the XSLT
///   compiler after its declaration pre-pass.
///
/// The metadata is a PROPERTY LIST — one column per property, indexed
/// by id, sparse where nothing is declared. A later column ("is this
/// function context-dependent", "is it deterministic") is one more
/// array and one more accessor, with no change to any id or to the IR.
///
/// ## Flattened, not chained
///
/// A space built by extending another COPIES the parent's columns, so
/// the hot path is `columns[id.raw]` with no parent pointer to follow
/// and no chain to search. Tier 0 is 333 rows; a copy is microseconds,
/// spaces are built a handful of times per process, and the columns
/// are read billions of times.
///
/// ## Sendable
///
/// `final class … Sendable`, and every column is: `QName` is Sendable,
/// `FunctionImplementation` is `@Sendable`, `ArgConvention`,
/// `FunctionSignature` and `SequenceType` are Sendable. **Tier-2
/// bodies are not** — `[Instruction]` and `XPathIR` are not Sendable
/// and running one needs the transformer, which exists per transform
/// rather than per compile — so the space holds only a trampoline for
/// them and the compiled body stays on the `Stylesheet`.
///
/// The technique: spec:doc-swift-evaluation#function-ids (implements) “A function is found once, and is then a number”.
public final class FunctionSpace: Sendable {

    // MARK: - Vocabulary

    public enum Tier: Sendable, Equatable {
        case builtin, host, stylesheet
    }

    /// What arities a row accepts. `fn:concat` is the only variadic
    /// name in the engine's vocabulary; its minimum is 2 (the F&O
    /// rule), not the 0 its `&rest` lambda list would allow.
    public enum Arity: Sendable, Equatable, Hashable {
        case fixed(Int)
        case variadic(minimum: Int)

        public func accepts(_ count: Int) -> Bool {
            switch self {
            case .fixed(let n):            return count == n
            case .variadic(let minimum):   return count >= minimum
            }
        }

        /// The smallest arity this row accepts — what `resolve` uses
        /// when it needs one representative.
        public var minimum: Int {
            switch self {
            case .fixed(let n):            return n
            case .variadic(let minimum):   return minimum
            }
        }
    }

    // MARK: - Columns

    private struct Key: Hashable, Sendable {
        let namespaceURI: String
        let localName: String
    }

    private let names: [QName]
    private let arities: [Arity]
    private let tiers: [Tier]
    private let implementations: [FunctionImplementation?]
    private let policies: [ArgumentPolicy]
    private let signatures: [FunctionSignature?]
    private let variadicSignatures: [VariadicSignature?]

    /// `(namespace, local)` → the rows of that name, in id order. The
    /// ONE structure a byte-trie replaces in phase 2; nothing outside
    /// `resolve` and `arities(namespace:localName:)` reads it.
    private let index: [Key: [Int32]]

    /// Every space this one extends, so `extends(_:)` is a set
    /// membership rather than a walk. Identity by reference: a space
    /// is a unique object and copying its rows does not make a second
    /// space the same space.
    private let ancestors: Set<ObjectIdentifier>

    /// Rows this space has and does not resolve (plan-0065 S4): in the 3.1
    /// space, `builtins`, and every space built on it, the rows the
    /// emitted table marks `.fo40Only` — F&O 4.0 declares them and F&O 3.1
    /// does not, so a 3.1 static context has no such function and the call
    /// is XPST0017 (XPath 3.1 §3.1.5.1). They keep their index, because the
    /// index is the id; `builtins40` resolves every row.
    private let hidden: Set<Int32>

    // MARK: - Construction

    init(names: [QName], arities: [Arity], tiers: [Tier],
                     implementations: [FunctionImplementation?],
                     policies: [ArgumentPolicy], signatures: [FunctionSignature?],
                     variadicSignatures: [VariadicSignature?],
                     ancestors: Set<ObjectIdentifier>, hidden: Set<Int32> = []) {
        self.names = names
        self.arities = arities
        self.tiers = tiers
        self.implementations = implementations
        self.policies = policies
        self.signatures = signatures
        self.variadicSignatures = variadicSignatures
        self.ancestors = ancestors
        self.hidden = hidden
        var index: [Key: [Int32]] = [:]
        index.reserveCapacity(names.count)
        for (offset, name) in names.enumerated() {
            index[Key(namespaceURI: name.namespaceURI, localName: name.localName),
                  default: []].append(Int32(offset))
        }
        self.index = index
    }

    // MARK: - Shape

    public var count: Int { names.count }

    /// The rows of one tier, contiguous and in tier order.
    public func tierRange(_ tier: Tier) -> Range<Int32> {
        var low = 0
        while low < tiers.count && tiers[low] != tier { low += 1 }
        var high = low
        while high < tiers.count && tiers[high] == tier { high += 1 }
        return Int32(low)..<Int32(high)
    }

    /// Are OTHER's rows a prefix of mine, with the same meaning?
    ///
    /// This is the invariant that makes an IR parsed against a host's
    /// space evaluable in the stylesheet's space that extends it:
    /// every id the parser assigned still names the same function.
    public func extends(_ other: FunctionSpace) -> Bool {
        other === self || ancestors.contains(ObjectIdentifier(other))
    }

    // MARK: - Resolution (the replaceable resolver)

    /// The id of `(namespace, local)` at `arity`, or nil.
    ///
    /// Among the rows of a name that accept the arity, the HIGHEST
    /// TIER wins — a stylesheet's `my:f#1` beats a host's, unless the
    /// declaration said `override-extension-function="no"`, which the
    /// compiler expresses by not registering the tier-2 row at all.
    /// Tier 0 can never be shadowed, because tiers 1 and 2 may not
    /// declare into its namespaces.
    ///
    /// **A row with no implementation DOES resolve**, and raises when
    /// it is called. The specification's §3.2 said the opposite — an
    /// unimplemented row is "not in scope", so `math:pi()` would be
    /// XPST0017 at parse — and building it that way cost **142 cases**
    /// of the W3C XSLT survey in one run: a stylesheet with a single
    /// call to a function this engine has not implemented stopped
    /// compiling ENTIRELY, including the templates that had nothing to
    /// do with it and the branches that would never have reached the
    /// call. Refusals went 306 -> 481, of which 284 were `parse:
    /// XPST0017`.
    ///
    /// The distinction the spec's rule missed: XSLT 3.0 §3.9.1 makes a
    /// call to a function that does not EXIST a static error, and that
    /// is what this arc moves to parse time. A function the language
    /// defines and this processor has not got to yet is a PROCESSOR
    /// GAP, not a static error in the stylesheet — a conforming
    /// processor implements it, and refusing the whole module for it
    /// converts a gap into a wall. So the name resolves, the id is
    /// carried, and `FunctionLibrary.invoke` raises XPST0017 at the
    /// call — the one runtime raise site left, reached only by a
    /// function that genuinely exists.
    ///
    /// `arities(namespace:localName:)` still filters by
    /// implementation, so `fn:function-available` answers false and a
    /// diagnostic still offers only spellings that would work.
    public func resolve(namespace: String, localName: String, arity: Int) -> FunctionID? {
        guard let rows = index[Key(namespaceURI: namespace, localName: localName)]
        else { return nil }
        var best: Int32?
        for row in rows where !hidden.contains(row) && arities[Int(row)].accepts(arity) {
            if best == nil || tierRank(tiers[Int(row)]) >= tierRank(tiers[Int(best!)]) {
                best = row
            }
        }
        return best.map { FunctionID(raw: $0) }
    }

    /// The same, for a caller holding a QName. ONE resolver with two
    /// spellings of its argument, not two resolvers: the dynamic paths
    /// must see exactly what the static path sees, and two
    /// implementations of "find this function" is how they stop.
    public func lookup(_ name: QName, arity: Int) -> FunctionID? {
        resolve(namespace: name.namespaceURI, localName: name.localName, arity: arity)
    }

    /// The arities this name DOES accept — what a diagnostic offers
    /// when the arity is wrong, and what `fn:function-available#1`
    /// asks. Empty means no such name.
    public func arities(namespace: String, localName: String) -> [Arity] {
        guard let rows = index[Key(namespaceURI: namespace, localName: localName)]
        else { return [] }
        return rows.filter { !hidden.contains($0) && implementations[Int($0)] != nil }.map { arities[Int($0)] }
    }

    /// Does the engine's vocabulary DECLARE this name without
    /// implementing it?
    ///
    /// Two shapes of that, and the diagnostic does not distinguish
    /// them because a user cannot: a row exists but carries no
    /// implementation (`math:pi`, which the CL side implements and
    /// this engine does not), or no row exists because the CL side
    /// exports the name with no definition at all and therefore
    /// declares no arity for it (`fn:collation-key` and seven others,
    /// listed by the emitter in `FunctionTable.declaredNotImplemented`).
    ///
    /// A name whose every row this space hides is neither: in a 3.1 space
    /// an F&O 4.0-only name is no function at all (plan-0065 S4).
    public func isDeclaredButNotImplemented(namespace: String, localName: String) -> Bool {
        let rows = index[Key(namespaceURI: namespace, localName: localName)] ?? []
        let visible = rows.filter { !hidden.contains($0) }
        if !rows.isEmpty && visible.isEmpty { return false }
        if FunctionTable.declaredNotImplemented[namespace]?.contains(localName) == true {
            return true
        }
        guard !visible.isEmpty else { return false }
        return visible.allSatisfy { implementations[Int($0)] == nil }
    }

    private func tierRank(_ tier: Tier) -> Int {
        switch tier {
        case .builtin:    return 0
        case .host:       return 1
        case .stylesheet: return 2
        }
    }

    // MARK: - The property list

    public func name(of id: FunctionID) -> QName {
        precondition(valid(id), "function id \(id.raw) is out of range for this space "
                     + "(\(count) rows) — an IR was evaluated in a space that does not "
                     + "extend the one it was parsed against")
        return names[Int(id.raw)]
    }

    public func arity(of id: FunctionID) -> Arity {
        precondition(valid(id), "function id \(id.raw) is out of range")
        return arities[Int(id.raw)]
    }

    public func tier(of id: FunctionID) -> Tier {
        precondition(valid(id), "function id \(id.raw) is out of range")
        return tiers[Int(id.raw)]
    }

    public func implementation(of id: FunctionID) -> FunctionImplementation? {
        precondition(valid(id), "function id \(id.raw) is out of range")
        return implementations[Int(id.raw)]
    }

    public func argumentPolicy(of id: FunctionID) -> ArgumentPolicy {
        precondition(valid(id), "function id \(id.raw) is out of range")
        return policies[Int(id.raw)]
    }

    /// The declared signature at a given arity, synthesising the
    /// variadic case: a named reference FIXES the arity (XPath 3.1 §3.1.6), so
    /// `concat#3` has an ordinary three-parameter function type even
    /// though `fn:concat` has no variadic TYPE in the language.
    ///
    /// nil means nothing was declared, and a typed function test on
    /// that id answers by arity alone — the sparse column behaving as
    /// the property list intends rather than inventing a type.
    public func signature(of id: FunctionID, arity: Int) -> FunctionSignature? {
        precondition(valid(id), "function id \(id.raw) is out of range")
        if let exact = signatures[Int(id.raw)] { return exact }
        guard let rule = variadicSignatures[Int(id.raw)], arity >= rule.minimumArity else {
            return nil
        }
        return FunctionSignature(parameters: Array(repeating: rule.parameter, count: arity),
                                 result: rule.result)
    }

    private func valid(_ id: FunctionID) -> Bool {
        id.raw >= 0 && Int(id.raw) < names.count
    }
}

/// How a function's arguments are prepared before its body sees them: by the
/// function's declared signature, always (plan-0133).
///
/// There is no case that skips it. Until plan-0133 there were two — `.raw`
/// (map:, array:, math: and xs: rows, every XPath 4.0 row, a host function
/// without a signature: the arguments as evaluated) and `.conventions` (the
/// emitted F&O argument conventions, atomize-or-keep by position) — and a
/// built-in reached its body without its signature's conversion wherever a
/// row was left on one of them (plan-0133 S1: 107 rows of the 3.1 space, 316
/// of the 4.0 one). XPath 3.1 §3.1.5.1: "Each argument value is converted to
/// the corresponding parameter type in F's signature by applying the
/// function conversion rules"; spec:xpath-40#id-eval-static-function-call “Evaluating Static Function Calls”, "the declared type
/// associated with the corresponding parameter in the function declaration,
/// defaulting to item()*". What a function declares nothing for is declared
/// item()*, which every value already matches: Coercion elides it.
public enum ArgumentPolicy: Sendable {
    /// The conversion rules for the ARGUMENTS: a built-in row's declared
    /// signature, its version's (FunctionSpace.declaredArguments31,
    /// Functions40.declaredArguments40). Its result is the implementation's,
    /// whose types are not all the declared ones yet (current-dateTime answers
    /// an xs:dateTime where xs:dateTimeStamp is declared).
    case arguments(FunctionSignature)
    /// The same for a variadic row (fn:concat), every argument against its
    /// one parameter type.
    case variadicArguments(VariadicSignature)
    /// The conversion rules per parameter, and the result converted to the
    /// declared result type: a host's or an xsl:function's signature.
    case signature(FunctionSignature)
}

public enum FunctionSpaceError: Error, Equatable {
    /// The XTSE0080 list. A host may not register into a namespace the
    /// specifications own; there is no XPath error code for a host API
    /// misuse and none is invented here.
    case reservedNamespace(String)
    /// A function must be in a namespace, as `xsl:function` must
    /// (XTSE0740).
    case emptyNamespace
    case duplicate(QName, arity: Int)
    case signatureArityMismatch(QName, declared: Int, registered: Int)
    /// One stylesheet, one tier 2: the import-precedence rules are
    /// defined over a single package's declarations, and two tier-2
    /// layers would need an ordering nobody has given.
    case alreadyHasStylesheetTier
}

extension FunctionSpace {

    /// Namespaces no host and no stylesheet may declare into.
    public static let reservedNamespaces: Set<String> = [
        fnNamespace,
        Constructors.namespaceURI,
        "http://www.w3.org/2001/XMLSchema-instance",
        "http://www.w3.org/2005/xpath-functions/math",
        MapArrayLibrary.mapNamespace,
        MapArrayLibrary.arrayNamespace,
        "http://www.w3.org/1999/XSL/Transform",
        "http://www.w3.org/2005/xqt-errors",
        "http://www.w3.org/XML/1998/namespace",
    ]

    /// Builds a space by extending one. A `struct`, used on one thread
    /// and consumed by `build()`, which is why it is not `Sendable`
    /// and does not need to be.
    public struct Builder {
        private let parent: FunctionSpace
        private var names: [QName]
        private var arities: [Arity]
        private var tiers: [Tier]
        private var implementations: [FunctionImplementation?]
        private var policies: [ArgumentPolicy]
        private var signatures: [FunctionSignature?]
        private var variadicSignatures: [VariadicSignature?]
        private var hidden: Set<Int32>

        public init(extending parent: FunctionSpace = .builtins) {
            self.parent = parent
            self.names = parent.namesColumn
            self.arities = parent.aritiesColumn
            self.tiers = parent.tiersColumn
            self.implementations = parent.implementationsColumn
            self.policies = parent.policiesColumn
            self.signatures = parent.signaturesColumn
            self.variadicSignatures = parent.variadicSignaturesColumn
            self.hidden = parent.hiddenColumn
        }

        /// The F&O 4.0-only rows the parent hides, resolved here: XPath
        /// 4.0's space (`builtins40`) has every function F&O 4.0 declares
        /// (plan-0065 S4). Internal: a host chooses the language by the space
        /// it extends, not by this.
        mutating func showLanguage40() {
            hidden = []
        }

        /// The signature a function test reads for row INDEX of the space
        /// extended (plan-0094 S1: F&O 4.0's in `builtins40', or none).
        /// Internal: a host's rows carry the signature they are made with.
        mutating func declare40(_ index: Int, _ signature: FunctionSignature?) {
            signatures[index] = signature
        }

        /// The signature row INDEX has so far.
        func declaredSignature(_ index: Int) -> FunctionSignature? { signatures[index] }

        /// Row INDEX of the space extended converts its arguments by POLICY
        /// here (plan-0133: XPath 4.0's built-ins by F&O 4.0's declared
        /// signature, Functions40.declaredArguments40). Internal: a host's rows
        /// carry the policy they are made with.
        mutating func convertArguments(_ index: Int, _ policy: ArgumentPolicy) {
            policies[index] = policy
        }

        /// The policy row INDEX has so far.
        func argumentPolicy(_ index: Int) -> ArgumentPolicy { policies[index] }

        @discardableResult
        public mutating func register(namespace: String, localName: String, arity: Int,
                                      signature: FunctionSignature? = nil,
                                      _ body: @escaping FunctionImplementation) throws
            -> FunctionID {
            try add(namespace: namespace, localName: localName, arity: .fixed(arity),
                    tier: .host, signature: signature, implementation: body)
        }

        /// One row per arity in the range, sharing one closure. A
        /// signature would have to be one arity's, so this form takes
        /// none; register the arities separately if they are typed.
        @discardableResult
        public mutating func register(namespace: String, localName: String,
                                      arities range: ClosedRange<Int>,
                                      _ body: @escaping FunctionImplementation) throws
            -> [FunctionID] {
            try range.map {
                try add(namespace: namespace, localName: localName, arity: .fixed($0),
                        tier: .host, signature: nil, implementation: body)
            }
        }

        /// Tier 2 — the XSLT compiler's, not a host's.
        ///
        /// Public because the compiler lives in another module, and
        /// named so that a host reading the API sees what it is for: a
        /// host that wants a stylesheet function writes a stylesheet.
        /// The builder still refuses a second tier-2 layer.
        @discardableResult
        public mutating func declareStylesheetFunction(
            name: QName, arity: Int, signature: FunctionSignature?,
            implementation: @escaping FunctionImplementation) throws -> FunctionID {
            try add(namespace: name.namespaceURI, localName: name.localName,
                    arity: .fixed(arity), tier: .stylesheet,
                    signature: signature, implementation: implementation)
        }

        /// XPath 4.0's built-ins (plan-0046 S6): a row in a reserved
        /// namespace at the host's rank, so it answers before a 3.1
        /// built-in of the same name and arity — in `builtins40` only,
        /// which no 3.1 run reads. Internal: a host may not do this.
        @discardableResult
        mutating func registerLanguage40(namespace: String, localName: String, arity: Arity,
                                         signature: FunctionSignature? = nil,
                                         _ body: @escaping FunctionImplementation) throws -> FunctionID {
            try add(namespace: namespace, localName: localName, arity: arity,
                    tier: .host, signature: signature, implementation: body, reservedAllowed: true)
        }

        /// A 4.0 row for an F&O 3.1 function: its own body, its arguments
        /// converted by F&O 4.0's declared parameter types (plan-0053 S5),
        /// and DECLARED as the signature a function test reads — the 3.1
        /// row's until plan-0094 S1, F&O 4.0's or none since
        /// (Functions40.declared40).
        mutating func registerLanguage40(namespace: String, localName: String, arity: Int,
                                         arguments: FunctionSignature, declared: FunctionSignature?,
                                         _ body: @escaping FunctionImplementation) throws {
            let id = try add(namespace: namespace, localName: localName, arity: .fixed(arity),
                             tier: .host, signature: nil, implementation: body, reservedAllowed: true)
            policies[Int(id.raw)] = .arguments(arguments)
            signatures[Int(id.raw)] = declared
        }

        private mutating func add(namespace: String, localName: String, arity: Arity,
                                  tier: Tier, signature: FunctionSignature?,
                                  implementation: @escaping FunctionImplementation,
                                  reservedAllowed: Bool = false) throws
            -> FunctionID {
            guard !namespace.isEmpty else { throw FunctionSpaceError.emptyNamespace }
            guard reservedAllowed || !FunctionSpace.reservedNamespaces.contains(namespace) else {
                throw FunctionSpaceError.reservedNamespace(namespace)
            }
            if tier == .host, !parent.tierRange(.stylesheet).isEmpty {
                throw FunctionSpaceError.alreadyHasStylesheetTier
            }
            let name = QName(namespaceURI: namespace, localName: localName)
            if let signature, signature.parameters.count != arity.minimum {
                throw FunctionSpaceError.signatureArityMismatch(
                    name, declared: signature.parameters.count, registered: arity.minimum)
            }
            for row in 0..<names.count where names[row] == name
                && tiers[row] == tier && arities[row] == arity {
                throw FunctionSpaceError.duplicate(name, arity: arity.minimum)
            }
            names.append(name)
            arities.append(arity)
            tiers.append(tier)
            implementations.append(implementation)
            // a function declaring nothing declares item()* (plan-0133)
            policies.append(signature.map { ArgumentPolicy.signature($0) }
                            ?? .arguments(FunctionSignature.undeclared(arity: arity.minimum)))
            signatures.append(signature)
            variadicSignatures.append(nil)
            return FunctionID(raw: Int32(names.count - 1))
        }

        public func build() -> FunctionSpace {
            FunctionSpace(names: names, arities: arities, tiers: tiers,
                          implementations: implementations, policies: policies,
                          signatures: signatures, variadicSignatures: variadicSignatures,
                          ancestors: parent.ancestorsIncludingSelf, hidden: hidden)
        }
    }
}

// The columns a Builder copies. `fileprivate` would not reach the
// nested Builder from an extension in the same file under every
// compiler version, so these are internal accessors with no public
// surface — the columns themselves stay private.
extension FunctionSpace {
    var namesColumn: [QName] { names }
    var aritiesColumn: [Arity] { arities }
    var tiersColumn: [Tier] { tiers }
    var implementationsColumn: [FunctionImplementation?] { implementations }
    var policiesColumn: [ArgumentPolicy] { policies }
    var signaturesColumn: [FunctionSignature?] { signatures }
    var variadicSignaturesColumn: [VariadicSignature?] { variadicSignatures }
    var hiddenColumn: Set<Int32> { hidden }
    var ancestorsIncludingSelf: Set<ObjectIdentifier> {
        ancestors.union([ObjectIdentifier(self)])
    }
}
