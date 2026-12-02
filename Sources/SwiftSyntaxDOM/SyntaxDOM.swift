// SyntaxDOM.swift — swift-syntax's tree as an XDMNode backend: the
// navigator. One more backend behind the protocol the evaluator walks
// (beside the scaffold, the piece document and the tree), so XPath runs
// over Swift source with nothing re-derived.
//
// THE SHAPE, node for node with swift-syntax's source-accurate view:
//   - a non-token node is an ELEMENT named by SyntaxTags (`func`, `call`,
//     or the raw kind name), with @kind (the raw name), @start / @end
//     (its tokens' extent, trivia excluded) and the kind's attributes;
//   - a token is a `token` element, @kind (the token kind's case:
//     `keyword`, `identifier`, …), @text, @start, @end, and one text
//     child, its text;
//   - trivia is HOISTED out of the nodes it borders: a token's leading
//     trivia stands before the outermost node that starts with the token,
//     its trailing trivia after the outermost node that ends with it (the
//     file element keeps its own edges). A comment is a `comment` element
//     (@kind lineComment / blockComment / docLineComment /
//     docBlockComment, @start, @end, its text); all other trivia (spaces,
//     newlines, …) is plain text.
//   - an EMPTY node (no tokens: an absent attribute list, say) stands at
//     the start of the token after it.
// So string(.) of every element is its node's `trimmedDescription` — the
// source, byte for byte, without the trivia at its edges — and string(/)
// is the file.
//
// OFFSETS are Unicode SCALAR indices into the file, the code DOM's unit.
// swift-syntax counts UTF-8 bytes; the conversion happens here, once, and
// nowhere else (`ScalarOffsets`).

import XDM
import SwiftSyntax

/// UTF-8 byte offset → Unicode scalar index, for one text.
struct ScalarOffsets {
    private var table: [Int32]
    init(_ text: String) {
        table = []
        table.reserveCapacity(text.utf8.count + 1)
        var scalar: Int32 = 0
        for s in text.unicodeScalars {
            let n = String(s).utf8.count
            for _ in 0..<n { table.append(scalar) }
            scalar += 1
        }
        table.append(scalar)
    }
    subscript(_ byte: Int) -> Int { Int(table[byte]) }
    subscript(_ p: AbsolutePosition) -> Int { Int(table[p.utf8Offset]) }
}

/// One node of a Swift code DOM. Elements carry the Syntax node they
/// stand for (nil for a comment); attributes and text carry their value.
public final class SyntaxDOMNode: XDMNode {
    public let nodeKind: NodeKind
    public let nodeName: QName?
    let value: String
    /// The swift-syntax node this element stands for (non-token or token).
    public let syntax: Syntax?
    /// The element's extent in the file, in scalars (trivia excluded).
    public let range: Range<Int>?
    /// Element index in preorder (the editor's index), -1 for non-elements.
    let elementIndex: Int
    /// The element's tag, for an element.
    var tag: String { nodeName?.localName ?? "" }

    weak var parentNode: SyntaxDOMNode?
    var childNodes: [SyntaxDOMNode] = []
    var attributeNodes: [SyntaxDOMNode] = []
    public internal(set) var documentPosition: Int = 0

    init(kind: NodeKind, name: String? = nil, value: String = "", syntax: Syntax? = nil,
         range: Range<Int>? = nil, elementIndex: Int = -1) {
        nodeKind = kind
        nodeName = name.map { QName(localName: $0) }
        self.value = value
        self.syntax = syntax
        self.range = range
        self.elementIndex = elementIndex
    }

    public var stringValue: String {
        switch nodeKind {
        case .element, .document:
            var out = ""
            func walk(_ n: SyntaxDOMNode) {
                for c in n.childNodes {
                    if c.nodeKind == .text { out += c.value } else if c.nodeKind == .element { walk(c) }
                }
            }
            walk(self)
            return out
        default:
            return value
        }
    }

    public var parent: (any XDMNode)? { parentNode }
    public var children: [any XDMNode] { childNodes }
    public var attributes: [any XDMNode] { attributeNodes }
    public var inScopeNamespaces: [String: String] { ["xml": Namespaces.xml] }

    /// The attribute NAME's value.
    public func attribute(_ name: String) -> String? {
        attributeNodes.first { $0.nodeName?.localName == name }?.value
    }
}

/// The DOM of one Swift source text: the document node and its elements in
/// preorder (the editor's indices), with the parse's damage counts.
final class SyntaxTree {
    let text: String
    let scalars: [Unicode.Scalar]
    let source: SourceFileSyntax
    let document: SyntaxDOMNode
    private(set) var elements: [SyntaxDOMNode] = []
    /// Missing tokens (the parser inserted them to recover) and
    /// unexpected-node collections (text it could not place): what an
    /// edit must not add to.
    private(set) var missing = 0
    private(set) var unexpected = 0

    init(text: String, source: SourceFileSyntax, path: String?) {
        self.text = text
        self.scalars = Array(text.unicodeScalars)
        self.source = source
        let offsets = ScalarOffsets(text)
        let scalarsCount = scalars.count
        document = SyntaxDOMNode(kind: .document)
        var position = 0
        func place(_ n: SyntaxDOMNode, in parent: SyntaxDOMNode) {
            n.parentNode = parent
            n.documentPosition = position
            position += 1
            parent.childNodes.append(n)
        }
        func attributes(_ e: SyntaxDOMNode, _ pairs: [(String, String)]) {
            for (k, v) in pairs {
                let a = SyntaxDOMNode(kind: .attribute, name: k, value: v)
                a.parentNode = e
                a.documentPosition = position
                position += 1
                e.attributeNodes.append(a)
            }
        }
        func element(_ tag: String, _ syntax: Syntax?, _ range: Range<Int>) -> SyntaxDOMNode {
            let e = SyntaxDOMNode(kind: .element, name: tag, syntax: syntax, range: range,
                                  elementIndex: elements.count)
            elements.append(e)
            return e
        }
        func trivia(_ pieces: Trivia, from start: AbsolutePosition, in parent: SyntaxDOMNode) {
            var at = start
            var pending = ""
            func flush() {
                if !pending.isEmpty { place(SyntaxDOMNode(kind: .text, value: pending), in: parent); pending = "" }
            }
            for piece in pieces {
                let len = piece.sourceLength
                var written = ""
                piece.write(to: &written)
                let kind: String?
                switch piece {
                case .lineComment: kind = "lineComment"
                case .blockComment: kind = "blockComment"
                case .docLineComment: kind = "docLineComment"
                case .docBlockComment: kind = "docBlockComment"
                default: kind = nil
                }
                if let kind {
                    flush()
                    let c = element("comment", nil, offsets[at]..<offsets[at + len])
                    place(c, in: parent)
                    attributes(c, [("kind", kind), ("start", "\(offsets[at])"),
                                   ("end", "\(offsets[at + len])")])
                    place(SyntaxDOMNode(kind: .text, value: written), in: c)
                } else {
                    pending += written
                }
                at = at + len
            }
            flush()
        }
        // An empty node (no tokens) stands inside its parent: at the end of
        // the token before it there, or at the parent's start when it leads —
        // never before trivia, never at a neighbour's token.
        func trimmedRange(_ node: Syntax, in parentRange: Range<Int>) -> Range<Int> {
            if node.firstToken(viewMode: .sourceAccurate) == nil {
                var at = parentRange.lowerBound
                if let prev = node.previousToken(viewMode: .sourceAccurate) {
                    let end = offsets[prev.endPositionBeforeTrailingTrivia]
                    if end > parentRange.lowerBound { at = end }
                }
                return at..<at
            }
            return offsets[node.positionAfterSkippingLeadingTrivia]..<offsets[node.endPositionBeforeTrailingTrivia]
        }
        // TRIVIA IS HOISTED: a token's leading trivia goes before the
        // OUTERMOST node that starts with it, its trailing trivia after the
        // outermost node that ends with it — so a doc comment stands before
        // its declaration's statement, and a trailing comment after the
        // statement it follows, never inside an expression. LEADING / TRAILING
        // say the caller has already placed this node's edge trivia.
        func visit(_ node: Syntax, in parent: SyntaxDOMNode, range parentRange: Range<Int>,
                   leading: Bool, trailing: Bool) {
            if let token = node.as(TokenSyntax.self) {
                guard token.presence == .present else { return }
                if !leading { trivia(token.leadingTrivia, from: token.position, in: parent) }
                let s = offsets[token.positionAfterSkippingLeadingTrivia]
                let e = offsets[token.endPositionBeforeTrailingTrivia]
                let t = element("token", node, s..<e)
                place(t, in: parent)
                attributes(t, [("kind", SyntaxTags.tokenKind(token.tokenKind)), ("text", token.text),
                               ("start", "\(s)"), ("end", "\(e)")])
                if !token.text.isEmpty { place(SyntaxDOMNode(kind: .text, value: token.text), in: t) }
                if !trailing { trivia(token.trailingTrivia, from: token.endPositionBeforeTrailingTrivia, in: parent) }
                return
            }
            if node.kind == .unexpectedNodes { unexpected += 1 }
            let first = node.firstToken(viewMode: .sourceAccurate)
            let last = node.lastToken(viewMode: .sourceAccurate)
            if !leading, let first { trivia(first.leadingTrivia, from: first.position, in: parent) }
            let range = trimmedRange(node, in: parentRange)
            let el = element(SyntaxTags.tag(node.kind), node, range)
            place(el, in: parent)
            var pairs: [(String, String)] = [("kind", SyntaxTags.rawName(node.kind)),
                                             ("start", "\(range.lowerBound)"), ("end", "\(range.upperBound)")]
            if node.kind == .sourceFile, let path {
                pairs.append(("name", path.split(separator: "/").last.map(String.init) ?? path))
                pairs.append(("path", path))
            }
            attributes(el, pairs + SyntaxTags.attributes(node))
            let kids = Array(node.children(viewMode: .sourceAccurate))
            let firstWith = kids.firstIndex { $0.firstToken(viewMode: .sourceAccurate) != nil }
            let lastWith = kids.lastIndex { $0.firstToken(viewMode: .sourceAccurate) != nil }
            // the file element holds its own edge trivia: nothing stands outside it
            let top = node.kind == .sourceFile
            for (k, child) in kids.enumerated() {
                visit(child, in: el, range: range, leading: k == firstWith && !top,
                      trailing: k == lastWith && !top)
            }
            if !trailing, let last { trivia(last.trailingTrivia, from: last.endPositionBeforeTrailingTrivia, in: parent) }
        }
        document.documentPosition = position
        position += 1
        visit(Syntax(source), in: document, range: 0..<scalarsCount, leading: true, trailing: true)
        // missing tokens are absent from the source-accurate view: count them
        // over the full one
        for token in source.tokens(viewMode: .all) where token.presence == .missing { missing += 1 }
    }

    var root: SyntaxDOMNode { elements[0] }
}
