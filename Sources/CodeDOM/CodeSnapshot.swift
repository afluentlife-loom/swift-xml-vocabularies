// CodeSnapshot.swift — one revision of a file as the editor holds it: the
// text, its code DOM loaded for XPath, and the DOM's elements in document
// order with the spans the CL side's splice.lisp reasons with.
//
// The elements are listed in the order CodeDOMXML writes them (a projected
// node's synthetic <head> first, then its children), which is the XDM
// document order of `document`; `xdm` is the same list as the scaffold's
// nodes, checked element for element when a snapshot is made, so an
// element index names one node in both.

import XDM
import XPath

struct CodeSnapshot {
    struct Element {
        let tag: String
        /// Sorted by name, as the canonical XML writes them.
        let attributes: [(name: String, value: String)]
        /// The owned span (the projection's: comments it owns included).
        let span: (start: Int, end: Int)?
        /// The raw span: its own tokens (splice.lisp NODE-RAW-SPAN).
        let raw: (start: Int, end: Int)?
        /// The parent's index, -1 for the file element.
        let parent: Int
    }

    let scalars: [Unicode.Scalar]
    let parsed: ParsedSource
    let document: CodeDocument
    let elements: [Element]
    let xdm: [any XDMNode]
    /// XDM documentPosition -> element index.
    let byPosition: [Int: Int]

    init(scalars: [Unicode.Scalar], path: String?) throws {
        let parsed = SourceParser.parse(scalars)
        let file = Builder(source: parsed).fileNode(path: path)
        var projection = Projection(source: parsed)
        projection.project(file)
        let xml = CodeDOMXML(projection: projection).render(file)
        let document = CodeDocument(xml: xml, document: try XPathDocument(scaffold: xml))

        var elements: [Element] = []
        func element(_ tag: String, _ attributes: [(name: String, value: String)],
                     _ span: (start: Int, end: Int)?, _ raw: (start: Int, end: Int)?,
                     _ parent: Int) -> Int {
            elements.append(Element(tag: tag, attributes: attributes, span: span, raw: raw,
                                    parent: parent))
            return elements.count - 1
        }
        func walk(_ n: CodeNode, _ parent: Int) {
            let span = n.spanStart.flatMap { s in n.spanEnd.map { (s, $0) } }
            let raw = n.kind == .file ? (0, scalars.count) : n.rawSpan
            let me = element(n.tag, n.attributes.sorted {
                $0.name.unicodeScalars.lexicographicallyPrecedes($1.name.unicodeScalars)
            }, span, raw, parent)
            // CodeDOMXML.children: a head only under a projected, spanned node
            if n.projected, span != nil, let h = n.headSpan {
                _ = element("head", [], (h.start, h.end), n.headRaw, me)
            }
            for c in n.children { walk(c, me) }
        }
        walk(file, -1)

        var xdm: [any XDMNode] = []
        func collect(_ x: any XDMNode) {
            if x.nodeKind == .element { xdm.append(x) }
            for c in x.children { collect(c) }
        }
        collect(document.document.root)
        guard xdm.count == elements.count,
              zip(xdm, elements).allSatisfy({ $0.nodeName?.localName == $1.tag }) else {
            throw XDMError(.FODC0006,
                           "code-dom: the snapshot's \(elements.count) elements are not the document's \(xdm.count)")
        }
        var byPosition: [Int: Int] = [:]
        for (i, x) in xdm.enumerated() { byPosition[x.documentPosition] = i }

        self.scalars = scalars
        self.parsed = parsed
        self.document = document
        self.elements = elements
        self.xdm = xdm
        self.byPosition = byPosition
    }

    var text: String { String(String.UnicodeScalarView(scalars)) }

    func slice(_ from: Int, _ to: Int) -> String {
        String(String.UnicodeScalarView(scalars[from..<to]))
    }

    /// The element index of NODE, a node of THIS snapshot's document.
    func index(of node: any XDMNode) -> Int? {
        var top: any XDMNode = node
        while let p = top.parent { top = p }
        guard top === document.document.root, node.nodeKind == .element else { return nil }
        return byPosition[node.documentPosition]
    }

    /// How damaged the lexical parse is (lossless-edit.lisp %DAMAGE): its
    /// error and unfinished nodes, plus one when it had to resynchronise.
    var damage: Int {
        var n = parsed.recoveredP ? 1 : 0
        func walk(_ p: PNode) {
            if p.kind == .error || p.incompleteP { n += 1 }
            p.children.forEach(walk)
        }
        parsed.forms.forEach(walk)
        return n
    }

    func children(of i: Int) -> [Int] {
        // elements are in document order, so a node's children follow it
        var out: [Int] = []
        var j = i + 1
        while j < elements.count {
            if elements[j].parent == i { out.append(j) }
            else if !isDescendant(j, of: i) { break }
            j += 1
        }
        return out
    }

    func isDescendant(_ j: Int, of i: Int) -> Bool {
        var p = elements[j].parent
        while p >= 0 { if p == i { return true }; p = elements[p].parent }
        return false
    }
}
