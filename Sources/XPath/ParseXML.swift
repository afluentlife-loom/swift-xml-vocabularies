import Foundation
import XDM

/// fn:parse-xml and fn:parse-xml-fragment (F&O 3.1 §14.7.1, §14.7.2) —
/// both on `XMLLoader`, the port's one way from XML text to a tree, so a
/// parsed string and a loaded document cannot disagree about what XML is.
///
/// The base URI of the returned document is the static base URI, which the
/// caller sets (TreeNode.baseURI; plan-0026 S4); "The document URI of the
/// returned node is absent".
enum ParseXML {

    /// The internal subset's external general entities, read through the
    /// HOST: the loader resolves none itself (no network, no local files),
    /// so for each `<!ENTITY n SYSTEM "s">` whose system identifier the
    /// host's text resources answer (s resolved against BASE), every
    /// reference `&n;` in the document's content is replaced by that text,
    /// which is what including an external parsed entity means (XML 1.0
    /// §4.4.3) — outside comments, CDATA sections and processing
    /// instructions, where a reference is not one. Substituted in the text
    /// rather than declared internal: Foundation's XMLParser drops the
    /// character data of an entity that expands to markup. An identifier
    /// the host does not answer is left as it was (QT3 parse-xml-010;
    /// plan-0026 S4, the Swift side of Rust's dtd::with_supplied_files).
    static func suppliedExternalEntities(_ text: String, base: String,
                                         _ resources: TextResource.Loader?) -> String {
        guard let resources, let doctype = text.range(of: "<!DOCTYPE"),
              let open = text[doctype.upperBound...].firstIndex(of: "["),
              let close = text[open...].range(of: "]>") else { return text }
        let subset = String(text[text.index(after: open)..<close.lowerBound])
        let pattern = try! NSRegularExpression(
            pattern: #"<!ENTITY\s+([^\s%>]+)\s+SYSTEM\s+(["'])(.*?)\2\s*>"#, options: [.dotMatchesLineSeparators])
        var supplied: [String: String] = [:]
        for match in pattern.matches(in: subset, range: NSRange(subset.startIndex..., in: subset)) {
            guard let nameRange = Range(match.range(at: 1), in: subset),
                  let systemRange = Range(match.range(at: 3), in: subset) else { continue }
            let absolute = resolveURI(String(subset[systemRange]), against: base) ?? String(subset[systemRange])
            if let resource = try? resources(absolute), let replacement = try? resource.decode(requested: nil) {
                supplied[String(subset[nameRange])] = replacement
            }
        }
        guard !supplied.isEmpty else { return text }
        let body = text[close.upperBound...]
        var out = String(text[..<close.upperBound])
        var index = body.startIndex
        while index < body.endIndex {
            let rest = body[index...]
            for (opener, closer) in [("<!--", "-->"), ("<![CDATA[", "]]>"), ("<?", "?>")] where rest.hasPrefix(opener) {
                let end = rest.range(of: closer)?.upperBound ?? body.endIndex
                out += body[index..<end]
                index = end
                break
            }
            guard index < body.endIndex else { break }
            if body[index] == "&", let semicolon = body[index...].firstIndex(of: ";"),
               let replacement = supplied[String(body[body.index(after: index)..<semicolon])] {
                out += replacement
                index = body.index(after: semicolon)
            } else if !body[index...].hasPrefix("<!--"), !body[index...].hasPrefix("<![CDATA["),
                      !body[index...].hasPrefix("<?") {
                out.append(body[index])
                index = body.index(after: index)
            }
        }
        return out
    }

    /// §14.7.1: "A dynamic error is raised [err:FODC0006] if the content of
    /// $arg is not a well-formed and namespace-well-formed XML document."
    /// No DTD validation is carried out (implementation-defined).
    static func document(_ text: String) throws -> TreeNode {
        try XMLLoader.load(string: text)
    }

    /// §14.7.2: the input is an external general parsed entity
    /// (`extParsedEnt ::= TextDecl? content`, XML 1.0 §4.3.2), parsed "in
    /// the same way as the content of any element is converted into a
    /// sequence of children for the resulting element node" — which is how
    /// it is parsed: as the content of a wrapper element, whose children
    /// then become the document's. The text declaration is taken off first
    /// (a string has no encoding to declare). Whatever the wrapper admits
    /// is exactly `content`: a DOCTYPE, an XML declaration not at the
    /// start, or an entity other than the predefined five is not
    /// well-formed there and is FODC0006.
    static func fragment(_ text: String) throws -> TreeNode {
        let content = try withoutTextDeclaration(text)
        let wrapped: TreeNode
        do {
            wrapped = try XMLLoader.load(string: "<fragment>" + content + "</fragment>")
        } catch let error as XDMError {
            throw XDMError(.FODC0006, "not a well-formed external parsed entity: \(error.message)")
        }
        let document = TreeNode(kind: .document)
        guard let wrapper = wrapped.children.first as? TreeNode else { return document }
        document.replaceChildren(wrapper.children.compactMap { $0 as? TreeNode })
        document.sealDocumentOrder()
        return document
    }

    /// XML 1.0 §4.3.1: `TextDecl ::= '<?xml' VersionInfo? EncodingDecl S? '?>'`.
    /// Only at the very start; a text declaration without its encoding is
    /// not one, and is FODC0006.
    static func withoutTextDeclaration(_ text: String) throws -> Substring {
        guard text.hasPrefix("<?xml"), let after = text.dropFirst(5).first,
              after == " " || after == "\t" || after == "\n" || after == "\r",
              let close = text.range(of: "?>") else { return Substring(text) }
        let declaration = text[text.startIndex..<close.lowerBound]
        guard declaration.contains("encoding") else {
            throw XDMError(.FODC0006,
                           "a text declaration must declare an encoding (XML 1.0 §4.3.1)")
        }
        // TextDecl has no SDDecl: standalone belongs to a document's XML
        // declaration only (parse-xml-fragment-017; plan-0026 S4).
        if declaration.contains("standalone") {
            throw XDMError(.FODC0006, "a text declaration cannot declare standalone (XML 1.0 §4.3.1)")
        }
        return text[close.upperBound...]
    }
}
