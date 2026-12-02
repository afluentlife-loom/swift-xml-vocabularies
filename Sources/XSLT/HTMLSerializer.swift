import Foundation
import XDM

/// The html and xhtml output methods (XSLT and XQuery Serialization 3.1
/// §7 and §6) — ONE writer for both, and for both sinks: it walks any
/// `XDMNode`, so a tree result and a piece result serialize through the
/// same code, which is what keeps their bytes equal. Each sink supplies
/// the one thing the protocol does not carry, a node's namespace
/// declarations (`declared`).
///
/// The two methods differ in a handful of places, each read off `xhtml`:
/// - markup: html writes start and end tags only (`<br>`, `<p></p>`), and
///   leaves `<` unescaped in attribute values and all text of script and
///   style (§7.1, §7.2); xhtml is XML, with an empty element minimized
///   only when it is expected to be empty (`<br />`, `<p></p>`, §6);
/// - the declaration: html has none (§7.4.5); xhtml has XML's;
/// - processing instructions end `>` in html (§7.3), `?>` in xhtml.
///
/// What both share: the meta element include-content-type adds to head
/// (§7.4.13, §6.1.14), URI escaping of URI attributes (§7.4.12, §6.1.13),
/// the HTML5 document type declaration (§7.4.6, §6.1.7), and recognizing
/// an element as an HTML element by its name without regard to case.
///
/// Not done, each a MAY or a SHOULD: indentation (indent="yes" permits
/// whitespace, it does not require any), XHTML prefix normalization, and
/// character entity references (every character is representable in
/// UTF-8, the only encoding written).
struct HTMLWriter {
    let parameters: SerializationParameters
    let declared: (any XDMNode) -> [(String, String)]
    var out = ""

    var xhtml: Bool { parameters.method == .xhtml }

    /// The REQUESTED HTML VERSION (§7.4.1): html-version, else (html
    /// method) version, else this serializer's default. For xhtml, only
    /// html-version counts — its `version` is the XML version — and
    /// absent means "below 5.0".
    let requested: Decimal

    init(parameters: SerializationParameters,
         declared: @escaping (any XDMNode) -> [(String, String)]) {
        self.parameters = parameters
        self.declared = declared
        let written = parameters.method == .xhtml ? parameters.htmlVersion
            : parameters.htmlVersion ?? SerializationParameters.defaultHTMLVersion
        requested = written.flatMap { Decimal(string: StylesheetCompiler.trimmed($0)) } ?? 0
    }

    var isHTML5: Bool { requested >= 5 }

    static let xhtmlNamespace = "http://www.w3.org/1999/xhtml"

    /// §7.1: HTML 4.0's elements with an EMPTY content model, and (§6)
    /// XHTML's.
    static let emptyContentModel: Set<String> = [
        "area", "base", "basefont", "br", "col", "embed", "frame", "hr", "img", "input",
        "isindex", "link", "meta", "param"]
    /// §7.1 / §6: HTML5's void elements. basefont, frame and isindex
    /// stay void at 5.0 too — the implementation-defined choice §7.1
    /// leaves, taken so that one name never changes kind with the version.
    static let voidElements: Set<String> = [
        "area", "base", "basefont", "br", "col", "embed", "frame", "hr", "img", "input",
        "isindex", "keygen", "link", "meta", "param", "source", "track", "wbr"]

    /// §7.2: attributes whose one allowed value is their own name, in the
    /// HTML 4.01 DTDs and HTML5.
    static let booleanAttributes: Set<String> = [
        "allowfullscreen", "async", "autofocus", "autoplay", "checked", "compact", "controls",
        "declare", "default", "defer", "disabled", "formnovalidate", "hidden", "inert",
        "ismap", "itemscope", "loop", "multiple", "muted", "nohref", "noresize", "noshade",
        "novalidate", "nowrap", "open", "playsinline", "readonly", "required", "reversed",
        "selected"]

    /// URI attributes (§7.4.12, by HTML 4.01's %URI; type), as
    /// element → attributes; "*" for those that are URIs wherever they
    /// appear.
    static let uriAttributes: [String: Set<String>] = [
        "*": ["href", "src", "action", "cite", "longdesc", "usemap", "background",
              "profile", "classid", "codebase", "formaction", "poster", "manifest"],
        "object": ["data"],
    ]

    /// Is ELEMENT serialized (html) or recognized (xhtml) as an HTML
    /// element? html §7.1: no namespace, or the XHTML namespace at 5.0.
    /// xhtml §6: the XHTML namespace, or no namespace at 5.0 (where the
    /// spec also asks for an HTML5 element name; any name is taken).
    func isHTMLElement(_ node: any XDMNode) -> Bool {
        let uri = node.nodeName?.namespaceURI ?? ""
        if xhtml { return uri == Self.xhtmlNamespace || (uri.isEmpty && isHTML5) }
        return uri.isEmpty || (isHTML5 && uri == Self.xhtmlNamespace)
    }

    private func localLower(_ node: any XDMNode) -> String {
        (node.nodeName?.localName ?? "").lowercased()
    }

    /// Expected to be empty: written with no end tag (html) or minimized
    /// (xhtml) when it has no children.
    private func isEmptyKind(_ node: any XDMNode) -> Bool {
        guard isHTMLElement(node) else { return false }
        // xhtml at 5.0: HTML5's void elements only — frame, isindex and
        // basefont are not (QT3 Serialization-xhtml-4; plan-0038 S5)
        if xhtml && isHTML5 && Self.notVoidInXHTML5.contains(localLower(node)) { return false }
        return (isHTML5 ? Self.voidElements : Self.emptyContentModel).contains(localLower(node))
    }

    static let notVoidInXHTML5: Set<String> = ["basefont", "frame", "isindex"]

    /// §6 (xhtml at 5.0): the namespaces whose elements are written
    /// without a prefix — "prefix normalization" (QT3 Serialization-xhtml-50).
    static let normalizedNamespaces: Set<String> = [
        xhtmlNamespace, "http://www.w3.org/2000/svg", "http://www.w3.org/1998/Math/MathML"]

    // MARK: - The document

    mutating func document(_ root: any XDMNode) throws {
        if xhtml { out += try Serializer.xmlDeclaration(parameters, root: root) }
        let doctype = documentType(root)
        guard !doctype.isEmpty, root.nodeKind == .document else {
            out += doctype
            write(root, inScope: [:], raw: false, indent: topIndent)
            return
        }
        var written = false
        for child in root.children {
            if !written && child.nodeKind == .element { out += doctype; written = true }
            write(child, inScope: [:], raw: false, indent: topIndent)
        }
    }

    /// §7.4.6 / §6.1.7: the parameters' document type declaration, else
    /// at 5.0 `<!DOCTYPE html>` when the first element is an html element
    /// with only whitespace before it.
    private func documentType(_ root: any XDMNode) -> String {
        if xhtml, parameters.doctypeSystem != nil {
            return Serializer.documentTypeDeclaration(parameters, root: root)
        }
        let children = root.nodeKind == .document ? root.children : [root]
        guard let first = children.first(where: { $0.nodeKind == .element }) else { return "" }
        if !xhtml, parameters.doctypeSystem != nil || parameters.doctypePublic != nil {
            var declaration = "<!DOCTYPE html"
            if let publicID = parameters.doctypePublic { declaration += " PUBLIC \"\(publicID)\"" }
            if let system = parameters.doctypeSystem {
                declaration += parameters.doctypePublic == nil ? " SYSTEM \"\(system)\"" : " \"\(system)\""
            }
            return declaration + ">\n"
        }
        guard isHTML5, parameters.doctypeSystem == nil, parameters.doctypePublic == nil || xhtml,
              isHTMLElement(first), localLower(first) == "html" else { return "" }
        let before = children.prefix { !$0.isSameNode(as: first) }
        guard before.allSatisfy({ $0.nodeKind != .text
                || $0.stringValue.allSatisfy({ " \t\r\n".contains($0) }) }) else { return "" }
        return "<!DOCTYPE \(xhtml ? first.nodeName?.localName ?? "html" : "html")>\n"
    }

    // MARK: - Nodes

    /// RAW: inside an HTML script or style element (html method), where
    /// text and attributes are not escaped (§7.1).
    /// The depth indentation starts at: 0 when indent=yes and the host
    /// asks the html methods to indent (`indentsHTML`), else nil.
    var topIndent: Int? { parameters.indent && parameters.indentsHTML ? 0 : nil }

    /// INDENT: the depth when indenting (nil when not), the xml method's
    /// rule — whitespace only into element-only content, never inside
    /// pre, textarea, script or style, or a suppress-indentation element.
    private mutating func write(_ node: any XDMNode, inScope: [String: String], raw: Bool,
                                indent: Int? = nil) {
        switch node.nodeKind {
        case .document:
            for child in node.children { write(child, inScope: inScope, raw: raw, indent: indent) }
        case .element:
            element(node, inScope: inScope, raw: raw, indent: indent)
        case .text:
            if let parent = node.parent, parameters.cdataSectionElements.contains(
                   SerializationParameters.expandedName(parent.nodeName)),
               xhtml || !isHTMLElement(parent) {
                out += Serializer.cdataSection(node.stringValue)
            } else if (node as? TreeNode)?.disableOutputEscaping == true {
                // §26.2: written as it is
                out += node.stringValue
            } else {
                out += escape(node.stringValue, attribute: false, raw: raw)
            }
        case .comment:
            out += "<!--\(node.stringValue)-->"
        case .processingInstruction:
            let target = node.nodeName?.localName ?? ""
            let data = node.stringValue
            let close = xhtml ? "?>" : ">"
            out += data.isEmpty ? "<?\(target)\(close)" : "<?\(target) \(data)\(close)"
        case .attribute, .namespace:
            break
        }
    }

    private mutating func element(_ node: any XDMNode, inScope: [String: String], raw: Bool,
                                  indent: Int? = nil) {
        let html = isHTMLElement(node)
        var name = node.nodeName ?? QName(localName: "")
        // §7.1: at 5.0 an XHTML-namespace element is written unprefixed,
        // with xmlns for its namespace unless already in scope.
        if !xhtml, html, isHTML5, name.namespaceURI == Self.xhtmlNamespace, !name.prefix.isEmpty {
            name = QName(namespaceURI: name.namespaceURI, localName: name.localName)
        }
        // §6: at 5.0 the xhtml method writes XHTML, SVG and MathML elements
        // unprefixed, their namespace the default
        let normalized = xhtml && isHTML5 && !name.prefix.isEmpty
            && Self.normalizedNamespaces.contains(name.namespaceURI)
        if normalized { name = QName(namespaceURI: name.namespaceURI, localName: name.localName) }
        out += "<\(name.lexicalForm)"
        var scope = inScope
        var needed: [(String, String)] = []
        // at 5.0 a prefix bound to a namespace whose elements are written
        // unprefixed is not declared unless an attribute needs it (QT3
        // Serialization-xhtml-50, Serialization-html-19c)
        for (prefix, uri) in declared(node).sorted(by: { $0.0 < $1.0 })
        where scope[prefix] != uri && prefix != "xml"
            && !(isHTML5 && !prefix.isEmpty
                 && (xhtml ? Self.normalizedNamespaces.contains(uri) : uri == Self.xhtmlNamespace)
                 && !node.attributes.contains { $0.nodeName?.prefix == prefix }) {
            // §7.1: a default namespace other than the element's own is
            // ignored by the html method on an HTML element.
            if !xhtml, html, prefix.isEmpty, uri != name.namespaceURI { continue }
            scope[prefix] = uri
            needed.append((prefix, uri))
        }
        Serializer.requireBinding(name, seen: &scope, needed: &needed)
        for attribute in node.attributes where !(attribute.nodeName?.prefix.isEmpty ?? true) {
            Serializer.requireBinding(attribute.nodeName, seen: &scope, needed: &needed)
        }
        for (prefix, uri) in needed {
            out += prefix.isEmpty ? " xmlns=\"" : " xmlns:\(prefix)=\""
            out += escape(uri, attribute: true, raw: false) + "\""
        }
        let local = localLower(node)
        let rawInside = raw || (!xhtml && html && (local == "script" || local == "style"))
        // a script's or style's own attributes are escaped as any are;
        // only its content is raw (QT3 Serialization-html-9)
        for attribute in node.attributes {
            self.attribute(attribute, of: node, html: html, raw: raw)
        }
        var children = node.children
        var addsMeta = false
        if html, local == "head", parameters.includeContentType {
            addsMeta = true
            children = children.filter { child in
                !(child.nodeKind == .element && isHTMLElement(child) && localLower(child) == "meta"
                  && child.attributes.contains { attribute in
                      attribute.nodeName?.namespaceURI == "" && attribute.nodeName?.localName.lowercased()
                        == "http-equiv" && StylesheetCompiler.trimmed(attribute.stringValue)
                        .lowercased() == "content-type" })
            }
        }
        if children.isEmpty && !addsMeta {
            if !html {
                // An XML island (html): XML. A non-HTML element (xhtml): a
                // start and an end tag, as for an HTML element not expected
                // to be empty (§6; QT3 Serialization-xhtml-23)
                out += xhtml ? "></\(name.lexicalForm)>" : "/>"
            } else if isEmptyKind(node) {
                out += xhtml ? " />" : ">"
            } else {
                out += "></\(name.lexicalForm)>"
            }
            return
        }
        out += ">"
        if addsMeta {
            let meta = xhtml && !name.prefix.isEmpty ? "\(name.prefix):meta" : "meta"
            out += "<\(meta) http-equiv=\"Content-Type\" content=\""
                + escape("\(parameters.effectiveMediaType); charset=UTF-8", attribute: true, raw: false)
                + (xhtml ? "\" />" : "\">")
        }
        // suppress-indentation's names compare by local name without case,
        // as HTML's do (QT3 Serialization-html-57: `math:MROW')
        let keepsWhitespace = ["pre", "textarea", "script", "style"].contains(local)
            || parameters.suppressIndentation.contains { name in
                let tail = name.split(separator: "}").last.map(String.init) ?? name
                return (tail.split(separator: ":").last.map(String.init) ?? tail).lowercased() == local
            }
        // only element-only content is indented: a PI or comment child is
        // content as text is (QT3 Serialization-html-58)
        let indentHere = indent != nil && !rawInside && !keepsWhitespace
            && children.allSatisfy { $0.nodeKind == .element }
        let childIndent = keepsWhitespace ? nil : (indentHere ? indent.map { $0 + 1 } : indent)
        for child in children {
            if indentHere, let depth = indent { out += "\n" + String(repeating: "  ", count: depth + 1) }
            write(child, inScope: scope, raw: rawInside, indent: childIndent)
        }
        if indentHere, let depth = indent { out += "\n" + String(repeating: "  ", count: depth) }
        out += "</\(name.lexicalForm)>"
    }

    private mutating func attribute(_ attribute: any XDMNode, of element: any XDMNode,
                                    html: Bool, raw: Bool) {
        let name = attribute.nodeName ?? QName(localName: "")
        var value = attribute.stringValue
        let plain = html && name.namespaceURI.isEmpty
        let local = name.localName.lowercased()
        // §7.2: a boolean attribute whose value is its name, minimized.
        if !xhtml, plain, Self.booleanAttributes.contains(local), value.lowercased() == local {
            out += " \(name.lexicalForm)"
            return
        }
        if plain, parameters.escapeURIAttributes,
           (Self.uriAttributes["*"]!.contains(local)
            || (Self.uriAttributes[localLower(element)]?.contains(local) ?? false)) {
            value = Self.escapeURI(value)
        }
        out += " \(name.lexicalForm)=\""
        out += escape(value, attribute: true, raw: raw, htmlAttribute: !xhtml && html)
        out += "\""
    }

    /// §7.4.12: "URI escaping ... deliberately confined to non-ASCII
    /// characters": each character outside x20–x7E as %HH of its UTF-8
    /// bytes, as fn:escape-html-uri does (F&O 3.1 §6.4).
    static func escapeURI(_ value: String) -> String {
        var out = ""
        for scalar in value.unicodeScalars {
            if scalar.value >= 0x20 && scalar.value <= 0x7E {
                out.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { out += String(format: "%%%02X", byte) }
            }
        }
        return out
    }

    /// Escaping with the character map applied first (a mapped character
    /// is written as its replacement, unescaped). RAW (script and style,
    /// html method) escapes nothing. HTMLATTRIBUTE (§7.2): `<` is not
    /// escaped, nor `&` before `{`.
    private func escape(_ string: String, attribute: Bool, raw: Bool,
                        htmlAttribute: Bool = false) -> String {
        var out = ""
        out.reserveCapacity(string.count)
        let characters = Array(string)
        for (index, character) in characters.enumerated() {
            if let replacement = parameters.characterMap[character] { out += replacement; continue }
            if raw { out.append(character); continue }
            switch character {
            case "&":
                if htmlAttribute, index + 1 < characters.count, characters[index + 1] == "{" {
                    out += "&"
                } else {
                    out += "&amp;"
                }
            case "<": out += htmlAttribute ? "<" : "&lt;"
            case ">": out += htmlAttribute ? ">" : "&gt;"
            case "\"" where attribute: out += "&quot;"
            default: out.append(character)
            }
        }
        return out
    }
}
