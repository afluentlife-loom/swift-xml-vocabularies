import XDM

// An instance against a compiled schema: the derivative of the start
// pattern by the root element (the CL engine's child-deriv / children-deriv
// over its instance tree), walked directly over the XDM nodes. The FIRST
// step whose derivative is notAllowed is the error: no later node can make
// the instance valid again, so the walk stops there and names it.

/// The technique: spec:doc-swift-validation#derivatives (implements) “What is left of the pattern”.
final class Validator {
    private let b: PatternBuilder

    init(_ builder: PatternBuilder) { b = builder }

    private struct Failure: Error { let error: RelaxNGValidationError }

    func validate(_ start: Pattern, _ root: any XDMNode) -> RelaxNGValidationResult {
        do {
            let p = try element(start, root)
            if p.nullable { return .valid }
            return .invalid(error(.document, "6.3", root, "the document does not match the start pattern"))
        } catch let failure as Failure {
            return .invalid(failure.error)
        } catch {
            preconditionFailure("the validator throws only its own failure")
        }
    }

    /// One element: start tag, attributes, start tag close, content, end tag.
    private func element(_ p: Pattern, _ node: any XDMNode) throws -> Pattern {
        let cx = InstanceNamespaceContext(node: node)
        var q = b.startTagOpenDeriv(p, node.namespace, node.localName)
        try check(q, .startTag, "6.2.7", node, "element \(display(node)) is not allowed here")
        for a in node.attributes where !isNamespaceDeclaration(a) {
            q = b.attDeriv(cx, q, a.namespace, a.localName, a.stringValue)
            try check(q, .attribute, "6.2.7", a,
                      "attribute \(display(a)) is not allowed here, or its value \"\(clip(a.stringValue))\" is invalid")
        }
        q = b.startTagCloseDeriv(q)
        try check(q, .missingAttribute, "6.2.7", node, "element \(display(node)) lacks a required attribute")
        q = try children(cx, q, node)
        q = b.endTagDeriv(q)
        try check(q, .endTag, "6.2.7", node, "the content of element \(display(node)) is incomplete")
        return q
    }

    /// The content of NODE: adjacent text coalesced (comments and processing
    /// instructions dropped between them), whitespace-only text ignored
    /// beside elements; a lone text child, or none, is matched as a string.
    private func children(_ cx: InstanceNamespaceContext, _ p: Pattern, _ node: any XDMNode) throws -> Pattern {
        var items: [Item] = []
        var buffer: String?
        for c in node.children {
            switch c.nodeKind {
            case .text:
                buffer = (buffer ?? "") + c.stringValue
            case .element:
                if let text = buffer { items.append(.text(text)); buffer = nil }
                items.append(.element(c))
            default:
                break
            }
        }
        if let text = buffer { items.append(.text(text)) }

        if items.isEmpty { items = [.text("")] }
        if items.count == 1, case .text(let s) = items[0] {
            let q = b.textDeriv(cx, p, s)
            let r = isWhitespace(s) ? b.choice(p, q) : q
            try check(r, .text, "6.2.8", node, "text \"\(clip(s))\" is not allowed in \(display(node)) or is not a valid value")
            return r
        }
        var q = p
        for item in items {
            switch item {
            case .text(let s) where isWhitespace(s):
                continue
            case .text(let s):
                q = b.textDeriv(cx, q, s)
                try check(q, .text, "6.2.8", node, "text \"\(clip(s))\" is not allowed in \(display(node))")
            case .element(let child):
                q = try element(q, child)
            }
        }
        return q
    }

    private enum Item {
        case text(String)
        case element(any XDMNode)
    }

    private func isNamespaceDeclaration(_ a: any XDMNode) -> Bool {
        a.namespace == xmlnsNamespace || (a.namespace.isEmpty && a.localName == "xmlns")
    }

    // MARK: Reporting — the one place a validation error is shaped

    private func check(_ p: Pattern, _ step: RelaxNGValidationError.Step, _ section: String,
                       _ node: any XDMNode, _ message: @autoclosure () -> String) throws {
        if p === b.notAllowed { throw Failure(error: error(step, section, node, message())) }
    }

    private func error(_ step: RelaxNGValidationError.Step, _ section: String,
                       _ node: any XDMNode, _ message: String) -> RelaxNGValidationError {
        RelaxNGValidationError(step: step, section: section, location: Self.path(node), message: message)
    }

    private func display(_ node: any XDMNode) -> String {
        guard let name = node.nodeName else { return "" }
        return name.namespaceURI.isEmpty ? name.localName : "{\(name.namespaceURI)}\(name.localName)"
    }

    private func clip(_ s: String) -> String { s.count > 40 ? String(s.prefix(40)) + "…" : s }

    /// `/a[1]/b[2]` for an element, `/a[1]/@x` for an attribute: lexical
    /// names, positions among same-named siblings.
    static func path(_ node: any XDMNode) -> String {
        var steps: [String] = []
        var current: (any XDMNode)? = node
        while let n = current, n.nodeKind != .document {
            let name = n.nodeName?.lexicalForm ?? ""
            if n.nodeKind == .attribute {
                steps.append("@" + name)
            } else {
                let siblings = n.parent?.children.filter { $0.nodeKind == .element && $0.nodeName?.namespaceURI == n.nodeName?.namespaceURI && $0.localName == n.localName } ?? [n]
                let position = (siblings.firstIndex { $0 === n } ?? 0) + 1
                steps.append("\(name)[\(position)]")
            }
            current = n.parent
        }
        return "/" + steps.reversed().joined(separator: "/")
    }
}
