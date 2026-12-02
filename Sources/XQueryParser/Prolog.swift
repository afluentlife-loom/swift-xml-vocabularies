/// The module and prolog actions of actions.lisp ([1] Module, [3]
/// MainModule, [4] LibraryModule, PROLOG-DECLARATIONS and the setters) and
/// the owners they build through (MAIN-MODULE-FORM,
/// MODULE-EXPRESSION-STAMP, DECLARE-FUNCTION …), for XQuery 3.1, with the
/// static checks the CL reader makes while it reads a module.

let serializationNS = "http://www.w3.org/2010/xslt-xquery-serialization"

let outputDeclarationNames: Set<String> = [
    "allow-duplicate-names", "byte-order-mark", "cdata-section-elements", "doctype-public", "doctype-system",
    "encoding", "escape-uri-attributes", "html-version", "include-content-type", "indent", "item-separator",
    "json-node-output-method", "media-type", "method", "normalization-form", "omit-xml-declaration",
    "standalone", "suppress-indentation", "undeclare-prefixes", "version", "parameter-document",
]

/// The settings plist of a prolog, keys in PROLOG-SETTINGS-PLIST's order.
typealias Settings = [(String, Sx)]

/// Walk NODE's sub-productions depth first, calling F; F answers whether to
/// descend.
func walk(_ n: PNode, _ f: (PNode) throws -> Bool) rethrows {
    for s in n.subs where try f(s) {
        try walk(s, f)
    }
}

extension Reader {
    func module(_ n: PNode) throws -> Sx {
        var version: String?
        if let d = n.child(.VersionDecl) {
            let lits = try d.children(.StringLiteral).map { try stringLiteralValue(opText($0)) }
            let v: String?, e: String?
            if tokens(d).contains("version") {
                v = lits.first
                e = lits.count > 1 ? lits[1] : nil
            } else {
                v = nil
                e = lits.first
            }
            if let v, !supportedVersion(v) { throw ReadError("XQST0031", "XQuery version \"\(v)\" is not supported") }
            if let e, !encodingName(e) { throw ReadError("XQST0087", "\"\(e)\" is not an encoding name") }
            version = v
        }
        if let m = n.child(.MainModule) {
            let ir = try transform(m)
            return version == "4.0" ? .form("language-version", [.kw("4.0"), ir]) : ir
        }
        return try transform(try child(n, .LibraryModule))
    }

    func uriLiteral(_ n: PNode) throws -> String {
        collapseWhitespace(try stringLiteralValue(opText(n)))
    }

    /// PROLOG-NAMESPACE-BINDINGS.
    func prologNamespaceBindings(_ prolog: PNode?) throws -> [(String, String)] {
        var out: [(String, String)] = []
        guard let prolog else { return out }
        try walk(prolog) { n in
            if n.name == .NamespaceDecl || n.name == .ModuleImport {
                if let px = n.child(.NCName), let u = n.child(.URILiteral) {
                    out.append((Notes.trimXMLSpace(text(px)), try uriLiteral(u)))
                }
                return false
            }
            if n.name == .SchemaImport {
                if let sp = n.child(.SchemaPrefix), let u = n.child(.URILiteral), let nc = sp.child(.NCName) {
                    out.append((Notes.trimXMLSpace(text(nc)), try uriLiteral(u)))
                }
                return false
            }
            return true
        }
        return out
    }

    /// PROLOG-SETTER-VALUE.
    func prologSetterValue(_ prolog: PNode?, _ name: ProductionName, token: String? = nil) throws -> String? {
        guard let prolog else { return nil }
        var found: PNode?
        walk(prolog) { n in
            if found != nil { return false }
            if n.name == name, token.map({ tokens(n).contains($0) }) ?? true {
                found = n
                return false
            }
            return true
        }
        guard let found else { return nil }
        return try uriLiteral(try child(found, .URILiteral))
    }

    func prologDefaultFunctionNamespace(_ prolog: PNode?) throws -> String? {
        guard let prolog else { return nil }
        var decls: [PNode] = []
        walk(prolog) { n in
            if n.name == .DefaultNamespaceDecl {
                decls.append(n)
                return false
            }
            return true
        }
        for d in decls {
            let u = try uriLiteral(try child(d, .URILiteral))
            if u == "http://www.w3.org/XML/1998/namespace" || u == "http://www.w3.org/2000/xmlns/" {
                throw ReadError("XQST0070", "\(u) cannot be a default namespace")
            }
        }
        return try prologSetterValue(prolog, .DefaultNamespaceDecl, token: "function")
    }

    func boundaryPreserve(of prolog: PNode?) -> Bool {
        guard let prolog else { return false }
        var found = false
        walk(prolog) { n in
            if n.name == .BoundarySpaceDecl {
                if tokens(n).contains("preserve") { found = true }
                return false
            }
            return true
        }
        return found
    }

    func mainModule(_ n: PNode) throws -> Sx {
        let prolog = n.child(.Prolog)
        let saved = (boundaryPreserve, ns, defaultFunctionNamespace)
        defer { (boundaryPreserve, ns, defaultFunctionNamespace) = saved }
        boundaryPreserve = boundaryPreserve(of: prolog)
        ns = try prologNamespaceBindings(prolog)
        defaultFunctionNamespace = try prologDefaultFunctionNamespace(prolog)
        let (decls, settings) = try prologDeclarations(prolog, library: false)
        let body = try transform(try child(n, .QueryBody))
        try checkModuleDeclarations(decls, target: nil)
        return mainModuleForm(settings, decls, body)
    }

    func libraryModule(_ n: PNode) throws -> Sx {
        let decl = try child(n, .ModuleDecl)
        let prefix = Notes.trimXMLSpace(text(try child(decl, .NCName)))
        let uri = try uriLiteral(try child(decl, .URILiteral))
        let prolog = n.child(.Prolog)
        let saved = (boundaryPreserve, ns, defaultFunctionNamespace)
        defer { (boundaryPreserve, ns, defaultFunctionNamespace) = saved }
        boundaryPreserve = boundaryPreserve(of: prolog)
        ns = [(prefix, uri)] + (try prologNamespaceBindings(prolog))
        defaultFunctionNamespace = try prologDefaultFunctionNamespace(prolog)
        if uri.isEmpty { throw ReadError("XQST0088", "a module declaration's target namespace is the zero-length string") }
        let (decls, settings) = try prologDeclarations(prolog, library: true)
        try checkModuleDeclarations(decls, target: uri)
        let stamped = stampDeclarations(settings, decls)
        return .form("module", [.kw("prefix"), .str(prefix), .kw("uri"), .str(uri), .kw("prolog"), Sx.listOrNil(stamped)])
    }

    /// PROLOG-DECLARATIONS: (DECLS, SETTINGS).
    func prologDeclarations(_ prolog: PNode?, library: Bool) throws -> ([Sx], Settings) {
        guard let prolog else { return ([], []) }
        let baseURI = try prologSetterValue(prolog, .BaseURIDecl)
        let functionNS = defaultFunctionNamespace
        try refuseRepeatedDeclarations(prolog)
        try refuseSchemaImportConflicts(prolog)
        var out: [Sx] = []
        var setters: [Sx] = []
        var options: [(String, String, String)] = []
        try walkProlog(prolog, &out, &setters, &options, baseURI, functionNS)
        var settings = try prologSettingsPlist(setters, baseURI)
        let defaultElement = settings.first { $0.0 == "default-element-namespace" }?.1.string
        let params = try outputDeclarations(options, library: library, defaultElement: defaultElement)
        if !params.isEmpty { settings.append(("serialization-parameters", .list(params))) }
        return (out, settings)
    }

    func walkProlog(_ n: PNode, _ out: inout [Sx], _ setters: inout [Sx], _ options: inout [(String, String, String)],
                    _ baseURI: String?, _ functionNS: String?) throws {
        for s in n.subs {
            switch s.name {
            case .FunctionDecl:
                out.append(try functionDeclaration(s, functionNS))
            case .VarDecl:
                out.append(try variableDeclaration(s))
            case .ContextItemDecl:
                out.append(try contextItemDeclaration(s))
            case .AnnotatedDecl where s.child(.CompatibilityAnnotation) != nil:
                // cl plan-0490: `declare updating function' (XQUF 3.0 §2.3.1)
                throw ReadError(xqufEval, "declare updating, an updating function (XQUF 3.0 §2.3.1)")
            case .RevalidationDecl:
                // cl plan-0490: XQUF 3.0 §4.1. cl plan-0520 (decision 851):
                // every mode refused by its name, as this port's evaluator
                // reads no declaration; XUST0026 (XQUF 3.0 §3.1) is no longer
                // raised for strict or lax, as the CL reader retired it at cl
                // plan-0480 — the CL engine revalidates in all three
                let words = tokens(s)
                let mode = ["skip", "strict", "lax"].first { words.contains($0) } ?? "?"
                throw ReadError(xqufEval, "declare revalidation \(mode) (XQUF 3.0 §4.1)")
            case .AnnotatedDecl:
                let before = out.count
                let kind = s.child(.VarDecl) != nil ? "variable" : "function"
                var annotations: [Sx] = []
                var names: [(String, String)] = []
                for a in s.children(.Annotation) {
                    let ir = try annotationIR(a)
                    if case .pair(.str(let u), .str(let l))? = ir.items.first { names.append((u, l)) }
                    annotations.append(ir)
                }
                try walkProlog(s, &out, &setters, &options, baseURI, functionNS)
                try refuseAnnotations(kind, names)
                let isPrivate = names.contains { $0.0 == xqueryNS && $0.1 == "private" }
                for i in before..<out.count {
                    guard case .list(var v) = out[i] else { continue }
                    if !annotations.isEmpty { v += [.kw("annotations"), .list(annotations)] }
                    if isPrivate { v += [.kw("private"), .t] }
                    out[i] = .list(v)
                }
            case .ModuleImport:
                let uris = try s.children(.URILiteral).map(uriLiteral)
                let prefix: Sx = s.child(.NCName).map { .str(Notes.trimXMLSpace(text($0))) } ?? .nil
                out.append(.form("import-module", [prefix, .str(uris[0]), Sx.listOrNil(uris.dropFirst().map { .str($0) })]))
            case .DefaultCollationDecl, .EmptyOrderDecl, .SchemaImport, .DefaultNamespaceDecl, .ConstructionDecl,
                 .DecimalFormatDecl, .CopyNamespacesDecl:
                if let x = try prologSetter(s, baseURI) { setters.append(x) }
            case .BoundarySpaceDecl:
                break
            case .OptionDecl:
                options.append(try optionDeclaration(s))
            default:
                try walkProlog(s, &out, &setters, &options, baseURI, functionNS)
            }
        }
    }

    func refuseRepeatedDeclarations(_ prolog: PNode) throws {
        var kinds: [String] = []
        walk(prolog) { n in
            let k: String?
            switch n.name {
            case .DefaultNamespaceDecl:
                k = tokens(n).contains("element") ? "default-element-namespace" : "default-function-namespace"
            case .ConstructionDecl: k = "construction"
            case .ContextItemDecl: k = "context-item"
            case .DefaultCollationDecl: k = "default-collation"
            case .BaseURIDecl: k = "base-uri"
            case .CopyNamespacesDecl: k = "copy-namespaces"
            case .OrderingModeDecl: k = "ordering-mode"
            case .EmptyOrderDecl: k = "empty-order"
            case .BoundarySpaceDecl: k = "boundary-space"
            // cl plan-0490: XQUF 3.0 §4.1, asked before the mode is
            // (src/xquery-update/actions.lisp READ-REVALIDATION-DECLARATION)
            case .RevalidationDecl: k = "revalidation"
            default: k = nil
            }
            guard let k else { return true }
            kinds.append(k)
            return false
        }
        var seen = Set<String>()
        for k in kinds {
            if !seen.insert(k).inserted {
                let code: String
                switch k {
                case "construction": code = "XQST0067"
                case "context-item": code = "XQST0099"
                case "default-collation": code = "XQST0038"
                case "base-uri": code = "XQST0032"
                case "default-element-namespace", "default-function-namespace": code = "XQST0066"
                case "copy-namespaces": code = "XQST0055"
                case "ordering-mode": code = "XQST0065"
                case "empty-order": code = "XQST0069"
                case "revalidation": code = "XUST0003"
                default: code = "XQST0068"
                }
                throw ReadError(code, "more than one \(k) declaration")
            }
        }
    }

    /// REFUSE-SCHEMA-IMPORT-CONFLICTS: XQST0057, XQST0058.
    func refuseSchemaImportConflicts(_ prolog: PNode) throws {
        var imports: [PNode] = []
        walk(prolog) { n in
            if n.name == .SchemaImport {
                imports.append(n)
                return false
            }
            return true
        }
        var seen = Set<String>()
        for n in imports {
            let namespace = try uriLiteral(try child(n, .URILiteral))
            let bound = n.child(.SchemaPrefix)?.child(.NCName) != nil
            if bound, namespace.isEmpty {
                throw ReadError("XQST0057", "a schema import of no target namespace binds a prefix")
            }
            if !seen.insert(namespace).inserted {
                throw ReadError("XQST0058", "the target namespace \"\(namespace)\" is imported twice")
            }
        }
    }

    func functionDeclaration(_ f: PNode, _ defaultNS: String?) throws -> Sx {
        let name = try child(f, .EQName)
        let namespaces = ns + xqxPredeclared + xqueryPredeclaredNamespaces
        let parts = try eqnameParts(name)
        let local: String, namespace: String?
        switch parts {
        case .uri(let u, let l): (local, namespace) = (l, u)
        case .prefixed(let q, let l) where !q.isEmpty: (local, namespace) = (l, lookup(namespaces, q))
        case .prefixed(_, let l), .local(let l): (local, namespace) = (l, defaultNS ?? fnURI)
        }
        if let namespace {
            if namespace.isEmpty { throw ReadError("XQST0060", "the declared function \(local) is in no namespace") }
            if reservedNamespaces.contains(namespace) {
                throw ReadError("XQST0045", "function \(local) is declared in the reserved namespace \(namespace)")
            }
        }
        let qname: Sx
        switch parts {
        case .uri(let u, let l): qname = .list([.form("uri", [.str(u)]), .str(l)])
        case .prefixed(let q, let l) where !q.isEmpty: qname = .list([.str(q), .str(l)])
        case .prefixed(_, let l), .local(let l):
            if let d = defaultNS, d != fnURI {
                qname = .list([.form("uri", [.str(d)]), .str(l)])
            } else {
                qname = .str(l)
            }
        }
        var params: [Sx] = []
        var seen: [Sx] = []
        if let pl = f.child(.ParamList) {
            for prm in pl.subs {
                let nm = try varSymbol(try child(prm, .EQName))
                if seen.contains(nm) { throw ReadError("XQST0039", "two parameters of a function declaration have one name") }
                seen.append(nm)
                if let td = prm.child(.TypeDeclaration) {
                    params.append(.list([nm, .kw("type"), try transform(td)]))
                } else {
                    params.append(nm)
                }
            }
        }
        let returnType = try f.child(.SequenceType).map(transform)
        var v: [Sx] = [.kw("function"), qname, .kw("params"), Sx.listOrNil(params)]
        if let returnType { v += [.kw("return-type"), returnType] }
        if let b = f.child(.FunctionBody) {
            v += [.kw("body"), try transform(try child(b, .EnclosedExpr))]
        } else {
            v += [.kw("external"), .t]
        }
        return .list(v)
    }

    func variableDeclaration(_ v: PNode) throws -> Sx {
        let name = try varSymbol(try child(v, .VarName))
        let type = try v.child(.TypeDeclaration).map(transform)
        var out: [Sx]
        if let value = v.child(.VarValue) {
            out = [.kw("variable"), name, .kw("="), try transform(value.subs[0])]
        } else {
            let d = try v.child(.VarDefaultValue).map { try transform($0.subs[0]) } ?? .nil
            out = [.kw("variable"), name, .kw("external"), d]
        }
        if let type { out += [.kw("type"), type] }
        return .list(out)
    }

    func contextItemDeclaration(_ n: PNode) throws -> Sx {
        var v: [Sx] = [.kw("context-item-decl")]
        if let t = n.child(.ItemType) { v += [.kw("type"), .form("seq-type", [try transform(t)])] }
        if let value = n.child(.VarValue) ?? n.child(.VarDefaultValue) {
            v += [.kw("value"), try transform(value.subs[0])]
        }
        if tokens(n).contains("external") { v += [.kw("external"), .t] }
        return .list(v)
    }

    func prologSetter(_ n: PNode, _ baseURI: String?) throws -> Sx? {
        let toks = tokens(n)
        switch n.name {
        case .DefaultCollationDecl:
            let u = try uriLiteral(try child(n, .URILiteral))
            return .form("default-collation", [.str(try resolveCollation(u, baseURI))])
        case .DecimalFormatDecl:
            return .form("decimal-format", [try decimalFormatEntry(n)])
        case .CopyNamespacesDecl:
            let pm = tokens(try child(n, .PreserveMode)).first ?? ""
            let im = tokens(try child(n, .InheritMode)).first ?? ""
            return .form("copy-namespaces", [.list([.kw(pm == "preserve" ? "preserve" : "no-preserve"),
                                                     .kw(im == "inherit" ? "inherit" : "no-inherit")])])
        case .EmptyOrderDecl:
            return .form("default-order-empty", [.kw(toks.contains("greatest") ? "greatest" : "least")])
        case .SchemaImport:
            let uris = try n.children(.URILiteral).map(uriLiteral)
            let isDefault = n.child(.SchemaPrefix).map { tokens($0).contains("default") } ?? false
            return .form("import-schema", [.str(uris[0]), Sx.listOrNil(uris.dropFirst().map { .str($0) }), isDefault ? .t : .nil])
        case .DefaultNamespaceDecl:
            guard toks.contains("element") else { return nil }
            return .form("default-element-namespace", [.str(try uriLiteral(try child(n, .URILiteral))), .nil])
        case .ConstructionDecl:
            return .form("construction-mode", [.kw(toks.contains("strip") ? "strip" : "preserve")])
        default:
            return nil
        }
    }

    func decimalFormatEntry(_ n: PNode) throws -> Sx {
        var key: Sx = .nil
        if let e = n.child(.EQName) {
            switch try eqnameParts(e) {
            case .local(let l): key = .str("Q{}\(l)")
            case .uri(let u, let l): key = .str("Q{\(u)}\(l)")
            case .prefixed(let q, let l):
                guard let u = lookup(ns, q) ?? lookup(xqxPredeclared, q) else {
                    throw ReadError("XPST0081", "the prefix \(q) of a decimal format name is not bound")
                }
                key = .str("Q{\(u)}\(l)")
            }
        }
        var props: [(String, String)] = []
        for (pn, v) in zip(n.children(.DFPropertyName), n.children(.StringLiteral)) {
            let name = Notes.trimXMLSpace(text(pn))
            if props.contains(where: { $0.0 == name }) {
                throw ReadError("XQST0114", "a decimal format declaration defines \(name) more than once")
            }
            props.append((name, try stringLiteralValue(opText(v))))
        }
        for (name, value) in props {
            if !(name == "infinity" || name == "NaN" || value.unicodeScalars.count == 1) {
                throw ReadError("XQST0097", "\"\(value)\" is not a valid value for the decimal format property \(name)")
            }
            if name == "zero-digit", !zeroDigits.contains(value.unicodeScalars.first!.value) {
                throw ReadError("XQST0097", "decimal format zero-digit \"\(value)\" is not a digit whose value is zero")
            }
        }
        if let c = pictureClash(props) {
            throw ReadError("XQST0098", "decimal format uses \"\(c)\" for two picture-string characters")
        }
        return .list([key] + props.map { .pair(.str($0.0), .str($0.1)) })
    }

    func optionDeclaration(_ n: PNode) throws -> (String, String, String) {
        let uri: String, local: String
        switch try eqnameParts(try child(n, .EQName)) {
        case .uri(let u, let l): (uri, local) = (u, l)
        case .local(let l): (uri, local) = (xqueryNS, l)
        case .prefixed(let q, let l):
            guard let u = lookup(ns, q) ?? lookup(xqxPredeclared, q) else {
                throw ReadError("XPST0081", "the prefix \(q) of an option is not bound")
            }
            (uri, local) = (u, l)
        }
        return (uri, local, try stringLiteralValue(opText(try child(n, .StringLiteral))))
    }

    func outputDeclarations(_ options: [(String, String, String)], library: Bool, defaultElement: String?) throws -> [Sx] {
        var out: [(String, String)] = []
        for (uri, local, value) in options where uri == serializationNS {
            if library { throw ReadError("XQST0108", "an output declaration (\(local)) in a library module") }
            if !outputDeclarationNames.contains(local) {
                throw ReadError("XQST0109", "\(local) is not a serialization parameter an output declaration may name")
            }
            if out.contains(where: { $0.0 == local }) {
                throw ReadError("XQST0110", "the serialization parameter \(local) is declared more than once")
            }
            var v = value
            if local == "cdata-section-elements" || local == "suppress-indentation" {
                var names: [String] = []
                for nm in value.unicodeScalars.split(whereSeparator: { Notes.isXMLSpace($0.value) }).map({ String($0) }) {
                    if nm.count > 1, nm.hasPrefix("Q{") {
                        names.append(nm)
                    } else if let (q, l) = splitColon(nm) {
                        if q.isEmpty {
                            names.append("Q{\(xqueryNS)}\(l)")
                        } else {
                            guard let u = lookup(ns, q) ?? lookup(xqxPredeclared, q) else {
                                throw ReadError("XPST0081", "the prefix \(q) is not bound")
                            }
                            names.append("Q{\(u)}\(l)")
                        }
                    } else {
                        names.append("Q{\(defaultElement ?? "")}\(nm)")
                    }
                }
                v = names.joined(separator: " ")
            }
            out.append((local, v))
        }
        return out.map { .pair(.str($0.0), .str($0.1)) }
    }

    /// The static checks of MODULE-DECLARATIONS this port makes.
    func checkModuleDeclarations(_ decls: [Sx], target: String?) throws {
        // XQST0070: a reserved prefix or namespace bound
        for (prefix, uri) in ns where prefix == "xml" || prefix == "xmlns"
            || uri == "http://www.w3.org/XML/1998/namespace" || uri == "http://www.w3.org/2000/xmlns/" {
            throw ReadError("XQST0070", "the prolog binds the prefix \(prefix) to \"\(uri)\", a reserved prefix or namespace")
        }
        // XQST0033: a prefix bound twice; a library's own prefix once more
        // when it imports its own namespace
        var bindings = ns
        if let target, let own = bindings.first {
            if decls.contains(where: { $0.isForm("import-module") && $0.items[1] == .str(own.0) && $0.items[2] == .str(target) }) {
                bindings.removeFirst()
            }
        }
        for (i, (prefix, _)) in bindings.enumerated() where bindings[(i + 1)...].contains(where: { $0.0 == prefix }) {
            throw ReadError("XQST0033", "the prolog binds the prefix \(prefix) more than once")
        }
        // XQST0047, XQST0088: module imports
        var imports = Set<String>()
        for d in decls where d.isForm("import-module") {
            if case .str(let u) = d.items[2] {
                if u.isEmpty { throw ReadError("XQST0088", "a module import's target namespace is the zero-length string") }
                if !imports.insert(u).inserted { throw ReadError("XQST0047", "two module imports of \(u)") }
            }
        }
        // XQST0049: two variables of one name
        let statics = Statics(namespaces: ns, defaultElementNamespace: "")
        var variables = Set<String>()
        for d in decls where d.isForm("variable") {
            let n = (try? statics.variableName(d.items[1])) ?? ""
            if !variables.insert(n).inserted { throw ReadError("XQST0049", "two variables named \(n)") }
        }
        if let target {
            // XQST0048: a library's variables in its target namespace
            for d in decls where d.isForm("variable") {
                let n = (try? statics.variableName(d.items[1])) ?? ""
                if !n.hasPrefix("Q{\(target)}") {
                    throw ReadError("XQST0048", "variable \(n) is not in the library's target namespace")
                }
            }
            // XQST0113: a library's context item declaration has no value
            for d in decls where d.isForm("context-item-decl") && d.getf(1, "value") != nil {
                throw ReadError("XQST0113", "a library module's context item declaration has a value")
            }
        }
        // XQST0034: two functions of one expanded name and arity
        var keys = Set<String>()
        for d in decls where d.isForm("function") {
            let uri: String, local: String
            switch d.items[1] {
            case .str(let l):
                (uri, local) = (defaultFunctionNamespace ?? fnURI, l)
            case .list(let v):
                local = v[1].string ?? ""
                switch v[0] {
                case .str(let q): uri = lookup(ns, q) ?? lookup(xqxPredeclared, q) ?? "prefix:\(q)"
                default: uri = v[0].items.count > 1 ? (v[0].items[1].string ?? "") : ""
                }
            default: continue
            }
            if let target, uri != target {
                throw ReadError("XQST0048", "function \(local) is not in the library's target namespace")
            }
            let arity = d.getf(2, "params")?.items.count ?? 0
            let k = "Q{\(uri)}\(local)#\(arity)"
            if !keys.insert(k).inserted { throw ReadError("XQST0034", "two functions \(k)") }
        }
    }
}

func supportedVersion(_ v: String) -> Bool {
    if v == "4.0" { return true }
    let parts = v.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2 else { return false }
    func num(_ s: Substring) -> UInt64? {
        !s.isEmpty && s.allSatisfy({ $0.isASCII && $0.isNumber }) ? UInt64(s) : nil
    }
    switch (num(parts[0]), num(parts[1])) {
    case (1?, 0?): return true
    case (3?, let m?): return m <= 1
    default: return false
    }
}

func encodingName(_ e: String) -> Bool {
    let s = Array(e.unicodeScalars)
    guard let first = s.first, first.isASCII, first.properties.isAlphabetic else { return false }
    return s.dropFirst().allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "." || $0 == "_" || $0 == "-") }
}

/// DEFAULT-COLLATION-URI: the URI resolved against the prolog's base URI,
/// refused (XQST0038) unless a collation this processor provides.
func resolveCollation(_ uri: String, _ base: String?) throws -> String {
    var resolved = uri
    if !uri.contains(":"), let base, let i = base.lastIndex(of: "/") {
        resolved = String(base[...i]) + uri
    }
    let known = resolved == "http://www.w3.org/2005/xpath-functions/collation/codepoint"
        || resolved == "http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive"
        || resolved == "http://www.w3.org/2010/09/qt-fots-catalog/collation/caseblind"
        || resolved.hasPrefix("http://www.w3.org/2013/collation/UCA")
    guard known else {
        throw ReadError("XQST0038", "default collation \"\(uri)\" is not among the statically known collations")
    }
    return resolved
}

/// PROLOG-SETTINGS-PLIST: the setters in their fixed order.
func prologSettingsPlist(_ setters: [Sx], _ baseURI: String?) throws -> Settings {
    func value(_ k: String) -> Sx { setters.first { $0.isForm(k) }?.items[1] ?? .nil }
    let schemas: [Sx] = setters.filter { $0.isForm("import-schema") }.map { .list([$0.items[1]] + $0.items[2].items) }
    var den: Sx = .nil, fixed: Sx = .nil
    for s in setters {
        if s.isForm("default-element-namespace") {
            den = s.items[1]
            fixed = s.items[2]
            break
        }
        if s.isForm("import-schema"), !s.items[3].isNil {
            den = s.items[1]
            break
        }
    }
    let dfs = setters.filter { $0.isForm("decimal-format") }.map { $0.items[1] }
    for (i, d) in dfs.enumerated() where dfs[(i + 1)...].contains(where: { $0.items.first == d.items.first }) {
        throw ReadError("XQST0111", "two decimal formats of one name in one prolog")
    }
    return [
        ("construction-mode", value("construction-mode")),
        ("import-schemas", Sx.listOrNil(schemas)),
        ("static-base-uri", baseURI.map { .str($0) } ?? .nil),
        ("default-collation", value("default-collation")),
        ("default-element-namespace", den),
        ("element-namespace-fixed", fixed),
        ("default-order-empty", value("default-order-empty")),
        ("copy-namespaces", value("copy-namespaces")),
        ("decimal-formats", Sx.listOrNil(dfs)),
    ]
}

let stampOrder = [
    "serialization-parameters", "construction-mode", "import-schemas", "static-base-uri", "default-collation",
    "default-order-empty", "element-namespace-fixed", "default-element-namespace", "decimal-formats",
    "copy-namespaces",
]

/// MODULE-EXPRESSION-STAMP.
func stamp(_ settings: Settings, _ ir: Sx) -> Sx {
    func get(_ k: String) -> Sx { settings.first { $0.0 == k }?.1 ?? .nil }
    var ir = ir
    for k in stampOrder.reversed() {
        let v: Sx
        if k == "element-namespace-fixed" {
            v = !get("default-element-namespace").isNil && !get(k).isNil ? .t : .nil
        } else {
            v = get(k)
        }
        if !v.isNil { ir = .form(k, [v, ir]) }
    }
    return ir
}

/// MODULE-DECLARATIONS' stamping of each declaration's expressions.
func stampDeclarations(_ settings: Settings, _ decls: [Sx]) -> [Sx] {
    decls.map { d in
        guard case .list(var v) = d else { return d }
        switch v.first {
        case .kw("function")?:
            var i = 2
            while i + 1 < v.count {
                if v[i] == .kw("body"), !v[i + 1].isNil { v[i + 1] = stamp(settings, v[i + 1]) }
                i += 2
            }
        case .kw("variable")? where v.count > 3:
            if !v[3].isNil { v[3] = stamp(settings, v[3]) }
        case .kw("context-item-decl")?:
            var i = 1
            while i + 1 < v.count {
                if v[i] == .kw("value"), !v[i + 1].isNil { v[i + 1] = stamp(settings, v[i + 1]) }
                i += 2
            }
        default: break
        }
        return .list(v)
    }
}

/// MAIN-MODULE-FORM.
func mainModuleForm(_ settings: Settings, _ decls: [Sx], _ body: Sx) -> Sx {
    let moduleWide: Set<String> = ["serialization-parameters", "construction-mode", "import-schemas"]
    let per = settings.filter { !moduleWide.contains($0.0) }
    let stampedDecls = stampDeclarations(per, decls)
    let stampedBody = stamp(per, body)
    let wide = settings.filter { moduleWide.contains($0.0) }
    let inner: Sx = stampedDecls.isEmpty
        ? stampedBody
        : .form("main-module", [.kw("prolog"), .list(stampedDecls), .kw("body"), stampedBody])
    return stamp(wide, inner)
}

/// The Unicode decimal digits whose value is zero (Nd), for zero-digit.
let zeroDigits: Set<UInt32> = [
    0x30, 0x660, 0x6F0, 0x7C0, 0x966, 0x9E6, 0xA66, 0xAE6, 0xB66, 0xBE6, 0xC66, 0xCE6, 0xD66, 0xDE6, 0xE50, 0xED0,
    0xF20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90, 0x1B50, 0x1BB0, 0x1C40, 0x1C50, 0xA620,
    0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0, 0xFF10, 0x104A0, 0x10D30, 0x11066, 0x110F0, 0x11136, 0x111D0,
    0x112F0, 0x11450, 0x114D0, 0x11650, 0x116C0, 0x11730, 0x118E0, 0x11950, 0x11C50, 0x11D50, 0x11DA0, 0x16A60,
    0x16AC0, 0x16B50, 0x1D7CE, 0x1D7D8, 0x1D7E2, 0x1D7EC, 0x1D7F6, 0x1E140, 0x1E2F0, 0x1E950, 0x1FBF0,
]

/// FN::DECIMAL-FORMAT-PICTURE-CLASH over the declaration's properties and
/// the defaults: a character two picture roles share.
func pictureClash(_ props: [(String, String)]) -> Unicode.Scalar? {
    func get(_ k: String, _ d: Unicode.Scalar) -> Unicode.Scalar {
        props.first { $0.0 == k }?.1.unicodeScalars.first ?? d
    }
    let zero = get("zero-digit", "0").value
    var chars: [Unicode.Scalar] = [get("decimal-separator", "."), get("exponent-separator", "e"),
                                   get("grouping-separator", ","), get("percent", "%"), get("per-mille", "\u{2030}"),
                                   get("digit", "#"), get("pattern-separator", ";")]
    chars += (0..<10).compactMap { Unicode.Scalar(zero + $0) }
    for (i, c) in chars.enumerated() where chars[(i + 1)...].contains(c) { return c }
    return nil
}
