import Foundation
import XDM

/// A node's base URI (§5.2 of the data model): the nearest `xml:base`
/// up the tree, resolved through any others above it, falling back to
/// the document's own URI.
///
/// Nil rather than "" when there is none — a document parsed from a
/// string has no location, and `fn:base-uri` returns the empty
/// sequence for it rather than an empty URI, which would compare
/// equal to another empty URI and read as agreement.
public func baseURI(of node: any XDMNode) -> String? {
    // Collected from the node UPWARD, then resolved from the top
    // DOWNWARD: `xml:base` values are themselves relative to the one
    // above, so the order matters and resolving as we walk up would
    // apply them backwards.
    var chain: [String] = []
    var current: (any XDMNode)? = node
    var documentURI: String?
    while let here = current {
        if let declared = here.attributes.first(where: {
            $0.nodeName?.localName == "base"
                && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace"
        }) {
            chain.append(declared.stringValue)
        }
        if let tree = here as? TreeNode, let constructed = tree.constructedBaseURI {
            documentURI = constructed
            break
        }
        if here.parent == nil, let tree = here as? TreeNode {
            documentURI = tree.baseURI ?? tree.documentURI
        }
        // a live piece document: the document URI its host set (cl
        // plan-0516, decision 847)
        if here.parent == nil, here.nodeKind == .document, let piece = here as? PieceNode {
            documentURI = piece.document.documentURI
        }
        current = here.parent
    }

    var resolved = documentURI
    for value in chain.reversed() {
        resolved = resolveURI(value, against: resolved ?? "") ?? value
    }
    return resolved
}

/// RFC 3986 resolution, or nil when RELATIVE needs a base and there is
/// none (FONS0005 to fn:resolve-uri; fn:doc then tries the href as is).
///
/// The algorithm is `URIReference`'s, the package's one owner — the
/// same one xsl:include and xsl:import resolve through. It was
/// `URL(string:relativeTo:)`, a second opinion about what `..` means
/// that also kept the dot segments of an absolute reference (§5.2.2
/// removes them) and answered nil for a base it could not parse.
func resolveURI(_ relative: String, against base: String) -> String? {
    if relative.isEmpty { return base.isEmpty ? nil : base }
    // Already absolute: a scheme means the base is irrelevant, and
    // demanding one anyway would fail on perfectly resolvable input.
    if URIReference.hasScheme(relative) { return URIReference.resolve(relative, against: "") }
    guard !base.isEmpty else { return nil }
    return URIReference.resolve(relative, against: base)
}
