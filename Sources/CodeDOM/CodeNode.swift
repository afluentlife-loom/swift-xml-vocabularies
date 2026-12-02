// CodeNode.swift — the code DOM's node, as the CL side's CODE-NODE.
//
// One class with a kind, not a hierarchy: the CL builder distinguishes
// CODE-FORM from CODE-ATOM in exactly one place that matters here (the
// projection's OWNED-ATOMS), and a kind is enough to say it.

final class CodeNode {
    enum Kind { case file, form, atom, head }

    let kind: Kind
    let tag: String
    var children: [CodeNode] = []
    /// The builder's attributes; SET-ATTRIBUTE semantics (a second set of
    /// one name replaces its value). Order is not observable: the
    /// canonical XML sorts them.
    private(set) var attributes: [(name: String, value: String)] = []

    /// The parse node this node was built from (its ORIGIN), or the one
    /// the builder NOTEd for a node it made without a source.
    var origin: PNode?
    var noted: PNode?
    var pn: PNode? { origin ?? noted }

    var spanStart: Int?
    var spanEnd: Int?
    /// The head token's owned span, when the builder kept it only as an
    /// attribute (projection.lisp NODE-HEAD).
    var headSpan: (start: Int, end: Int)?
    /// The RAW spans (splice.lisp NODE-RAW-SPAN): the node's own tokens,
    /// without the comments ownership widens its span over — a wrapper's
    /// from its first child's first token to its last's last. The editor
    /// (CodeEditor) places splices and matches identity by these.
    var rawSpan: (start: Int, end: Int)?
    var headRaw: (start: Int, end: Int)?
    /// Its file's projection is live under it (NODE-PROJECTION set).
    var projected = false

    init(_ kind: Kind, _ tag: String) {
        self.kind = kind
        self.tag = tag
    }

    func set(_ name: String, _ value: String) {
        if let i = attributes.firstIndex(where: { $0.name == name }) {
            attributes[i].value = value
        } else {
            attributes.append((name, value))
        }
    }

    func attribute(_ name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }
}
