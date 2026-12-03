import Foundation
import XDM
import XDMGenerated

/// Tier 0: the emitted table joined to this engine's implementations.
///
/// The CL emitter says which functions EXIST and what arities they
/// have; this file says which of them this engine can actually run.
/// The join is by (namespace, local name, arity) and happens once, at
/// static-initialiser time.
///
/// Three sources of implementation, because the engine has three:
/// the hand-written `FunctionEntry` rows for `fn:`, the `map:`/`array:`
/// switch, and the `xs:` constructors. A row that none of them
/// implements keeps its place in the table with a nil implementation —
/// that is what makes `math:pi()` a parse error naming the gap rather
/// than an unknown name.
extension FunctionSpace {

    public static let builtins: FunctionSpace = {
        let problems = builtinsJoinProblems()
        precondition(problems.isEmpty,
                     "the function table and this engine's implementations disagree:\n"
                     + problems.joined(separator: "\n"))
        return build()
    }()

    /// What the join could not reconcile, as sentences.
    ///
    /// Split out from `builtins` so that it can be TESTED. Phase A's
    /// spec asked for a trap; a trap takes the test runner with it, so
    /// phases B and C asked instead for a pure function that reports
    /// and a `precondition` that consumes it (findings B-5, C-endorsed).
    /// The trap survives; the invariant becomes checkable.
    ///
    /// What it catches: a hand-written `FunctionEntry` the emitted
    /// table does not know, or an arity of one that the table has no
    /// row for. Either is drift between the two implementations that
    /// the emitter cannot see from its side.
    public static func builtinsJoinProblems() -> [String] {
        var problems: [String] = []
        var rowsByName: [String: [FunctionTable.Row]] = [:]
        for row in FunctionTable.rows where row.namespaceURI == fnNamespace {
            rowsByName[row.localName, default: []].append(row)
        }
        for entry in FunctionLibrary.allEntries {
            guard let rows = rowsByName[entry.localName] else {
                problems.append("  fn:\(entry.localName) is implemented here and has no row "
                                + "in the emitted table")
                continue
            }
            let accepted = rows.contains { row in entry.accepts(arity: row.minArity) }
            if !accepted {
                problems.append("  fn:\(entry.localName) accepts "
                                + "\(entry.minArity)…\(entry.maxArity.map(String.init) ?? "n") "
                                + "and the table has no row in that range")
            }
        }
        return problems
    }

    private static func build() -> FunctionSpace {
        var names: [QName] = []
        var arities: [Arity] = []
        var tiers: [Tier] = []
        var implementations: [FunctionImplementation?] = []
        var policies: [ArgumentPolicy] = []
        var signatures: [FunctionSignature?] = []
        var variadicSignatures: [VariadicSignature?] = []
        var hidden: Set<Int32> = []
        names.reserveCapacity(FunctionTable.rows.count)

        for (index, row) in FunctionTable.rows.enumerated() {
            let arity: Arity = row.maxArity == nil
                ? .variadic(minimum: row.minArity)
                : .fixed(row.minArity)
            names.append(QName(namespaceURI: row.namespaceURI, localName: row.localName))
            arities.append(arity)
            tiers.append(.builtin)
            // F&O 4.0 only: not a function of this, the 3.1, space (XPath
            // 3.1 §3.1.5.1, XPST0017); builtins40 shows it (plan-0065 S4)
            if row.language == .fo40Only { hidden.insert(Int32(index)) }
            implementations.append(implementation(for: row))
            policies.append(declaredArguments31(row, index: index))
            signatures.append(index < FunctionSignatures.byID.count
                              ? FunctionSignatures.byID[index] : nil)
            variadicSignatures.append(index < FunctionSignatures.variadicByID.count
                                      ? FunctionSignatures.variadicByID[index] : nil)
        }
        // xs:numeric and xs:error, the two built-in UNION types of XPath
        // 3.1 (§2.5.1; XSD 1.1 for xs:error), each with a constructor
        // (XPath 3.1 §3.14.4, "for every ... union type in the in-scope schema
        // types"). The CL engine's emitted table has no row for either
        // (tools/emit-swift.lisp, engine 41df38e0, and still at fe8d5646,
        // emitter version 2; a question for the coordinator), so they are
        // appended here, after every generated
        // row, whose indices stay as emitted (plan-0019 S3).
        for local in Constructors.unionTypes {
            names.append(QName(namespaceURI: Constructors.namespaceURI, localName: local))
            arities.append(.fixed(1))
            tiers.append(.builtin)
            implementations.append({ arguments, environment in
                try Constructors.construct(local, arguments[0], namespaces: environment.staticNamespaces)
            })
            policies.append(.arguments(DeclaredSignatures.constructor(local)))
            signatures.append(DeclaredSignatures.constructor(local))
            variadicSignatures.append(nil)
        }
        // fn:transform#1 (F&O 3.1 §16.3.2, `$options as map(*)') is the
        // emitted table's own row since emitter version 2 (cl plan-0054 S1:
        // &aux is not an arity), so the row plan-0028 S2 appended here for it
        // is gone (plan-0065 S4, R-S2).
        return FunctionSpace(names: names, arities: arities, tiers: tiers,
                             implementations: implementations, policies: policies,
                             signatures: signatures, variadicSignatures: variadicSignatures,
                             ancestors: [], hidden: hidden)
    }

    /// The closure that runs a row, or nil when this engine has none.
    private static func implementation(for row: FunctionTable.Row) -> FunctionImplementation? {
        switch row.namespaceURI {
        case fnNamespace:
            guard let entry = FunctionLibrary.entry(localName: row.localName,
                                                    arity: row.minArity) else { return nil }
            return entry.implementation

        case MapArrayLibrary.mapNamespace, MapArrayLibrary.arrayNamespace:
            // The switch inside `callMap`/`callArray` stays where it
            // is: those bodies ARE the implementation, and this arc's
            // measurement claim was never about map/array dispatch.
            let namespaceURI = row.namespaceURI
            let localName = row.localName
            return { arguments, environment in
                try MapArrayLibrary.call(namespaceURI: namespaceURI, localName: localName,
                                         arguments: arguments, environment)
            }

        case Constructors.namespaceURI:
            let localName = row.localName
            guard Constructors.isConstructible(localName) else { return nil }
            return { arguments, environment in
                try Constructors.construct(localName, arguments[0],
                                           namespaces: environment.staticNamespaces)
            }

        case MathLibrary.namespace:
            // The fourteen F&O 3.1 §4.8 rows, implemented since 2026-09-11
            // (MathFunctions.swift); their arguments converted by F&O 3.1's
            // declared signatures since plan-0133 (declaredArguments31).
            let localName = row.localName
            return { arguments, environment in
                try MathLibrary.call(localName: localName, arguments: arguments, environment)
            }

        default:
            return nil
        }
    }

    /// Row ROW's declared signature under XPath 3.1, as its argument policy
    /// (plan-0133): every row converts its arguments by it, from the table
    /// that declares it, and none is left as evaluated.
    ///
    /// - An fn: function XSLT declares for itself (current, key, document,
    ///   system-property, snapshot …): XSLT 3.0's prototype
    ///   (DeclaredSignatures.parsedXSLT). Before plan-0133 these took the
    ///   emitted F&O argument conventions, and fn:snapshot's emitted
    ///   signature, `node()*' where XSLT 3.0 §18.4 declares `$input as
    ///   item()*', was exempted by name.
    /// - An fn: row with an emitted signature: it (plan-0019 S4).
    /// - An fn:, map:, array: or math: row F&O 3.1 declares: F&O 3.1's
    ///   (DeclaredSignatures, the CL engine's spec-derived table; plan-0026 S4,
    ///   plan-0129 for map: and array:; math: since plan-0133, whose bodies
    ///   promoted by hand).
    /// - fn:concat, variadic: its rule, `xs:anyAtomicType?' each.
    /// - An xs: constructor: F&O 3.1 §18.1's form, `xs:anyAtomicType?'.
    /// - A row no pinned specification declares at its arity: item()* at each
    ///   parameter, which is what an undeclared parameter is (plan-0133 S1
    ///   listed eight; none since the CL export at f6b127b7, cl plan-0218 —
    ///   CallBoundaryConversionTests.undeclared31).
    static func declaredArguments31(_ row: FunctionTable.Row, index: Int) -> ArgumentPolicy {
        if row.maxArity == nil, index < FunctionSignatures.variadicByID.count,
           let rule = FunctionSignatures.variadicByID[index] {
            return .variadicArguments(rule)
        }
        let arity = row.minArity
        if row.namespaceURI == fnNamespace, let xslt = DeclaredSignatures.parsedXSLT(row.localName, arity: arity) {
            return .arguments(xslt)
        }
        if row.namespaceURI == fnNamespace, index < FunctionSignatures.byID.count,
           let emitted = FunctionSignatures.byID[index] {
            return .arguments(emitted)
        }
        if let declared = DeclaredSignatures.parsedArguments(row.namespaceURI, row.localName, arity: arity) {
            return .arguments(declared)
        }
        if row.namespaceURI == Constructors.namespaceURI {
            return .arguments(DeclaredSignatures.constructor(row.localName))
        }
        return .arguments(FunctionSignature.undeclared(arity: arity))
    }
}
