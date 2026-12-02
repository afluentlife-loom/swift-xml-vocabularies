import Foundation
import XDM
import XPath
import XQueryParser

/// What a query is compiled in that its text does not say: the host's
/// statically known namespaces and default element namespace, its static
/// base URI, the XML version, the variables it will supply, and where
/// library modules come from.
public struct XQueryStaticContext {
    /// Prefix → URI, beyond the predeclared ones (XQuery 3.1 §2.1.1).
    public var namespaces: [(String, String)] = []
    public var defaultElementNamespace = ""
    /// The static base URI; a prolog's `declare base-uri` resolves against it.
    public var baseURI = ""
    /// XML 1.1 names and line ends (the QT3 dependency xml-version 1.1).
    public var xml11 = false
    /// The names of the variables the host will bind (an external
    /// variable's value, or one the host declares outright).
    public var variables: Set<String> = []
    /// A library module's texts by target namespace and location hints:
    /// `import module` (XQuery 3.1 §4.12), each with the URI it was read
    /// from (its static base URI unless its prolog declares one). Nil, or
    /// no text, is XQST0059.
    public var moduleTexts: ((_ uri: String, _ hints: [String]) throws -> [XQueryModuleText])?
    /// cl plan-0520 (decision 861): the revalidation mode (XQUF 3.0 §3.1, a
    /// static-context component whose default is implementation-defined):
    /// skip, strict or lax, the mode a module's pending update lists are
    /// made in. Skip unless the host states another — the reader refuses
    /// every `declare revalidation' by name, so no prolog changes it. This
    /// port does not revalidate: a strict or lax list's apply hands back the
    /// roots it owes (PendingUpdateList.apply(handed:)).
    public var revalidation = "skip"

    public init() {}
}

/// A library module's text and where it was read from.
public struct XQueryModuleText {
    public var text: String
    public var baseURI: String?
    public init(text: String, baseURI: String?) {
        self.text = text
        self.baseURI = baseURI
    }
}

/// A main module compiled (XQuery 3.1 §4): its prolog's declarations, those
/// of every library module it imports, and its body, as XPathIR over a
/// FunctionSpace that holds the declared functions as tier-2 rows
/// (plan-0038 D3).
public final class XQueryModule {
    /// The output declarations' serialization parameters, as written
    /// (`declare option output:…`, XQuery 3.1 §2.2.4), in order.
    public let serializationParameters: [(String, String)]
    let functions: FunctionSpace
    let declared: [DeclaredFunction]
    let functionBase: Int32
    let variables: [DeclaredVariable]
    let contextItem: ContextItemDeclaration?
    let libraryContextTypes: [SequenceType]
    let body: XPathIR
    let settings: ModuleSettings
    /// What it was compiled in: where its library modules come from, for
    /// fn:load-xquery-module.
    let staticContext: XQueryStaticContext
    /// A library compiled for fn:load-xquery-module: the indexes of its
    /// public functions and variables (those in its namespace).
    var exportedFunctions: [Int] = []
    var exportedVariables: [Int] = []
    /// cl plan-0491: is the body an updating expression (XQUF 3.0 §2.2,
    /// UpdateCategories)? Then it is evaluated by `evaluateUpdating'.
    public internal(set) var isUpdating = false

    init(serializationParameters: [(String, String)], functions: FunctionSpace,
         declared: [DeclaredFunction], functionBase: Int32, variables: [DeclaredVariable],
         contextItem: ContextItemDeclaration?, libraryContextTypes: [SequenceType],
         body: XPathIR, settings: ModuleSettings, staticContext: XQueryStaticContext) {
        self.staticContext = staticContext
        self.serializationParameters = serializationParameters
        self.functions = functions
        self.declared = declared
        self.functionBase = functionBase
        self.variables = variables
        self.contextItem = contextItem
        self.libraryContextTypes = libraryContextTypes
        self.body = body
        self.settings = settings
    }

    /// TEXT compiled. A syntax or static error is the XDMError the query
    /// raises (XPST0003 and the like); a form this evaluator does not
    /// build is XQueryNotSupported. Call on a thread with the parser's
    /// stack (XQueryReader.onParserStack).
    public static func compile(_ text: String, _ context: XQueryStaticContext) throws -> XQueryModule {
        try translatingParserErrors { try ModuleCompiler(context).compileMain(text) }
    }

    static func translatingParserErrors<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let e as ReadError {
            if e.code == "unsupported" || e.code == "internal" { throw XQueryNotSupported("parse: \(e.message)") }
            // cl plan-0490: a form of the XQuery Update Facility, refused by its name
            if e.code == xqufEval { throw XQueryNotSupported("\(xqufEval): \(e.message)") }
            throw XDMError(ErrorCode(e.code), e.message)
        } catch let u as Untranslatable {
            throw XQueryNotSupported("untranslatable \(u.what)")
        }
    }

    /// fn:load-xquery-module for a host that runs XPath (F&O 3.1 §16.3.1):
    /// the processor `XPathEnvironment.xqueryModuleLoader` takes, reading
    /// library modules as CONTEXT says. An XQuery module's own run installs
    /// one over its own static context.
    public static func moduleLoader(_ context: XQueryStaticContext)
        -> (String, XDMMap, XPathEnvironment) throws -> XDMMap {
        { uri, options, caller in try ModuleLoader.load(uri, options, caller, context) }
    }

    /// The module evaluated in ENV, the host's dynamic context (its
    /// variables, its context item, documents, collations…): the prolog's
    /// variables are evaluated when first referenced, then the body.
    public func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        if isUpdating {
            throw XQueryNotSupported("an updating query: evaluate it to its pending update list (evaluateUpdating), then apply it (XQUF 3.0 §2.5)")
        }
        do {
            return try Runtime(self, env).run()
        } catch let e as InitializerError {
            throw e.error
        }
    }

    /// cl plan-0491, the first of the two calls (XQUF 3.0 §2.5): the module
    /// evaluated in ENV to its value and its pending update list, inside a
    /// read extent — no edit can move a document while the query reads it
    /// (the borrow discipline) — and NOTHING EDITED; `updates.apply()' is
    /// the second call, after the extent. A module that is not updating
    /// answers an empty list.
    public func evaluateUpdating(_ env: XPathEnvironment) throws -> (value: XDMSequence, updates: PendingUpdateList) {
        let updates = PendingUpdateList(revalidation: staticContext.revalidation)
        let value: XDMSequence = try PendingUpdates.$current.withValue(updates) {
            try ReadExtent.$documentOrder.withValue(true) {
                do {
                    return try Runtime(self, env).run()
                } catch let e as InitializerError {
                    throw e.error
                }
            }
        }
        return (value, updates)
    }
}

/// A declared function: its name, parameters, and body (with its
/// module's static stamps).
struct DeclaredFunction {
    let name: QName
    let parameters: [String]
    let body: XPathIR
    /// Its module's decimal formats and statically known namespaces (a
    /// library's own; nil the main module's).
    let decimalFormats: [(String, DecimalFormat)]?
    let namespaces: [(prefix: String, uri: String)]?
}

/// A declared variable, the main module's or a library's.
struct DeclaredVariable {
    let name: String
    let type: SequenceType?
    let value: XPathIR?
    let external: Bool
    let decimalFormats: [(String, DecimalFormat)]?
    let namespaces: [(prefix: String, uri: String)]?
}

struct ContextItemDeclaration {
    let type: SequenceType?
    let value: XPathIR?
    let external: Bool
}

/// The settings a module's prolog makes that its expressions are not
/// stamped with: what the run needs around them.
struct ModuleSettings {
    var staticBaseURI: String?
    var defaultCollation: String?
    var decimalFormats: [(String, DecimalFormat)] = []
    var namespaces: [(String, String)] = []
    var defaultElementNamespace = ""
}

/// What the decoder needs of the module a body belongs to: its statically
/// known namespaces, default element namespace, settings, and the
/// declared functions it can see.
final class ModuleContext {
    var staticNamespaces: [(prefix: String, uri: String)]
    var defaultElementNamespace: String
    var copyNamespaces = (preserve: true, inherit: true)
    /// cl plan-0520: the revalidation mode a copy modify's list is made in
    /// (XQueryStaticContext.revalidation).
    var revalidation = "skip"
    var constructionStrip = false
    var orderEmptyGreatest = false
    var staticBaseURI: String?
    var xml11: Bool
    /// The namespace a library module's own declarations are in (nil for
    /// the main module): its %private declarations are visible here only.
    let moduleNamespace: String?
    /// (uri, local, arity) → row, every declared function visible here.
    var functionRows: [String: FunctionID] = [:]
    /// The namespaces this module imports: their public declarations
    /// are visible here, and only theirs (XQuery 3.1 §4.12: an import is
    /// not transitive).
    var imports: Set<String> = []
    /// A library module's own settings the run applies around its code:
    /// its decimal formats and default collation (the main module's are
    /// the run's own, ModuleSettings).
    var decimalFormats: [(String, DecimalFormat)] = []
    var defaultCollation: String?
    /// The language its expressions are read in: XQuery 3.1's XPath, or
    /// an XPath 4.0 expression's (XPathExpression, plan-0051), whose
    /// functions are F&O 4.0's and whose 4.0 forms decode.
    var language: XPathLanguage = .xpath31

    /// Is a declaration of DECLARER, private or not, visible here?
    func sees(_ declarer: ModuleContext, isPrivate: Bool) -> Bool {
        if declarer.moduleNamespace == moduleNamespace { return true }
        guard let ns = declarer.moduleNamespace else { return false }
        return !isPrivate && imports.contains(ns)
    }

    init(staticNamespaces: [(prefix: String, uri: String)], defaultElementNamespace: String,
         xml11: Bool, moduleNamespace: String?) {
        self.staticNamespaces = staticNamespaces
        self.defaultElementNamespace = defaultElementNamespace
        self.xml11 = xml11
        self.moduleNamespace = moduleNamespace
    }

    static func key(_ uri: String, _ local: String, _ arity: Int) -> String { "\(arity)Q{\(uri)}\(local)" }

    func declaredFunction(_ uri: String, _ local: String, _ arity: Int) -> FunctionID? {
        functionRows[Self.key(uri, local, arity)]
    }

    func namespace(_ prefix: String) -> String? {
        staticNamespaces.last { $0.prefix == prefix }?.uri
    }
}

/// A module read from its text: its members as the parser writes them.
struct ModuleMembers {
    var namespaces: [(String, String)] = []
    var settings: [(String, JSON)] = []
    var library: (prefix: String, uri: String)?
    var prolog: [JSON] = []
    var body: JSON?
    /// The prefixes the prolog undeclared (`declare namespace p = ""').
    var undeclared: Set<String> = []
    /// cl plan-0491: the body is an updating expression (UpdateCategories).
    var updating = false

    func setting(_ key: String) -> JSON? { settings.first { $0.0 == key }?.1 }
}

/// Compiles a main module and the library modules it imports.
final class ModuleCompiler {
    let context: XQueryStaticContext
    /// Every declaration, the libraries' first (each library once).
    var functionDeclarations: [(decl: JSON, module: ModuleContext, isPrivate: Bool)] = []
    var variableDeclarations: [(decl: JSON, module: ModuleContext, isPrivate: Bool)] = []
    var libraryContextTypes: [(JSON, ModuleContext)] = []
    var loaded: Set<String> = []
    var loading: [String] = []

    init(_ context: XQueryStaticContext) { self.context = context }

    static let predeclared: [(String, String)] = implicitNamespaces + xqueryPredeclaredNamespaces

    /// TEXT read to its members, in the static context the parser writes
    /// names in: the host's namespaces, the module's own prefix, its
    /// prolog's bindings, the predeclared ones (Parity.xqueryMembers).
    /// Read on the parser's stack whatever thread compiles (cl plan-0387):
    /// fn:load-xquery-module compiles on its CALLER's thread, and an iOS
    /// app's main thread has 1 MB — the QT3 universe's library modules
    /// overflowed it on the iPad.
    func read(_ text: String, hostNamespaces: [(String, String)], defaultElement: String) throws -> ModuleMembers {
        let (ir, bindings) = try XQueryReader.read(text, mode: .xquery, xml11: context.xml11)
        var namespaces = hostNamespaces
        var members = ModuleMembers()
        // cl plan-0491: XQUF 3.0's category rules, before anything is compiled
        members.updating = try UpdateCategories.isUpdating(ir)
        if ir.isForm("module"), let p = ir.getf(1, "prefix")?.string, let u = ir.getf(1, "uri")?.string {
            namespaces.append((p, u))
        }
        namespaces += bindings
        // XQuery 3.1 §4.12: a prefix declared as "" is no longer bound
        let undeclared = Set(bindings.filter { $0.1.isEmpty }.map(\.0))
        namespaces = namespaces.filter { !undeclared.contains($0.0) }
        members.undeclared = undeclared
        var statics = Statics(namespaces: (namespaces + xqueryPredeclaredNamespaces + implicitNamespaces)
                                  .filter { !undeclared.contains($0.0) },
                              defaultElementNamespace: defaultElement)
        statics.marksWrittenNames = true
        var m = try statics.moduleJSON(ir)
        // the prolog's default element namespace is a stamp the CL engine
        // applies as it evaluates; the writer resolved the module's names
        // in the host's, so they are written again in the prolog's
        if let settings = m.members.first(where: { $0.0 == "settings" })?.1,
           let den = settings["default-element-namespace"]?.string, den != defaultElement {
            statics.defaultElementNamespace = den
            m = try statics.moduleJSON(ir)
        }
        members.namespaces = namespaces
        members.body = m.body
        for (k, v) in m.members {
            switch k {
            case "settings": members.settings = v.members ?? []
            case "library":
                members.library = (v["prefix"]?.string ?? "", v["uri"]?.string ?? "")
            case "prolog": members.prolog = v.array ?? []
            default: break
            }
        }
        return members
    }

    func compileMain(_ text: String) throws -> XQueryModule {
        let host = context.namespaces.filter { !$0.0.isEmpty }
        let main = try read(text, hostNamespaces: host, defaultElement: context.defaultElementNamespace)
        if main.library != nil {
            throw XQueryNotSupported("a library module as the query")
        }
        guard let body = main.body else { throw XQueryNotSupported("a module with no body") }
        let module = try moduleContext(main, moduleNamespace: nil)
        var settings = ModuleSettings()
        settings.namespaces = module.staticNamespaces.map { ($0.prefix, $0.uri) }
        settings.defaultElementNamespace = module.defaultElementNamespace
        try applySettings(main, module, &settings)
        try imports(main.prolog, into: module)
        try declarations(main.prolog, module: module)
        let compiled = try finish(module, members: main, body: body, settings: settings)
        compiled.isUpdating = main.updating
        return compiled
    }

    /// The library module of namespace URI, compiled on its own for
    /// fn:load-xquery-module: as if a main module with no body imported it.
    func compileLibrary(_ uri: String, hints: [String]) throws -> XQueryModule {
        let module = ModuleContext(staticNamespaces: Self.predeclared.map { ($0.0, $0.1) },
                                   defaultElementNamespace: "", xml11: context.xml11, moduleNamespace: nil)
        module.imports.insert(uri)
        let importing = JSON.object([("h", .string("import-module")), ("uri", .string(uri)),
                                     ("at", .array(hints.map { .string($0) }))])
        try imports([importing], into: module)
        let compiled = try finish(module, members: nil, body: nil, settings: ModuleSettings())
        compiled.exportedFunctions = functionDeclarations.indices.filter {
            functionDeclarations[$0].module.moduleNamespace == uri && !functionDeclarations[$0].isPrivate
        }
        compiled.exportedVariables = variableDeclarations.indices.filter {
            variableDeclarations[$0].module.moduleNamespace == uri && !variableDeclarations[$0].isPrivate
        }
        return compiled
    }

    /// The module's function space, its declarations decoded, its body.
    func finish(_ module: ModuleContext, members main: ModuleMembers?, body: JSON?,
                settings: ModuleSettings) throws -> XQueryModule {
        // the function space: every declared function a tier-2 row, called
        // through the environment's trampoline (plan-0038 D3)
        let base = Int32(FunctionSpace.builtins.count)
        var builder = FunctionSpace.Builder(extending: .builtins)
        var signatures: [(QName, [String], FunctionSignature)] = []
        for (offset, entry) in functionDeclarations.enumerated() {
            let d = entry.decl
            let name = QName(namespaceURI: d["uri"]?.string ?? "", localName: d["local"]?.string ?? "",
                             prefix: d["prefix"]?.string ?? "")
            let decoder = WireDecoder(module: entry.module)
            var parameterNames: [String] = []
            var parameterTypes: [SequenceType] = []
            for p in d["params"]?.array ?? [] {
                let pname = try WireDecoder.bindingName(p["name"]?.string ?? "")
                if parameterNames.contains(pname) {
                    throw XDMError(.XQST0039, "the parameter $\(pname) of \(name.lexicalForm) is declared twice")
                }
                parameterNames.append(pname)
                parameterTypes.append(try decoder.declaredType(p["type"]) ?? SequenceType(.anyItem, .zeroOrMore))
            }
            let result = try decoder.declaredType(d["return-type"]) ?? SequenceType(.anyItem, .zeroOrMore)
            let signature = FunctionSignature(parameters: parameterTypes, result: result)
            let id = FunctionID(raw: base + Int32(offset))
            let arity = parameterNames.count
            let qname = name
            do {
                try builder.declareStylesheetFunction(
                    name: name, arity: arity, signature: signature,
                    implementation: { arguments, environment in
                        guard let call = environment.stylesheetFunctions else {
                            throw XDMError(.XPST0017, "the declared function \(qname.lexicalForm)#\(arity) called outside its module")
                        }
                        return try call(id, arguments)
                    })
            } catch FunctionSpaceError.reservedNamespace(let uri) {
                throw XDMError(.XQST0045, "a function declared in the reserved namespace \(uri)")
            } catch FunctionSpaceError.emptyNamespace {
                throw XDMError(.XQST0060, "the function \(name.localName) is in no namespace")
            } catch FunctionSpaceError.duplicate(let n, let a) {
                throw XDMError(.XQST0034, "the function \(n.lexicalForm)#\(a) is declared twice")
            }
            signatures.append((name, parameterNames, signature))
        }
        let space = builder.build()
        // visibility: a module sees its own functions and the public ones
        // of the modules it imports (XQuery 3.1 §4.12, §4.18)
        var allModules: [ModuleContext] = [module]
        for e in functionDeclarations + variableDeclarations where !allModules.contains(where: { $0 === e.module }) {
            allModules.append(e.module)
        }
        for m in allModules {
            for (offset, entry) in functionDeclarations.enumerated()
            where m.sees(entry.module, isPrivate: entry.isPrivate) {
                let (name, params, _) = signatures[offset]
                m.functionRows[ModuleContext.key(name.namespaceURI, name.localName, params.count)]
                    = FunctionID(raw: base + Int32(offset))
            }
        }

        var declared: [DeclaredFunction] = []
        for (offset, entry) in functionDeclarations.enumerated() {
            let d = entry.decl
            guard let bodyJSON = d["body"] else {
                // an external function: none is available here
                throw XDMError(.XPST0017, "the external function \(signatures[offset].0.lexicalForm) is not available")
            }
            let decoder = WireDecoder(module: entry.module)
            declared.append(DeclaredFunction(name: signatures[offset].0, parameters: signatures[offset].1,
                                             body: try stamped(decoder.decode(bodyJSON), entry.module),
                                             decimalFormats: entry.module.moduleNamespace == nil ? nil
                                                 : entry.module.decimalFormats,
                                             namespaces: entry.module.moduleNamespace == nil ? nil
                                                 : entry.module.staticNamespaces))
        }

        var variables: [DeclaredVariable] = []
        for entry in variableDeclarations {
            let d = entry.decl
            let decoder = WireDecoder(module: entry.module)
            let external = isTrue(d["external"])
            let valueJSON = external ? d["default"] : d["value"]
            variables.append(DeclaredVariable(
                name: try WireDecoder.bindingName(d["name"]?.string ?? ""),
                type: try decoder.declaredType(d["type"]),
                value: try valueJSON.map { try stamped(decoder.decode($0), entry.module) },
                external: external,
                decimalFormats: entry.module.moduleNamespace == nil ? nil : entry.module.decimalFormats,
                namespaces: entry.module.moduleNamespace == nil ? nil : entry.module.staticNamespaces))
        }
        var contextItem: ContextItemDeclaration?
        for d in main?.prolog ?? [] where d["h"]?.string == "context-item-decl" {
            let decoder = WireDecoder(module: module)
            let type: SequenceType? = try d["type"].flatMap { t in
                // the declaration's item type, written as a seq-type
                try decoder.declaredType(t)
            }
            contextItem = ContextItemDeclaration(type: type,
                                                 value: try d["value"].map { try stamped(decoder.decode($0), module) },
                                                 external: isTrue(d["external"]))
        }
        let libraryTypes = try libraryContextTypes.compactMap { (t, m) in try WireDecoder(module: m).declaredType(t) }
        let decodedBody = try body.map { try stamped(WireDecoder(module: module).decode($0), module) } ?? .emptySequence

        let compiled = XQueryModule(
            serializationParameters: (main?.setting("serialization-parameters")?.array ?? []).compactMap {
                guard let pair = $0.array, pair.count == 2, let k = pair[0].string, let v = pair[1].string else { return nil }
                return (k, v)
            },
            functions: space, declared: declared, functionBase: base, variables: variables,
            contextItem: contextItem, libraryContextTypes: libraryTypes, body: decodedBody, settings: settings,
            staticContext: context)
        try checkVariableReferences(compiled, main: module)
        return compiled
    }

    func isTrue(_ j: JSON?) -> Bool {
        if case .bool(true)? = j { return true }
        return false
    }

    /// The static context of a module read: its namespaces and default
    /// element namespace, its settings that the decoder needs.
    func moduleContext(_ m: ModuleMembers, moduleNamespace: String?, location: String? = nil) throws -> ModuleContext {
        var namespaces: [(prefix: String, uri: String)] = Self.predeclared.map { ($0.0, $0.1) }
        namespaces += m.namespaces.map { ($0.0, $0.1) }
        namespaces = namespaces.filter { !m.undeclared.contains($0.prefix) }
        // a prefix the prolog bound to "" is undeclared (XQuery 3.1 §4.12)
        let module = ModuleContext(staticNamespaces: namespaces,
                                   defaultElementNamespace: moduleNamespace == nil ? context.defaultElementNamespace : "",
                                   xml11: context.xml11, moduleNamespace: moduleNamespace)
        if let den = m.setting("default-element-namespace")?.string { module.defaultElementNamespace = den }
        if let modes = m.setting("copy-namespaces")?.array?.compactMap(\.string) {
            module.copyNamespaces = (modes.contains("preserve"), modes.contains("inherit"))
        }
        module.revalidation = context.revalidation
        module.constructionStrip = m.setting("construction-mode")?.string == "strip"
        module.orderEmptyGreatest = m.setting("default-order-empty")?.string == "greatest"
        // a library module's base is where it was read from, unless its
        // prolog declares one (resolved against that)
        let home = location ?? context.baseURI
        if let base = m.setting("static-base-uri")?.string {
            module.staticBaseURI = Self.resolve(base, against: home)
        } else if let location {
            module.staticBaseURI = location
        }
        for d in m.prolog where d["h"]?.string == "import-module" {
            if let uri = d["uri"]?.string { module.imports.insert(uri) }
        }
        if moduleNamespace != nil {
            var settings = ModuleSettings()
            try applySettings(m, module, &settings)
            module.decimalFormats = settings.decimalFormats
            module.defaultCollation = settings.defaultCollation
        }
        return module
    }

    static func resolve(_ reference: String, against base: String) -> String {
        if reference.contains(":") || base.isEmpty { return reference }
        return URIReference.resolve(reference, against: base)
    }

    /// The main module's settings that the run applies: its static base
    /// URI, default collation, decimal formats; a schema import is refused.
    func applySettings(_ m: ModuleMembers, _ module: ModuleContext, _ settings: inout ModuleSettings) throws {
        settings.staticBaseURI = module.staticBaseURI
        if let c = m.setting("default-collation")?.string { settings.defaultCollation = c }
        if let imports = m.setting("import-schemas")?.array, !imports.isEmpty {
            throw XDMError(.XQST0059, "schema import: no schema is available")
        }
        for f in m.setting("decimal-formats")?.array ?? [] {
            guard let parts = f.array, let first = parts.first else { continue }
            var format = DecimalFormat()
            for p in parts.dropFirst() {
                guard let kv = p.array, kv.count == 2, let k = kv[0].string, let v = kv[1].string,
                      let c = v.first else { continue }
                switch k {
                case "decimal-separator": format.decimalSeparator = c
                case "grouping-separator": format.groupingSeparator = c
                case "exponent-separator": format.exponentSeparator = c
                case "minus-sign": format.minusSign = c
                case "percent": format.percent = c
                case "per-mille": format.perMille = c
                case "zero-digit": format.zeroDigit = c
                case "digit": format.digit = c
                case "pattern-separator": format.patternSeparator = c
                case "infinity": format.infinity = v
                case "NaN": format.notANumber = v
                default: break
                }
            }
            settings.decimalFormats.append((first.string ?? "", format))
        }
    }

    /// The prolog's declarations into the compiler's lists. MODULE is the
    /// module they are written in; a library's must be in its namespace
    /// (XQST0048).
    func declarations(_ prolog: [JSON], module: ModuleContext) throws {
        for d in prolog {
            let isPrivate = isTrue(d["private"])
            switch d["h"]?.string ?? "" {
            case "function-decl":
                if let lib = module.moduleNamespace, d["uri"]?.string != lib {
                    throw XDMError(.XQST0048, "the function \(d["local"]?.string ?? "") is not in the library's namespace \(lib)")
                }
                if case .bool(true)? = d["unbound"] {
                    throw XDMError(.XPST0081, "the prefix \(d["prefix"]?.string ?? "") of a function's name is not bound")
                }
                functionDeclarations.append((d, module, isPrivate))
            case "var-decl":
                let name = d["name"]?.string ?? ""
                if let lib = module.moduleNamespace, !name.hasPrefix("Q{\(lib)}") {
                    throw XDMError(.XQST0048, "the variable $\(name) is not in the library's namespace \(lib)")
                }
                if variableDeclarations.contains(where: { $0.decl["name"]?.string == name }) {
                    throw XDMError(.XQST0049, "the variable $\(name) is declared twice")
                }
                variableDeclarations.append((d, module, isPrivate))
            case "context-item-decl":
                if module.moduleNamespace != nil, let t = d["type"] { libraryContextTypes.append((t, module)) }
            case "import-module":
                break
            default:
                throw XQueryNotSupported("prolog: \(d["h"]?.string ?? "?")")
            }
        }
    }

    /// The library modules PROLOG imports, read from their text, their
    /// declarations before the importer's (each library once).
    func imports(_ prolog: [JSON], into importer: ModuleContext) throws {
        for d in prolog where d["h"]?.string == "import-module" {
            let uri = d["uri"]?.string ?? ""
            if uri.isEmpty { throw XDMError(.XQST0088, "an import of the empty namespace") }
            if loaded.contains(uri) { continue }
            loaded.insert(uri)
            let hints = (d["at"]?.array ?? []).compactMap(\.string)
            guard let texts = try context.moduleTexts?(uri, hints), !texts.isEmpty else {
                throw XDMError(.XQST0059, "no library module for \(uri)")
            }
            for source in texts {
                let lib: ModuleMembers
                do {
                    lib = try read(source.text, hostNamespaces: [], defaultElement: "")
                } catch let e as XDMError {
                    throw e
                } catch let e as ReadError where e.code == xqufEval {
                    // cl plan-0490: an updating library module, refused by the form's name
                    throw XQueryNotSupported("\(xqufEval): \(e.message)")
                } catch let e as ReadError {
                    throw XDMError(ErrorCode(e.code == "unsupported" || e.code == "internal" ? "XQST0059" : e.code),
                                   "the library module for \(uri) does not read: \(e.message)")
                }
                guard let library = lib.library, library.uri == uri else {
                    throw XDMError(.XQST0059, "the module for \(uri) is not a library module of that namespace")
                }
                let module = try moduleContext(lib, moduleNamespace: uri, location: source.baseURI)
                try imports(lib.prolog, into: module)
                try declarations(lib.prolog, module: module)
            }
        }
    }

    /// IR with the module's static base URI stamped on, so a function
    /// called from another module answers its own (XQuery 3.1 §4.5).
    func stamped(_ ir: XPathIR, _ module: ModuleContext) -> XPathIR {
        var ir = ir
        if let collation = module.defaultCollation { ir = .withDefaultCollation(uri: collation, ir) }
        guard let base = module.staticBaseURI else { return ir }
        return .withStaticBase(uri: base, ir)
    }

    /// XPST0008 for a reference to a variable no declaration, binding or
    /// host supplies (XQuery 3.1 §2.2.3: static). Code in a module sees
    /// every declared variable but another module's %private ones (§4.16).
    func checkVariableReferences(_ m: XQueryModule, main: ModuleContext) throws {
        func known(in module: ModuleContext) -> Set<String> {
            var names = context.variables
            for (v, entry) in zip(m.variables, variableDeclarations) where module.sees(entry.module, isPrivate: entry.isPrivate) {
                names.insert(v.name)
            }
            return names
        }
        for (f, entry) in zip(m.declared, functionDeclarations) {
            let free = f.body.freeVariables.subtracting(f.parameters).subtracting(known(in: entry.module))
            if let name = free.first { throw XDMError(.XPST0008, "the variable $\(name) is not declared") }
        }
        for (v, entry) in zip(m.variables, variableDeclarations) {
            let free = (v.value?.freeVariables ?? []).subtracting(known(in: entry.module))
            if let name = free.first { throw XDMError(.XPST0008, "the variable $\(name) is not declared") }
            if v.value?.freeVariables.contains(v.name) == true {
                throw XDMError(.XPST0008, "the variable $\(v.name) refers to itself")
            }
        }
        let free = m.body.freeVariables.subtracting(known(in: main))
        if let name = free.first { throw XDMError(.XPST0008, "the variable $\(name) is not declared") }
    }
}

/// One evaluation of a module: the prolog's variables evaluated on first
/// reference (XQDY0054 for a cycle), declared functions called through
/// the environment's trampoline.
final class Runtime {
    let module: XQueryModule
    var base: XPathEnvironment
    var values: [String: XDMSequence] = [:]
    var evaluating: Set<String> = []
    let declaredByName: [String: DeclaredVariable]

    init(_ module: XQueryModule, _ host: XPathEnvironment) {
        self.module = module
        self.base = host
        var byName: [String: DeclaredVariable] = [:]
        for v in module.variables { byName[v.name] = v }
        declaredByName = byName
    }

    /// The code an external value or context item of the wrong type
    /// raises: XPTY0004, or FOQM0005 for fn:load-xquery-module's options.
    var externalTypeError = ErrorCode.XPTY0004

    func run() throws -> XDMSequence {
        try XPathEvaluator.eval(module.body, try prepare())
    }

    /// The module's dynamic context made from the host's: its settings,
    /// its externals checked, its context item, the hooks installed; also
    /// `base`, which declared functions and variables run in.
    func prepare() throws -> XPathEnvironment {
        var env = base
        env.functions = module.functions
        // a constructed tree's parent links are weak: its root is kept for
        // the run, so `<e>t</e>/text()/..' still has its element
        if env.nodeArena == nil { env.nodeArena = NodeArena() }
        for (prefix, uri) in module.settings.namespaces where !prefix.isEmpty {
            env.staticNamespaces[prefix] = uri
        }
        if !module.settings.defaultElementNamespace.isEmpty {
            env.staticNamespaces[""] = module.settings.defaultElementNamespace
        }
        if let b = module.settings.staticBaseURI { env.staticBaseURI = b }
        if let c = module.settings.defaultCollation {
            env.defaultCollation = try Collation.resolve(c, base: env.staticBaseURI)
            env.defaultCollationURI = c
        }
        for (name, format) in module.settings.decimalFormats { env.decimalFormats[name] = format }
        // a declared variable that is not external is the module's, whatever
        // the host bound under its name
        for v in module.variables where !v.external { env.variables[v.name] = nil }
        // an external variable the host bound: matched with its declared type
        for v in module.variables where v.external {
            if let value = env.variables[v.name], let t = v.type, !t.matches(value, in: env.functions) {
                throw XDMError(externalTypeError, "the external variable $\(v.name) does not match its declared type")
            }
        }
        // the context item: the host's, else the declaration's value
        if let decl = module.contextItem {
            if env.contextItem == nil || !decl.external, let value = decl.value {
                var scope = env
                scope.contextItem = nil
                installHooks(&scope)
                base = scope
                let v = try XPathEvaluator.eval(value, scope)
                guard v.count == 1 else {
                    throw XDMError(.XPTY0004, "the context item's value is not one item")
                }
                env.contextItem = v[0]
                env.contextPosition = 1
                env.contextSize = 1
            }
            if let t = decl.type, let item = env.contextItem, !t.matches([item], in: env.functions) {
                throw XDMError(externalTypeError, "the context item does not match its declared type")
            }
        }
        for t in module.libraryContextTypes {
            if let item = env.contextItem, !t.matches([item], in: env.functions) {
                throw XDMError(externalTypeError, "the context item does not match a library module's declared type")
            }
        }
        installHooks(&env)
        base = env
        return env
    }

    func installHooks(_ env: inout XPathEnvironment) {
        env.stylesheetFunctions = { [unowned self] id, arguments in try self.call(id, arguments) }
        env.globalVariables = { [unowned self] name in try self.global(name) }
        let context = module.staticContext
        env.xqueryModuleLoader = { uri, options, caller in try ModuleLoader.load(uri, options, caller, context) }
    }

    /// A declared function's body over ARGUMENTS (already converted to its
    /// parameters' types by the row's signature), with no focus.
    func call(_ id: FunctionID, _ arguments: [XDMSequence]) throws -> XDMSequence {
        let f = module.declared[Int(id.raw - module.functionBase)]
        var env = base
        env.contextItem = nil
        env.contextPosition = 0
        env.contextSize = 0
        for (name, value) in zip(f.parameters, arguments) { env.variables[name] = value }
        if let formats = f.decimalFormats { Self.useDecimalFormats(formats, &env) }
        if let namespaces = f.namespaces { Self.useNamespaces(namespaces, &env) }
        return try XPathEvaluator.eval(f.body, env)
    }

    /// A library module's decimal formats, in place of the main module's.
    static func useDecimalFormats(_ formats: [(String, DecimalFormat)], _ env: inout XPathEnvironment) {
        env.decimalFormats = ["": DecimalFormat()]
        for (name, format) in formats { env.decimalFormats[name] = format }
    }

    /// A library module's statically known namespaces, in place of the
    /// main module's (a QName or a decimal format's name read at run time).
    static func useNamespaces(_ namespaces: [(prefix: String, uri: String)], _ env: inout XPathEnvironment) {
        env.staticNamespaces = [:]
        for (p, u) in namespaces where !p.isEmpty { env.staticNamespaces[p] = u }
    }

    /// A declared variable's value, evaluated on first reference.
    func global(_ name: String) throws -> XDMSequence? {
        if let v = values[name] { return v }
        guard let decl = declaredByName[name] else { return nil }
        if decl.external, let v = base.variables[name] { return v }
        guard let value = decl.value else {
            throw XDMError(.XPDY0002, "the external variable $\(name) has no value")
        }
        guard evaluating.insert(name).inserted else {
            throw XDMError(.XQDY0054, "the variable $\(name) depends on itself")
        }
        defer { evaluating.remove(name) }
        // in the module's environment: its focus, none of the referencing
        // expression's local variables. An error it raises is the module's,
        // not the referencing expression's: no try/catch around a reference
        // catches it (QT3 try-006), so it travels as an InitializerError.
        var env = base
        if let formats = decl.decimalFormats { Self.useDecimalFormats(formats, &env) }
        if let namespaces = decl.namespaces { Self.useNamespaces(namespaces, &env) }
        let result: XDMSequence
        do {
            result = try XPathEvaluator.eval(value, env)
        } catch let e as XDMError {
            throw InitializerError(error: e)
        }
        if let t = decl.type, !t.matches(result, in: env.functions) {
            throw XDMError(.XPTY0004, "the value of $\(name) does not match its declared type")
        }
        values[name] = result
        return result
    }
}

/// An error a declared variable's initializing expression raised: carried
/// past every try/catch to the module's caller (XQuery 3.1 §3.17 catches
/// what its try clause raises, and an initializer is not in it).
struct InitializerError: Error {
    let error: XDMError
}

/// fn:load-xquery-module (F&O 3.1 §16.3.1; plan-0038 P3): a library module
/// found by its namespace and location hints, compiled on its own, its
/// externals and context item from the options, its public variables
/// evaluated, its public functions as function items.
enum ModuleLoader {
    static let xs = "http://www.w3.org/2001/XMLSchema"

    static func load(_ uri: String, _ options: XDMMap, _ caller: XPathEnvironment,
                     _ context: XQueryStaticContext) throws -> XDMMap {
        guard !uri.isEmpty else { throw XDMError(.FOQM0001, "fn:load-xquery-module: the module URI is empty") }
        // the options (F&O 3.1 §1.7, the option parameter conventions)
        func option(_ name: String) -> XDMSequence? { options.get(.string(name)) }
        if let version = option("xquery-version") {
            guard version.count == 1, let atom = try version.singletonAtomic(),
                  case .number(let n) = atom.primitive else {
                throw XDMError(.XPTY0004, "fn:load-xquery-module: xquery-version must be an xs:decimal")
            }
            if XSDNumber.compare(n, .decimal(Decimal(string: "3.1")!)) == .orderedDescending {
                throw XDMError(.FOQM0006, "fn:load-xquery-module: no processor for XQuery \(Item.atomic(atom).stringValue)")
            }
        }
        var hints: [String] = []
        for item in option("location-hints") ?? [] {
            guard case .atomic(let a) = item, case .string(let s) = a.primitive else {
                throw XDMError(.XPTY0004, "fn:load-xquery-module: location-hints must be xs:string*")
            }
            hints.append(s)
        }
        let contextItem = option("context-item") ?? []
        guard contextItem.count <= 1 else {
            throw XDMError(.XPTY0004, "fn:load-xquery-module: context-item must be item()?")
        }
        var supplied: [String: XDMSequence] = [:]
        if let variables = option("variables") {
            guard variables.count == 1, case .map(let map) = variables[0] else {
                throw XDMError(.XPTY0004, "fn:load-xquery-module: variables must be a map(xs:QName, item()*)")
            }
            for key in map.keys {
                guard case .qName(let q) = key.primitive else {
                    throw XDMError(.XPTY0004, "fn:load-xquery-module: a variables key is not an xs:QName")
                }
                supplied[q.namespaceURI.isEmpty ? q.localName : "Q{\(q.namespaceURI)}\(q.localName)"] = map.get(key) ?? []
            }
        }
        if let vendor = option("vendor-options") {
            guard vendor.count == 1, case .map(let map) = vendor[0],
                  map.keys.allSatisfy({ if case .qName = $0.primitive { return true } else { return false } }) else {
                throw XDMError(.XPTY0004, "fn:load-xquery-module: vendor-options must be a map(xs:QName, item()*)")
            }
        }
        // the module, compiled: none found is FOQM0002, a static error in it
        // FOQM0003
        guard let texts = try context.moduleTexts?(uri, hints), !texts.isEmpty else {
            throw XDMError(.FOQM0002, "fn:load-xquery-module: no module for \(uri)")
        }
        var library = context
        library.moduleTexts = { u, h in u == uri ? texts : try context.moduleTexts?(u, h) ?? [] }
        library.variables = Set(supplied.keys)
        let module: XQueryModule
        do {
            module = try XQueryModule.translatingParserErrors {
                try ModuleCompiler(library).compileLibrary(uri, hints: hints)
            }
        } catch let e as XDMError {
            throw XDMError(.FOQM0003, "fn:load-xquery-module: \(uri) does not compile: \(e)")
        }
        // its dynamic context: the caller's, with the options' variables
        // and context item
        var env = caller
        env.variables = supplied
        env.contextItem = contextItem.first
        env.contextPosition = contextItem.isEmpty ? 0 : 1
        env.contextSize = contextItem.isEmpty ? 0 : 1
        let runtime = Runtime(module, env)
        runtime.externalTypeError = .FOQM0005
        let prepared: XPathEnvironment
        do {
            prepared = try runtime.prepare()
        } catch let e as InitializerError {
            throw e.error
        }
        // the result (F&O 3.1 §16.3.1): "variables", the public variables'
        // values by name; "functions", the public functions by name and arity
        var variables: [(AtomicValue, XDMSequence)] = []
        for i in module.exportedVariables {
            let v = module.variables[i]
            let value: XDMSequence
            do {
                value = try runtime.global(v.name) ?? []
            } catch let e as InitializerError {
                throw e.error
            }
            variables.append((.qName(qName(v.name)), value))
        }
        var byName: [(QName, [(AtomicValue, XDMSequence)])] = []
        for i in module.exportedFunctions {
            let f = module.declared[i]
            let id = FunctionID(raw: module.functionBase + Int32(i))
            let signature = module.functions.signature(of: id, arity: f.parameters.count)
            let item = XDMFunction(name: f.name, arity: f.parameters.count, declaredSignature: signature,
                                   apply: { [runtime] arguments in
                                       try FunctionLibrary.invoke(id, arguments: arguments, runtime.base)
                                   })
            let entry: (AtomicValue, XDMSequence) = (.number(.integer(BigInt(f.parameters.count))), [.function(item)])
            if let k = byName.firstIndex(where: { $0.0 == f.name }) {
                byName[k].1.append(entry)
            } else {
                byName.append((f.name, [entry]))
            }
        }
        _ = prepared
        let record = XDMMap([
            (.string("variables"), [.map(XDMMap(variables))]),
            (.string("functions"), [.map(XDMMap(byName.map { (AtomicValue.qName($0.0), [Item.map(XDMMap($0.1))]) }))]),
        ])
        // under 4.0 a fn:load-xquery-module-record (plan-0130)
        return caller.language == .xpath40 ? record.labeled("load-xquery-module-record") : record
    }

    /// A variable's name as an xs:QName: `local' or `Q{uri}local'.
    static func qName(_ name: String) -> QName {
        if name.hasPrefix("Q{"), let close = name.firstIndex(of: "}") {
            return QName(namespaceURI: String(name[name.index(name.startIndex, offsetBy: 2)..<close]),
                         localName: String(name[name.index(after: close)...]))
        }
        return QName(localName: name)
    }
}
