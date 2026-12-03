import Foundation
import XDM
import XDMGenerated

/// The F&O namespace.
public let fnNamespace = "http://www.w3.org/2005/xpath-functions"

/// A function's implementation: coerced arguments in, sequence out.
/// The environment is passed because a good many functions are
/// context-dependent (`position()`, `last()`, zero-arity `string()`).
public typealias FunctionImplementation =
    @Sendable ([XDMSequence], XPathEnvironment) throws -> XDMSequence

public struct FunctionEntry: Sendable {
    public let localName: String
    public let minArity: Int
    /// nil means unbounded — `fn:concat` takes two or more.
    public let maxArity: Int?
    public let implementation: FunctionImplementation

    public func accepts(arity: Int) -> Bool {
        arity >= minArity && (maxArity.map { arity <= $0 } ?? true)
    }
}

/// The function library.
///
/// The interesting part is not the lookup — it is `call`, where every
/// argument is converted by the row's declared signature before the body
/// sees it (plan-0133). Every call goes through it.
public enum FunctionLibrary {

    // `let`, not `var`: built once from the generated table and never
    // written again. As a `var` it was the package's only piece of
    // global mutable state, which under strict concurrency is a data
    // race whether or not anyone writes to it.
    private static let byName: [String: [FunctionEntry]] = {
        var table: [String: [FunctionEntry]] = [:]
        for entry in allFunctions {
            table[entry.localName, default: []].append(entry)
        }
        return table
    }()

    public static func lookup(localName: String, arity: Int) -> FunctionEntry? {
        byName[localName]?.first { $0.accepts(arity: arity) }
    }

    /// Every hand-written entry, for the tier-0 join and its guard.
    static var allEntries: [FunctionEntry] { allFunctions }

    /// The entry implementing `localName` at `arity`, if any — the
    /// join's question, which is `lookup`'s question under a name that
    /// says what the caller wants it for.
    static func entry(localName: String, arity: Int) -> FunctionEntry? {
        lookup(localName: localName, arity: arity)
    }

    /// `name#arity` as a VALUE, over an id the parser already
    /// resolved.
    ///
    /// The item closes over the environment of the REFERENCE, not of
    /// the eventual call — a function item is a combiner and carries
    /// what it closed over. Arity is not checked here any more, and
    /// this function cannot fail: XPath 3.1 §3.1.6 makes an unresolvable
    /// reference a static error, and it is now raised where the
    /// reference is written.
    public static func functionItem(_ id: FunctionID, arity: Int,
                                    _ env: XPathEnvironment) -> XDMFunction {
        XDMFunction(id: id, name: env.functions.name(of: id), arity: arity) { arguments in
            try invoke(id, arguments: arguments, env)
        }
    }

    // MARK: - Invocation

    /// Call a resolved function.
    ///
    /// This is the hot path the arc exists for. What used to be here:
    /// a `String` hash into `byName`, a linear scan of that name's
    /// entries for one accepting the arity, a second `String` hash
    /// into `ArgConventions.byFunctionName`, and a chain of namespace
    /// comparisons deciding whether the name was a constructor, a map
    /// function, a host function or an `fn:` function. What is here
    /// now: two array reads.
    ///
    /// The argument policy decides what the body sees: since plan-0133 the
    /// row's declared signature, always — the XPath 3.1 §3.1.5.2 conversion rules (XPath
    /// 4.0's coercion rules in a 4.0 space), and for a host's or a
    /// stylesheet's signature its result too.
    public static func invoke(_ id: FunctionID, arguments: [XDMSequence],
                              _ env: XPathEnvironment) throws -> XDMSequence {
        let space = env.functions
        guard let implementation = space.implementation(of: id) else {
            // Unreachable through a parsed expression: a row with no
            // implementation does not resolve, so no IR can name one.
            throw XDMError(.XPST0017,
                           "\(space.name(of: id)) is declared and not implemented")
        }
        return try call(implementation, space.argumentPolicy(of: id), space.name(of: id),
                        arguments: arguments, env)
    }

    /// A call with the row already looked up — what the closure
    /// compiler holds (`bind`), so a compiled call does no space reads.
    public typealias BoundCall = ([XDMSequence], XPathEnvironment) throws -> XDMSequence

    /// Look the row up ONCE in the space the expression was parsed
    /// against. Sound by the environment's invariant: an IR parsed
    /// against `space` runs only where `env.functions.extends(space)`,
    /// and an extension keeps the parent's rows. The space a SIGNATURE
    /// coerces in is still the evaluation's, as in `invoke`.
    static func bind(_ id: FunctionID, in space: FunctionSpace) -> BoundCall {
        let name = space.name(of: id)
        guard let implementation = space.implementation(of: id) else {
            return { _, _ in
                throw XDMError(.XPST0017, "\(name) is declared and not implemented")
            }
        }
        let policy = space.argumentPolicy(of: id)
        return { arguments, env in
            try call(implementation, policy, name, arguments: arguments, env)
        }
    }

    /// The argument policy applied and the body run: the one copy of
    /// it, behind both `invoke` and `bind`.
    private static func call(_ implementation: FunctionImplementation,
                             _ policy: ArgumentPolicy,
                             _ name: QName,
                             arguments: [XDMSequence],
                             _ env: XPathEnvironment) throws -> XDMSequence {
        // a tree the body builds is kept for the run (`NodeArena`)
        guard let arena = env.nodeArena else {
            return try callBody(implementation, policy, name, arguments: arguments, env)
        }
        let mark = TreeNode.sealMark
        let result = try callBody(implementation, policy, name, arguments: arguments, env)
        arena.keepRoots(of: result, sealedSince: mark)
        return result
    }

    private static func callBody(_ implementation: FunctionImplementation,
                                 _ policy: ArgumentPolicy,
                                 _ name: QName,
                                 arguments: [XDMSequence],
                                 _ env: XPathEnvironment) throws -> XDMSequence {
        // spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”: a JNode the declared type does not admit is its
        // jvalue (plan-0053; only a 4.0 evaluation holds a JNode)
        let arguments = env.language == .xpath40 ? JNodeCoercion.arguments(arguments, of: name) : arguments
        switch policy {
        case .arguments(let signature):
            let arguments = env.xpath10Compatible ? xpath10Arguments(arguments, signature) : arguments
            return try implementation(try Coercion.convert(arguments, to: signature, function: name,
                                                           in: env.functions, atBuiltin: true), env)

        case .variadicArguments(let rule):
            let signature = FunctionSignature(parameters: Array(repeating: rule.parameter, count: arguments.count),
                                              result: rule.result)
            let arguments = env.xpath10Compatible ? xpath10Arguments(arguments, signature) : arguments
            return try implementation(try Coercion.convert(arguments, to: signature, function: name,
                                                           in: env.functions, atBuiltin: true), env)

        case .signature(let signature):
            let arguments = env.xpath10Compatible ? xpath10Arguments(arguments, signature) : arguments
            let converted = try Coercion.convert(arguments, to: signature,
                                                 function: name, in: env.functions)
            let result = try implementation(converted, env)
            return try Coercion.checkResult(result, against: signature,
                                            function: name, in: env.functions)
        }
    }

    /// The fixed arguments of a partial application of row ID, converted now
    /// (plan-0133): XPath 3.1 §3.1.5.1, "Each argument value is converted to
    /// the corresponding parameter type in F's signature by applying the
    /// function conversion rules, resulting in a converted argument value. The
    /// remainder depends on whether or not FC is a partial function
    /// application"; spec:xpath-40#id-partial-function-application “Partial Function Application”, "Explicitly supplied parameters … are
    /// evaluated and converted to the required type using the rules for a
    /// static function call. This may result in an error being raised." A
    /// placeholder (nil) stays one.
    static func convertFixed(_ bound: [XDMSequence?], of id: FunctionID,
                             _ env: XPathEnvironment) throws -> [XDMSequence?] {
        let space = env.functions
        let parameters: [SequenceType]
        switch space.argumentPolicy(of: id) {
        case .arguments(let s), .signature(let s): parameters = s.parameters
        case .variadicArguments(let rule): parameters = Array(repeating: rule.parameter, count: bound.count)
        }
        guard parameters.count == bound.count else { return bound }
        let name = space.name(of: id)
        let bound = env.language == .xpath40
            ? zip(JNodeCoercion.arguments(bound.map { $0 ?? [] }, of: name), bound).map { $1 == nil ? nil : $0 }
            : bound
        return try bound.enumerated().map { index, argument in
            try argument.map {
                try Coercion.convert($0, to: parameters[index], function: name, position: index + 1, in: space)
            }
        }
    }

    /// The function conversion rules' compatibility-mode steps (XPath 3.1
    /// §3.1.5.2): for a parameter of one atomic item, optional or not, the
    /// argument is its first item; then xs:string takes fn:string of it,
    /// and xs:double (or xs:numeric) fn:number. The ordinary rules follow.
    static func xpath10Arguments(_ arguments: [XDMSequence],
                                 _ signature: FunctionSignature) -> [XDMSequence] {
        arguments.enumerated().map { index, argument in
            guard index < signature.parameters.count else { return argument }
            let parameter = signature.parameters[index]
            guard parameter.occurrence == .one || parameter.occurrence == .optional,
                  case .atomic(let type) = parameter.itemType else { return argument }
            let first = Array(argument.prefix(1))
            switch type {
            case "string":
                return [.atomic(.string(first.first.map(\.stringValue) ?? ""))]
            case "double", "numeric":
                return [.atomic(.number(.double(XPathEvaluator.xpath10Number(first))))]
            default:
                return first
            }
        }
    }

    // MARK: - Argument helpers used by the implementations

    static func optionalString(_ argument: XDMSequence) -> String? {
        argument.isEmpty ? nil : argument.map(\.stringValue).joined()
    }

    /// F&O's pervasive "empty means the empty string" rule for the
    /// string functions.
    static func stringOrEmpty(_ argument: XDMSequence) -> String {
        optionalString(argument) ?? ""
    }

    static func optionalNumber(_ argument: XDMSequence) throws -> XSDNumber? {
        guard let atom = try argument.singletonAtomic() else { return nil }
        return try atom.asNumberForArithmetic()
    }

    static func requireNode(_ argument: XDMSequence,
                            _ env: XPathEnvironment,
                            _ function: String) throws -> any XDMNode {
        let item: Item
        if let first = argument.first {
            item = first
        } else if let contextItem = env.contextItem {
            item = contextItem
        } else {
            throw XDMError(.XPDY0002, "fn:\(function) has no context item")
        }
        guard case .node(let node) = item else {
            throw XDMError(.XPTY0004, "fn:\(function) requires a node")
        }
        return node
    }
}
