import XDM
import XPath

/// XPath 3.1 §2.1.1 / XSLT 3.0 §9.9: a variable reference names a binding
/// in scope where the expression is WRITTEN, or it is the static error
/// XPST0008. THE ONE CHECK, made by `StylesheetCompiler.parse(_:on:)` and
/// `pattern(_:on:)` — the doors every expression and pattern written on a
/// stylesheet element comes through — so a reference to nothing is refused when the stylesheet
/// compiles, not only when (and if) the expression runs.
///
/// In scope at an element: every global (the pre-pass's
/// `CompileContext.globalVariables`), every xsl:variable and xsl:param
/// that is a preceding sibling of the element or of one of its ancestors
/// (§9.9: "the following siblings of the variable-binding element and
/// their descendants" — template, function and iterate parameters
/// included), `$value` inside an accumulator rule, and `$err:*` inside
/// xsl:catch. When the globals could not be gathered whole, nothing is
/// checked: a false XPST0008 would refuse a correct stylesheet.
///
/// ▶ Before this, Schematron's let-reference-undefined cases compiled and
/// failed at run time (or, for the one whose reference never runs, passed
/// as valid) where the schema is in error.
enum StaticVariables {

    /// FREE are the variables an expression or pattern written on
    /// ELEMENT references.
    static func check(_ free: Set<String>, on element: any XDMNode) throws {
        guard !free.isEmpty,
              let globals = StylesheetCompiler.CompileContext.globalVariables else { return }
        let visible = globals.union(locals(at: element))
        for name in free.sorted() where !visible.contains(name) && !implicit(name, at: element) {
            throw XSLTError.staticError(.XPST0008, "the variable $\(name) is not declared in scope")
        }
    }

    /// The variable-binding siblings that precede ELEMENT and each of its
    /// ancestors, below the module's root (whose children are globals).
    static func locals(at element: any XDMNode) -> Set<String> {
        var names: Set<String> = []
        var node = element
        while let parent = node.parent, parent.parent?.nodeKind != .document,
              parent.nodeKind == .element {
            for sibling in parent.children {
                if sibling.isSameNode(as: node) { break }
                if sibling.nodeKind == .element,
                   sibling.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace,
                   ["variable", "param"].contains(sibling.nodeName?.localName ?? ""),
                   let name = sibling.attributes.first(where: {
                       $0.nodeName?.localName == "name" && ($0.nodeName?.namespaceURI ?? "").isEmpty
                   })?.stringValue {
                    names.insert(name.trimmingCharacters(in: .whitespaces))
                }
            }
            node = parent
        }
        return names
    }

    /// The bindings XSLT makes without a declaration.
    static func implicit(_ name: String, at element: any XDMNode) -> Bool {
        var node: (any XDMNode)? = element
        while let here = node, here.nodeKind == .element {
            if here.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace {
                switch here.nodeName?.localName {
                case "accumulator-rule" where name == "value": return true
                case "catch" where name.hasPrefix("err:"): return true
                default: break
                }
            }
            node = here.parent
        }
        return false
    }
}
