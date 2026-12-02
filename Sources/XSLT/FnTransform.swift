import Foundation
import XDM
import XPath

/// fn:transform (F&O 3.1 §16.3.2): "Invokes a transformation using a
/// dynamically-loaded XSLT stylesheet." This package has an XSLT 3.0
/// processor, so the function is that processor behind the option map:
/// the stylesheet (a location, a node or text), the invocation
/// (call-function, call-template or apply-templates, in the order the REC
/// gives), the parameters, and every result in the requested delivery
/// format. XPath reaches it through `XPathEnvironment.transformer`, which
/// every stylesheet's environment carries (`Focus.environment`) and a host
/// installs for its own (plan-0028 S2).
///
/// A port of the CL engine's src/xslt/fn-transform.lisp, rule for rule
/// where this processor has the feature. What it has not: packages by
/// name (no package library: FOXT0002, as the CL answers a name its
/// library lacks), and vendor options, which are ignored as §16.3.2
/// allows.
public enum FnTransform {

    /// The options that name the stylesheet; exactly one may be supplied
    /// (§16.3.2: "exactly one of the following").
    static let stylesheetOptions = ["stylesheet-location", "stylesheet-node", "stylesheet-text",
                                    "package-location", "package-node", "package-text",
                                    "package-name"]

    /// The processor `XPathEnvironment.transformer` names: OPTIONS, run
    /// with what the CALLER's environment provides — its static base URI
    /// (relative locations resolve against it), its text resources and
    /// documents (where stylesheets, their modules and the transform's own
    /// fn:doc come from).
    public static func transform(_ options: XDMMap, _ caller: XPathEnvironment) throws -> XDMMap {
        let options = Options(options)
        try checkTypes(options)
        try checkRequestedProperties(options)
        let format = try options.string("delivery-format") ?? "document"
        guard ["document", "serialized", "raw"].contains(format) else {
            throw XDMError(.FOXT0002, "fn:transform: delivery-format \"\(format)\" is not "
                           + "document, serialized or raw")
        }
        try checkInvocation(options)
        // a static error in the stylesheet is the caller's dynamic error,
        // under its own code (QT3 fn-transform-71: XTSE1650)
        let compiled: Stylesheet
        do {
            compiled = try stylesheet(options, caller)
        } catch XSLTError.staticError(let code, let message) {
            throw XDMError(code, message)
        }

        var transformer = Transformer(compiled)
        let resources = caller.textResources
        transformer.textResources = resources
        transformer.documents = { uri in
            guard let text = try Self.text(at: uri, caller) else {
                throw XDMError(.FODC0002, "document not available: \(uri)")
            }
            return text
        }
        transformer.unicode = caller.unicode
        let baseOutputURI = try options.string("base-output-uri")
        transformer.baseOutputURI = baseOutputURI
        transformer.initialTemplateParameters = try parameters(options, "template-params", compiled)
        transformer.initialTunnelParameters = try parameters(options, "tunnel-params", compiled)
        let stylesheetParameters = try parameters(options, "stylesheet-params", compiled)

        // The global context item: the option, else the root of the tree
        // holding source-node (§16.3.2: "When source-node is supplied then
        // the global-context-item ... is the root of the tree containing
        // the supplied node").
        let sourceNode = try options.node("source-node")
        let globalItem: (any XDMNode)?
        if let given = options["global-context-item"] {
            guard given.count <= 1 else {
                throw XDMError(.XPTY0004, "fn:transform: global-context-item must be one item")
            }
            if case .node(let node)? = given.first { globalItem = node } else { globalItem = nil }
        } else {
            globalItem = sourceNode?.root
        }
        if let mode = options["initial-mode"] {
            transformer.initialMode = try eqName(mode, "initial-mode")
        }
        // §16.3.2: "The invocation method can be determined as the first
        // of the following which applies"; with none, call-template of
        // xsl:initial-template.
        if let function = options["initial-function"] {
            let arguments: [XDMSequence]
            switch options["function-params"]?.first {
            case .array(let array)?: arguments = array.members
            default:
                throw XDMError(.XPTY0004, "fn:transform: function-params must be an array")
            }
            transformer.initialFunction = (try eqName(function, "initial-function"), arguments)
        } else if let template = options["initial-template"] {
            transformer.initialTemplate = try templateName(template, compiled)
        } else if let selection = options["initial-match-selection"] {
            transformer.initialMatchSelection = selection
        } else if let sourceNode {
            // "the source-node acts as the initial-match-selection"; the
            // run's source is already its root, so only a node below it
            // is named
            if !(globalItem.map { sourceNode.isSameNode(as: $0) } ?? false) {
                transformer.initialMatchSelection = [.node(sourceNode)]
            }
        } else {
            // XSLT 3.0 §2.3.2: "[ERR XTDE0040] It is a dynamic error if
            // the invocation of the stylesheet specifies a template name
            // that does not match the expanded QName of a named template"
            // (QT3 fn-transform-err-1)
            let initial = "Q{\(StylesheetCompiler.xslNamespace)}initial-template"
            guard let name = [initial, "xsl:initial-template"]
                .first(where: { compiled.namedTemplate($0) != nil }) ?? (try? templateName(
                    [.atomic(.qName(QName(namespaceURI: StylesheetCompiler.xslNamespace,
                                          localName: "initial-template")))], compiled))
                    .flatMap({ compiled.namedTemplate($0) == nil ? nil : $0 }) else {
                throw XDMError(.XTDE0040, "fn:transform: no invocation was requested and the "
                               + "stylesheet has no xsl:initial-template")
            }
            transformer.initialTemplate = name
        }
        // With no global context item the run still needs a node for its
        // globals and keys; the initial template's focus is absent.
        let source: any XDMNode
        if let globalItem {
            source = globalItem
        } else {
            source = TreeNode(kind: .document)
            transformer.globalContextItemAbsent = true
        }

        var out = XDMMap()
        let post = options["post-process"]?.first
        func put(_ key: String, _ value: XDMSequence) throws {
            var delivered = value
            if case .function(let function)? = post {
                delivered = try function.invoke([[.atomic(.string(key))], value])
            } else if let post, !(post.isMap || post.isArray) {
                throw XDMError(.XPTY0004, "fn:transform: post-process must be a function")
            }
            out = out.put(.string(key), delivered)
        }
        func secondaryKey(_ href: String) -> String {
            baseOutputURI.map { URIReference.resolve(href, against: $0) } ?? href
        }
        let principalKey = baseOutputURI ?? "output"

        if format == "raw" {
            let (principal, secondary) = try transformer.rawResultDocuments(
                from: source, parameters: stylesheetParameters)
            try put(principalKey, principal)
            for document in secondary where !document.href.isEmpty {
                try put(secondaryKey(document.href), [.node(document.document)])
            }
            return out
        }
        let result = try transformer.resultDocuments(from: source, parameters: stylesheetParameters)
        if format == "serialized" {
            // serialization-params are "Serialization parameters for the
            // principal result document": a secondary keeps its own
            let principalParameters = try serializationParameters(
                result.serialization, options["serialization-params"])
            try put(principalKey, [.atomic(.string(
                try Serializer.serialize(result.principal, parameters: principalParameters)))])
            for document in result.secondary where !document.href.isEmpty {
                guard let tree = document.document as? TreeNode else { continue }
                try put(secondaryKey(document.href), [.atomic(.string(
                    try Serializer.serialize(tree, parameters: document.serialization)))])
            }
        } else {
            try put(principalKey, [.node(result.principal)])
            for document in result.secondary where !document.href.isEmpty {
                try put(secondaryKey(document.href), [.node(document.document)])
            }
        }
        return out
    }

    // MARK: - The option map

    /// The option map, read by string key.
    struct Options {
        let map: XDMMap
        init(_ map: XDMMap) { self.map = map }

        subscript(_ key: String) -> XDMSequence? { map.get(.string(key)) }

        func has(_ key: String) -> Bool { map.contains(.string(key)) }

        /// A string-typed option, atomized: a node's string value (the
        /// XSLT suite's transform-008 builds stylesheet-location as the
        /// text of an xsl:map-entry), an atomic value's lexical form.
        func string(_ key: String) throws -> String? {
            guard let value = self[key] else { return nil }
            guard let first = value.first else { return nil }
            return try [first].atomized().first.map { Item.atomic($0).stringValue } ?? ""
        }

        func node(_ key: String) throws -> (any XDMNode)? {
            guard let value = self[key], let first = value.first else { return nil }
            guard value.count == 1, case .node(let node) = first else {
                throw XDMError(.XPTY0004, "fn:transform: \(key) must be a single node")
            }
            return node
        }
    }

    /// §16.3.2's option table under the option parameter conventions: a
    /// value of the wrong type is XPTY0004 (the CL engine's
    /// %FN-TRANSFORM-CHECK-OPTIONS: QT3 fn-transform-err-4, -err-5).
    static func checkTypes(_ options: Options) throws {
        for key in ["stylesheet-params", "static-params", "template-params", "tunnel-params",
                    "vendor-options", "serialization-params", "requested-properties"] {
            if let value = options[key], value.count == 1, !value[0].isMap {
                throw XDMError(.XPTY0004, "fn:transform: option \(key) must be a map")
            }
        }
        if let value = options["xslt-version"]?.first {
            guard case .atomic(let atom) = value, atom.isNumeric else {
                throw XDMError(.XPTY0004, "fn:transform: option xslt-version must be an xs:decimal")
            }
        }
        for key in ["delivery-format", "base-output-uri", "stylesheet-base-uri"] {
            if let value = options[key]?.first {
                guard case .atomic(let atom) = value, atom.isStringLike else {
                    throw XDMError(.XPTY0004, "fn:transform: option \(key) must be an xs:string")
                }
            }
        }
    }

    /// FOXT0001 when requested-properties asks for a property this
    /// processor does not have (§16.3.2: "it may be more appropriate to
    /// raise an error [err:FOXT0001] indicating that no suitable XSLT
    /// processor is available"); xsl:version is exempt ("setting a value
    /// for xsl:version has no effect"). true()/false() are yes/no.
    static func checkRequestedProperties(_ options: Options) throws {
        guard case .map(let requested)? = options["requested-properties"]?.first else { return }
        for (key, value) in requested.entries {
            guard case .qName(let name) = key.value else {
                throw XDMError(.FOXT0002, "fn:transform: requested-properties keys are xs:QName")
            }
            if name.namespaceURI == StylesheetCompiler.xslNamespace, name.localName == "version" {
                continue
            }
            let wanted: String
            switch value.first {
            case .atomic(.boolean(let flag))?: wanted = flag ? "yes" : "no"
            case let item?: wanted = item.stringValue
            case nil: wanted = ""
            }
            let actual = SystemProperties.value(namespace: name.namespaceURI, local: name.localName)
            guard wanted == actual else {
                throw XDMError(.FOXT0001, "fn:transform: requested property \(name.localName) = "
                               + "\"\(wanted)\"; this processor's is \"\(actual)\"")
            }
        }
    }

    /// Whether requested-properties asks for xsl:is-schema-aware = no
    /// (checkRequestedProperties has already held it to this processor's).
    static func requestsNonSchemaAware(_ options: Options) -> Bool {
        guard case .map(let requested)? = options["requested-properties"]?.first else { return false }
        return requested.entries.contains { key, value in
            guard case .qName(let name) = key.value, name.localName == "is-schema-aware",
                  name.namespaceURI == StylesheetCompiler.xslNamespace else { return false }
            switch value.first {
            case .atomic(.boolean(let flag))?: return !flag
            case let item?: return item.stringValue == "no"
            case nil: return false
            }
        }
    }

    /// FOXT0002 for an invocation §16.3.2's combinations do not allow:
    /// "For call-function invocation, all of: initial-function
    /// function-params", and apply-templates takes "Exactly one of
    /// source-node or initial-match-selection"; initial-mode belongs to
    /// apply-templates invocation and initial-template to call-template,
    /// so the two together are mutually exclusive (QT3 fn-transform-err-6,
    /// -err-16, -err-17).
    static func checkInvocation(_ options: Options) throws {
        if options.has("initial-function") {
            guard options.has("function-params") else {
                throw XDMError(.FOXT0002, "fn:transform: initial-function needs function-params")
            }
            return
        }
        if options.has("initial-template"), options.has("initial-mode") {
            throw XDMError(.FOXT0002, "fn:transform: initial-template and initial-mode are "
                           + "mutually exclusive (call-template vs apply-templates invocation)")
        }
        if !options.has("initial-template"), options.has("source-node"),
           options.has("initial-match-selection") {
            throw XDMError(.FOXT0002, "fn:transform: source-node and initial-match-selection "
                           + "are mutually exclusive for apply-templates invocation")
        }
    }

    // MARK: - The stylesheet

    /// The stylesheet the options name, compiled: exactly one of the
    /// stylesheet options, FOXT0002 otherwise. Its static base is
    /// stylesheet-base-uri resolved against the call's, else the
    /// location, the node's base URI, or the call's own (text).
    static func stylesheet(_ options: Options, _ caller: XPathEnvironment) throws -> Stylesheet {
        let given = stylesheetOptions.filter { options.has($0) }
        guard given.count == 1, let key = given.first else {
            throw XDMError(.FOXT0002, "fn:transform: exactly one of "
                           + stylesheetOptions.joined(separator: ", ") + " must be supplied, got "
                           + (given.isEmpty ? "none" : given.joined(separator: ", ")))
        }
        let callBase = caller.staticBaseURI
        let explicitBase = try options.string("stylesheet-base-uri")
            .map { URIReference.resolve($0, against: callBase) }
        // XSLT 3.0 §3.11.1: "[ERR XTSE0165] It is a static error if the
        // processor is not able to retrieve the resource identified by the
        // URI reference in the href attribute of xsl:include or
        // xsl:import" — among them a relative one in a module with no base
        // to resolve it against (QT3 fn-transform-err-9).
        let resolve: StylesheetCompiler.ModuleResolver = { href in
            guard URIReference.hasScheme(href) || href.hasPrefix("/"),
                  let text = try Self.text(at: href, caller) else {
                throw XDMError(ErrorCode("XTSE0165"), "cannot retrieve the stylesheet module \(href)")
            }
            return text
        }
        let staticParameters = try parameters(options, "static-params", nil)
        let document: any XDMNode
        let base: String
        switch key {
        case "stylesheet-location", "package-location":
            let location = URIReference.resolve(try options.string(key) ?? "", against: callBase)
            if let text = try Self.text(at: location, caller) {
                document = try XMLLoader.load(string: text)
            } else if let node = try caller.documentLookup?(location) {
                document = node
            } else {
                throw XDMError(.FOXT0002, "fn:transform: no stylesheet at \(location)")
            }
            base = explicitBase ?? location
        case "stylesheet-node", "package-node":
            guard let node = try options.node(key) else {
                throw XDMError(.XPTY0004, "fn:transform: \(key) must be a node")
            }
            document = try Self.document(holding: node)
            base = explicitBase ?? baseURI(of: node) ?? callBase
        case "stylesheet-text", "package-text":
            // text has no base URI of its own: none unless one is given
            document = try XMLLoader.load(string: try options.string(key) ?? "")
            base = explicitBase ?? ""
        default:
            throw XDMError(.FOXT0002, "fn:transform: no package \"\(try options.string(key) ?? "")\""
                           + " is available (this processor has no package library)")
        }
        return try StylesheetCompiler.CompileContext.$rejectsSchemaImport.withValue(
            requestsNonSchemaAware(options)) {
            try StylesheetCompiler.compile(document: document, baseURI: base, resolve: resolve,
                                           staticParameters: staticParameters)
        }
    }

    /// A stylesheet node as the compiler takes it: a document node as it
    /// is, an element (an embedded or constructed xsl:stylesheet) as the
    /// only child of a new document, with its in-scope namespaces.
    static func document(holding node: any XDMNode) throws -> any XDMNode {
        switch node.nodeKind {
        case .document: return node
        case .element:
            let document = TreeNode(kind: .document)
            let builder = ResultBuilder(root: document)
            builder.appendCopyOf(node)
            document.sealDocumentOrder()
            return document
        default:
            throw XDMError(.XPTY0004, "fn:transform: a stylesheet node must be a document or an element")
        }
    }

    /// The text at URI, through the caller's text resources.
    static func text(at uri: String, _ caller: XPathEnvironment) throws -> String? {
        guard let loader = caller.textResources, let resource = try? loader(uri) else { return nil }
        return try resource.decode(requested: nil)
    }

    // MARK: - Names and parameters

    /// An xs:QName option as the name the processor takes: its local name
    /// in no namespace, else Q{uri}local (the CL's %FN-TRANSFORM-NAME).
    static func eqName(_ value: XDMSequence, _ option: String) throws -> String {
        guard value.count == 1, case .atomic(.qName(let name)) = value[0] else {
            throw XDMError(.XPTY0004, "fn:transform: \(option) must be an xs:QName")
        }
        return name.namespaceURI.isEmpty ? name.localName : "Q{\(name.namespaceURI)}\(name.localName)"
    }

    /// The named template an initial-template QName names, as the
    /// stylesheet spells it: template names are kept as written, so the
    /// QName is matched against each declared name expanded with the
    /// stylesheet's namespaces.
    static func templateName(_ value: XDMSequence, _ stylesheet: Stylesheet) throws -> String {
        let expanded = try eqName(value, "initial-template")
        for template in stylesheet.templates {
            guard let name = template.name else { continue }
            if name == expanded
                || (try? StylesheetCompiler.expandName(name, namespaces: stylesheet.staticNamespaces))
                    == expanded {
                return name
            }
        }
        return expanded
    }

    /// A map(xs:QName, item()*) of parameters, keyed as the stylesheet
    /// declares them (a declared name whose expansion is the key's), else
    /// as Q{uri}local. A key that is not an xs:QName is FOXT0002 (§16.3.2:
    /// "if an error is detected in the supplied parameters"; QT3
    /// fn-transform-err-18).
    static func parameters(_ options: Options, _ key: String,
                           _ stylesheet: Stylesheet?) throws -> [String: XDMSequence] {
        guard case .map(let map)? = options[key]?.first else { return [:] }
        var declared: [String: String] = [:]
        if let stylesheet {
            var names = stylesheet.globals.map(\.name)
            for template in stylesheet.templates { names += template.parameters.map(\.name) }
            for name in names {
                if let expanded = try? StylesheetCompiler.expandName(
                    name, namespaces: stylesheet.staticNamespaces) {
                    declared[expanded] = name
                }
            }
        }
        var out: [String: XDMSequence] = [:]
        for (name, value) in map.entries {
            guard case .qName(let qname) = name.value else {
                throw XDMError(.FOXT0002, "fn:transform: parameter name "
                               + "\(Item.atomic(name.value).stringValue) is not an xs:QName")
            }
            let expanded = qname.namespaceURI.isEmpty
                ? qname.localName : "Q{\(qname.namespaceURI)}\(qname.localName)"
            out[declared[expanded] ?? expanded] = value
        }
        return out
    }

    // MARK: - Serialization

    /// BASE with the serialization-params map laid over it, as one
    /// xsl:output overrides another of lower import precedence (§16.3.2),
    /// the map read as fn:serialize reads its $params. Only the keys the
    /// map supplies override.
    static func serializationParameters(_ base: SerializationParameters,
                                        _ supplied: XDMSequence?) throws -> SerializationParameters {
        guard let supplied, case .map(let map)? = supplied.first else { return base }
        let request = try SerializationRequest(parameters: supplied)
        var out = base
        for (key, _) in map.entries {
            switch Item.atomic(key.value).stringValue {
            case "method":
                switch request.method {
                case "html": out.method = .html
                case "xhtml": out.method = .xhtml
                case "text": out.method = .text
                default: out.method = .xml
                }
            case "omit-xml-declaration": out.omitXMLDeclaration = request.omitXMLDeclaration
            case "indent": out.indent = request.indent
            case "standalone":
                out.standalone = SerializationParameters.Standalone(rawValue: request.standalone) ?? .omit
            case "version": out.version = request.version
            case "doctype-system": out.doctypeSystem = request.doctypeSystem
            case "doctype-public": out.doctypePublic = request.doctypePublic
            case "html-version": out.htmlVersion = request.htmlVersion
            case "media-type": out.mediaType = request.mediaType
            case "include-content-type": out.includeContentType = request.includeContentType
            case "escape-uri-attributes": out.escapeURIAttributes = request.escapeURIAttributes
            case "cdata-section-elements":
                // merged, as two xsl:output declarations' lists are
                // (XSLT 3.0 §26.1; QT3 fn-transform-65)
                out.cdataSectionElements.formUnion(request.cdataSectionElements.map {
                    SerializationParameters.expandedName($0) })
            case "suppress-indentation":
                // merged too, as two xsl:output declarations' lists are
                // (QT3 fn-transform-66)
                out.suppressIndentation.formUnion(request.suppressIndentation.map {
                    SerializationParameters.expandedName($0) })
            case "use-character-maps":
                for (character, replacement) in request.characterMap {
                    if let c = character.first { out.characterMap[c] = replacement }
                }
            default:
                break
            }
        }
        return out
    }
}

private extension Item {
    var isMap: Bool { if case .map = self { return true } else { return false } }
    var isArray: Bool { if case .array = self { return true } else { return false } }
}

private extension AtomicValue {
    var isNumeric: Bool { if case .number = self { return true } else { return false } }
    var isStringLike: Bool {
        switch self {
        case .string, .untypedAtomic, .anyURI: return true
        case .derived(let base, _): return base.isStringLike
        default: return false
        }
    }
}
