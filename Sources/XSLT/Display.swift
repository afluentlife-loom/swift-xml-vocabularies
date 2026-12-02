import Foundation
import XDM
import XPath

/// Showing a node as XML — the other half of "query it, then look at
/// it".
///
/// This lives in XSLT rather than XPath because the serialiser does,
/// and the serialiser lives here because `xsl:output` defines what
/// serialisation MEANS. A caller who only queries never imports this
/// file; a caller who wants to display what they queried imports XSLT
/// and gets one property rather than a downcast and an output method.
extension XDMNode {

    /// This node and its descendants as XML text, or nil when the node
    /// is not from a tree this package built.
    ///
    /// Nil rather than a placeholder string: `XDMNode` is a protocol
    /// and another conformance could arrive, and a display that
    /// silently shows "" for it is worse than one that can ask.
    public var xmlString: String? {
        guard let tree = self as? TreeNode else { return nil }
        return Serializer.fragment(tree)
    }
}

extension XPathDocument {

    /// Transform this document and get back a document, not a string.
    ///
    /// `Transformer.transform(stylesheet:document:)` serialises, which
    /// is right for a caller writing a file and wrong for one that
    /// wants to query the result, transform it again, or hand it to a
    /// tree view. The result tree is an ordinary `TreeNode` — the same
    /// type a parse produces — so nothing here converts anything; this
    /// just stops at the tree instead of running the serialiser.
    ///
    /// A stylesheet is compiled per call. Hold a `Transformer` when
    /// applying the same one repeatedly.
    ///
    /// PARAMETERS supply the stylesheet's top-level `xsl:param`s —
    /// the seam that lets one stylesheet serve a whole application
    /// rather than one screen. Values are ordinary Swift values where
    /// they map cleanly.
    /// RESOLVE turns an `xsl:include`/`xsl:import` href into stylesheet
    /// text — from a bundle, a string table, wherever the modules
    /// live. Without it those declarations are refused rather than
    /// ignored, since dropping a module drops every template in it.
    /// DOCUMENTS turns a `fn:doc` / `document()` URI into XML text,
    /// the same way RESOLVE does for stylesheet modules.
    public func transformed(by stylesheet: String,
                            parameters: [String: XPathValue] = [:],
                            resolve: StylesheetCompiler.ModuleResolver? = nil,
                            documents: ((String) throws -> String)? = nil) throws
        -> XPathDocument {
        let compiled = try StylesheetCompiler.compile(source: stylesheet, resolve: resolve)
        let bound = parameters.mapValues { [$0.item] as XDMSequence }
        var transformer = Transformer(compiled)
        transformer.documents = documents
        return XPathDocument(root: try transformer.run(on: root, parameters: bound))
    }
}
