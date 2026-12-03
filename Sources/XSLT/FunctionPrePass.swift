import Foundation
import XDM
import XPath

/// Phase 1 of compilation: find every `xsl:function` in the module
/// tree before a single expression is parsed.
///
/// A stylesheet's functions cannot be discovered while compiling it.
/// `xsl:include`/`xsl:import` compile a sub-module recursively to a
/// complete `Stylesheet`, and every expression in a module is parsed
/// during that module's own compile — so a call in the principal
/// module to a function declared in a module included AFTER it, or a
/// call in a library back into the module that included it, has no
/// declaration to resolve against at the moment it is parsed. With
/// resolution at parse that stops being a lookup order and becomes a
/// static error.
///
/// So the tree is walked twice: once here, reading only declarations,
/// and once by the compiler proper with the resulting space in hand.
/// Forward references, mutual recursion and cross-module calls then
/// all resolve for the same reason — the space is complete before any
/// body is parsed.
enum FunctionPrePass {

    struct Declaration {
        let name: QName
        let arity: Int
        /// Higher wins. Assigned by `precedence(of:)` below.
        let precedence: Int
        let element: any XDMNode
        let baseURI: String
        let staticNamespaces: [String: String]
        /// `override-extension-function="no"` (or the deprecated
        /// `override="no"`): the HOST's function of the same name and
        /// arity wins instead of this one.
        let overridesExtensionFunction: Bool
    }

    /// The reserved namespaces a stylesheet may not declare into
    /// (XTSE0080).
    static let reserved: Set<String> = FunctionSpace.reservedNamespaces

    /// Walk the module tree and collect declarations, in import
    /// precedence order.
    ///
    /// **Precedence is post-order, not one decrement per level.**
    /// XSLT 3.0 §3.11.3 orders a module's own imports among themselves
    /// — a later `xsl:import` has HIGHER precedence than an earlier one
    /// — which "importer's precedence − 1" cannot express. The
    /// conformance corpus says so in its own words: `import/import-0202`
    /// is "With two imports, precedence goes to the last one. Import
    /// precedence for templates matching foo (f imports g) is (high) h,
    /// f, g (low)", and `import/import-0401` gives a two-level tree as
    /// "Precedence (low) DBECA (high) per spec". Numbering the tree in
    /// post-order and counting upwards produces exactly that.
    static func collect(document: any XDMNode, baseURI: String,
                        resolve: StylesheetCompiler.ModuleResolver?) throws -> [Declaration] {
        var globals: Set<String>? = []
        return try collect(document: document, baseURI: baseURI, resolve: resolve, globals: &globals)
    }

    /// The same walk, also gathering GLOBALS: the name of every top-level
    /// xsl:variable and xsl:param in the module tree, as written — or nil
    /// when a module could not be read here, so the set is not known to
    /// be complete (`StaticVariables` then checks nothing).
    static func collect(document: any XDMNode, baseURI: String,
                        resolve: StylesheetCompiler.ModuleResolver?,
                        globals: inout Set<String>?) throws -> [Declaration] {
        var counter = 0
        return try collect(document: document, baseURI: baseURI, resolve: resolve,
                           counter: &counter, seen: [], globals: &globals)
    }

    private static func collect(document: any XDMNode, baseURI: String,
                                resolve: StylesheetCompiler.ModuleResolver?,
                                counter: inout Int,
                                seen: Set<String>,
                                globals: inout Set<String>?) throws -> [Declaration] {
        guard let root = document.children.first(where: { $0.nodeKind == .element }),
              root.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace
        else { return [] }                       // a simplified stylesheet has no functions

        var declarations: [Declaration] = []
        var mine: [Declaration] = []

        try StylesheetCompiler.forEachChild(of: root) { child in
            guard child.nodeKind == .element,
                  child.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace else { return }
            switch child.nodeName?.localName {
            case "include", "import":
                guard let href = try StylesheetCompiler.attribute(child, "href"),
                      let resolve else {            // the compiler reports this properly
                    globals = nil
                    return
                }
                let resolved = StylesheetCompiler.resolveModuleHref(href, against: baseURI)
                // A module that includes or imports itself, directly or
                // indirectly. Detected by resolved-URI identity, which
                // is the only identity available before the text is
                // read — and detected HERE because this walk reaches
                // the cycle before the compiler does.
                guard !seen.contains(resolved) else {
                    throw XSLTError.staticError(
                        child.nodeName?.localName == "import"
                            ? ErrorCode.XTSE0210 : ErrorCode.XTSE0180,
                        "stylesheet module \(resolved) includes or imports itself")
                }
                let text = try resolve(resolved)
                let sub = try XMLLoader.load(string: text)
                // an imported module is an import unit of its own for the
                // static scope's precedence rule (§9.6)
                if child.nodeName?.localName == "import" {
                    declarations += try StaticScope.current.importing {
                        try collect(document: sub, baseURI: resolved, resolve: resolve,
                                    counter: &counter, seen: seen.union([resolved]),
                                    globals: &globals)
                    }
                } else {
                    declarations += try collect(document: sub, baseURI: resolved, resolve: resolve,
                                                counter: &counter, seen: seen.union([resolved]),
                                                globals: &globals)
                }

            case "function":
                mine.append(try declaration(child, baseURI: baseURI))

            case "variable", "param":
                if let name = try StylesheetCompiler.attribute(child, "name") {
                    globals?.insert(name.trimmingCharacters(in: .whitespaces))
                }
                // Static ones are declared in tree order, for the shadow
                // attributes below them (see StaticScope).
                if try StaticScope.isStatic(child) {
                    try StylesheetCompiler.CompileContext.$moduleBaseURI.withValue(baseURI) {
                        _ = try StaticScope.current.declare(child)
                    }
                }

            default:
                return
            }
        }
        // This module's own declarations sit ABOVE everything it
        // included or imported, and each import block sat above the
        // one before it because the counter only ever goes up.
        counter += 1
        let precedence = counter
        return declarations + mine.map {
            Declaration(name: $0.name, arity: $0.arity, precedence: precedence,
                        element: $0.element, baseURI: $0.baseURI,
                        staticNamespaces: $0.staticNamespaces,
                        overridesExtensionFunction: $0.overridesExtensionFunction)
        }
    }

    private static func declaration(_ element: any XDMNode,
                                    baseURI: String) throws -> Declaration {
        guard let name = try StylesheetCompiler.attribute(element, "name") else {
            throw XSLTError.missingAttribute(element: "xsl:function", attribute: "name")
        }
        let namespaces = StylesheetCompiler.staticNamespaces(element)
        // XTSE0740 / XTSE0280, both in one place — see
        // NAMESPACEDCOMPONENTNAME. This pre-pass and the compiler
        // proper each read xsl:function/@name, so the rule was written
        // twice and both copies scanned for a `:'; `Q{f}text' has none
        // and is nonetheless in a namespace.
        let (uri, local, prefix) = try StylesheetCompiler.namespacedComponentName(
            name, namespaces: namespaces, element: "xsl:function")
        guard !reserved.contains(uri) else {
            throw XSLTError.staticError(
                ErrorCode.XTSE0080,
                "a stylesheet may not declare a function in the reserved namespace \(uri)")
        }
        let parameters = try StylesheetCompiler.children(of: element).filter {
            $0.nodeKind == .element && $0.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace
                && $0.nodeName?.localName == "param"
        }
        // XTSE0760: a function's parameter takes neither a select nor
        // content — its value comes from the call.
        for parameter in parameters {
            if try StylesheetCompiler.attribute(parameter, "select") != nil
                || StylesheetCompiler.children(of: parameter).contains(where: { $0.nodeKind == .element }) {
                throw XSLTError.staticError(
                    ErrorCode.XTSE0760,
                    "xsl:param of an xsl:function has a select or content")
            }
        }
        let override = try StylesheetCompiler.attribute(element, "override-extension-function")
            ?? StylesheetCompiler.attribute(element, "override")
        // `prefix ?? ""` — a URIQualifiedName HAS no prefix, and the
        // empty string is QName's own default for that, not a fallback
        // standing in for an unknown one.
        return Declaration(name: QName(namespaceURI: uri, localName: local,
                                       prefix: prefix ?? ""),
                           arity: parameters.count, precedence: 0, element: element,
                           baseURI: baseURI, staticNamespaces: namespaces,
                           overridesExtensionFunction: override != "no")
    }

    /// Group by (name, arity), keep the winners, and refuse a tie.
    ///
    /// XSLT 3.0 §10.3.1: two declarations of the same expanded name and
    /// arity at the same import precedence are XTSE0770 **unless a
    /// declaration of higher precedence exists** — the exception is the
    /// half a pre-pass gets wrong, because it is not enough to detect
    /// the clash: the winner has to be looked for first.
    static func winners(_ declarations: [Declaration]) throws -> [Declaration] {
        var byKey: [String: [Declaration]] = [:]
        for declaration in declarations {
            let key = "\(declaration.name.namespaceURI)#\(declaration.name.localName)"
                + "#\(declaration.arity)"
            byKey[key, default: []].append(declaration)
        }
        var result: [Declaration] = []
        for (_, group) in byKey {
            let highest = group.map(\.precedence).max() ?? 0
            let top = group.filter { $0.precedence == highest }
            guard top.count == 1 else {
                throw XSLTError.staticError(
                    ErrorCode.XTSE0770,
                    "two xsl:function declarations of \(top[0].name)#\(top[0].arity) "
                    + "at the same import precedence")
            }
            result.append(top[0])
        }
        // Deterministic order: the ids handed out below follow it, and
        // an id space that depended on dictionary iteration would be a
        // different space on every run.
        return result.sorted {
            ($0.precedence, $0.name.namespaceURI, $0.name.localName, $0.arity)
                < ($1.precedence, $1.name.namespaceURI, $1.name.localName, $1.arity)
        }
    }
}
