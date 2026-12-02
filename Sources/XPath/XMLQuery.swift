import Foundation
import XDM

/// The short way in.
///
/// Everything below already existed as parts — `XMLLoader`,
/// `XPathParser`, `XPathEnvironment`, `XPathEvaluator` — and answering
/// "what does this query return for this document" meant assembling
/// four of them and knowing three types you did not ask about. This is
/// that assembly, written once:
///
/// ```swift
/// let doc = try XPathDocument(string: xml)
/// for row in try doc.query("//book/title/string()") {
///     print(row.string)
/// }
/// ```
///
/// The parts stay public. This is a façade over them, not a wall in
/// front of them: anything it cannot express is still reachable by
/// building the pieces directly, and `XPathDocument.root` hands back
/// the node the rest of the package speaks in.
///
/// NOT `XMLDocument`, which Foundation already defines — and which
/// SwiftUI imports transitively, so the collision would have surfaced
/// in the first file of the first app rather than here.
public struct XPathDocument {

    /// The parsed document node — the value the lower-level API takes.
    public let root: any XDMNode

    /// Parse XML text.
    ///
    /// - Parameter preserveWhitespace: keep whitespace-only text
    ///   nodes. True matches the data model, which is what a query
    ///   over the document expects; false is usually what a TREE VIEW
    ///   wants, since the model's blank text nodes are indentation and
    ///   render as empty rows.
    public init(string xml: String, preserveWhitespace: Bool = true) throws {
        self.root = try XMLLoader.load(
            string: xml,
            options: preserveWhitespace ? .default : .stripWhitespace)
        self.ownedScaffold = nil
    }

    public init(data: Data, preserveWhitespace: Bool = true) throws {
        self.root = try XMLLoader.load(
            data: data,
            options: preserveWhitespace ? .default : .stripWhitespace)
        self.ownedScaffold = nil
    }

    public init(contentsOf url: URL, preserveWhitespace: Bool = true) throws {
        try self.init(data: Data(contentsOf: url),
                      preserveWhitespace: preserveWhitespace)
    }

    /// Wrap a node the caller already has — the result of an earlier
    /// query, say, so a second query can run relative to it.
    public init(root: any XDMNode) { self.root = root; self.ownedScaffold = nil }

    /// Parse via the SLICE SCAFFOLD: token offsets over the input
    /// buffer instead of allocated nodes. Same tree semantics —
    /// verified against the ordinary loader over every corpus
    /// document — at a fraction of the parse time and a tenth of the
    /// memory, with attribute order preserved (which the ordinary
    /// loader's parser cannot do). The right choice for reading big
    /// documents; the ordinary init remains the default while the
    /// scaffold is new.
    /// The scaffold DOCUMENT, held for as long as this query is —
    /// scaffold nodes borrow their document rather than owning it (see
    /// `SliceNode.document`), so whoever hands nodes out has to keep it.
    /// Nil for the other initialisers, which take nodes that own
    /// themselves.
    private let ownedScaffold: ScaffoldDocument?

    public init(scaffold text: String,
                stripWhitespace: Bool = false) throws {
        let document = try ScaffoldLoader.load(string: text,
                                               stripWhitespaceOnlyText: stripWhitespace)
        self.ownedScaffold = document
        self.root = document.root
    }

    public init(scaffold data: Data, stripWhitespace: Bool = false) throws {
        let document = try ScaffoldLoader.load(bytes: [UInt8](data),
                                               stripWhitespaceOnlyText: stripWhitespace)
        self.ownedScaffold = document
        self.root = document.root
    }

    /// Evaluate an XPath 3.1 expression with this document as the
    /// context item.
    ///
    /// - Parameter variables: bindings for `$name` references, as
    ///   ordinary Swift values where they map cleanly.
    public func query(_ expression: String,
                      variables: [String: XPathValue] = [:]) throws -> [XPathValue] {
        let ir = try XPathParser.parse(expression)
        var env = XPathEnvironment(contextItem: .node(root))
        for (name, value) in variables {
            env.variables[name] = [value.item]
        }
        // An evaluation is a ROOT read borrow (mutation spec §4.6.1
        // rule 3): reads proceed, piece-document edits are refused.
        return try ReadExtent.$documentOrder.withValue(true) {
            try XPathEvaluator.eval(ir, env)
        }.map(XPathValue.init(item:))
    }

    /// The common case: one value, or nil.
    ///
    /// Distinct from `query(_:).first` in intent rather than
    /// behaviour — it says at the call site that more than one result
    /// would be surprising.
    public func first(_ expression: String,
                      variables: [String: XPathValue] = [:]) throws -> XPathValue? {
        try query(expression, variables: variables).first
    }

    /// The string value of the first result, or nil — the shape most
    /// UI bindings actually want.
    public func string(_ expression: String) throws -> String? {
        try first(expression)?.string
    }
}

/// One item of a query result, in terms a caller can display without
/// knowing the data model.
///
/// `XDMSequence`'s `Item` carries the full XDM distinctions and is
/// still there underneath (`item`). This is the projection: is it a
/// node, does it have a string, does it have a number.
public struct XPathValue {

    /// The underlying XDM item — the escape hatch, deliberately public.
    public let item: Item

    public init(item: Item) { self.item = item }

    /// The node, when this result is one.
    public var node: (any XDMNode)? {
        if case .node(let n) = item { return n }
        return nil
    }

    /// The string value: a node's string value, or an atomic's lexical
    /// form. Never nil — every XDM item except a function has one, and
    /// a function yields "".
    public var string: String {
        switch item {
        case .node(let n): return n.stringValue
        case .atomic(let a): return a.lexicalForm
        default: return ""
        }
    }

    /// The numeric value, when this result is a number or a string
    /// that reads as one. Nil rather than NaN, so `if let` works.
    public var double: Double? {
        if case .atomic(let a) = item, case .number(let n) = a {
            return n.asDoublePublic
        }
        return Double(string)
    }

    /// The boolean value, when this result is one.
    public var bool: Bool? {
        if case .atomic(let a) = item, case .boolean(let b) = a { return b }
        return nil
    }

    /// The element or attribute name, when this result is a named node.
    public var name: String? { node?.nodeName?.localName }

    /// True when this result is a node — the question a tree view asks
    /// before it recurses.
    public var isNode: Bool { node != nil }
}

extension XPathValue: CustomStringConvertible {
    public var description: String { string }
}

// MARK: - Node conveniences for display

/// The accessors a tree view needs, spelled the way a view spells them.
///
/// The protocol already exposes `children`, `attributes`,
/// `stringValue` and `nodeName`; these add the two questions a view
/// asks that the data model does not: what do I put on this row, and
/// which children are worth a row of their own.
extension XDMNode {

    /// Element and attribute names as written, with prefix.
    public var displayName: String {
        guard let q = nodeName else {
            switch nodeKind {
            case .document: return "#document"
            case .text: return "#text"
            case .comment: return "#comment"
            default: return "#\(nodeKind)"
            }
        }
        if !q.prefix.isEmpty { return "\(q.prefix):\(q.localName)" }
        return q.localName
    }

    /// Children worth showing: whitespace-only text is indentation,
    /// and a row per indent is noise. A document parsed with
    /// `preserveWhitespace: false` has none of these anyway; this
    /// covers the other case without forcing the caller to reparse.
    public var displayChildren: [any XDMNode] {
        children.filter { child in
            guard child.nodeKind == .text else { return true }
            return !child.stringValue.allSatisfy { $0.isWhitespace }
        }
    }
}
