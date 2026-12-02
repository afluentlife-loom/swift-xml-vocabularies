import Foundation
import XDM
import XPath

/// Turns a result tree into text.
///
/// Serialisation is a SEPARATE step from transformation, in the spec
/// (XSLT §5 vs the Serialisation spec) and here: `Transformer.run`
/// returns a tree, and callers who want to keep querying it never
/// come through this file. The CL engine draws the same line and for
/// the same reason — `xsl:output` is a set of parameters advisory to
/// a serialiser, not something the transform obeys.
/// The serialization parameters (Serialization 3.1 §3) this serializer
/// reads — xsl:output's, for the xml, text, html and xhtml methods (the
/// last two in `HTMLWriter`). A VALUE, so a
/// caller may build one by hand as well as take a stylesheet's.
public struct SerializationParameters {
    /// `standalone` (§3, the XML method §4): yes / no write a standalone
    /// document declaration; omit, the default, writes none. `true` /
    /// `1` and `false` / `0` are read as yes and no where the parameter
    /// is read (the compiler, for xsl:output); here there are three.
    public enum Standalone: String { case yes, no, omit }

    public var method: Stylesheet.OutputMethod
    public var omitXMLDeclaration: Bool
    public var standalone: Standalone
    /// The XML version the declaration names (`version`, default 1.0).
    public var version: String
    /// `doctype-system` / `doctype-public`: a document type declaration
    /// before the first element (§4, XML_DOCTYPE); public is ignored
    /// without system.
    public var doctypeSystem: String?
    public var doctypePublic: String?
    public var characterMap: [Character: String]
    /// Whether a newline follows the XML declaration — NOT a Serialization
    /// 3.1 parameter (no xsl:output attribute sets it), a host option, read
    /// in one place (`Serializer.xmlDeclaration`). The spec leaves the
    /// whitespace there to the serializer; this one has always written a
    /// newline, which stays the default so every byte-compared result keeps
    /// its bytes. Saxon writes none: a caller comparing against Saxon sets
    /// it false (the Benchmarks real workload does), so one oracle's habit
    /// is one flag, not a fork of the serializer. No effect when the
    /// declaration is omitted.
    public var newlineAfterXMLDeclaration: Bool
    /// Serialization 3.1 §5.1.6, undeclare-prefixes: "no" (the default)
    /// writes no prefix undeclaration (`xmlns:p=""`); a child that
    /// lacks a namespace its parent has simply inherits it in the output
    /// (QT3 serialize-xml-036b/136; plan-0026 S4).
    public var undeclarePrefixes = false

    /// The REQUESTED HTML VERSION as written (Serialization 3.1 §7.4.1):
    /// html-version, or for the html method `version`; nil is absent.
    public var htmlVersion: String?
    /// `media-type` (§3); nil is the method's default (`effectiveMediaType`).
    public var mediaType: String?
    /// `include-content-type` (§7.4.13, §6.1.14), default yes.
    public var includeContentType: Bool = true
    /// `escape-uri-attributes` (§7.4.12, §6.1.13), default yes.
    public var escapeURIAttributes: Bool = true
    /// `cdata-section-elements` (§5.1.5): expanded names, as
    /// `expandedName` spells them ("local", or "Q{uri}local").
    public var cdataSectionElements: Set<String> = []
    /// `indent` (§5.1.4), default no: the xml method indents element-only
    /// content (`writeXML`), and the declaration's newline may be ADDED
    /// before a result that starts with text (`xmlDeclaration`).
    public var indent = false
    /// `suppress-indentation` (§5.1.4): expanded names, as
    /// `expandedName` spells them, whose content is not indented.
    public var suppressIndentation: Set<String> = []
    /// Whether the html and xhtml methods indent too when `indent` is yes
    /// — a MAY, done for fn:serialize and a query's output (plan-0038 S5)
    /// and for a stylesheet's output definitions (plan-0042 S2: the W3C
    /// XSLT 3.0 survey +3, 0 lost); off for a caller that builds its own
    /// parameters.
    public var indentsHTML = false

    /// THE DEFAULT requested HTML version of the html method. XSLT 3.0
    /// §26.1 makes html-version's default implementation-defined; this
    /// is the one place it is chosen. 5.0: the current HTML, the void
    /// elements and `<!DOCTYPE html>` of HTML5.
    public static let defaultHTMLVersion = "5.0"

    /// The media type a meta element names: the parameter, else text/html
    /// for both HTML methods (Serialization 3.1 §6.1.14 recommends one of
    /// XHTML's registered types; text/html is the one every user agent
    /// reads the charset of), else text/plain or text/xml.
    public var effectiveMediaType: String {
        if let mediaType { return mediaType }
        switch method {
        case .html, .xhtml: return "text/html"
        case .text: return "text/plain"
        case .xml: return "text/xml"
        }
    }

    /// A name as `cdataSectionElements` holds it.
    public static func expandedName(_ name: QName?) -> String {
        guard let name else { return "" }
        return name.namespaceURI.isEmpty ? name.localName : "Q{\(name.namespaceURI)}\(name.localName)"
    }

    public init(method: Stylesheet.OutputMethod = .xml, omitXMLDeclaration: Bool = false,
                standalone: Standalone = .omit, version: String = "1.0",
                doctypeSystem: String? = nil, doctypePublic: String? = nil,
                characterMap: [Character: String] = [:],
                newlineAfterXMLDeclaration: Bool = true) {
        self.method = method
        self.omitXMLDeclaration = omitXMLDeclaration
        self.standalone = standalone
        self.version = version
        self.doctypeSystem = doctypeSystem
        self.doctypePublic = doctypePublic
        self.characterMap = characterMap
        self.newlineAfterXMLDeclaration = newlineAfterXMLDeclaration
    }
}

public enum Serializer {

    public static func serialize(_ node: TreeNode,
                                 method: Stylesheet.OutputMethod,
                                 characterMap: [Character: String] = [:]) -> String {
        // The method-only door predates the parameters and keeps its
        // output: a declaration, never a standalone one, so never SEPM0009.
        try! serialize(node, parameters: SerializationParameters(method: method,
                                                                characterMap: characterMap))
    }

    /// NODE serialized under PARAMETERS — a stylesheet's
    /// (`compiled.serialization`) or a caller's. Throws the serialization
    /// errors the parameters can raise (SEPM0009).
    public static func serialize(_ node: TreeNode,
                                 parameters: SerializationParameters) throws -> String {
        switch parameters.method {
        case .html, .xhtml:
            var writer = HTMLWriter(parameters: parameters) { node in
                (node as? TreeNode)?.namespaceDeclarations.map { ($0.key, $0.value) } ?? []
            }
            try writer.document(node)
            return writer.out
        case .text:
            // No markup, so the whole output is character data.
            return applying(parameters.characterMap, to: textValue(node))
        case .xml:
            var out = try xmlDeclaration(parameters, root: node)
            let doctype = documentTypeDeclaration(parameters, root: node)
            let cdata = parameters.cdataSectionElements
            let indent: Int? = parameters.indent ? 0 : nil
            guard !doctype.isEmpty, node.nodeKind == .document else {
                out += doctype
                try writeXML(node, into: &out, inScope: [:], version: parameters.version,
                             map: parameters.characterMap, cdata: cdata, indent: indent,
                             undeclare: parameters.undeclarePrefixes,
                             suppress: parameters.suppressIndentation)
                return out
            }
            var written = false
            for (index, child) in node.childNodes.enumerated() {
                if indent != nil, index > 0 { out += "\n" }
                if !written && child.nodeKind == .element { out += doctype; written = true }
                try writeXML(child, into: &out, inScope: [:], version: parameters.version,
                             map: parameters.characterMap, cdata: cdata, indent: indent,
                             undeclare: parameters.undeclarePrefixes,
                             suppress: parameters.suppressIndentation)
            }
            return out
        }
    }

    /// THE XML DECLARATION, for both sinks' serializers (the tree's
    /// above, the pieces' below): the one place `omit-xml-declaration`,
    /// `standalone` and `version` are read, and the parameters' refusals
    /// are raised, before a byte of ROOT is written.
    ///
    /// Serialization 3.1 §4 (the XML output method): "If the standalone
    /// parameter has one of the values yes, true, 1, no, false or 0, the
    /// XML declaration MUST include a standalone document declaration
    /// with the same value ... If the standalone parameter has the value
    /// omit, the XML declaration MUST NOT include a standalone document
    /// declaration". [err:SEPM0009]: "It is an error if the
    /// omit-xml-declaration parameter has the value yes, true or 1, and
    /// the standalone attribute has a value other than omit; or the
    /// version parameter has a value other than 1.0 and the
    /// doctype-system parameter is specified." [err:SEPM0004]: "It is an
    /// error to specify the doctype-system parameter, or to specify the
    /// standalone parameter with a value other than omit, if the instance
    /// of the data model contains text nodes or multiple element nodes as
    /// children of the root node." (The serializer "MUST either signal the
    /// error, or recover by ignoring the request"; this one signals.)
    ///
    /// The trailing newline is this serializer's, not the spec's: Saxon
    /// writes none, which is one byte of every difference against it —
    /// so it is `parameters.newlineAfterXMLDeclaration` (default true).
    /// Never before a result that STARTS WITH TEXT unless indent=yes,
    /// though: there it is content. With indent=no "the serializer MUST
    /// NOT" leave whitespace
    /// in the reconstructed tree that the result tree did not have
    /// (Serialization 3.1 §2, §5.1.4), and a text result "1234" came back
    /// as "\n1234" (initial-function-002, static-001: plan-0028 S3).
    static func xmlDeclaration(_ parameters: SerializationParameters,
                               root: any XDMNode) throws -> String {
        if parameters.omitXMLDeclaration {
            guard parameters.standalone == .omit else {
                throw XDMError(.SEPM0009,
                    "omit-xml-declaration=\"yes\" with standalone=\"\(parameters.standalone.rawValue)\": "
                    + "a standalone declaration needs the XML declaration it is part of")
            }
            if parameters.version != "1.0", parameters.doctypeSystem != nil {
                throw XDMError(.SEPM0009,
                    "omit-xml-declaration=\"yes\" with version=\"\(parameters.version)\" and "
                    + "doctype-system: an XML \(parameters.version) document needs its declaration")
            }
        }
        if parameters.standalone != .omit || parameters.doctypeSystem != nil, root.nodeKind == .document {
            let children = root.children
            if children.contains(where: { $0.nodeKind == .text })
                || children.filter({ $0.nodeKind == .element }).count > 1 {
                throw XDMError(.SEPM0004,
                    (parameters.doctypeSystem != nil ? "doctype-system" : "standalone")
                    + " with a result whose root has text or more than one element as children")
            }
        }
        if parameters.omitXMLDeclaration { return "" }
        let standalone = parameters.standalone == .omit
            ? "" : " standalone=\"\(parameters.standalone.rawValue)\""
        let startsWithText = root.nodeKind == .text
            || (root.nodeKind == .document && root.children.first?.nodeKind == .text)
        return "<?xml version=\"\(parameters.version)\" encoding=\"UTF-8\"\(standalone)?>"
            + (parameters.newlineAfterXMLDeclaration && (parameters.indent || !startsWithText)
               ? "\n" : "")
    }

    /// The document type declaration (§4, XML_DOCTYPE): "If the
    /// doctype-system parameter is specified, the XML output method MUST
    /// output a document type declaration immediately before the first
    /// element. The name following <!DOCTYPE MUST be the name of the first
    /// element ... If the doctype-public parameter is also specified, then
    /// ... PUBLIC followed by the public identifier and then the system
    /// identifier; otherwise ... SYSTEM followed by the system identifier.
    /// The internal subset MUST be empty." Empty when there is no
    /// doctype-system or no element.
    static func documentTypeDeclaration(_ parameters: SerializationParameters,
                                        root: any XDMNode) -> String {
        guard let system = parameters.doctypeSystem else { return "" }
        let first = root.nodeKind == .element ? root
            : root.children.first { $0.nodeKind == .element }
        guard let name = first?.nodeName?.lexicalForm else { return "" }
        let identifiers = parameters.doctypePublic.map { "PUBLIC \"\($0)\" \"\(system)\"" }
            ?? "SYSTEM \"\(system)\""
        return "<!DOCTYPE \(name) \(identifiers)>\n"
    }

    /// Apply a character map to CHARACTER DATA (§20.1).
    ///
    /// Only to text and attribute values — never to markup. The first
    /// draft mapped the finished string, which turned `encoding` into
    /// `en[C]oding` and `<doc>` into `<do[C]>`: a map maps the
    /// document's characters, not the serialiser's.
    private static func applying(_ map: [Character: String], to text: String) -> String {
        guard !map.isEmpty else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        for character in text {
            if let replacement = map[character] { out += replacement }
            else { out.append(character) }
        }
        return out
    }

    /// One node as XML, with no declaration — for showing a SUBTREE
    /// rather than a document.
    ///
    /// The full `serialize` above emits an XML declaration because a
    /// serialised document has one. A pane showing the node under the
    /// cursor is not a document, and the declaration there is a line
    /// of noise on every selection.
    ///
    /// In-scope namespaces are re-declared on the fragment's root
    /// rather than assumed: a fragment lifted out of its ancestors
    /// carries no bindings from them, and the point of showing it is
    /// that it can be read — or pasted — on its own.
    public static func fragment(_ node: TreeNode) -> String {
        var out = ""
        // Not a document, so no version: every control character is
        // written as the reference XML 1.1 allows, and nothing is refused.
        try! writeXML(node, into: &out, inScope: [:], version: "1.1")
        return out
    }

    /// `method="text"` — the string value of the result tree, with no
    /// markup at all. Not "the XML with tags stripped": elements
    /// contribute nothing themselves, only their text descendants.
    private static func textValue(_ node: TreeNode) -> String {
        switch node.nodeKind {
        case .text:
            return node.characterContent
        case .document, .element:
            return node.childNodes.map(textValue).joined()
        default:
            return ""
        }
    }

    /// Namespace fixup for one NAME, shared by both writers (tree and
    /// pieces), which had a copy each: append to NEEDED the binding NAME
    /// requires when SEEN (in scope at this element) does not already
    /// make it.
    ///
    /// An unprefixed name in NO namespace needs the default namespace
    /// UNDECLARED (`xmlns=""`) when an ancestor declared one — otherwise
    /// it serializes into that namespace and reads back as a different
    /// name. Both copies skipped every no-namespace name, which went
    /// unseen while copies carried the declarations themselves;
    /// xsl:copy with copy-namespaces="no" was the first producer of an
    /// element that relies on the fixup for it.
    static func requireBinding(_ name: QName?, seen: inout [String: String],
                               needed: inout [(String, String)]) {
        guard let name else { return }
        if name.namespaceURI.isEmpty, (seen[name.prefix] ?? "").isEmpty { return }
        // `xml` is bound in every document without a declaration
        // and MUST NOT be declared (XML Names §3). It only became
        // visible here when the loader started resolving the
        // prefix properly, and `xml:space="preserve"` is on every
        // other w:t in a Word document — 381 pointless
        // declarations in one file.
        if name.prefix == "xml" { return }
        if seen[name.prefix] == name.namespaceURI { return }
        seen[name.prefix] = name.namespaceURI
        // A prefix is declared at most once on an element (XML 1.0 §3.1,
        // WFC: Unique Att Spec; Namespaces in XML 1.0 §6.3). When a
        // declaration the element CARRIES binds the prefix the name needs
        // to another URI, the tree breaks XDM 3.1 §3.3.3 ("the prefix must
        // be one that has a binding to the namespace URI of the element
        // name"), and the name's binding is written in its place, so the
        // output is XML and the name reads back as itself. Written twice,
        // as it was, no XML parser reads the output at all.
        if let declared = needed.firstIndex(where: { $0.0 == name.prefix }) {
            needed[declared].1 = name.namespaceURI
        } else {
            needed.append((name.prefix, name.namespaceURI))
        }
    }

    /// The namespaces NODE must declare: those its own name and its
    /// attributes' names use, minus whatever an ancestor already bound
    /// to the same URI.
    private static func undeclaredNamespaces(
        of node: TreeNode, inScope: [String: String], undeclare: Bool) -> [(String, String)] {
        var needed: [(String, String)] = []
        var seen = inScope
        func require(_ name: QName?) { requireBinding(name, seen: &seen, needed: &needed) }
        // Declarations the element CARRIES — copied from a literal
        // result element (§11.1) — as well as the ones its names
        // need. A prefix bound identically by an ancestor is still
        // skipped, since repeating it changes nothing.
        for (prefix, uri) in node.namespaceDeclarations.sorted(by: { $0.key < $1.key })
        where seen[prefix] != uri && prefix != "xml" && (undeclare || prefix.isEmpty || !uri.isEmpty) {
            seen[prefix] = uri
            needed.append((prefix, uri))
        }
        require(node.nodeName)
        // An unprefixed ATTRIBUTE is in no namespace — never in the
        // default one — so an attribute cannot need a default
        // declaration, only a prefixed one.
        for attribute in node.attributeNodes where !(attribute.nodeName?.prefix.isEmpty ?? true) {
            require(attribute.nodeName)
        }
        return needed
    }

    /// CDATA: the cdata-section-elements names (§5.1.5); INCDATA, whether
    /// NODE's parent is one of them.
    /// INDENT is the depth when indent="yes" (nil when no), the CL engine's
    /// rule (dom/piece-xml.lisp %INDENTABLE-P, %PUT-NEWLINE-INDENT):
    /// whitespace goes only into ELEMENT-ONLY content — a newline and two
    /// spaces per level before each child and before the end tag — since
    /// "adding whitespace around a text node changes the data"; never
    /// inside a cdata-section element or under xml:space="preserve"
    /// (Serialization 3.1 §5.1.4); and a newline between the document's
    /// own children (plan-0028 S3). UNDECLARE is undeclare-prefixes
    /// (§5.1.6, plan-0026); the two are independent.
    private static func writeXML(_ node: TreeNode, into out: inout String,
                                 inScope: [String: String], version: String,
                                 map: [Character: String] = [:],
                                 cdata: Set<String> = [], inCDATA: Bool = false,
                                 indent: Int? = nil, undeclare: Bool = false,
                                 suppress: Set<String> = []) throws {
        switch node.nodeKind {
        case .document:
            for (index, child) in node.childNodes.enumerated() {
                if indent != nil, index > 0 { out += "\n" }
                try writeXML(child, into: &out, inScope: inScope, version: version, map: map, cdata: cdata,
                             indent: indent, undeclare: undeclare, suppress: suppress)
            }

        case .element:
            let name = qualifiedName(node)
            out += "<\(name)"
            // Namespace declarations. Without these the serializer
            // emitted `<x:out>` with the prefix bound to nothing —
            // not a different-but-valid serialization, just XML that
            // does not parse back. Declarations already in scope from
            // an ancestor are not repeated.
            for (prefix, uri) in undeclaredNamespaces(of: node, inScope: inScope, undeclare: undeclare) {
                out += prefix.isEmpty ? " xmlns=\"" : " xmlns:\(prefix)=\""
                out += try escape(uri, inAttribute: true, version: version) + "\""
            }
            for attribute in node.attributeNodes {
                out += " \(qualifiedName(attribute))=\""
                out += try escape(attribute.characterContent, inAttribute: true, version: version, map: map)
                out += "\""
            }
            if node.childNodes.isEmpty {
                // An empty element serialises as `<empty/>`, which is
                // the measured oracle answer, not a style preference.
                out += "/>"
            } else {
                out += ">"
                var childScope = inScope
                for (prefix, uri) in undeclaredNamespaces(of: node, inScope: inScope, undeclare: undeclare) {
                    childScope[prefix] = uri
                }
                let childrenInCDATA = !cdata.isEmpty
                    && cdata.contains(SerializationParameters.expandedName(node.nodeName))
                let preserved = node.attributeNodes.contains {
                    $0.nodeName?.localName == "space"
                        && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace"
                        && $0.characterContent.trimmingCharacters(in: .whitespaces) == "preserve"
                }
                // suppress-indentation: nothing added inside the element
                let suppressed = !suppress.isEmpty
                    && suppress.contains(SerializationParameters.expandedName(node.nodeName))
                let indentHere = indent != nil && !childrenInCDATA && !preserved && !suppressed
                    && !node.childNodes.contains { $0.nodeKind == .text }
                let childIndent = preserved || suppressed ? nil : (indentHere ? indent.map { $0 + 1 } : indent)
                for child in node.childNodes {
                    if indentHere, let depth = indent {
                        out += "\n" + String(repeating: "  ", count: depth + 1)
                    }
                    try writeXML(child, into: &out, inScope: childScope, version: version, map: map,
                             cdata: cdata, inCDATA: childrenInCDATA, indent: childIndent,
                             undeclare: undeclare, suppress: suppress)
                }
                if indentHere, let depth = indent {
                    out += "\n" + String(repeating: "  ", count: depth)
                }
                out += "</\(name)>"
            }

        case .text:
            if node.disableOutputEscaping {
                // §26.2: written as it is
                out += node.characterContent
            } else {
                out += inCDATA ? cdataSection(node.characterContent)
                    : try escape(node.characterContent, inAttribute: false, version: version, map: map)
            }

        case .comment:
            out += "<!--\(node.characterContent)-->"

        case .processingInstruction:
            // The space between target and data is REQUIRED by XML when
            // there is data — without it `<?php echo?>` serialised as
            // `<?phpecho?>`, which reparses as a PI named "phpecho".
            let target = node.nodeName?.localName ?? ""
            let data = node.characterContent
            out += data.isEmpty ? "<?\(target)?>" : "<?\(target) \(data)?>"

        case .attribute, .namespace:
            break     // reached only via their element
        }
    }

    /// TEXT as a CDATA section (Serialization 3.1 §5.1.5): `]]>` closes
    /// one section after `]]` and opens the next before `>`. No character
    /// map applies inside (§11). Empty text writes nothing.
    static func cdataSection(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        return "<![CDATA[" + text.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>") + "]]>"
    }

    /// `QName.lexicalForm` already answers this — prefix included when
    /// there is one. Re-deriving it here was a first draft, and the
    /// kind of duplication that drifts: the QName type exists to be
    /// the authority on how a name is spelled.
    private static func qualifiedName(_ node: TreeNode) -> String {
        node.nodeName?.lexicalForm ?? ""
    }

    /// Character data as the XML method writes it — the tree writer's
    /// door to `escapeCharacterData`, which the piece writer shares.
    private static func escape(_ string: String, inAttribute: Bool, version: String,
                               map: [Character: String] = [:]) throws -> String {
        try escapeCharacterData(string, inAttribute: inAttribute, version: version, map: map)
    }
}

// MARK: - The piece writer

extension Serializer {
    /// Serialise a piece document to the SAME BYTES the tree writer
    /// produces for the same transform — the property the mode
    /// differential enforces across the whole corpus. Content comes
    /// straight off the buffers; names come from the intern table
    /// (each materialised once per DISTINCT name, which is the
    /// low-entropy point).
    public static func serialize(_ node: PieceNode,
                                 method: Stylesheet.OutputMethod,
                                 characterMap: [Character: String] = [:]) -> String {
        try! serialize(node, parameters: SerializationParameters(method: method,
                                                                characterMap: characterMap))
    }

    public static func serialize(_ node: PieceNode,
                                 parameters: SerializationParameters) throws -> String {
        switch parameters.method {
        case .html, .xhtml:
            var writer = HTMLWriter(parameters: parameters) { node in
                guard let piece = node as? PieceNode else { return [] }
                return piece.document.namespaceDeclarations[Int32(piece.index)]?
                    .map { ($0.prefix, $0.uri) } ?? []
            }
            try writer.document(node)
            return writer.out
        case .text:
            return applyMap(parameters.characterMap, to: node.stringValue)
        case .xml:
            var out = try xmlDeclaration(parameters, root: node)
            let doctype = documentTypeDeclaration(parameters, root: node)
            let cdata = parameters.cdataSectionElements
            guard !doctype.isEmpty, node.nodeKind == .document else {
                out += doctype
                try writePiece(node, into: &out, inScope: [:], version: parameters.version,
                               map: parameters.characterMap, cdata: cdata,
                               undeclare: parameters.undeclarePrefixes)
                return out
            }
            var written = false
            for child in node.children {
                if !written && child.nodeKind == .element { out += doctype; written = true }
                try writePiece(child as! PieceNode, into: &out, inScope: [:], version: parameters.version,
                           map: parameters.characterMap, cdata: cdata,
                           undeclare: parameters.undeclarePrefixes)
            }
            return out
        }
    }

    private static func applyMap(_ map: [Character: String], to text: String) -> String {
        guard !map.isEmpty else { return text }
        var out = ""
        for character in text {
            if let replacement = map[character] { out += replacement }
            else { out.append(character) }
        }
        return out
    }

    private static func writePiece(_ node: PieceNode, into out: inout String,
                                   inScope: [String: String], version: String,
                                   map: [Character: String],
                                   cdata: Set<String> = [], inCDATA: Bool = false,
                                   undeclare: Bool = false) throws {
        let document = node.document
        switch node.nodeKind {
        case .document:
            for child in node.children {
                try writePiece(child as! PieceNode, into: &out, inScope: inScope, version: version,
                               map: map, cdata: cdata, undeclare: undeclare)
            }
        case .element:
            let name = node.nodeName?.lexicalForm ?? ""
            out += "<\(name)"
            var seen = inScope
            var needed: [(String, String)] = []
            func require(_ qname: QName?) { requireBinding(qname, seen: &seen, needed: &needed) }
            if let declared = document.namespaceDeclarations[Int32(node.index)] {
                // Sorted by prefix — the tree writer serialises its
                // declaration DICTIONARY sorted, and the differential
                // holds this writer to those bytes.
                for (prefix, uri) in declared.sorted(by: { $0.prefix < $1.prefix })
                where seen[prefix] != uri && prefix != "xml" && (undeclare || prefix.isEmpty || !uri.isEmpty) {
                    seen[prefix] = uri
                    needed.append((prefix, uri))
                }
            }
            require(node.nodeName)
            for attribute in node.attributes
            where !(attribute.nodeName?.prefix.isEmpty ?? true) {
                require(attribute.nodeName)
            }
            for (prefix, uri) in needed {
                out += prefix.isEmpty ? " xmlns=\"" : " xmlns:\(prefix)=\""
                out += try escapePiece(uri, inAttribute: true, version: version, map: [:]) + "\""
            }
            for attribute in node.attributes {
                out += " \(attribute.nodeName?.lexicalForm ?? "")=\""
                out += try escapePiece(attribute.stringValue, inAttribute: true, version: version, map: map)
                out += "\""
            }
            let kids = node.children
            if kids.isEmpty {
                out += "/>"
            } else {
                out += ">"
                let childrenInCDATA = !cdata.isEmpty
                    && cdata.contains(SerializationParameters.expandedName(node.nodeName))
                for child in kids {
                    try writePiece(child as! PieceNode, into: &out, inScope: seen, version: version, map: map,
                               cdata: cdata, inCDATA: childrenInCDATA, undeclare: undeclare)
                }
                out += "</\(name)>"
            }
        case .text:
            out += inCDATA ? cdataSection(node.stringValue)
                : try escapePiece(node.stringValue, inAttribute: false, version: version, map: map)
        case .comment:
            out += "<!--\(node.stringValue)-->"
        case .processingInstruction:
            let data = node.stringValue
            let target = node.nodeName?.localName ?? ""
            out += data.isEmpty ? "<?\(target)?>" : "<?\(target) \(data)?>"
        case .attribute, .namespace:
            break
        }
    }

    /// The characters a reparse would not give back as they are, as
    /// character references; by SCALAR, since "\r\n" is one Character.
    /// Serialization 3.1 §5: "CR, NEL and LINE SEPARATOR characters in text
    /// nodes MUST be output respectively as "&#xD;", "&#x85;", and
    /// "&#x2028;", or their equivalents; while CR, NL, TAB, NEL and LINE
    /// SEPARATOR characters in attribute nodes MUST be output respectively
    /// as "&#xD;", "&#xA;", "&#x9;", "&#x85;", and "&#x2028;", or their
    /// equivalents" — otherwise a reparse normalises line ends (XML 1.0
    /// §2.11, and XML 1.1's NEL and LINE SEPARATOR) and attribute
    /// whitespace (§3.3.3). And the control characters, which "MUST be
    /// output as character references" in both (`isRestrictedInXML10` for
    /// the ones version 1.0 cannot write at all). Decimal, as the oracle
    /// writes them.
    static func appendEscapingLineEnds(_ character: Character, _ inAttribute: Bool,
                                       to out: inout String) {
        guard character.unicodeScalars.contains(where: { needsReference($0, inAttribute) })
        else { out.append(character); return }
        for scalar in character.unicodeScalars {
            if needsReference(scalar, inAttribute) { out += "&#\(scalar.value);" }
            else { out.unicodeScalars.append(scalar) }
        }
    }

    @inline(__always)
    static func needsReference(_ scalar: Unicode.Scalar, _ inAttribute: Bool) -> Bool {
        switch scalar.value {
        case 0x0D, 0x85, 0x2028: return true
        case 0x09, 0x0A: return inAttribute
        case 0x01...0x1F, 0x7F...0x9F: return true     // the control characters
        default: return false
        }
    }

    /// Text or an attribute value as the XML method writes it, for both
    /// writers (tree and pieces), which had a copy each. The three
    /// characters that must be escaped in content, plus the quote in
    /// attribute values; then `appendEscapingLineEnds`.
    ///
    /// `>` is escaped too. It does not strictly have to be outside of
    /// `]]>`, but every serialiser does it and the oracle does it, so
    /// the corpus would disagree byte-for-byte otherwise.
    static func escapeCharacterData(_ string: String, inAttribute: Bool, version: String,
                                    map: [Character: String]) throws -> String {
        var out = ""
        out.reserveCapacity(string.count)
        for character in string {
            // A MAPPED character is written as its replacement instead
            // of being escaped — that is the whole point: `&#160;`
            // becomes `&nbsp;`, a string the escaper would otherwise
            // turn into `&amp;nbsp;`.
            if let replacement = map[character] { out += replacement; continue }
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where inAttribute: out += "&quot;"
            default:
                if version == "1.0", let control = character.unicodeScalars.first(where: isRestrictedInXML10) {
                    throw XDMError(.SERE0006, "U+\(String(format: "%04X", control.value)), a control character, "
                        + "cannot be serialized as XML 1.0")
                }
                appendEscapingLineEnds(character, inAttribute, to: &out)
            }
        }
        return out
    }

    /// Serialization 3.1 §5: "the non-whitespace control characters #x1
    /// through #x1F and #x7F through #x9F in text nodes and attribute nodes
    /// MUST be output as character references" — and #x1 to #x1F are no
    /// XML 1.0 Char, not even as a reference (XML 1.0 §2.2, WFC: Legal
    /// Character), so with version 1.0 they are [err:SERE0006]: "It is an
    /// error if the serialized result would contain a character that is not
    /// permitted by the version of XML specified by the version parameter."
    static func isRestrictedInXML10(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x01 && scalar.value <= 0x1F
            && scalar.value != 0x09 && scalar.value != 0x0A && scalar.value != 0x0D
    }

    private static func escapePiece(_ string: String, inAttribute: Bool, version: String,
                                    map: [Character: String]) throws -> String {
        try escapeCharacterData(string, inAttribute: inAttribute, version: version, map: map)
    }
}

// MARK: - fn:serialize's writer

extension Serializer {
    /// The markup writer fn:serialize hands its normalized sequence to
    /// (`XPathEnvironment.serializer`; plan-0019 S3): the XPath module
    /// reads the parameters and normalizes the sequence, this writes the
    /// xml, html and xhtml methods' markup — one declaration, then each
    /// node, with the joined atomic values as escaped character data.
    public static func xpathSerializer(_ pieces: [SerializationPiece],
                                       _ request: SerializationRequest) throws -> String {
        let method: Stylesheet.OutputMethod
        switch request.method {
        case "html": method = .html
        case "xhtml": method = .xhtml
        default: method = .xml
        }
        var characterMap: [Character: String] = [:]
        for (key, value) in request.characterMap { if let c = key.first { characterMap[c] = value } }
        var parameters = SerializationParameters(
            method: method, omitXMLDeclaration: request.omitXMLDeclaration,
            standalone: SerializationParameters.Standalone(rawValue: request.standalone) ?? .omit,
            version: request.version, doctypeSystem: request.doctypeSystem,
            doctypePublic: request.doctypePublic, characterMap: characterMap,
            newlineAfterXMLDeclaration: false)
        parameters.htmlVersion = request.htmlVersion
        parameters.undeclarePrefixes = request.undeclarePrefixes
        parameters.mediaType = request.mediaType
        parameters.includeContentType = request.includeContentType
        parameters.escapeURIAttributes = request.escapeURIAttributes
        parameters.cdataSectionElements = Set(request.cdataSectionElements.map {
            SerializationParameters.expandedName($0) })
        parameters.indent = request.indent
        parameters.indentsHTML = true
        parameters.suppressIndentation = Set(request.suppressIndentation.map {
            SerializationParameters.expandedName($0) })

        func text(_ t: String) throws -> String {
            try escapeCharacterData(t, inAttribute: false, version: parameters.version, map: characterMap)
        }
        if method != .xml {
            var inner = parameters
            inner.omitXMLDeclaration = true
            inner.standalone = .omit
            var out = ""
            for piece in pieces {
                switch piece {
                case .text(let t): out += try text(t)
                case .node(let node as TreeNode): out += try serialize(node, parameters: inner)
                case .node(let node as PieceNode): out += try serialize(node, parameters: inner)
                case .node: throw XDMError(.SENR0001, "this serializer writes tree and piece nodes only")
                }
            }
            return out
        }
        // SEPM0004 (Serialization 3.1 §5.1.7, §5.1.3): doctype-system, or a
        // standalone other than omit, with a result that is no one-element
        // document: text, or more than one element, at its top
        if parameters.doctypeSystem != nil || parameters.standalone != .omit {
            var elements = 0, text = false
            func top(_ n: any XDMNode) {
                switch n.nodeKind {
                case .document: n.children.forEach(top)
                case .element: elements += 1
                case .text: text = text || !n.stringValue.allSatisfy { " \t\n\r".contains($0) }
                default: break
                }
            }
            for piece in pieces {
                switch piece {
                case .text(let t): text = text || !t.allSatisfy { " \t\n\r".contains($0) }
                case .node(let n): top(n)
                }
            }
            if elements > 1 || text {
                throw XDMError(.SEPM0004, "doctype-system or standalone with a result that is not a well-formed document")
            }
        }
        let firstNode = pieces.lazy.compactMap { piece -> (any XDMNode)? in
            if case .node(let n) = piece { return n } else { return nil } }.first
        var out = try xmlDeclaration(parameters, root: firstNode ?? TreeNode(kind: .document))
        var doctype = firstNode.map { documentTypeDeclaration(parameters, root: $0) } ?? ""
        let cdata = parameters.cdataSectionElements
        let indent: Int? = parameters.indent ? 0 : nil
        var wroteNode = false
        func write(_ node: any XDMNode) throws {
            if !doctype.isEmpty, node.nodeKind == .element { out += doctype; doctype = "" }
            // indent=yes: a newline between top-level nodes
            if indent != nil, wroteNode { out += "\n" }
            wroteNode = true
            switch node {
            case let tree as TreeNode:
                try writeXML(tree, into: &out, inScope: [:], version: parameters.version,
                             map: characterMap, cdata: cdata, indent: indent,
                             undeclare: parameters.undeclarePrefixes, suppress: parameters.suppressIndentation)
            case let piece as PieceNode:
                try writePiece(piece, into: &out, inScope: [:], version: parameters.version,
                               map: characterMap, cdata: cdata, undeclare: parameters.undeclarePrefixes)
            default:
                throw XDMError(.SENR0001, "this serializer writes tree and piece nodes only")
            }
        }
        for piece in pieces {
            switch piece {
            case .text(let t): out += try text(t)
            case .node(let node) where node.nodeKind == .document && !doctype.isEmpty:
                for child in node.children { try write(child) }
            case .node(let node): try write(node)
            }
        }
        return out
    }
}
