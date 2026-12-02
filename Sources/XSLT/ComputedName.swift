import Foundation
import XDM
import XPath

/// XSLT 3.0 §11.2 (`xsl:element`) and §11.3 (`xsl:attribute`): the ONE
/// reading of a COMPUTED node name — the effective value of `name`, with
/// `namespace` when present, against the namespaces in scope at the
/// instruction. Both instructions read their name through `resolve`, so
/// the two rules that differ between them (the default namespace, an
/// invented prefix) are stated side by side rather than in two places.
///
/// ▶ Before this, both took the whole lexical string as a LOCAL name in
/// no namespace: `<xsl:element name="svrl:a" namespace="…svrl"/>` wrote
/// `<svrl:a/>` with its prefix bound to nothing, which reads back as an
/// error. Schematron's compile.xsl builds every SVRL failed-assert that way.
enum ComputedName {
    enum Kind { case element, attribute }

    /// The prefix chosen for an attribute whose namespace is not empty
    /// but whose name has no prefix: §11.3, "the processor must invent a
    /// prefix" — an unprefixed attribute is in no namespace.
    static let inventedPrefix = "ns0"

    static func resolve(_ lexical: String, namespace: String?, kind: Kind,
                        inScope: [String: String]) throws -> QName {
        let name = lexical.trimmingCharacters(in: .whitespacesAndNewlines)
        let notAQName = kind == .element ? ErrorCode.XTDE0820 : ErrorCode.XTDE0850
        let parts = name.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, parts.allSatisfy(XMLNameChars.isNCName) else {
            throw XDMError(notAQName, "the computed name '\(lexical)' is not a lexical QName")
        }
        var prefix = parts.count == 2 ? parts[0] : ""
        let local = parts[parts.count - 1]
        if kind == .attribute, prefix.isEmpty, local == "xmlns" {
            throw XDMError(ErrorCode("XTDE0855"), "an attribute may not be named xmlns")
        }
        let uri: String
        if let namespace {
            // §11.2/§11.3: the namespace attribute decides the URI; the
            // prefix of the name is kept where it can be.
            uri = namespace.trimmingCharacters(in: .whitespacesAndNewlines)
            if uri.isEmpty {
                prefix = ""
            } else if uri == Namespaces.xml {
                prefix = "xml"
            } else if kind == .attribute, prefix.isEmpty || prefix == "xmlns" {
                prefix = inventedPrefix
            } else if prefix == "xml" || prefix == "xmlns" {
                prefix = inventedPrefix
            }
        } else if prefix.isEmpty {
            // an unprefixed ELEMENT name is in the default namespace; an
            // unprefixed attribute never is
            uri = kind == .element ? inScope[""] ?? "" : ""
        } else if let bound = inScope[prefix] {
            uri = bound
        } else {
            throw XDMError(kind == .element ? ErrorCode.XTDE0830 : ErrorCode("XTDE0860"),
                           "the prefix '\(prefix)' of the computed name '\(lexical)' is not bound")
        }
        return QName(namespaceURI: uri, localName: local, prefix: prefix)
    }
}
