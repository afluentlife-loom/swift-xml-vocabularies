import Foundation
import XDM
import XPath

/// Compiles a stylesheet document into a `Stylesheet`.
///
/// The stylesheet is XML, so it arrives as an ordinary `TreeNode`
/// from `XMLLoader` — no separate stylesheet parser exists or is
/// wanted. Compilation is a walk over that tree.
public enum StylesheetCompiler {

    public static let xslNamespace = "http://www.w3.org/1999/XSL/Transform"

    /// How a module's `href` becomes stylesheet text.
    ///
    /// A closure rather than a file read: a stylesheet in an app
    /// bundle, in a string table, or fetched over the network is the
    /// normal case, and this package has no business deciding which.
    /// Nil refuses `xsl:include`/`xsl:import` rather than ignoring
    /// them — silently dropping a module drops every template in it.
    public typealias ModuleResolver = (String) throws -> String

    /// HREF against BASE: RFC 3986 §5.2, at the package's one owner
    /// (`URIReference`). An absolute href is taken as is; an empty base
    /// answers HREF unchanged (the string-only callers' contract). The
    /// corpus emitter's segment-collapse computes the same keys for the
    /// relative paths it writes.
    static func resolveModuleHref(_ href: String, against base: String) -> String {
        URIReference.resolve(href, against: base)
    }

    /// STATICPARAMETERS are the values of `static="yes"` xsl:params (by
    /// name as written): static parameters are fixed at COMPILE time
    /// (§9.5), since shadow attributes and static variables read them
    /// while the stylesheet is being read. A sub-module's compile
    /// ignores the argument and shares the principal module's scope.
    public static func compile(source: String,
                               baseURI: String = "",
                               resolve: ModuleResolver? = nil,
                               functions: FunctionSpace = .builtins,
                               staticParameters: [String: XDMSequence] = [:]) throws -> Stylesheet {
        // Whitespace-only text between stylesheet elements is stripped
        // (§4.2), which is a property of reading a STYLESHEET, not of
        // reading XML. It is done during COMPILATION, not at load: the
        // rule has an exception for `xsl:text`, and a stripper that
        // runs first has already destroyed the evidence — which is
        // exactly what happened, so `<xsl:text> </xsl:text>` (the
        // standard way to emit a space) emitted nothing at all.
        let document = try XMLLoader.load(string: source)
        return try compile(document: document, baseURI: baseURI, resolve: resolve,
                           functions: functions, staticParameters: staticParameters)
    }

    /// An EMBEDDED stylesheet module (XSLT 3.0 §3.13): the xsl:stylesheet,
    /// xsl:transform or xsl:package element of DOCUMENT whose `id` (or
    /// `xml:id`) is ID — what a URI `doc.xml#id` names — compiled as the
    /// principal module, with the namespaces in scope where it stands.
    /// XTSE0010-style refusal (`notAStylesheet`) when no such element is
    /// there (plan-0028 S3: embedded-stylesheet-001 … -015).
    public static func compile(document: any XDMNode, embeddedID id: String,
                               baseURI: String = "",
                               resolve: ModuleResolver? = nil,
                               functions: FunctionSpace = .builtins,
                               staticParameters: [String: XDMSequence] = [:]) throws -> Stylesheet {
        func find(_ node: any XDMNode) -> (any XDMNode)? {
            if node.nodeKind == .element,
               node.nodeName?.namespaceURI == xslNamespace,
               ["stylesheet", "transform", "package"].contains(node.nodeName?.localName ?? ""),
               node.attributes.contains(where: {
                   ($0.nodeName?.localName == "id" && ($0.nodeName?.namespaceURI ?? "").isEmpty
                    || $0.nodeName?.localName == "id"
                        && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace")
                       && $0.stringValue == id
               }) {
                return node
            }
            for child in node.children { if let found = find(child) { return found } }
            return nil
        }
        guard let element = find(document) else {
            throw XSLTError.notAStylesheet("no embedded stylesheet module with id \"\(id)\"")
        }
        let module = TreeNode(kind: .document)
        module.appendChild(TreeNode.deepCopy(of: element, sealed: false))
        module.sealDocumentOrder()
        return try compile(document: module, baseURI: baseURI, resolve: resolve,
                           functions: functions, staticParameters: staticParameters)
    }

    public static func compile(document: any XDMNode,
                               baseURI: String = "",
                               resolve: ModuleResolver? = nil,
                               functions: FunctionSpace = .builtins,
                               staticParameters: [String: XDMSequence] = [:]) throws -> Stylesheet {
        // The principal module binds the static scope every module of
        // this compile shares.
        guard let staticScope = CompileContext.staticScope else {
            return try CompileContext.$staticScope.withValue(StaticScope(supplied: staticParameters)) {
                try CompileContext.$principalBaseURI.withValue(baseURI) {
                    try compile(document: document, baseURI: baseURI, resolve: resolve,
                                functions: functions)
                }
            }
        }
        // Each module compiles under its OWN base, the way functions
        // compile under the space: re-enter once with it bound.
        if CompileContext.moduleBaseURI != baseURI {
            return try CompileContext.$moduleBaseURI.withValue(baseURI) {
                try compile(document: document, baseURI: baseURI, resolve: resolve,
                            functions: functions)
            }
        }
        guard let root = document.children.first(where: { $0.nodeKind == .element })
        else { throw XSLTError.notAStylesheet("document has no element") }
        // xsl:package (§3.5) is accepted as a root when it stands
        // alone: a package that uses no other package is a stylesheet
        // with a name. The package-only declarations — use-package,
        // expose, accept, override — are refused below by name, so a
        // package that DOES compose with another is a named refusal
        // and not a quiet misreading. Every runnable case of the W3C
        // accumulator set is written as a package.
        guard root.nodeName?.namespaceURI == xslNamespace,
              root.nodeName?.localName == "stylesheet"
                || root.nodeName?.localName == "transform"
                || root.nodeName?.localName == "package"
        else {
            // §3.4: a SIMPLIFIED stylesheet — a literal result element
            // carrying xsl:version — is equivalent to a stylesheet
            // with that element as the body of match="/". People
            // really write these; they are the one-page case.
            if attribute(root, "version", namespace: xslNamespace) != nil {
                let body = try compileLiteralElement(root)
                var stylesheet = Stylesheet(
                    templates: [Template(pattern: Pattern.documentRoot,
                                         name: nil, mode: nil, body: [body],
                                         declarationIndex: 0, explicitPriority: nil,
                                         parameters: [])],
                    outputMethod: .xml,
                    globals: [], decimalFormats: ["": DecimalFormat()],
                    attributeSets: [:], whitespaceControl: [],
                    functions: [], functionSpace: functions, keys: [])
                stylesheet.baseURI = baseURI
                stylesheet.staticNamespaces = staticNamespaces(root)
                return stylesheet
            }
            throw XSLTError.notAStylesheet(root.nodeName?.localName ?? "?")
        }

        // The outermost element's attributes are judged even when its
        // use-when excludes its children (§3.13.1; use-when-0227).
        try refuseUndefinedAttributes(root)

        // PHASE 1. Walk the module tree and declare every xsl:function
        // before a single expression is parsed — see FunctionPrePass
        // for why that has to happen first.
        if !CompileContext.moduleTreeWalked {
            // The pre-pass walks the module tree too, and reads hrefs and
            // function names that a shadow attribute may compute: it
            // declares the static variables as it goes, in a scope of its
            // own, and the compile below starts again from a fresh one.
            var globalVariables: Set<String>? = []
            let declarations = try CompileContext.$staticScope.withValue(staticScope.fresh()) {
                try FunctionPrePass.winners(
                    try FunctionPrePass.collect(document: document, baseURI: baseURI,
                                                resolve: resolve, globals: &globalVariables))
            }
            var builder = FunctionSpace.Builder(extending: functions)
            let base = Int32(functions.count)
            for (offset, declaration) in declarations.enumerated() {
                // `override-extension-function="no"`: the host's row of
                // the same name and arity wins, which this expresses by
                // not adding a row at all — resolution then finds the
                // tier-1 row, and there is no precedence rule to write.
                if !declaration.overridesExtensionFunction,
                   functions.resolve(namespace: declaration.name.namespaceURI,
                                     localName: declaration.name.localName,
                                     arity: declaration.arity) != nil {
                    continue
                }
                // The trampoline. A tier-2 row cannot hold its body:
                // `[Instruction]` is not Sendable and running one needs
                // the transformer, which exists per transform while the
                // space exists per compile. So the row holds this, and
                // the transformer installs the other end.
                let id = FunctionID(raw: base + Int32(offset))
                let name = declaration.name
                let arity = declaration.arity
                try builder.declareStylesheetFunction(
                    name: name, arity: arity, signature: nil,
                    implementation: { arguments, environment in
                        guard let call = environment.stylesheetFunctions else {
                            throw XDMError(.XTDE0000,
                                           "stylesheet function \(name)#\(arity) called "
                                           + "outside a transform")
                        }
                        return try call(id, arguments)
                    })
            }
            let space = builder.build()
            return try CompileContext.$functions.withValue(space) {
                try CompileContext.$globalVariables.withValue(globalVariables) {
                try CompileContext.$moduleTreeWalked.withValue(true) {
                  try CompileContext.$staticScope.withValue(staticScope.fresh()) {
                    try CompileContext.$sourceDocumentAccumulators.withValue(
                        CompileContext.NameLedger()) {
                        try compile(document: document, baseURI: baseURI, resolve: resolve,
                                    functions: space)
                    }
                  }
                }
                }
            }
        }

        var templates: [Template] = []
        var globals: [Stylesheet.Global] = []
        var keys: [Stylesheet.Key] = []
        var decimalFormats: [String: DecimalFormat] = ["": DecimalFormat()]
        var functions: [Stylesheet.Function] = []
        // Declared entries and the maps each one USES, kept apart
        // until the principal module is fully read: a character map may
        // name one declared below it or in another module, and a
        // stylesheet is a set of declarations rather than a sequence of
        // statements. Merging as we went silently produced an empty map.
        var characterMaps = CharacterMaps()
        var aliases: [String: (uri: String, prefix: String)] = [:]
        var attributeSets: [String: [Instruction]] = [:]
        var whitespaceControl: [WhitespaceRule] = []
        var output = OutputDefinition()
        var namedOutputs: [String: OutputDefinition] = [:]
        var modes: [String: Stylesheet.ModePolicy] = [:]
        var accumulators: [String: Stylesheet.Accumulator] = [:]
        // The names THIS module declares, for XTSE3350: "two or more
        // non-hidden accumulators with the same expanded QName and the
        // same import precedence" — an imported module's declaration
        // of the same name is at lower precedence and is simply
        // overridden (XSLT30TS accumulator-023).
        var accumulatorsDeclaredHere: Set<String> = []
        var duplicateAccumulators: Set<String> = []
        var importedDuplicateAccumulators: Set<String> = []
        // §3.7.2: the mode of every rule and apply-templates in this
        // module that names none, and the initial mode. Read first,
        // because the templates below are stamped with it.
        let defaultMode: String? = try attribute(root, "default-mode").flatMap { raw in
            trimmed(raw) == "#unnamed" ? nil : try expandName(raw, on: root)
        }

        try forEachChild(of: root) { child in
            guard child.nodeKind == .element, child.nodeName?.namespaceURI == xslNamespace else { return }
            switch child.nodeName?.localName {
            case "template":
                let tokens = try modeTokens(attribute(child, "mode"), on: child,
                                            defaultMode: defaultMode)
                var template = Template(pattern: try attribute(child, "match")
                                 .map { try pattern($0, on: child) },
                             name: try attribute(child, "name"),
                             mode: tokens.first.flatMap { $0 == "#unnamed" || $0 == "#all" ? nil : $0 },
                             body: try compileBody(child),
                             declarationIndex: templates.count,
                             explicitPriority: try attribute(child, "priority")
                                 .flatMap(Double.init),
                             parameters: try compileParameters(child))
                template.modeTokens = tokens
                template.contextItem = try ContextItemDeclaration.read(template: child)
                templates.append(template)
            case "mode":
                // §6.6.1: every declaration of one name folds into one
                // definition. Later declarations overlay earlier ones
                // attribute by attribute.
                let key = try attribute(child, "name").map { trimmed($0) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                    .map { try expandName($0, on: child) } ?? ""
                var policy = modes[key] ?? Stylesheet.ModePolicy()
                if let raw = try attribute(child, "on-no-match") {
                    guard let parsed = Stylesheet.ModePolicy.OnNoMatch(rawValue: trimmed(raw)) else {
                        throw XSLTError.staticError(.XTSE0020,
                                                    "xsl:mode/@on-no-match: unknown value \(raw)")
                    }
                    policy.onNoMatch = parsed
                }
                if let raw = try attribute(child, "on-multiple-match") {
                    guard let parsed = Stylesheet.ModePolicy.OnMultipleMatch(rawValue: trimmed(raw)) else {
                        throw XSLTError.staticError(.XTSE0020,
                                                    "xsl:mode/@on-multiple-match: unknown value \(raw)")
                    }
                    policy.onMultipleMatch = parsed
                }
                if let raw = try attribute(child, "use-accumulators") {
                    let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
                    if tokens.contains("#all") {
                        // XTSE3300: #all beside any other token.
                        guard tokens.count == 1 else {
                            throw XSLTError.staticError(ErrorCode("XTSE3300"),
                                "xsl:mode/@use-accumulators: #all cannot be combined with names")
                        }
                        policy.useAccumulators = .all
                    } else {
                        let names = try tokens.map { try expandName($0, on: child) }
                        guard Set(names).count == names.count else {
                            throw XSLTError.staticError(ErrorCode("XTSE3300"),
                                "xsl:mode/@use-accumulators names an accumulator twice")
                        }
                        policy.useAccumulators = .named(names)
                    }
                }
                if let raw = try attribute(child, "streamable") {
                    policy.streamable = ["yes", "true", "1"].contains(trimmed(raw))
                }
                modes[key] = policy
            case "accumulator":
                let accumulator = try compileAccumulator(child)
                // XTSE3350: two declarations of one name at one
                // precedence. (An imported module's is at lower
                // precedence and is overridden at the merge below.)
                if !accumulatorsDeclaredHere.insert(accumulator.name).inserted {
                    // Not an error YET: "unless there is another
                    // accumulator with the same expanded QName, and a
                    // higher import precedence" — an importing module
                    // may still supply that one. Raised at the top.
                    duplicateAccumulators.insert(accumulator.name)
                }
                accumulators[accumulator.name] = accumulator
            case "variable", "param":
                guard let name = try attribute(child, "name") else {
                    throw XSLTError.missingAttribute(
                        element: "xsl:\(child.nodeName?.localName ?? "variable")",
                        attribute: "name")
                }
                var global = Stylesheet.Global(
                    name: name,
                    select: try attribute(child, "select").map { try parse($0, on: child) },
                    body: try compileBody(child),
                    isParameter: child.nodeName?.localName == "param")
                global.isRequired = try global.isParameter
                    && attribute(child, "required") == "yes"
                global.yieldsSequence = try attribute(child, "as") != nil
                if let declared = try attribute(child, "as") {
                    global.declaredType = try sequenceType(declared, on: child)
                    // A parameter's default applies only when nothing is
                    // supplied, so it never ALWAYS fails.
                    if !global.isParameter {
                        try DeclaredType.refuseConstant(global.select, global.declaredType, name: name)
                    }
                }
                // A static variable is evaluated NOW, in tree order, so
                // what follows it can read it (§9.7); at run time it is
                // that value, whatever a caller supplies.
                if try StaticScope.isStatic(child) {
                    global.staticValue = try staticScope.declare(child)
                    global.isRequired = false
                }
                globals.append(global)
            case "include", "import":
                let isImport = child.nodeName?.localName == "import"
                guard let href = try attribute(child, "href") else {
                    throw XSLTError.missingAttribute(
                        element: "xsl:\(isImport ? "import" : "include")",
                        attribute: "href")
                }
                guard let resolve else {
                    throw XSLTError.unsupportedInstruction(
                        "xsl:\(isImport ? "import" : "include") needs a module resolver")
                }
                // The href is resolved against THIS module's base URI
                // before the resolver sees it, and the sub-module
                // compiles with its own base — so ../lib.xsl at two
                // depths names two files, which the suite's
                // import-1501 ("Filename deliberately repeated!")
                // exists to check. With no base (the pre-existing
                // string-only callers) the href passes through as
                // written, exactly as before. The first draft passed
                // hrefs as written at every depth; a module whose
                // resolved text imported the same RELATIVE href then
                // resolved to ITSELF, and the recursion segfaulted at
                // compile time.
                let resolved = Self.resolveModuleHref(href, against: baseURI)
                // An imported module is an import unit of its own for
                // the static scope's precedence rule (§9.6).
                let compileModule = {
                    try CompileContext.$moduleDepth.withValue(CompileContext.moduleDepth + 1) {
                        try compile(source: try resolve(resolved),
                                    baseURI: resolved,
                                    resolve: resolve,
                                    functions: CompileContext.functions)
                    }
                }
                let module = isImport ? try staticScope.importing(compileModule)
                                      : try compileModule()
                // INCLUDE splices at the same precedence; IMPORT drops
                // the whole module one level, so anything here wins
                // over anything there.
                let shift = isImport ? -1 : 0
                for imported in module.templates {
                    var template = Template(pattern: imported.pattern, name: imported.name,
                                            mode: imported.mode, body: imported.body,
                                            declarationIndex: templates.count,
                                            explicitPriority: imported.explicitPriority,
                                            parameters: imported.parameters)
                    template.importPrecedence = imported.importPrecedence + shift
                    template.modeTokens = imported.modeTokens
                    templates.append(template)
                }
                // Declarations merge, with THIS module winning on a
                // name collision — it is either the same precedence
                // (include, later wins) or higher (import).
                globals = module.globals.filter { imported in
                    !globals.contains { $0.name == imported.name }
                } + globals
                keys.append(contentsOf: module.keys)
                functions.append(contentsOf: module.functions)
                whitespaceControl = module.whitespaceControl.map { rule in
                    var shifted = rule
                    shifted.precedence += shift
                    return shifted
                } + whitespaceControl
                attributeSets.merge(module.attributeSets) { mine, _ in mine }
                decimalFormats.merge(module.decimalFormats) { mine, _ in mine }
                modes.merge(module.modes) { mine, _ in mine }
                accumulators.merge(module.accumulators) { mine, _ in mine }
                output.splice(module.outputDefinition, imported: isImport)
                for (name, definition) in module.namedOutputDefinitions {
                    namedOutputs[name, default: OutputDefinition()]
                        .splice(definition, imported: isImport)
                }
                characterMaps.splice(module.characterMapDeclarations, imported: isImport)
                // An imported module's unresolved duplicates are
                // resolved by a declaration HERE (higher precedence);
                // an included module's are at this precedence and stay.
                importedDuplicateAccumulators.formUnion(module.unresolvedDuplicateAccumulators)
            case "namespace-alias":
                // Recorded by URI: the declaration names PREFIXES, but
                // what it substitutes is the namespace they stand for.
                let namespaces = staticNamespaces(child)
                let stylesheetPrefix = try attribute(child, "stylesheet-prefix") ?? ""
                let resultPrefix = try attribute(child, "result-prefix") ?? ""
                let from = stylesheetPrefix == "#default"
                    ? (namespaces[""] ?? "") : (namespaces[stylesheetPrefix] ?? "")
                let to = resultPrefix == "#default"
                    ? (namespaces[""] ?? "") : (namespaces[resultPrefix] ?? "")
                aliases[from] = (uri: to,
                                 prefix: resultPrefix == "#default" ? "" : resultPrefix)
            case "character-map":
                guard let name = try attribute(child, "name") else {
                    throw XSLTError.missingAttribute(element: "xsl:character-map",
                                                     attribute: "name")
                }
                var map: [Character: String] = [:]
                for entry in try children(of: child)
                where entry.nodeKind == .element
                    && entry.nodeName?.namespaceURI == xslNamespace
                    && entry.nodeName?.localName == "output-character" {
                    guard let character = try attribute(entry, "character")?.first,
                          let replacement = try attribute(entry, "string") else { continue }
                    map[character] = replacement
                }
                characterMaps.declare(.init(
                    name: try expandName(name, on: child),
                    own: map,
                    uses: try expandNames(try attribute(child, "use-character-maps"), on: child)))
            case "attribute-set":
                guard let name = try attribute(child, "name") else {
                    throw XSLTError.missingAttribute(element: "xsl:attribute-set",
                                                     attribute: "name")
                }
                // A set may USE other sets, and those apply first —
                // so the reference is compiled as the first
                // instruction of the set's own body rather than
                // resolved here, where the other set may not be
                // declared yet.
                var body: [Instruction] = []
                if let used = try attribute(child, "use-attribute-sets") {
                    body.append(.useAttributeSets(used.split(separator: " ").map(String.init)))
                }
                body.append(contentsOf: try compileBody(child))
                attributeSets[name] = body
            case "strip-space", "preserve-space":
                let strip = child.nodeName?.localName == "strip-space"
                for test in (try attribute(child, "elements") ?? "").split(whereSeparator: \.isWhitespace) {
                    whitespaceControl.append(try whitespaceRule(String(test), strip: strip, on: child))
                }
            case "function":
                guard let name = try attribute(child, "name") else {
                    throw XSLTError.missingAttribute(element: "xsl:function",
                                                     attribute: "name")
                }
                // A stylesheet function's name MUST be in a namespace
                // (XTSE0740), because a name in none would sit where
                // fn: lives and could shadow the library. Both halves
                // of that rule — and the EQName spellings it admits —
                // live in NAMESPACEDCOMPONENTNAME; this door used to
                // re-derive them and rejected `Q{uri}local'.
                //
                // The two refusals were also raised as
                // UNSUPPORTEDINSTRUCTION, so a stylesheet the spec
                // calls statically INVALID was reported as a feature
                // this engine lacks. They are static errors, and the
                // helper raises them as XTSE0740 / XTSE0280.
                let (uri, local, _) = try namespacedComponentName(
                    name, namespaces: staticNamespaces(child), element: "xsl:function")
                // The row this declaration owns was assigned in phase
                // 1, and `functions[i]` must be the i-th tier-2 row —
                // which is what makes the call an index rather than a
                // search. A declaration with no row lost to a host
                // function (`override-extension-function="no"`) and is
                // not callable, so it is not recorded either.
                let declared = QName(namespaceURI: uri, localName: local)
                let parameters = try compileParameters(child)
                let tier2 = CompileContext.functions.tierRange(.stylesheet)
                guard let id = CompileContext.functions.resolve(
                        namespace: uri, localName: local, arity: parameters.count),
                      tier2.contains(id.raw) else { break }
                _ = declared
                functions.append(.init(namespaceURI: uri, localName: local,
                                       parameters: parameters,
                                       body: try compileBody(child),
                                       id: id,
                                       baseURI: baseURI,
                                       staticNamespaces: staticNamespaces(child),
                                       visibility: try attribute(child, "visibility").map(trimmed),
                                       resultType: try attribute(child, "as").map { try sequenceType($0, on: child) }))
            case "key":
                guard let name = try attribute(child, "name") else {
                    throw XSLTError.missingAttribute(element: "xsl:key", attribute: "name")
                }
                guard let match = try attribute(child, "match") else {
                    throw XSLTError.missingAttribute(element: "xsl:key", attribute: "match")
                }
                let use = try attribute(child, "use").map { try parse($0, on: child) }
                let body = try compileBody(child)
                // §20.2.1: "the xsl:key element must have either a use
                // attribute or a non-empty sequence constructor, but not both"
                guard (use == nil) != body.isEmpty else {
                    throw XSLTError.staticError(.XTSE1205, "xsl:key \(name) needs a use attribute "
                                                + "or content, and not both")
                }
                var key = Stylesheet.Key(name: name, match: try pattern(match, on: child),
                                         use: use, body: body)
                if let uri = try attribute(child, "collation") ?? effectiveDefaultCollation(on: child) {
                    do {
                        key.collation = try Collation.resolve(uri, base: staticBaseURI(of: child))
                    } catch {
                        // §20.2.1: XTSE1210, "a collation URI ... not recognized"
                        throw XSLTError.staticError(ErrorCode("XTSE1210"),
                                                    "xsl:key \(name): collation \(uri) is not supported")
                    }
                }
                keys.append(key)
            case "decimal-format":
                var format = DecimalFormat()
                func character(_ name: String, _ target: inout Character) throws {
                    if let text = try attribute(child, name), let only = text.first,
                       text.count == 1 { target = only }
                }
                try character("decimal-separator", &format.decimalSeparator)
                try character("grouping-separator", &format.groupingSeparator)
                try character("exponent-separator", &format.exponentSeparator)
                try character("minus-sign", &format.minusSign)
                try character("percent", &format.percent)
                try character("per-mille", &format.perMille)
                try character("zero-digit", &format.zeroDigit)
                try character("digit", &format.digit)
                try character("pattern-separator", &format.patternSeparator)
                if let text = try attribute(child, "infinity") { format.infinity = text }
                if let text = try attribute(child, "NaN") { format.notANumber = text }
                decimalFormats[try attribute(child, "name") ?? ""] = format
            case "import-schema":
                // XSLT 3.0 §27.2 (xsl:import-schema is §3.15): "[ERR
                // XTSE1650] A non-schema-aware processor must signal a
                // static error if a package includes an xsl:import-schema
                // declaration." This processor is not schema-aware. The
                // error is raised when a processor that is not
                // schema-aware was asked for (fn:transform's
                // requested-properties, QT3 fn-transform-71) and under
                // strict conformance; otherwise the declaration is read
                // past, as @type and @validation are, WITH a warning (David,
                // 2026-10-29: "lenient + warn, strict flag rejects"; the W3C
                // survey loses 96 cases to the error, plan-0042 S3).
                if CompileContext.rejectsSchemaImport {
                    throw XSLTError.staticError(ErrorCode("XTSE1650"),
                        "xsl:import-schema: a processor that is not schema-aware was requested")
                }
                if StylesheetCompiler.conformance == .strict {
                    throw XSLTError.staticError(ErrorCode("XTSE1650"),
                        "xsl:import-schema: this processor is not schema-aware (XSLT 3.0 §27.2, §3.15)")
                }
                XSLTDiagnostics.warn("XTSE1650",
                    "xsl:import-schema read past: this processor is not schema-aware, and XSLT 3.0 §27.2 "
                    + "(xsl:import-schema, §3.15) says a non-schema-aware processor must signal the static "
                    + "error XTSE1650 for it; strict conformance raises it")
            case "use-package", "expose", "accept", "override":
                throw XSLTError.unsupportedInstruction(
                    "xsl:\(child.nodeName?.localName ?? "") — this compiler runs a single "
                    + "self-contained package; composing packages is not implemented")
            case "output":
                // The UNNAMED output definition governs the principal
                // result; a named one is for xsl:result-document's
                // format (§26). Both merge the same way.
                let definitionName = try attribute(child, "name").map {
                    try expandName($0, on: child)
                }
                // Every attribute as written, through the door (a shadow
                // `_method` computes `method`); merged once every module is
                // read, by OutputDefinition.
                var declaration: OutputDefinition.Declaration = [:]
                for node in child.attributes {
                    guard let local = node.nodeName?.localName,
                          (node.nodeName?.namespaceURI ?? "").isEmpty else { continue }
                    let name = local.hasPrefix("_") ? String(local.dropFirst()) : local
                    if declaration[name] == nil, let value = try attribute(child, name) {
                        declaration[name] = value
                    }
                }
                // Map names expanded HERE, against this element's
                // namespaces: the merge concatenates across modules.
                if let used = declaration["use-character-maps"] {
                    declaration["use-character-maps"] =
                        try expandNames(used, on: child).joined(separator: " ")
                }
                // element names, both: an unprefixed one takes the default
                // namespace (§26.1)
                for list in ["cdata-section-elements", "suppress-indentation"] {
                    if let names = declaration[list] {
                        declaration[list] =
                            try expandElementNames(names, namespaces: staticNamespaces(child))
                                .joined(separator: " ")
                    }
                }
                declaration["name"] = nil
                if let definitionName {
                    namedOutputs[definitionName, default: OutputDefinition()].declare(declaration)
                } else {
                    output.declare(declaration)
                }
            default:
                return        // declarations this phase ignores
            }
        }
        // ID ORDER, which the transformer's call searches by. The records
        // arrive in document order (and imports first), the ids in
        // FunctionPrePass.winners' order — (precedence, name, arity) —
        // and the call used to index one by the other: a stylesheet
        // declaring my:pair before my:hidden ran my:square's body for
        // my:pair (found by N5, 2026-10-21).
        functions.sort { $0.id.raw < $1.id.raw }
        var stylesheet = Stylesheet(templates: templates, outputMethod: .xml,
                          globals: globals, decimalFormats: decimalFormats,
                          attributeSets: attributeSets,
                          whitespaceControl: whitespaceControl,
                          functions: functions, functionSpace: CompileContext.functions,
                          keys: keys)
        stylesheet.baseURI = baseURI
        stylesheet.staticNamespaces = staticNamespaces(root)
        stylesheet.outputDefinition = output
        stylesheet.namedOutputDefinitions = namedOutputs
        stylesheet.characterMapDeclarations = characterMaps
        // The principal module merges every module's xsl:output (§26),
        // and resolves the character maps it uses (§26.1).
        if CompileContext.moduleDepth == 0 {
            try output.apply(to: &stylesheet, on: root)
            stylesheet.characterMap = try characterMaps.resolve(output.useCharacterMaps())
            stylesheet.outputs[""] = .init(values: try output.merged(),
                                           characterMap: stylesheet.characterMap,
                                           cdataSectionElements: output.cdataSectionElements(),
                                           suppressIndentation: output.suppressIndentation())
            for (name, definition) in namedOutputs {
                stylesheet.outputs[name] = .init(
                    values: try definition.merged(),
                    characterMap: try characterMaps.resolve(definition.useCharacterMaps()),
                    cdataSectionElements: definition.cdataSectionElements(),
                    suppressIndentation: definition.suppressIndentation())
            }
            if let unnamed = stylesheet.outputs[""] {
                stylesheet.principalSerialization = try OutputDefinition.parameters(
                    unnamed.values, characterMap: unnamed.characterMap,
                    cdataSectionElements: unnamed.cdataSectionElements,
                    suppressIndentation: unnamed.suppressIndentation,
                    invalid: ErrorCode("XTSE0020"))
            }
        }
        stylesheet.namespaceAliases = aliases
        stylesheet.modes = modes
        stylesheet.accumulators = accumulators
        stylesheet.defaultMode = defaultMode
        // Duplicates an import brought are settled by a declaration in
        // this module; the module's own duplicates stand. What is
        // still unresolved at the principal module is XTSE3350.
        stylesheet.unresolvedDuplicateAccumulators =
            duplicateAccumulators.union(importedDuplicateAccumulators.subtracting(accumulatorsDeclaredHere))
        if CompileContext.moduleDepth == 0,
           let name = stylesheet.unresolvedDuplicateAccumulators.sorted().first {
            throw XSLTError.staticError(ErrorCode("XTSE3350"),
                "xsl:accumulator \(name) is declared twice at one import precedence "
                + "and no higher-precedence declaration overrides it")
        }
        // XTSE3300, checked once every declaration is read: a
        // use-accumulators token must name a declared accumulator.
        for (modeName, policy) in modes {
            if case .named(let names) = policy.useAccumulators {
                for name in names where accumulators[name] == nil {
                    throw XSLTError.staticError(ErrorCode("XTSE3300"),
                        "xsl:mode \(modeName.isEmpty ? "(unnamed)" : modeName): "
                        + "use-accumulators names \(name), which no xsl:accumulator declares")
                }
            }
        }
        // The same rule for xsl:source-document, whose names were
        // collected module by module as the instructions compiled.
        if CompileContext.moduleDepth == 0,
           let ledger = CompileContext.sourceDocumentAccumulators {
            for name in ledger.names where accumulators[name] == nil {
                throw XSLTError.staticError(ErrorCode("XTSE3300"),
                    "xsl:source-document: use-accumulators names \(name), "
                    + "which no xsl:accumulator declares")
            }
        }
        return stylesheet
    }

    /// An attribute value template with each embedded expression
    /// stamped with the default collation in scope (§3.7.1 says "all
    /// XPath expressions appearing in attributes or text value
    /// templates"), the way `parse(_:on:)` stamps a select.
    static func avt(_ source: String, on element: any XDMNode) throws -> AttributeValueTemplate {
        let template = try AttributeValueTemplate.parse(
            source, namespaces: staticNamespaces(element),
            defaultElementNamespace: defaultElementNamespace(element),
            functions: CompileContext.functions)
        let firstOnly = try backwardsCompatible(element)
        return AttributeValueTemplate(parts: try template.parts.map { part in
            if case .expression(let ir) = part {
                return .expression(try stamped(firstOnly ? firstItem(ir) : ir, on: element))
            }
            return part
        })
    }

    /// `use-accumulators` on xsl:source-document (§18.2.2): absent is
    /// the EMPTY list ("the default value is an empty list"); `#all`
    /// stands alone; otherwise EQNames, each recorded for the XTSE3300
    /// check the principal module makes once every declaration is read.
    static func sourceDocumentAccumulators(_ element: any XDMNode) throws
        -> Stylesheet.ModePolicy.UseAccumulators {
        guard let raw = try attribute(element, "use-accumulators") else { return .named([]) }
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.contains("#all") {
            guard tokens.count == 1 else {
                throw XSLTError.staticError(ErrorCode("XTSE3300"),
                    "xsl:source-document/@use-accumulators: #all cannot be combined with names")
            }
            return .all
        }
        let names = try tokens.map { try expandName($0, on: element) }
        guard Set(names).count == names.count else {
            throw XSLTError.staticError(ErrorCode("XTSE3300"),
                "xsl:source-document/@use-accumulators names an accumulator twice")
        }
        CompileContext.sourceDocumentAccumulators?.record(names)
        return .named(names)
    }

    /// An xsl:strip-space / xsl:preserve-space NameTest (§4.3), its prefix
    /// resolved on ELEMENT; an unprefixed name in the default namespace
    /// for element names (xpath-default-namespace). It was compared as
    /// written, prefix and all, against the source's own prefixes.
    static func whitespaceRule(_ test: String, strip: Bool,
                               on element: any XDMNode) throws -> WhitespaceRule {
        if test == "*" { return WhitespaceRule(strip: strip, namespaceURI: nil, localName: nil) }
        if test.hasPrefix("*:") {
            return WhitespaceRule(strip: strip, namespaceURI: nil, localName: String(test.dropFirst(2)))
        }
        if test.hasSuffix("}*"), test.hasPrefix("Q{") {
            return WhitespaceRule(strip: strip, namespaceURI: String(test.dropFirst(2).dropLast(2)),
                                  localName: nil)
        }
        if test.hasSuffix(":*") {
            let prefix = String(test.dropLast(2))
            guard let uri = staticNamespaces(element)[prefix] else {
                throw XSLTError.staticError(ErrorCode("XTSE0280"),
                                            "undeclared namespace prefix \(prefix) in \(test)")
            }
            return WhitespaceRule(strip: strip, namespaceURI: uri, localName: nil)
        }
        if !test.contains(":"), !test.hasPrefix("Q{") {
            return WhitespaceRule(strip: strip, namespaceURI: try defaultElementNamespace(element),
                                  localName: test)
        }
        let expanded = try expandName(test, on: element)
        if expanded.hasPrefix("Q{"), let close = expanded.firstIndex(of: "}") {
            return WhitespaceRule(strip: strip,
                                  namespaceURI: String(expanded[expanded.index(expanded.startIndex, offsetBy: 2)..<close]),
                                  localName: String(expanded[expanded.index(after: close)...]))
        }
        return WhitespaceRule(strip: strip, namespaceURI: "", localName: expanded)
    }

    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An EQName to its expanded spelling: `Q{uri}local` as written,
    /// `p:local` with p resolved against ELEMENT's in-scope namespaces,
    /// a bare local name in NO namespace (XSLT 3.0 §5.1.1 — component
    /// names take no default namespace). Modes, accumulators and the
    /// accumulator functions' arguments all resolve through this, so
    /// two spellings of one name meet.
    static func expandName(_ lexical: String, on element: any XDMNode) throws -> String {
        try expandName(lexical, namespaces: staticNamespaces(element))
    }

    /// A whitespace-separated list of EQNames (`use-character-maps`), each
    /// expanded at ELEMENT; nil is the empty list.
    static func expandNames(_ list: String?, on element: any XDMNode) throws -> [String] {
        try (list ?? "").split(whereSeparator: \.isWhitespace)
            .map { try expandName(String($0), on: element) }
    }

    /// cdata-section-elements' names: ELEMENT names, so an unprefixed one
    /// takes the default namespace (XSLT 3.0 §26.1: "In the case of an
    /// unprefixed name, the default namespace ... is used"), spelled as
    /// `SerializationParameters.expandedName` spells a result element's.
    static func expandElementNames(_ list: String, namespaces: [String: String]) throws -> [String] {
        try list.split(whereSeparator: \.isWhitespace).map { raw in
            let name = String(raw)
            if !name.contains(":"), !name.hasPrefix("Q{"), let uri = namespaces[""], !uri.isEmpty {
                return "Q{\(uri)}\(name)"
            }
            let expanded = try expandName(name, namespaces: namespaces)
            return expanded.hasPrefix("Q{}") ? String(expanded.dropFirst(3)) : expanded
        }
    }

    static func expandName(_ lexical: String, namespaces: [String: String]) throws -> String {
        let name = trimmed(lexical)
        if name.hasPrefix("Q{") { return name }
        // `{uri}local` (Clark notation) is not an EQName, and its `{uri`
        // is no prefix to be undeclared: XTSE0020, not XTSE0280
        // (initial-function-102i / -102j).
        guard !name.contains("{") && !name.contains("}") else {
            throw XSLTError.staticError(ErrorCode("XTSE0020"),
                                        "\"\(name)\" is not a valid EQName")
        }
        guard let colon = name.firstIndex(of: ":") else { return name }
        let prefix = String(name[..<colon])
        let local = String(name[name.index(after: colon)...])
        guard let uri = namespaces[prefix] else {
            throw XSLTError.staticError(ErrorCode("XTSE0280"),
                                        "undeclared namespace prefix \(prefix) in \(name)")
        }
        return uri.isEmpty ? local : "Q{\(uri)}\(local)"
    }

    /// A component name that MUST be in a namespace, split into its
    /// parts — `xsl:function`'s name, whose XTSE0740 says "it is a
    /// static error if a stylesheet function has a name that is in no
    /// namespace".
    ///
    /// IN TERMS OF EXPANDNAME, which is the whole point. Both callers
    /// used to scan for a `:` and treat its absence as XTSE0740, which
    /// is true of a bare `total` and FALSE of `Q{f}text` — a
    /// URIQualifiedName writes the namespace out and contains no colon
    /// at all. The XSLT30TS declares its functions that way (`Q{f}text`,
    /// `Q{f}element`, `Q{f}attribute` and friends), so the port refused
    /// to compile those stylesheets and every case using one was lost.
    /// EQNames were already understood one layer down — the XPath lexer
    /// and parser both take `Q{uri}local`, and EXPANDNAME above has
    /// handled it since modes and accumulators needed it. Only this
    /// door re-derived the rule and got it wrong.
    ///
    /// The refusal is NARROWER now, not absent: after expansion a name
    /// is in a namespace only when it is `Q{uri}local` with a NON-EMPTY
    /// uri. `Q{}count-elements` is the spec's own way of writing "no
    /// namespace" and still raises XTSE0740 — as does a bare name, and
    /// as does a prefix bound to the empty URI.
    static func namespacedComponentName(
        _ lexical: String, namespaces: [String: String], element: String
    ) throws -> (uri: String, local: String, prefix: String?) {
        let raw = trimmed(lexical)
        // The prefix is reported for diagnostics and for the QName's
        // own prefix slot; a URIQualifiedName has none by construction.
        let prefix = raw.hasPrefix("Q{")
            ? nil
            : raw.firstIndex(of: ":").map { String(raw[..<$0]) }
        // Raises XTSE0280 for an undeclared prefix, which is that
        // error's own sentence and not this one's business.
        let expanded = try expandName(raw, namespaces: namespaces)
        guard expanded.hasPrefix("Q{"), let close = expanded.firstIndex(of: "}") else {
            throw XSLTError.staticError(
                ErrorCode.XTSE0740,
                "\(element) name \"\(raw)\" is in no namespace")
        }
        let uri = String(expanded[expanded.index(expanded.startIndex, offsetBy: 2)..<close])
        guard !uri.isEmpty else {
            throw XSLTError.staticError(
                ErrorCode.XTSE0740,
                "\(element) name \"\(raw)\" is in no namespace")
        }
        return (uri, String(expanded[expanded.index(after: close)...]), prefix)
    }

    /// xsl:template/@mode as a token list (§6.6.2): `#all`, `#unnamed`,
    /// `#default` (this module's default mode) or expanded names; the
    /// absent attribute is the module's default mode.
    static func modeTokens(_ raw: String?, on element: any XDMNode,
                           defaultMode: String?) throws -> [String] {
        guard let raw else { return [defaultMode ?? "#unnamed"] }
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [defaultMode ?? "#unnamed"] }
        return try tokens.map { token in
            switch token {
            case "#all", "#unnamed": return token
            case "#default": return defaultMode ?? "#unnamed"
            default: return try expandName(token, on: element)
            }
        }
    }

    /// xsl:apply-templates/@mode: nil (no attribute) becomes
    /// `#default`, resolved at run time against the stylesheet's
    /// default mode; `#unnamed` becomes nil; `#current` stays for the
    /// transformer; a name is expanded.
    static func applyTemplatesMode(_ raw: String?, on element: any XDMNode) throws -> String? {
        guard let raw else { return "#default" }
        switch trimmed(raw) {
        case "#unnamed": return nil
        case "#default", "#current": return trimmed(raw)
        default: return try expandName(raw, on: element)
        }
    }

    /// xsl:accumulator (XSLT 3.0 §18.2.1). Rules compile to the
    /// (pattern, phase, select-or-body) shape the CL engine's
    /// `compile-accumulator` gives them: a rule is a variable binding
    /// whose scope is the walk.
    static func compileAccumulator(_ element: any XDMNode) throws -> Stylesheet.Accumulator {
        guard let rawName = try attribute(element, "name") else {
            throw XSLTError.missingAttribute(element: "xsl:accumulator", attribute: "name")
        }
        guard let initial = try attribute(element, "initial-value") else {
            // XTSE0010's third clause, as the catalogue uses it for
            // this element's content-model errors (accumulator-025).
            throw XSLTError.staticError(.XTSE0010,
                                        "xsl:accumulator \(rawName): initial-value is required")
        }
        let type = try attribute(element, "as").map { try sequenceType($0, on: element) }
        var rules: [Stylesheet.Accumulator.Rule] = []
        for child in try children(of: element)
        where child.nodeKind == .element
            && child.nodeName?.namespaceURI == xslNamespace
            && child.nodeName?.localName == "accumulator-rule" {
            guard let match = try attribute(child, "match") else {
                throw XSLTError.missingAttribute(element: "xsl:accumulator-rule", attribute: "match")
            }
            let phase = try attribute(child, "phase").map(trimmed) ?? "start"
            guard phase == "start" || phase == "end" else {
                throw XSLTError.staticError(.XTSE0020,
                                            "xsl:accumulator-rule/@phase must be start or end; got \(phase)")
            }
            let select = try attribute(child, "select").map { try parse($0, on: child) }
            let body = try compileBody(child)
            // "the select attribute and the contained sequence
            // constructor ... are mutually exclusive" — XTSE0010, the
            // catch-all, since the REC names no code of its own.
            guard select == nil || body.isEmpty else {
                throw XSLTError.staticError(.XTSE0010,
                                            "xsl:accumulator-rule cannot have both select and content")
            }
            rules.append(Stylesheet.Accumulator.Rule(
                pattern: try pattern(match, on: child),
                end: phase == "end",
                select: select,
                body: body))
        }
        guard !rules.isEmpty else {
            throw XSLTError.staticError(.XTSE0010,
                                        "xsl:accumulator \(rawName) declares no xsl:accumulator-rule")
        }
        return Stylesheet.Accumulator(
            name: try expandName(rawName, on: element),
            initialValue: try parse(initial, on: element),
            type: type,
            streamable: ["yes", "true", "1"].contains(trimmed(try attribute(element, "streamable") ?? "no")),
            rules: rules)
    }

    /// `xsl:param` children, which are declarations rather than body
    /// instructions and are lifted out of the sequence constructor.
    static func compileParameters(
        _ element: any XDMNode
    ) throws -> [Parameter] {
        var parameters: [Parameter] = []
        for child in try children(of: element)
        where child.nodeKind == .element
            && child.nodeName?.namespaceURI == xslNamespace
            && child.nodeName?.localName == "param" {
            guard let name = try attribute(child, "name") else {
                throw XSLTError.missingAttribute(element: "xsl:param", attribute: "name")
            }
            parameters.append(Parameter(
                name: name,
                select: try attribute(child, "select").map { try parse($0, on: child) },
                body: try compileBody(child),
                isTunnel: try attribute(child, "tunnel") == "yes",
                isRequired: try attribute(child, "required") == "yes",
                yieldsSequence: try attribute(child, "as") != nil,
                declaredType: try attribute(child, "as").map { try sequenceType($0, on: child) }))
        }
        return parameters
    }

    // MARK: - Sequence constructors

    /// `xsl:try` — XSLT 3.0 §8.3. The body is either @select (an expression,
    /// compiling to the same instruction `xsl:sequence` does) or the
    /// children BEFORE the first xsl:catch; each xsl:catch is a
    /// clause with the same either/or. The split point matters: a
    /// literal element after a catch is not body content, and
    /// compileBody alone cannot see the boundary — which is why the
    /// generic path skips xsl:catch and this reads it.
    static func compileTry(_ element: any XDMNode) throws -> Instruction {
        var body: [Instruction] = []
        var catches: [Instruction.CatchClause] = []
        var inBody = true

        if let select = try attribute(element, "select") {
            body = [.sequence(select: try parse(select, on: element))]
            inBody = false
        }

        for child in try children(of: element) {
            let isCatch = child.nodeKind == .element
                && child.nodeName?.namespaceURI == xslNamespace
                && child.nodeName?.localName == "catch"
            if isCatch {
                inBody = false
                let clauseBody: [Instruction]
                if let select = try attribute(child, "select") {
                    clauseBody = [.sequence(select: try parse(select, on: child))]
                } else {
                    clauseBody = try compileBody(child)
                }
                catches.append(Instruction.CatchClause(
                    errors: try parseErrorPatterns(try attribute(child, "errors"), on: child),
                    body: clauseBody))
                continue
            }
            guard inBody else { continue }
            switch child.nodeKind {
            case .text:
                let text = child.stringValue
                if text.allSatisfy(\.isWhitespace), !(try keepsWhitespace(child)) { continue }
                body.append(try textNode(text, on: element))
            case .element:
                if child.nodeName?.namespaceURI == xslNamespace {
                    body.append(try compileInstruction(child))
                } else {
                    body.append(contentsOf: try compileForeignElement(child))
                }
            default:
                continue
            }
        }
        return .tryCatch(body: try ConditionalContent.wrap(body), catches: catches,
                         // §8.3: default yes
                         rollbackOutput: !["no", "false", "0"].contains(
                            trimmed(try attribute(element, "rollback-output") ?? "yes")))
    }

    /// `xsl:catch/@errors`, each NameTest resolved against ELEMENT's
    /// namespaces (`Instruction.ErrorPattern`). ABSENT is `*` — the
    /// spec's default — and not the empty list, which would catch nothing.
    /// An undeclared prefix is XTSE0280, as for any QName in the stylesheet.
    static func parseErrorPatterns(_ source: String?,
                                   on element: any XDMNode) throws -> [Instruction.ErrorPattern] {
        guard let source else { return [.wildcard] }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Instruction.ErrorPattern.emptyList
        }
        return try source.split(whereSeparator: \.isWhitespace).map { raw in
            let token = String(raw)
            if token == "*" { return .wildcard }
            if token.hasPrefix("*:") {
                return .init(namespaceURI: nil, localName: String(token.dropFirst(2)))
            }
            if token.hasPrefix("Q{"), token.hasSuffix("}*"), let close = token.firstIndex(of: "}") {
                return .init(namespaceURI: String(token[token.index(token.startIndex, offsetBy: 2)..<close]),
                             localName: nil)
            }
            if token.hasSuffix(":*") {
                let prefix = String(token.dropLast(2))
                guard let uri = staticNamespaces(element)[prefix] else {
                    throw XSLTError.staticError(.XTSE0280,
                        "xsl:catch/@errors: undeclared namespace prefix \(prefix) in \(token)")
                }
                return .init(namespaceURI: uri, localName: nil)
            }
            // An EQName: expandName's spelling is Q{uri}local, or the bare
            // local name for no namespace.
            let expanded = try expandName(token, on: element)
            guard expanded.hasPrefix("Q{"), let close = expanded.firstIndex(of: "}") else {
                return .init(namespaceURI: "", localName: expanded)
            }
            return .init(namespaceURI: String(expanded[expanded.index(expanded.startIndex, offsetBy: 2)..<close]),
                         localName: String(expanded[expanded.index(after: close)...]))
        }
    }

    /// XSLT 3.0 §4.3, THE ONE PLACE a whitespace text node of the
    /// stylesheet is judged: kept only under an `xml:space="preserve"`
    /// that no closer `xml:space="default"` overrides, and then removed
    /// all the same "regardless of any xml:space attributes" when its
    /// parent is one of §4.3's listed elements, when its next sibling is
    /// xsl:param, xsl:sort, xsl:context-item or xsl:on-completion, or when
    /// its previous sibling is xsl:catch. (xsl:text's own content is read
    /// by xsl:text and never reaches here.)
    static func keepsWhitespace(_ text: any XDMNode) throws -> Bool {
        guard let parent = text.parent, xmlSpacePreserved(at: parent) else { return false }
        func isXSL(_ node: (any XDMNode)?, _ names: Set<String>) -> Bool {
            node?.nodeKind == .element && node?.nodeName?.namespaceURI == xslNamespace
                && names.contains(node?.nodeName?.localName ?? "")
        }
        if isXSL(parent, whitespaceStrippedParents) { return false }
        // Comments and processing instructions are removed first and the
        // text either side of them merged, so the siblings that count are
        // the nearest ones that are neither — nor whitespace text, which
        // would be part of the same merged node.
        let siblings = try children(of: parent)
        guard let index = siblings.firstIndex(where: { $0 === text }) else { return false }
        func merges(_ node: any XDMNode) -> Bool {
            node.nodeKind == .comment || node.nodeKind == .processingInstruction
                || (node.nodeKind == .text && node.stringValue.allSatisfy(\.isWhitespace))
        }
        let next = siblings[(index + 1)...].first { !merges($0) }
        let previous = siblings[..<index].last { !merges($0) }
        return !isXSL(next, ["param", "sort", "context-item", "on-completion"])
            && !isXSL(previous, ["catch"])
    }

    /// "The text node does not have an ancestor element that has an
    /// xml:space attribute with a value of preserve, unless there is a
    /// closer ancestor element having an xml:space attribute with a value
    /// of default" — negated: the closest xml:space says preserve.
    static func xmlSpacePreserved(at element: any XDMNode) -> Bool {
        var node: (any XDMNode)? = element
        while let current = node, current.nodeKind == .element {
            if let space = current.attributes.first(where: {
                $0.nodeName?.localName == "space"
                    && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace"
            }) {
                return trimmed(space.stringValue) == "preserve"
            }
            node = current.parent
        }
        return false
    }

    /// §4.3: "Any whitespace text node whose parent is one of the following
    /// elements is removed from the tree, regardless of any xml:space
    /// attributes".
    static let whitespaceStrippedParents: Set<String> = [
        "accumulator", "analyze-string", "apply-imports", "apply-templates",
        "attribute-set", "call-template", "character-map", "choose", "evaluate",
        "fork", "merge", "merge-source", "mode", "next-iteration", "next-match",
        "override", "package", "stylesheet", "transform", "use-package",
    ]

    static func compileBody(_ element: any XDMNode) throws -> [Instruction] {
        var body: [Instruction] = []
        for child in try children(of: element) {
            switch child.nodeKind {
            case .text:
                // §4.2. Whitespace-only text between instructions is
                // indentation; text with anything else in it is data
                // and is kept whole, indentation included. §4.3 keeps
                // whitespace under xml:space="preserve".
                let text = child.stringValue
                if text.allSatisfy(\.isWhitespace), !(try keepsWhitespace(child)) { continue }
                body.append(try textNode(text, on: element))
            case .element:
                if child.nodeName?.namespaceURI == xslNamespace {
                    // xsl:sort and xsl:param are read by their PARENT —
                    // they are not instructions that execute in place,
                    // and running them as body would both duplicate
                    // their effect and put it in the wrong order.
                    let local = child.nodeName?.localName
                    if local == "sort" || local == "param" { continue }
                    // xsl:context-item is read by its xsl:template
                    // (`ContextItemDeclaration.read`); anywhere else it is
                    // XTSE0010.
                    if local == "context-item" {
                        try ContextItemDeclaration.requirePlaced(child)
                        continue
                    }
                    // xsl:fallback inside an instruction this compiler
                    // implements is ignored (§3.10: fallback runs only for
                    // an instruction that is not understood) — but its
                    // content is still part of the stylesheet module, so
                    // its use-when conditions are evaluated and their
                    // errors raised (use-when-0428..0430).
                    if local == "fallback" { try visitIgnoredContent(child); continue }
                    // Read by their PARENT, like sort and param:
                    // xsl:analyze-string's two branches, and the
                    // with-param arguments of a call.
                    if local == "matching-substring" || local == "non-matching-substring"
                        || local == "with-param" || local == "on-completion"
                        || local == "catch" { continue }
                    body.append(try compileInstruction(child))
                } else {
                    body.append(contentsOf: try compileForeignElement(child))
                }
            case .comment, .processingInstruction:
                // Comments and PIs in a stylesheet are not copied to
                // the result (§4.2). Silently, and correctly.
                continue
            default:
                continue
            }
        }
        return try ConditionalContent.wrap(body)
    }

    /// Is ELEMENT, in a sequence constructor, an EXTENSION INSTRUCTION —
    /// "an element within a sequence constructor that is in a namespace
    /// (not the XSLT namespace) designated as an extension namespace"
    /// (§24.2), by an `[xsl:]extension-element-prefixes` on it or an
    /// ancestor, each prefix read against the bearer's namespaces
    /// (`#default` the default namespace)? Until 2026-10-19 none was:
    /// every one compiled as a literal result element (xslt-compat-013).
    /// An undeclared prefix (XTSE1430) designates nothing; not raised.
    static func isExtensionInstruction(_ element: any XDMNode) throws -> Bool {
        guard let uri = element.nodeName?.namespaceURI, !uri.isEmpty else { return false }
        var scope: (any XDMNode)? = element
        while let here = scope, here.nodeKind == .element {
            if let declared = try standardAttribute(here, "extension-element-prefixes") {
                let bindings = inScopeNamespaces(here)
                for prefix in declared.split(whereSeparator: \.isWhitespace)
                where bindings[prefix == "#default" ? "" : String(prefix)] == uri {
                    return true
                }
            }
            scope = here.parent
        }
        return false
    }

    /// A sequence constructor's element outside the XSLT namespace: an
    /// extension instruction's fallback, else a literal result element.
    /// The one door for both body compilers (compileBody, xsl:try's).
    static func compileForeignElement(_ element: any XDMNode) throws -> [Instruction] {
        try isExtensionInstruction(element) ? try fallback(for: element)
                                            : [try compileLiteralElement(element)]
    }

    /// An extension instruction, as this processor — which implements
    /// none — must evaluate it (§24.2.3, `element-fallback`): "if the
    /// instruction element has one or more xsl:fallback children, then
    /// the content of each of the xsl:fallback children must be
    /// evaluated; it is a dynamic error if it has no xsl:fallback
    /// children" (XTDE1450 — when it is EVALUATED, so a branch never
    /// taken compiles). Each fallback body keeps its own scope.
    static func fallback(for element: any XDMNode) throws -> [Instruction] {
        let fallbacks = try children(of: element).filter {
            $0.nodeKind == .element && $0.nodeName?.namespaceURI == xslNamespace
                && $0.nodeName?.localName == "fallback"
        }
        guard fallbacks.isEmpty else {
            return try fallbacks.map { .sequenceBody(body: try compileBody($0)) }
        }
        let name = (element.nodeName.map { "Q{\($0.namespaceURI)}\($0.localName)" } ?? "?")
            .replacingOccurrences(of: "'", with: "''")
        return [.sequence(select: try parse(
            "Q{http://www.w3.org/2005/xpath-functions}error("
            + "QName('http://www.w3.org/2005/xqt-errors', 'err:XTDE1450'), "
            + "'the extension instruction \(name) is not available and has no xsl:fallback')",
            on: element))]
    }

    /// A stylesheet text node TEXT whose parent is ELEMENT, compiled: a
    /// text value template when `expandsText(element)`, else literal text.
    /// The one place both arms (a sequence constructor's text, xsl:text's)
    /// decide, and the parse is the AVT's own (`avt(_:on:)`: the same
    /// static context, collation stamping and brace rules).
    static func textNode(_ text: String, on element: any XDMNode) throws -> Instruction {
        try expandsText(element) ? .textValueTemplate(try avt(text, on: element)) : .text(text)
    }

    /// §5.6.2: a text node is a text value template if "(b) there is an
    /// ancestor element with an [xsl:]expand-text attribute, and (c) on the
    /// innermost ancestor element that has such an attribute, the value of
    /// the attribute is yes. The attribute is boolean" (else XTSE0020).
    /// THE expand-text reading — inherited through `standardAttribute`, so
    /// the [xsl:] spelling and a `_expand-text` shadow follow the one rule.
    static func expandsText(_ element: any XDMNode) throws -> Bool {
        var node: (any XDMNode)? = element
        while let current = node, current.nodeKind == .element {
            if let declared = try standardAttribute(current, "expand-text") {
                return try booleanAttribute(declared, "expand-text", on: current)
            }
            node = current.parent
        }
        return false
    }

    /// The attributes in the XSLT namespace a literal result element may
    /// carry: the spec's schema (Appendix, `literal-result-element.atts`
    /// with `xsl:version`), the one list XTSE0805 is judged against.
    static let literalResultElementAttributes: Set<String> = [
        "default-collation", "default-mode", "default-validation",
        "exclude-result-prefixes", "expand-text", "extension-element-prefixes",
        "inherit-namespaces", "on-empty", "use-attribute-sets", "use-when",
        "xpath-default-namespace", "type", "validation", "version",
    ]

    static func compileLiteralElement(_ element: any XDMNode) throws -> Instruction {
        guard let name = element.nodeName else {
            throw XSLTError.notAStylesheet("literal result element without a name")
        }
        var attributes: [(name: QName, value: AttributeValueTemplate)] = []
        for attribute in element.attributes {
            guard let attributeName = attribute.nodeName else { continue }
            // xsl:-namespaced attributes on a literal result element are
            // compile-time directives, never output (§11.1) — and only
            // the ones the spec defines: XTSE0805, "It is a static error
            // if an attribute on a literal result element is in the XSLT
            // namespace, unless it is one of the attributes explicitly
            // defined in this specification." (`xsl:_default-collation`
            // is one such: a shadow is not a shadow here, shadow-008.)
            // Under forwards-compatible behaviour the undefined one is
            // ignored instead (§3.10: "If the element has an attribute
            // that XSLT 3.0 does not allow the element to have, then the
            // attribute must be ignored", forwards-103).
            if attributeName.namespaceURI == xslNamespace {
                guard try literalResultElementAttributes.contains(attributeName.localName)
                        || forwardsCompatible(element) else {
                    throw XSLTError.staticError(ErrorCode("XTSE0805"),
                        "the literal result element \(name.localName) has the attribute "
                        + "xsl:\(attributeName.localName), which XSLT does not define")
                }
                continue
            }
            attributes.append((name: attributeName,
                               value: try avt(attribute.stringValue, on: element)))
        }
        var body = try compileBody(element)
        // `xsl:use-attribute-sets` on a literal result element is a
        // directive, not an attribute to copy — and it applies BEFORE
        // the element's own body, so an explicit attribute overrides
        // the set rather than the other way round.
        if let used = attribute(element, "use-attribute-sets", namespace: xslNamespace) {
            body.insert(.useAttributeSets(used.split(separator: " ").map(String.init)),
                        at: 0)
        }
        // §11.1: a literal result element's NAMESPACE NODES are copied
        // to the result — which is how a stylesheet producing XHTML
        // gets `xmlns="http://www.w3.org/1999/xhtml"` on its output
        // without writing it as an attribute. The XSLT namespace is
        // never copied, and `exclude-result-prefixes` names others to
        // leave behind.
        // INHERITED, like xpath-default-namespace: nearly every
        // stylesheet writes `exclude-result-prefixes="xs"` once on
        // xsl:stylesheet and expects it to hold everywhere. Reading it
        // only on the element itself declared `xmlns:xs` on every
        // output element — the trees stayed right and the
        // serialisations all changed, which is what the survey's
        // "equivalent" column was suddenly full of.
        var excluded: Set<String> = []
        var scope: (any XDMNode)? = element
        while let here = scope {
            guard here.nodeKind == .element else { break }
            let declared = try standardAttribute(here, "exclude-result-prefixes")
            for prefix in (declared ?? "").split(separator: " ") {
                excluded.insert(String(prefix))
            }
            scope = here.parent
        }
        var namespaces: [(prefix: String, uri: String)] = []
        if let tree = element as? TreeNode {
            for (prefix, uri) in tree.inScopeNamespaces.sorted(by: { $0.key < $1.key })
            where uri != xslNamespace
                && !excluded.contains(prefix)
                && !(excluded.contains("#default") && prefix.isEmpty)
                && !(excluded.contains("#all"))
                && prefix != "xml" {
                namespaces.append((prefix, uri))
            }
        }
        let inherit = try attribute(element, "inherit-namespaces", namespace: xslNamespace)
            .map { try booleanAttribute($0, "inherit-namespaces", on: element) } ?? true
        let literal = Instruction.literalElement(name: name, attributes: attributes,
                                                 namespaces: namespaces, inheritNamespaces: inherit,
                                                 body: body)
        // its element's base URI: the static base of where it stands, its
        // own xml:base (an attribute it copies) resolved on top
        let base = element.parent.map(staticBaseURI(of:)) ?? CompileContext.moduleBaseURI
        return base.isEmpty ? literal : .constructed(base: base, literal)
    }

    /// disable-output-escaping="yes" on xsl:text or xsl:value-of (§26.2).
    static func escapingDisabled(_ element: any XDMNode) throws -> Bool {
        guard let value = try attribute(element, "disable-output-escaping") else { return false }
        return ["yes", "true", "1"].contains(trimmed(value))
    }

    /// The instruction as written, without its d-o-e wrapping.
    static func compileInstructionIgnoringEscaping(_ element: any XDMNode) throws -> Instruction {
        if element.nodeName?.localName == "text" {
            return try textNode(element.stringValue, on: element)
        }
        let firstOnly = try backwardsCompatible(element) && attribute(element, "separator") == nil
        return .valueOf(
            select: try attribute(element, "select").map {
                let ir = try parse($0, on: element)
                return firstOnly ? firstItem(ir) : ir
            },
            body: try compileBody(element),
            separator: try attribute(element, "separator").map { try avt($0, on: element) })
    }

    static func compileInstruction(_ element: any XDMNode) throws -> Instruction {
        let local = element.nodeName?.localName ?? ""
        // §3.10: under forwards-compatible behaviour an XSLT element this
        // version does not define is not an error until it is evaluated:
        // its xsl:fallback children run instead, and with none it is
        // XTDE1450 (forwards-201..205)
        if !XSLTElements.defined.keys.contains(local), try forwardsCompatible(element) {
            return .sequenceBody(body: try fallback(for: element))
        }
        // The declared table is the door (`XSLTElements`, which
        // fn:element-available reads): a name without an `.instruction`
        // row is refused here whatever the switch below has.
        guard XSLTElements.role(local) == .instruction else {
            throw XSLTError.unsupportedInstruction("xsl:\(local)")
        }
        switch local {
        case "value-of" where try escapingDisabled(element),
             "text" where try escapingDisabled(element):
            return .disableOutputEscaping(try compileInstructionIgnoringEscaping(element))
        case "value-of":
            // §11.4.2: XSLT 1.0 behaviour takes the first item only when
            // no separator is given (backwards-009)
            let firstOnly = try backwardsCompatible(element) && attribute(element, "separator") == nil
            return .valueOf(
                select: try attribute(element, "select").map {
                    let ir = try parse($0, on: element)
                    return firstOnly ? firstItem(ir) : ir
                },
                body: try compileBody(element),
                separator: try attribute(element, "separator").map {
                    try avt($0, on: element)
                })
        case "text":
            // Its content is literal: the whitespace stripping applied
            // at load is exactly what xsl:text exists to opt out of, so
            // this reads the raw string rather than the compiled body —
            // a text value template when expand-text is in force (§5.6.2:
            // "a child of an xsl:text instruction").
            return try textNode(element.stringValue, on: element)
        case "for-each":
            return .forEach(select: try requiredExpression(element, "select"),
                            sortKeys: try compileSortKeys(element),
                            body: try compileBody(element))
        case "perform-sort":
            let select = try attribute(element, "select").map { try parse($0, on: element) }
            let body = try compileBody(element)
            // §13.1.3: "If the select attribute is present, then the
            // sequence constructor must be empty" — xsl:fallback aside,
            // which compileBody already left out.
            if select != nil, !body.isEmpty {
                throw XSLTError.staticError(.XTSE1040,
                    "xsl:perform-sort with a select attribute has content besides xsl:sort")
            }
            return .performSort(select: select, sortKeys: try compileSortKeys(element), body: body)
        case "apply-templates":
            return .applyTemplates(
                select: try attribute(element, "select").map { try parse($0, on: element) },
                mode: try applyTemplatesMode(attribute(element, "mode"), on: element),
                sortKeys: try compileSortKeys(element),
                parameters: try compileWithParams(element))
        case "try":
            return try compileTry(element)
        case "if":
            return .ifThen(test: try requiredExpression(element, "test"),
                           body: try compileBody(element))
        case "assert":
            // §23.2: assertions are enabled (the CL engine's choice); a
            // use-when on the instruction is how a stylesheet disables one
            return .assert(test: try requiredExpression(element, "test"),
                           select: try attribute(element, "select").map { try parse($0, on: element) },
                           body: try compileBody(element),
                           errorCode: try attribute(element, "error-code").map { try avt($0, on: element) },
                           namespaces: staticNamespaces(element))
        case "choose":
            return try compileChoose(element)
        case "copy-of":
            return .copyOf(select: try requiredExpression(element, "select"),
                           copyNamespaces: try copyNamespaces(element))
        case "for-each-group":
            return .forEachGroup(select: try requiredExpression(element, "select"),
                                 grouping: try compileGrouping(element),
                                 sortKeys: try compileSortKeys(element),
                                 body: try compileBody(element))
        case "merge":
            var sources: [Instruction.Merge.Source] = []
            var action: [Instruction] = []
            for child in try children(of: element)
            where child.nodeKind == .element && child.nodeName?.namespaceURI == xslNamespace {
                switch child.nodeName?.localName {
                case "merge-source":
                    let yes = ["yes", "true", "1"]
                    sources.append(Instruction.Merge.Source(
                        name: try attribute(child, "name").map(trimmed),
                        forEachItem: try attribute(child, "for-each-item").map { try parse($0, on: child) },
                        forEachSource: try attribute(child, "for-each-source").map { try parse($0, on: child) },
                        select: try requiredExpression(child, "select"),
                        sortBeforeMerge: try yes.contains(trimmed(attribute(child, "sort-before-merge") ?? "no")),
                        keys: try compileSortKeys(child, named: "merge-key"),
                        staticBase: staticBaseURI(of: child)))
                case "merge-action":
                    action = try compileBody(child)
                default:
                    break   // xsl:fallback
                }
            }
            return .merge(Instruction.Merge(sources: sources, action: action))
        case "evaluate":
            return .evaluate(Instruction.Evaluate(
                xpath: try requiredExpression(element, "xpath"),
                contextItem: try attribute(element, "context-item").map { try parse($0, on: element) },
                namespaceContext: try attribute(element, "namespace-context")
                    .map { try parse($0, on: element) },
                baseURI: try attribute(element, "base-uri").map { try avt($0, on: element) },
                withParams: try attribute(element, "with-params").map { try parse($0, on: element) },
                parameters: try compileWithParams(element),
                declaredType: try attribute(element, "as").map { try sequenceType($0, on: element) },
                namespaces: staticNamespaces(element),
                defaultElementNamespace: try defaultElementNamespace(element),
                staticBase: staticBaseURI(of: element),
                defaultCollation: try effectiveDefaultCollation(on: element)))
        case "analyze-string":
            var matching: [Instruction] = []
            var nonMatching: [Instruction] = []
            for child in try children(of: element)
            where child.nodeKind == .element && child.nodeName?.namespaceURI == xslNamespace {
                switch child.nodeName?.localName {
                case "matching-substring": matching = try compileBody(child)
                case "non-matching-substring": nonMatching = try compileBody(child)
                case "fallback": continue
                default: continue
                }
            }
            return .analyzeString(select: try requiredExpression(element, "select"),
                                  pattern: try requiredAVT(element, "regex"),
                                  flags: try attribute(element, "flags")
                                      .map { try avt($0, on: element) },
                                  matching: matching, nonMatching: nonMatching)
        case "next-match":
            return .nextMatch(parameters: try compileWithParams(element))
        case "apply-imports":
            return .applyImports(parameters: try compileWithParams(element))
        case "processing-instruction":
            return .processingInstruction(name: try requiredAVT(element, "name"),
                                          select: try exclusiveSelect(element, .XTSE0880),
                                          body: try compileBody(element))
        case "number":
            return .number(
                value: try attribute(element, "value").map { try parse($0, on: element) },
                select: try attribute(element, "select").map { try parse($0, on: element) },
                level: try attribute(element, "level")
                    .flatMap(Instruction.NumberLevel.init(rawValue:)) ?? .single,
                count: try attribute(element, "count")
                    .map { try pattern($0, on: element) },
                from: try attribute(element, "from")
                    .map { try pattern($0, on: element) },
                format: try attribute(element, "format")
                    .map { try avt($0, on: element) },
                groupingSeparator: try attribute(element, "grouping-separator")
                    .map { try avt($0, on: element) },
                groupingSize: try attribute(element, "grouping-size")
                    .map { try avt($0, on: element) },
                numberOptions: Instruction.NumberOptions(
                    startAt: try attribute(element, "start-at").map { try avt($0, on: element) },
                    lang: try attribute(element, "lang").map { try avt($0, on: element) },
                    ordinal: try attribute(element, "ordinal").map { try avt($0, on: element) }))
        case "result-document":
            // §25.1: the serialization attributes, as xsl:output names
            // them (output-version is the result's `version`: the plain
            // one is the standard attribute).
            var serialization: [String: AttributeValueTemplate] = [:]
            for name in Self.resultDocumentSerialization where name != "use-character-maps" {
                if let raw = try attribute(element, name) {
                    serialization[name == "output-version" ? "version" : name] =
                        try avt(raw, on: element)
                }
            }
            return .resultDocument(ResultDocument(
                href: try attribute(element, "href").map { try avt($0, on: element) },
                format: try attribute(element, "format").map { try avt($0, on: element) },
                serialization: serialization,
                namespaces: Self.staticNamespaces(element),
                useCharacterMaps: try expandNames(try attribute(element, "use-character-maps"),
                                                  on: element),
                body: try compileBody(element)))
        case "source-document":
            // §18.1. `streamable` is validated and otherwise changes
            // nothing: a processor may evaluate a streamable instruction
            // as an ordinary one, and this one has no other way.
            if let raw = try attribute(element, "streamable"),
               !["yes", "no", "true", "false", "1", "0"].contains(trimmed(raw)) {
                throw XSLTError.staticError(ErrorCode("XTSE0020"),
                    "xsl:source-document/@streamable must be yes or no, not \"\(raw)\"")
            }
            // XTSE1505: `validation` and `type` together. Either one
            // alone is accepted and not acted on: this processor is not
            // schema-aware (system-property is-schema-aware = no).
            if try attribute(element, "validation") != nil, try attribute(element, "type") != nil {
                throw XSLTError.staticError(ErrorCode("XTSE1505"),
                    "xsl:source-document has both a validation and a type attribute")
            }
            return .sourceDocument(href: try requiredAVT(element, "href"),
                                   baseURI: CompileContext.moduleBaseURI,
                                   useAccumulators: try sourceDocumentAccumulators(element),
                                   body: try compileBody(element))
        case "iterate":
            var onCompletion: [Instruction] = []
            for child in try children(of: element)
            where child.nodeKind == .element
                && child.nodeName?.namespaceURI == xslNamespace
                && child.nodeName?.localName == "on-completion" {
                onCompletion = try compileBody(child)
            }
            return .iterate(select: try requiredExpression(element, "select"),
                            parameters: try compileParameters(element),
                            body: try compileBody(element),
                            onCompletion: onCompletion)
        case "next-iteration":
            return .nextIteration(parameters: try compileWithParams(element))
        case "break":
            return .breakIteration(body: try compileBody(element))
        case "namespace":
            return .namespaceNode(
                name: try requiredAVT(element, "name"),
                select: try attribute(element, "select").map { try parse($0, on: element) },
                body: try compileBody(element))
        case "copy":
            return .copy(select: try attribute(element, "select").map { try parse($0, on: element) },
                         body: try withAttributeSets(element, try compileBody(element)),
                         copyNamespaces: try copyNamespaces(element),
                         inheritNamespaces: try inheritNamespaces(element))
        case "sequence":
            // @select is optional in 3.0: without it the CONTENT is the
            // sequence constructor. 21 corpus cases were refused for a
            // missing attribute that the spec does not require.
            if let select = try attribute(element, "select").map({ try parse($0, on: element) }) {
                return .sequence(select: select)
            }
            return .sequenceBody(body: try compileBody(element))
        case "on-empty", "on-non-empty":
            // §8.4.2, §8.4.3: "the same content model as xsl:sequence ...
            // the select attribute and the contained sequence constructor
            // are mutually exclusive [see ERR XTSE3185]". Whether it runs
            // is its parent's (`ConditionalContent.wrap`).
            let content = try compileBody(element)
            var body = content
            if let select = try attribute(element, "select").map({ try parse($0, on: element) }) {
                guard content.isEmpty else {
                    throw XSLTError.staticError(.XTSE3185,
                        "xsl:\(local) has both a select attribute and a sequence constructor")
                }
                body = [.sequence(select: select)]
            }
            return local == "on-empty" ? .onEmpty(body: body) : .onNonEmpty(body: body)
        case "where-populated":
            return .wherePopulated(body: try compileBody(element))
        case "map":
            return .map(body: try compileBody(element))
        case "map-entry":
            let select = try attribute(element, "select").map { try parse($0, on: element) }
            let body = try compileBody(element)
            // §21.3: "[ERR XTSE3280] It is a static error if the select
            // attribute of the xsl:map-entry element is present unless the
            // element has no children other than xsl:fallback elements."
            if select != nil, !body.isEmpty {
                throw XSLTError.staticError(.XTSE3280,
                    "xsl:map-entry has both a select attribute and content")
            }
            return .mapEntry(key: try requiredExpression(element, "key"),
                             select: select, body: body)
        case "fork":
            // XSLT 3.0 §16.1: "the result can be determined by treating the
            // content as a sequence constructor and evaluating it as such"
            // — which is all a non-streaming evaluator does. The content
            // model is checked: "(xsl:fallback*, ((xsl:sequence,
            // xsl:fallback*)* | (xsl:for-each-group, xsl:fallback*)))".
            let instructions = try children(of: element).filter { child in
                child.nodeKind == .element
                    && !(child.nodeName?.namespaceURI == xslNamespace
                         && child.nodeName?.localName == "fallback")
            }
            let names = instructions.map { child -> String in
                child.nodeName?.namespaceURI == xslNamespace ? child.nodeName?.localName ?? "" : ""
            }
            let text = try children(of: element).contains {
                $0.nodeKind == .text && !$0.stringValue.allSatisfy(\.isWhitespace)
            }
            guard !text, names.allSatisfy({ $0 == "sequence" })
                    || names == ["for-each-group"] else {
                throw XSLTError.staticError(.XTSE0010,
                    "xsl:fork may contain only xsl:sequence instructions, or one "
                    + "xsl:for-each-group, besides xsl:fallback")
            }
            return .sequenceBody(body: try compileBody(element))
        case "document":
            // §11.5; both `validation` and `type` is XTSE1505.
            if try attribute(element, "validation") != nil, try attribute(element, "type") != nil {
                throw XSLTError.staticError(ErrorCode("XTSE1505"),
                    "xsl:document has both a validation and a type attribute")
            }
            try refuseSchemaValidation(element)
            return .document(body: try compileBody(element))
        case "message":
            // @terminate is an AVT (§23.1), read when the message is:
            // yes, true or 1; no, false or 0; else XTDE0030
            let terminate = try attribute(element, "terminate") ?? "no"
            if !terminate.contains("{") {
                switch StylesheetCompiler.trimmed(terminate) {
                case "yes", "true", "1", "no", "false", "0": break
                default:
                    throw XSLTError.staticError(ErrorCode("XTSE0020"),
                        "xsl:message terminate=\"\(terminate)\" is not yes or no")
                }
            }
            return .message(body: try compileBody(element), terminate: try avt(terminate, on: element))
        case "comment":
            return .comment(select: try exclusiveSelect(element, .XTSE0940),
                            body: try compileBody(element))
        case "element":
            return .computedElement(
                name: try requiredAVT(element, "name"),
                namespace: try attribute(element, "namespace").map { try avt($0, on: element) },
                inScope: inScopeNamespaces(element),
                inheritNamespaces: try inheritNamespaces(element),
                body: try withAttributeSets(element, try compileBody(element)))
        case "attribute":
            return .computedAttribute(
                name: try requiredAVT(element, "name"),
                namespace: try attribute(element, "namespace").map { try avt($0, on: element) },
                inScope: inScopeNamespaces(element),
                select: try attribute(element, "select").map { try parse($0, on: element) },
                body: try compileBody(element),
                separator: try attribute(element, "separator").map {
                    try avt($0, on: element)
                })
        case "variable":
            guard let name = try attribute(element, "name") else {
                throw XSLTError.missingAttribute(element: "xsl:variable", attribute: "name")
            }
            let select = try attribute(element, "select").map { try parse($0, on: element) }
            let type = try attribute(element, "as").map { try sequenceType($0, on: element) }
            try DeclaredType.refuseConstant(select, type, name: name)
            return .variable(name: name, select: select,
                             body: try compileBody(element),
                             yieldsSequence: try attribute(element, "as") != nil,
                             type: type)
        case "call-template":
            guard let name = try attribute(element, "name") else {
                throw XSLTError.missingAttribute(element: "xsl:call-template",
                                                 attribute: "name")
            }
            return .callTemplate(name: name, parameters: try compileWithParams(element))
        default:
            // Refused, not ignored. An unimplemented instruction that
            // compiled to nothing would produce a partial result that
            // looks like a correct one — and the whole point of the
            // differential is that a wrong answer is worse than a
            // refusal, because only one of them is visible.
            throw XSLTError.unsupportedInstruction("xsl:\(local)")
        }
    }

    /// Which of the four grouping attributes is present — exactly one
    /// must be (§14, XTSE1080).
    static func compileGrouping(_ element: any XDMNode) throws -> Instruction.Grouping {
        var found: [Instruction.Grouping] = []
        // §14.3: the keys are compared under the `collation` attribute
        // if given, else the default collation in scope (§3.7.1 names
        // xsl:for-each-group as one of the constructs it governs).
        let collation = try attribute(element, "collation").map { try avt($0, on: element) }
        let defaultCollation = try effectiveDefaultCollation(on: element)
        if let source = try attribute(element, "group-by") {
            found.append(.by(try parse(source, on: element), collation: collation,
                             defaultCollation: defaultCollation))
        }
        if let source = try attribute(element, "group-adjacent") {
            found.append(.adjacent(try parse(source, on: element), collation: collation,
                                   defaultCollation: defaultCollation))
        }
        if let source = try attribute(element, "group-starting-with") {
            found.append(.startingWith(try pattern(source, on: element)))
        }
        if let source = try attribute(element, "group-ending-with") {
            found.append(.endingWith(try pattern(source, on: element)))
        }
        guard let only = found.first else {
            throw XSLTError.missingAttribute(element: "xsl:for-each-group",
                                             attribute: "group-by|group-adjacent|"
                                                 + "group-starting-with|group-ending-with")
        }
        guard found.count == 1 else {
            throw XSLTError.unsupportedInstruction(
                "xsl:for-each-group with more than one grouping attribute (XTSE1080)")
        }
        return only
    }

    /// Prefix BODY with the element's `use-attribute-sets`, if any.
    static func withAttributeSets(_ element: any XDMNode,
                                  _ body: [Instruction]) throws -> [Instruction] {
        guard let used = try attribute(element, "use-attribute-sets") else { return body }
        return [.useAttributeSets(used.split(separator: " ").map(String.init))] + body
    }

    static func compileChoose(_ element: any XDMNode) throws -> Instruction {
        var whens: [(test: XPathIR, body: [Instruction])] = []
        var otherwise: [Instruction] = []
        for child in try children(of: element)
        where child.nodeKind == .element && child.nodeName?.namespaceURI == xslNamespace {
            switch child.nodeName?.localName {
            case "when":
                whens.append((test: try requiredExpression(child, "test"),
                              body: try compileBody(child)))
            case "otherwise":
                otherwise = try compileBody(child)
            default:
                throw XSLTError.unsupportedInstruction(
                    "xsl:\(child.nodeName?.localName ?? "?") inside xsl:choose")
            }
        }
        return .choose(whens: whens, otherwise: otherwise)
    }

    /// NAMED is the key element: xsl:sort, or xsl:merge-key, whose
    /// attributes and content are xsl:sort's (§15.3).
    static func compileSortKeys(_ element: any XDMNode, named: String = "sort") throws -> [SortKey] {
        var keys: [SortKey] = []
        for child in try children(of: element)
        where child.nodeKind == .element
            && child.nodeName?.namespaceURI == xslNamespace
            && child.nodeName?.localName == named {
            // A sort with no select sorts by the item's own string
            // value — `select="."`, spelled out rather than defaulted
            // to nothing — unless it has content, which computes the key
            // (§13.1.2); both is XTSE1015.
            let body = try compileBody(child)
            let written = try attribute(child, "select")
            if written != nil, !body.isEmpty {
                throw XSLTError.staticError(ErrorCode("XTSE1015"),
                    "xsl:sort has both a select attribute and a sequence constructor")
            }
            let select = try written.map { try parse($0, on: child) } ?? XPathIR.contextItem
            var key = SortKey(select: select,
                              descending: try attribute(child, "order") == "descending",
                              numeric: try attribute(child, "data-type") == "number")
            key.body = written == nil ? body : []
            key.order = try attribute(child, "order").map { try avt($0, on: child) }
            key.dataType = try attribute(child, "data-type").map { try avt($0, on: child) }
            key.collation = try attribute(child, "collation").map { try avt($0, on: child) }
            key.caseOrder = try attribute(child, "case-order").map { try avt($0, on: child) }
            key.lang = try attribute(child, "lang").map { try avt($0, on: child) }
            key.staticBase = staticBaseURI(of: child)
            key.firstItemOnly = try backwardsCompatible(child)
            keys.append(key)
        }
        return keys
    }

    static func compileWithParams(
        _ element: any XDMNode
    ) throws -> [Parameter] {
        var parameters: [Parameter] = []
        for child in try children(of: element)
        where child.nodeKind == .element
            && child.nodeName?.namespaceURI == xslNamespace
            && child.nodeName?.localName == "with-param" {
            guard let name = try attribute(child, "name") else {
                throw XSLTError.missingAttribute(element: "xsl:with-param",
                                                 attribute: "name")
            }
            let select = try attribute(child, "select").map { try parse($0, on: child) }
            let type = try attribute(child, "as").map { try sequenceType($0, on: child) }
            try DeclaredType.refuseConstant(select, type, name: name)
            parameters.append(Parameter(
                name: name,
                select: select,
                body: try compileBody(child),
                isTunnel: try attribute(child, "tunnel") == "yes",
                isRequired: try attribute(child, "required") == "yes",
                yieldsSequence: try attribute(child, "as") != nil,
                declaredType: type))
        }
        return parameters
    }

    // MARK: - The static context

    /// The namespaces in scope at ELEMENT, for parsing the XPath
    /// expressions written on it.
    ///
    /// This is the Swift side of the same fact the CL engine stamps
    /// into its IR as `:in-scope-namespaces`: which namespaces a name
    /// test resolves against is a property of WHERE THE EXPRESSION WAS
    /// WRITTEN. Swift can do it at the parse, because its parser is
    /// handed the context; CL resolves at the step because its parser
    /// is not.
    static func staticNamespaces(_ element: any XDMNode) -> [String: String] {
        var bindings = XPathParser.predeclaredNamespaces
        // The element's own scope wins over the predeclared set — a
        // stylesheet may bind `fn` or `xs` to something of its own, and
        // the spec lets it. Its BINDINGS, from the namespace axis's
        // owner: an undeclaration (`xmlns:e=""`) leaves `e` unbound
        // (XTSE0280), not bound to no namespace (XTSE0740).
        for (prefix, uri) in inScopeNamespaces(element) { bindings[prefix] = uri }
        return bindings
    }

    /// The namespace nodes of ELEMENT as prefix → URI — what a computed
    /// name's prefix resolves against (`ComputedName`), and, with the
    /// predeclared set beneath it, an expression's.
    static func inScopeNamespaces(_ element: any XDMNode) -> [String: String] {
        NamespaceAxis.bindings(of: element)
    }

    /// `[xsl:]xpath-default-namespace`, from this element or the nearest
    /// ancestor that declares it (§5.2 — it is INHERITED, which is how
    /// one declaration on xsl:stylesheet covers the whole module). Read
    /// as a standard attribute: through the attribute door on an XSLT
    /// element, so `_xpath-default-namespace` computes it (shadow-006),
    /// and only as `xsl:xpath-default-namespace` on a literal result
    /// element, whose no-namespace attribute of that name is output.
    static func defaultElementNamespace(_ element: any XDMNode) throws -> String {
        var node: (any XDMNode)? = element
        while let current = node {
            if let declared = try standardAttribute(current, "xpath-default-namespace") {
                return declared
            }
            node = current.parent
        }
        return ""
    }

    /// The space every expression in this stylesheet is parsed
    /// against, and the flag that says the module tree has already
    /// been walked.
    ///
    /// A `@TaskLocal` rather than a parameter threaded through forty
    /// call sites, and rather than a `static var` — which strict
    /// concurrency refuses, correctly, since two compiles can run at
    /// once. The compiler is static functions with no context object
    /// (that is what it is), so ambient is the shape that fits; the
    /// task-local is bound for exactly the duration of one compile.
    enum CompileContext {
        @TaskLocal static var functions: FunctionSpace = .builtins
        /// Whether xsl:import-schema is XTSE1650. This processor is not
        /// schema-aware and by default reads past the declaration, as it
        /// reads past @type and @validation; a caller that asks for a
        /// processor that is not schema-aware (fn:transform's
        /// requested-properties, QT3 fn-transform-71) gets the static
        /// error XSLT 3.0 §3.14 owes. Lenient by default because the W3C
        /// XSLT 3.0 survey loses 96 cases otherwise (plan-0042 S3).
        @TaskLocal static var rejectsSchemaImport: Bool = false
        /// True while compiling a sub-module: its declarations are
        /// already in the space and its tree is already walked, so it
        /// must not run the pre-pass again.
        @TaskLocal static var moduleTreeWalked: Bool = false
        /// How many xsl:import/include levels down this compile is —
        /// 0 for the principal module, which is where errors that an
        /// importing module might yet resolve are finally raised.
        @TaskLocal static var moduleDepth: Int = 0
        /// The static base URI of the module being compiled: what an
        /// xsl:source-document href resolves against. Bound by
        /// `compile(document:)` for each module, so an included
        /// module's instructions resolve against ITS file.
        @TaskLocal static var moduleBaseURI: String = ""
        /// The PRINCIPAL module's base URI — the one a run's environment
        /// carries — so an expression written under another base (an
        /// included module's, an xml:base) is stamped with its own
        /// (`stamped`, plan-0028 S3).
        @TaskLocal static var principalBaseURI: String = ""
        /// The accumulator names xsl:source-document's
        /// `use-accumulators` gives, across the whole module tree, for
        /// the XTSE3300 check. That check can run only once every module
        /// is read, since the instruction may name an accumulator declared
        /// below it or in an imported module.
        @TaskLocal static var sourceDocumentAccumulators: NameLedger? = nil
        /// The static variables and parameters declared so far in this
        /// walk of the module tree (see `StaticScope`). Nil outside a
        /// compile; bound by the principal module's compile.
        @TaskLocal static var staticScope: StaticScope? = nil
        /// Every global variable and parameter name in the module tree,
        /// from the pre-pass — nil when it could not be gathered whole,
        /// and outside a compile. What `StaticVariables` checks against.
        @TaskLocal static var globalVariables: Set<String>? = nil

        /// A reference so every module's compile appends to one list.
        /// Locked because a TaskLocal's value must be Sendable; one
        /// compile is one task, so the lock is never contended.
        final class NameLedger: @unchecked Sendable {
            private let lock = NSLock()
            private var recorded: [String] = []
            var names: [String] { lock.lock(); defer { lock.unlock() }; return recorded }
            func record(_ more: [String]) {
                lock.lock(); defer { lock.unlock() }
                recorded.append(contentsOf: more)
            }
        }
    }

    /// THE door for a pattern written on ELEMENT — template match, key
    /// match, accumulator rules, xsl:number count/from, group-starting-with
    /// and group-ending-with. It parses in the same static context as
    /// `parse(_:on:)`: the namespaces and default element namespace in
    /// scope there and the stylesheet's own function space. Two doors that
    /// each assembled that context was how a pattern came to see only the
    /// built-ins (XPST0017 on `match="p[f:level(.) = 1]"`); one door, which
    /// `StaticContextDoorTests` pins as the only caller of `Pattern.compile`
    /// in the compiler, is how it stays seen.
    static func pattern(_ source: String, on element: any XDMNode) throws -> Pattern {
        let pattern = try Pattern.compile(source, namespaces: staticNamespaces(element),
                                          defaultElementNamespace: defaultElementNamespace(element),
                                          functions: CompileContext.functions)
        try StaticVariables.check(pattern.variables, on: element)
        return pattern
    }

    /// THE door for a sequence type written on ELEMENT (an `as`
    /// attribute): the same static context as `parse(_:on:)`. A name in it
    /// that is no type in scope is XPST0051 HERE, when the stylesheet
    /// compiles (plan-0135: XPath 3.1 §2.5.4's static error; until then the
    /// type was carried and refused only when a value met it, XTTE0570 and
    /// the like, or never, for a declaration not reached).
    static func sequenceType(_ source: String, on element: any XDMNode) throws -> SequenceType {
        let type = try XPathParser.parseSequenceType(source, namespaces: staticNamespaces(element),
                                                     defaultElementNamespace: defaultElementNamespace(element),
                                                     functions: CompileContext.functions)
        try type.requireKnownType()
        return type
    }

    static func parse(_ source: String, on element: any XDMNode) throws -> XPathIR {
        let ir = try XPathParser.parse(source, namespaces: staticNamespaces(element),
                                       defaultElementNamespace: defaultElementNamespace(element),
                                       functions: CompileContext.functions)
        try StaticVariables.check(ir.freeVariables, on: element)
        return try stamped(ir, on: element)
    }

    /// Wrap IR in the default collation in scope at ELEMENT, when one
    /// is declared (§3.7.1): the stamp is what carries a lexical
    /// property to evaluation, since the environment a template runs in
    /// knows nothing of where its expressions were written.
    ///
    /// And in the STATIC BASE URI written there, when it is not the
    /// principal module's (XSLT 3.0 §5.1): an included or imported
    /// module's own, or one an xml:base changes. A run's environment
    /// carries the principal's alone, so static-base-uri(), resolve-uri
    /// and doc() with a relative URI answered for the wrong module
    /// (base-uri-002: xml:base="http://www.baseuri.exmpl/tests/" on the
    /// stylesheet; QT3 fn-transform-22: an included module's own base).
    static func stamped(_ ir: XPathIR, on element: any XDMNode) throws -> XPathIR {
        var ir = ir
        if let uri = try effectiveDefaultCollation(on: element) {
            ir = .withDefaultCollation(uri: uri, ir)
        }
        let base = staticBaseURI(of: element)
        if base != CompileContext.principalBaseURI {
            ir = .withStaticBase(uri: base, ir)
        }
        // XSLT 3.0 §3.9: an element whose effective version is below 2.0
        // has its expressions evaluated with XPath 1.0 compatibility mode
        // true (plan-0028 S3)
        if try backwardsCompatible(element) {
            ir = .withXPath10Compatibility(ir)
        }
        return ir
    }

    /// The first item of IR — `(IR)[1]` — where XSLT 1.0 behaviour takes
    /// it (§3.9; 1.0's string conversion of a node-set): xsl:value-of and
    /// the expressions of an attribute value template.
    static func firstItem(_ ir: XPathIR) -> XPathIR { .filter(ir, [.integer(1)]) }

    /// The `[xsl:]default-collation` in scope at ELEMENT as a collation
    /// URI, or nil when no element from ELEMENT up to the root carries
    /// the attribute. XSLT 3.0 §3.7.1: `default-collation` on an XSLT
    /// element, `xsl:default-collation` on a literal result element;
    /// nearest wins; the value is a whitespace-separated list and "the
    /// first one that it recognizes" is the default; a list naming
    /// nothing this engine recognises is XTSE0125, statically. (CL
    /// `element-in-scope-default-collation`.) Relative URIs are not
    /// resolved against the base URI here — none in the corpus is.
    static func effectiveDefaultCollation(on element: any XDMNode) throws -> String? {
        var current: (any XDMNode)? = element
        while let node = current, node.nodeKind == .element {
            if let declared = try standardAttribute(node, "default-collation") {
                let uris = declared.split(whereSeparator: \.isWhitespace).map(String.init)
                if let recognised = uris.first(where: { (try? Collation.resolveWithStatus($0)) != nil }) {
                    return recognised
                }
                throw XSLTError.staticError(ErrorCode("XTSE0125"),
                    "default-collation \"\(declared)\" names no collation this processor recognizes")
            }
            current = node.parent
        }
        return nil
    }

    // MARK: - Children

    /// Walk content the compiler keeps but does not compile (an ignored
    /// xsl:fallback): every element in it reached through the door, so
    /// its use-when conditions and attribute checks still apply.
    static func visitIgnoredContent(_ element: any XDMNode) throws {
        try forEachChild(of: element) { try visitIgnoredContent($0) }
    }

    /// THE DOOR to a stylesheet element's children (`forEachChild`): every walk the
    /// compiler and the function pre-pass make over a stylesheet tree
    /// reads children here, and nowhere else, so CONDITIONAL ELEMENT
    /// INCLUSION (XSLT 3.0 §3.13.1) is decided once: a child that
    /// `StaticScope.includes` excludes is "effectively excluded from the
    /// stylesheet module ... the stylesheet module has the same effect as
    /// if the node were not there", subtree and all.
    ///
    /// The module's outermost element is the one exception the spec
    /// writes out: "If the xsl:package, xsl:stylesheet or xsl:transform
    /// element itself is effectively excluded, the effect is to exclude
    /// all the children ... but not the xsl:stylesheet or xsl:transform
    /// element or its attributes."
    ///
    /// LAZY, in document order: a child's condition is evaluated when the
    /// walk reaches it, after BODY has seen every child before it. That is
    /// what lets a top-level use-when read a static variable declared above
    /// it ("prior to the element ... in stylesheet tree order", §9.7): the
    /// declaration is bound by the walk's own body, so deciding the
    /// siblings up front would read the scope before it was filled.
    ///
    /// Before any of that, a top-level element §3.10 IGNORES is not there
    /// either (`ignoredForwardsCompatibly`): not even its use-when is read
    /// (forwards-008).
    static func forEachChild(of element: any XDMNode,
                             _ body: (any XDMNode) throws -> Void) throws {
        let scope = StaticScope.current
        if element.parent?.nodeKind == .document, !(try scope.includes(element)) { return }
        for child in element.children {
            if try ignoredForwardsCompatibly(child) { continue }
            guard try scope.includes(child) else { continue }
            try refuseUndefinedAttributes(child)
            try body(child)
        }
    }

    /// §3.10, the top-level rule: "If the element is in the XSLT namespace
    /// and appears as a child of the xsl:stylesheet element, and XSLT 3.0
    /// does not allow the element to appear as a child of the
    /// xsl:stylesheet element, then the element and its content must be
    /// ignored" — when the element is processed with forwards compatible
    /// behaviour. What XSLT 3.0 allows there is the schema's declaration
    /// group (`xsltDeclarations`, generated); the one door the children
    /// walk asks.
    static func ignoredForwardsCompatibly(_ child: any XDMNode) throws -> Bool {
        guard child.nodeKind == .element, child.nodeName?.namespaceURI == xslNamespace,
              let parent = child.parent, parent.parent?.nodeKind == .document,
              parent.nodeName?.namespaceURI == xslNamespace,
              ["stylesheet", "transform"].contains(parent.nodeName?.localName ?? ""),
              !xsltDeclarations.contains(child.nodeName?.localName ?? "") else { return false }
        return try forwardsCompatible(child)
    }

    /// XTSE0090, for the one spelling every XSLT element shares: "It is a
    /// static error for an element from the XSLT namespace to have an
    /// attribute whose namespace is either null ... or the XSLT
    /// namespace, other than attributes defined for the element in this
    /// document." No attribute in the XSLT namespace is defined on an
    /// XSLT element (`xsl:use-when` there is an error, not a condition:
    /// use-when-0412..0415). Checked on each element the walk keeps, so
    /// an excluded one reports nothing (§3.13.1). Unknown no-namespace
    /// attributes are not checked here.
    /// THE attribute judgment for an element the children door keeps (and
    /// for the outermost element, which no door walks): §3.5's version
    /// (XTSE0110), then on an XSLT element XTSE0090 — "an attribute whose
    /// namespace is either null ... or the XSLT namespace, other than
    /// attributes defined for the element in this document", the defined
    /// set being the W3C schema's (`xsltElementAttributes`, generated) —
    /// and the attribute-value rules that are not one attribute's own
    /// domain (`refuseAttributeValues`). Unqualified attributes are not
    /// judged in forwards-compatible mode (§3.9: an attribute "not defined
    /// for the element in this specification" is ignored there), nor on an
    /// XSLT element this table does not know (its name is refused
    /// elsewhere).
    static func refuseUndefinedAttributes(_ node: any XDMNode) throws {
        guard node.nodeKind == .element else { return }
        if let version = try standardAttribute(node, "version") { _ = try versionNumber(version) }
        guard node.nodeName?.namespaceURI == xslNamespace else { return }
        try refuseXSLTNamespacedAttributes(node)
        let local = node.nodeName?.localName ?? ""
        if let allowed = xsltElementAttributes[local], !(try forwardsCompatible(node)),
           let bad = node.attributes.first(where: {
               ($0.nodeName?.namespaceURI ?? "").isEmpty
                   && !allowed.contains($0.nodeName?.localName ?? "")
           }) {
            throw XSLTError.staticError(ErrorCode("XTSE0090"),
                "xsl:\(local) has the attribute \(bad.nodeName?.localName ?? "?"), "
                + "which is not defined for it")
        }
        try refuseAttributeValues(node)
    }

    /// [ERR XTSE0110]: "The value of the version attribute must be a
    /// number: specifically, it must be a valid instance of the type
    /// xs:decimal". The value, whitespace-trimmed.
    static func versionNumber(_ raw: String) throws -> Decimal {
        let value = trimmed(raw)
        let digits = value.drop { $0 == "+" || $0 == "-" }
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard value.count - digits.count <= 1, (1...2).contains(parts.count),
              parts.contains(where: { !$0.isEmpty }),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let number = Decimal(string: value) else {
            throw XSLTError.staticError(ErrorCode("XTSE0110"),
                "version=\"\(raw)\" is not an xs:decimal")
        }
        return number
    }

    /// §3.9: an element is processed with XSLT 1.0 behaviour when its
    /// effective version is less than 2.0.
    static func backwardsCompatible(_ element: any XDMNode) throws -> Bool {
        var node: (any XDMNode)? = element
        while let current = node, current.nodeKind == .element {
            if let version = try standardAttribute(current, "version") {
                return try versionNumber(version) < 2
            }
            node = current.parent
        }
        return false
    }

    /// §3.9: an element is processed in forwards-compatible mode when its
    /// effective version — the [xsl:]version of the innermost
    /// ancestor-or-self that has one — is greater than 3.0.
    static func forwardsCompatible(_ element: any XDMNode) throws -> Bool {
        var node: (any XDMNode)? = element
        while let current = node, current.nodeKind == .element {
            if let version = try standardAttribute(current, "version") {
                return try versionNumber(version) > 3
            }
            node = current.parent
        }
        return false
    }

    /// Attribute values the spec rules out by a sentence rather than by the
    /// attribute's own type — each XTSE0020 ("an attribute ... contains a
    /// value that is not one of the permitted values for that attribute"):
    /// §9.2, tunnel: "The default is no; the value yes may be specified only
    /// for template parameters"; §9.6: "The static attribute must not take
    /// the value yes on an xsl:variable or xsl:param element unless it is a
    /// top-level element. When the attribute static="yes" is present with the
    /// value yes, the visibility attribute must not have a value other than
    /// private."
    static func refuseAttributeValues(_ node: any XDMNode) throws {
        let local = node.nodeName?.localName ?? ""
        guard local == "param" || local == "variable" else { return }
        func refuse(_ message: String) -> Error {
            XSLTError.staticError(.XTSE0020, "xsl:\(local): \(message)")
        }
        let parent = node.parent
        if local == "param", let raw = try attribute(node, "tunnel"),
           try booleanAttribute(raw, "tunnel", on: node),
           !(parent?.nodeName?.namespaceURI == xslNamespace
                && parent?.nodeName?.localName == "template") {
            throw refuse("tunnel=\"yes\" is allowed only on a template parameter")
        }
        guard let raw = try attribute(node, "static"),
              try booleanAttribute(raw, "static", on: node) else { return }
        guard parent?.parent?.nodeKind == .document else {
            throw refuse("static=\"yes\" is allowed only on a top-level declaration")
        }
        if let visibility = try attribute(node, "visibility"), trimmed(visibility) != "private" {
            throw refuse("a static declaration's visibility must be private, not \"\(visibility)\"")
        }
    }

    static func refuseXSLTNamespacedAttributes(_ node: any XDMNode) throws {
        guard node.nodeKind == .element, node.nodeName?.namespaceURI == xslNamespace,
              let bad = node.attributes.first(where: { $0.nodeName?.namespaceURI == xslNamespace })
        else { return }
        throw XSLTError.staticError(ErrorCode("XTSE0090"),
            "xsl:\(node.nodeName?.localName ?? "?") has the attribute "
            + "xsl:\(bad.nodeName?.localName ?? "?"), which is in the XSLT namespace")
    }

    /// The static base URI of an expression written on ELEMENT: the
    /// module's base URI, with every `xml:base` from the outermost element
    /// down resolved in turn (XSLT 3.0 §5.1: "the base URI of the
    /// containing element"; XML Base §4.2), through the one RFC 3986
    /// resolver. Static expressions read it (use-when-0135).
    static func staticBaseURI(of element: any XDMNode) -> String {
        var chain: [String] = []
        var node: (any XDMNode)? = element
        while let current = node {
            if let declared = attribute(current, "base",
                                        namespace: "http://www.w3.org/XML/1998/namespace") {
                chain.append(declared)
            }
            node = current.parent
        }
        return chain.reversed().reduce(CompileContext.moduleBaseURI) {
            URIReference.resolve($1, against: $0)
        }
    }

    /// `forEachChild`'s children as an array, for the walks below the
    /// top level (no declaration there binds anything a sibling reads).
    static func children(of element: any XDMNode) throws -> [any XDMNode] {
        var included: [any XDMNode] = []
        try forEachChild(of: element) { included.append($0) }
        return included
    }

    // MARK: - Attributes

    /// THE DOOR for an attribute of a stylesheet element, by its
    /// no-namespace NAME — and so the one place SHADOW ATTRIBUTES are
    /// read (XSLT 3.0 §3.13.2). On an element in the XSLT namespace,
    /// `_NAME="{…}"` supplies NAME's value, statically computed: "If a
    /// shadow attribute is present, then any attribute node with name N
    /// (sharing the same parent element) is ignored." The rule "does not
    /// apply to attributes of literal result elements, nor to attributes
    /// in a namespace" — so not to `attribute(_:_:namespace:)` below —
    /// and not to a shadow's shadow (NAME never starts with "_" here).
    ///
    /// Throws, because the value template is evaluated here: in the
    /// static context `StaticScope` owns, where a non-static variable is
    /// XPST0008.
    static func attribute(_ element: any XDMNode, _ name: String) throws -> String? {
        if element.nodeName?.namespaceURI == xslNamespace,
           let shadow = unshadowedAttribute(element, "_" + name) {
            return try StaticScope.current.evaluateShadow(shadow, on: element)
        }
        return unshadowedAttribute(element, name)
    }

    /// A STANDARD ATTRIBUTE ([xsl:]NAME — XSLT 3.0 §3.5: default-collation,
    /// default-mode, exclude-result-prefixes, expand-text,
    /// xpath-default-namespace, use-when, version and the rest): on an
    /// element in the XSLT namespace it is the no-namespace NAME, read
    /// through the door above (so a shadow computes it); on any other
    /// element — a literal result element — it is `xsl:NAME`, and a
    /// no-namespace NAME there is an ordinary attribute of the result.
    /// THE reader for that rule: every inherited [xsl:] property is looked
    /// up through it, so the two spellings cannot be read across.
    static func standardAttribute(_ element: any XDMNode, _ name: String) throws -> String? {
        element.nodeName?.namespaceURI == xslNamespace
            ? try attribute(element, name)
            : attribute(element, name, namespace: xslNamespace)
    }

    /// The same, shadows not consulted: for the static context of a
    /// shadow attribute itself (`StaticScope.defaultElementNamespace`).
    static func unshadowedStandardAttribute(_ element: any XDMNode, _ name: String) -> String? {
        element.nodeName?.namespaceURI == xslNamespace
            ? unshadowedAttribute(element, name)
            : attribute(element, name, namespace: xslNamespace)
    }

    /// The attribute node NAME as written, shadows not consulted — for
    /// the door above, and for the static context of a shadow itself.
    static func unshadowedAttribute(_ element: any XDMNode, _ name: String) -> String? {
        element.attributes.first {
            $0.nodeName?.localName == name && ($0.nodeName?.namespaceURI ?? "").isEmpty
        }?.stringValue
    }

    /// An attribute in a NAMESPACE — `xsl:use-attribute-sets` on a
    /// literal result element, which is a directive rather than
    /// content and so is spelled with the xsl prefix.
    static func attribute(_ element: any XDMNode, _ name: String,
                          namespace: String) -> String? {
        element.attributes.first {
            $0.nodeName?.localName == name && $0.nodeName?.namespaceURI == namespace
        }?.stringValue
    }

    /// xsl:copy / xsl:copy-of @copy-namespaces: yes (the default) or no.
    static func copyNamespaces(_ element: any XDMNode) throws -> Bool {
        guard let raw = try attribute(element, "copy-namespaces") else { return true }
        return try booleanAttribute(raw, "copy-namespaces", on: element)
    }

    /// xsl:copy / xsl:element @inherit-namespaces: yes (the default) or no.
    static func inheritNamespaces(_ element: any XDMNode) throws -> Bool {
        guard let raw = try attribute(element, "inherit-namespaces") else { return true }
        return try booleanAttribute(raw, "inherit-namespaces", on: element)
    }

    /// xsl:result-document's serialization attributes (XSLT 3.0 §25.1).
    static let resultDocumentSerialization = [
        "allow-duplicate-names", "build-tree", "byte-order-mark", "cdata-section-elements",
        "doctype-public", "doctype-system", "encoding", "escape-uri-attributes",
        "html-version", "include-content-type", "indent", "item-separator",
        "json-node-output-method", "media-type", "method", "normalization-form",
        "omit-xml-declaration", "output-version", "parameter-document", "standalone",
        "suppress-indentation", "undeclare-prefixes", "use-character-maps",
    ]

    /// An attribute of boolean type, as 3.0 spells one (§3.13 / the
    /// schema's xsl:yes-or-no): yes / true / 1, no / false / 0,
    /// whitespace-trimmed; anything else XTSE0020.
    static func booleanAttribute(_ raw: String, _ name: String,
                                 on element: any XDMNode) throws -> Bool {
        switch trimmed(raw) {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default:
            throw XSLTError.staticError(ErrorCode("XTSE0020"),
                "xsl:\(element.nodeName?.localName ?? "?")/@\(name) must be yes or no, not \"\(raw)\"")
        }
    }

    static func requiredExpression(_ element: any XDMNode,
                                   _ name: String) throws -> XPathIR {
        guard let source = try attribute(element, name) else {
            throw XSLTError.missingAttribute(
                element: "xsl:\(element.nodeName?.localName ?? "?")", attribute: name)
        }
        return try parse(source, on: element)
    }

    /// The refusal a processor that is not schema-aware owes (XSLT 3.0
    /// §25.4, XTSE1660): "A non-schema-aware processor must signal a static
    /// error if a package includes an [xsl:]type attribute; or an
    /// [xsl:]validation or [xsl:]default-validation attribute with a value
    /// other than strip, preserve, or lax". THE ONE PLACE that reading
    /// lives; xsl:document reads it (2026-10-21), and the other
    /// instructions that carry the attributes are to route here.
    static func refuseSchemaValidation(_ element: any XDMNode) throws {
        let name = "xsl:\(element.nodeName?.localName ?? "?")"
        if try attribute(element, "type") != nil {
            throw XSLTError.staticError(.XTSE1660,
                "\(name)/@type: this processor is not schema-aware")
        }
        if let validation = try attribute(element, "validation").map(trimmed),
           !["strip", "preserve", "lax"].contains(validation) {
            throw XSLTError.staticError(.XTSE1660,
                "\(name)/@validation=\"\(validation)\": this processor is not schema-aware")
        }
    }

    /// ELEMENT's @select, which excludes content: CODE when both are there.
    static func exclusiveSelect(_ element: any XDMNode,
                                _ code: ErrorCode) throws -> XPathIR? {
        guard let select = try attribute(element, "select") else { return nil }
        guard try compileBody(element).isEmpty else {
            throw XSLTError.staticError(code,
                "xsl:\(element.nodeName?.localName ?? "?") has both a select attribute and content")
        }
        return try parse(select, on: element)
    }

    static func requiredAVT(_ element: any XDMNode,
                            _ name: String) throws -> AttributeValueTemplate {
        guard let source = try attribute(element, name) else {
            throw XSLTError.missingAttribute(
                element: "xsl:\(element.nodeName?.localName ?? "?")", attribute: name)
        }
        return try avt(source, on: element)
    }
}
