import XDM
import XPath

/// `xsl:context-item` on `xsl:template`, XSLT 3.0 §10.1.1 ("Declaring the
/// Context Item for a Template") — THE ONE OWNER of what the declaration
/// says, of its static rules, and of the focus a template body is given.
///
/// ```
/// <xsl:context-item as? = item-type  use? = "required" | "optional" | "absent" />
/// ```
///
/// Read once, by the template that carries it (`read`); applied at every
/// door a template is entered by — xsl:call-template, xsl:apply-templates,
/// xsl:next-match / xsl:apply-imports, and the initial named template —
/// through `admit`, which is the only place the declaration is consulted
/// at run time.
public struct ContextItemDeclaration: Equatable {
    public enum Use: String, Equatable {
        case required, optional, absent
    }

    public let use: Use
    /// The required item type (`as`). nil is `item()`, "If the attribute is
    /// omitted this is equivalent to specifying as="item()"".
    public let type: SequenceType?
    /// `as` as written, for diagnostics.
    public let typeAsWritten: String?

    // MARK: - Static rules

    /// The declaration on TEMPLATE — its first significant child, when that
    /// is an xsl:context-item — or nil when it has none. Placement ("If an
    /// xsl:context-item element is present as the first child element of
    /// xsl:template") is `requirePlaced`'s, which the template's body
    /// compiler applies to every xsl:context-item child: a second one, or
    /// one after an xsl:param or text, is XTSE0010 there. Raises:
    /// - XTSE0020 for a `use` outside the three values, for a `use` other
    ///   than `required` on a template with no `name` ("If the containing
    ///   xsl:template element has no name attribute then the only
    ///   permitted value is required"), and for an `as` that is not an
    ///   ItemType (an occurrence indicator: XSLT30TS context-item-901);
    /// - XTSE3088 for `as` together with `use="absent"`;
    /// - XPST0051 for an `as` naming a type the processor does not know.
    static func read(template: any XDMNode) throws -> ContextItemDeclaration? {
        guard let element = try significantChildren(of: template).first,
              isContextItem(element) else { return nil }
        let rawUse = try StylesheetCompiler.attribute(element, "use")
            .map(StylesheetCompiler.trimmed) ?? Use.optional.rawValue
        guard let use = Use(rawValue: rawUse) else {
            throw XSLTError.staticError(.XTSE0020,
                "xsl:context-item/@use must be required, optional or absent, not \"\(rawUse)\"")
        }
        if use != .required, try StylesheetCompiler.attribute(template, "name") == nil {
            throw XSLTError.staticError(.XTSE0020,
                "xsl:context-item on a template with no name must have use=\"required\"")
        }
        guard let rawType = try StylesheetCompiler.attribute(element, "as") else {
            return ContextItemDeclaration(use: use, type: nil, typeAsWritten: nil)
        }
        guard use != .absent else {
            throw XSLTError.staticError(.XTSE3088,
                "xsl:context-item/@as is not allowed with use=\"absent\"")
        }
        let type = try StylesheetCompiler.sequenceType(rawType, on: element)
        guard type.occurrence == .one, type.itemType != .emptySequence else {
            throw XSLTError.staticError(.XTSE0020,
                "xsl:context-item/@as must be an item type, not \"\(rawType)\"")
        }
        try type.requireKnownType()
        return ContextItemDeclaration(use: use, type: type,
                                      typeAsWritten: StylesheetCompiler.trimmed(rawType))
    }

    /// The children that hold a place in xsl:template's content model
    /// (`xsl:context-item?, xsl:param*, sequence-constructor`): elements and
    /// text that is not whitespace. A whitespace text node before
    /// xsl:context-item is removed "regardless of any xml:space attributes"
    /// (§4.3), and comments and processing instructions are removed first.
    /// Text with content is part of the sequence constructor, so an
    /// xsl:context-item after it is misplaced (XSLT30TS context-item-908).
    static func significantChildren(of template: any XDMNode) throws -> [any XDMNode] {
        try StylesheetCompiler.children(of: template).filter {
            $0.nodeKind == .element
                || ($0.nodeKind == .text && !$0.stringValue.allSatisfy(\.isWhitespace))
        }
    }

    static func isContextItem(_ node: any XDMNode) -> Bool {
        node.nodeKind == .element && node.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace
            && node.nodeName?.localName == "context-item"
    }

    /// Whether the xsl:context-item ELEMENT is where `read` takes it from:
    /// the first child element of an xsl:template. Anywhere else —
    /// xsl:function, a sequence constructor, after an xsl:param — it is
    /// XTSE0010, raised here so the body compiler never sees one.
    static func requirePlaced(_ element: any XDMNode) throws {
        guard let parent = element.parent,
              parent.nodeName?.namespaceURI == StylesheetCompiler.xslNamespace,
              parent.nodeName?.localName == "template",
              let first = try significantChildren(of: parent).first,
              first === element else {
            throw XSLTError.staticError(.XTSE0010,
                "xsl:context-item is allowed only as the first child element of xsl:template")
        }
    }

    // MARK: - The door

    /// The focus TEMPLATE's body (and its parameters) run in, entered from
    /// FOCUS. §10.1.1:
    /// - `required` and no context item: XTTE3090;
    /// - a context item that does not match `as`: XTTE0590, with "No attempt
    ///   ... made to convert the context item to the required type";
    /// - `absent`: the body runs "with an absent focus", whatever the caller
    ///   had ("It is not an error to call such a template with a non-absent
    ///   focus; the context item is simply treated as absent").
    /// A template with no declaration is `optional` with `item()`: the focus
    /// passes unchanged.
    static func admit(_ template: Template, _ focus: Focus) throws -> Focus {
        guard let declaration = template.contextItem else { return focus }
        let label = template.name.map { "template \($0)" } ?? "template rule"
        switch declaration.use {
        case .absent:
            var absent = focus
            absent.makeAbsent()
            return absent
        case .required where focus.isAbsent:
            throw XDMError(.XTTE3090, "\(label) requires a context item, and none is supplied")
        case .required, .optional:
            if !focus.isAbsent, let type = declaration.type, !type.matches([focus.item]) {
                throw XDMError(.XTTE0590,
                    "the context item \(focus.item.stringValue.prefix(40).debugDescription) "
                    + "does not match \(label)'s xsl:context-item as=\"\(declaration.typeAsWritten ?? "")\"")
            }
            return focus
        }
    }
}
