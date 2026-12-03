import XCTest
@testable import XDM
import XPath
@testable import XSLT

/// The laws of the scaffold-mutation substrate — the Swift port of the
/// CL engine's tools/mutation-differential.lisp, which holds
/// src/dom/mutation.lisp to docs/scaffold-mutation-spec.md §7.
///
/// ORACLE. The CL suite applies each edit script to cxml-stp, a mutable
/// DOM decades old. Swift has no mutable tree, so the oracle is a small
/// one written here (`OracleNode`): plain arrays, no merging, no runs —
/// nothing the substrate's representation could share a bug with. It
/// loads through XMLLoader (Foundation's parser, not the scaffold),
/// applies the script, serialises with its own namespace fixup, and is
/// re-parsed by the scaffold, so both legs are compared in ONE
/// representation. The comparison coalesces adjacent text (the XDM
/// view) and `count(//text())` is asserted separately — the merge law,
/// which the coalescing would otherwise hide.
///
/// Script ops address ELEMENT-child ordinals from the document element,
/// so a text-node split cannot desynchronise the legs; random scripts
/// are seeded, and the generator applies each op to its own oracle tree
/// so every path is valid at the moment it runs.
///
/// Placement: this target and not XDMTests, because the laws need the
/// XPath evaluator and the piece serialiser, which XDMTests cannot see.
final class MutationLawTests: XCTestCase {

    // MARK: - Corpus (the CL suite's *documents* and *fragments*)

    static let documents: [(String, String)] = [
        ("flat", "<r><a id='1'/><b/><c/></r>"),
        ("nested", "<r><a><b>t</b></a><c/></r>"),
        ("mixed", "<r>lead<a>one</a>mid<b>two &amp; three</b>tail</r>"),
        ("ns", "<r xmlns:p='urn:p'><p:a p:k='v'><b xmlns='urn:d'><c/></b></p:a><p:d/></r>"),
        ("prolog", "<r><!--c1--><?pi data?><a><![CDATA[x<y]]></a><b k='1' j='2'>t</b></r>"),
        ("deep", "<r><a><b><c><d>deep</d></c></b></a><e/><f><g/></f></r>"),
    ]
    static func xml(_ name: String) -> String { documents.first { $0.0 == name }!.1 }

    static let fragments = ["<f><x/></f>", "<f>text</f>", "<f><y a='1'>in</y><z/></f>",
                            "<f>lead<w/>trail</f>", "<f xmlns:q='urn:q'><q:n q:m='1'/></f>"]

    /// SliceNodes borrow their document (`unowned`), so every scaffold
    /// this suite parses is kept for the test's life.
    var keep: [ScaffoldDocument] = []
    var pass = 0
    var failures: [String] = []

    func scaffold(_ xml: String) -> SliceNode {
        let document = try! ScaffoldLoader.load(string: xml)
        keep.append(document)
        return document.root
    }

    func ok(_ condition: Bool, _ label: @autoclosure () -> String,
            file: StaticString = #filePath, line: UInt = #line) {
        if condition { pass += 1 } else {
            failures.append(label())
            XCTFail(label(), file: file, line: line)
        }
    }

    /// Print the law's tally, the shape the CL runner reports.
    func report(_ law: String) {
        print("  \(law.padding(toLength: 40, withPad: " ", startingAt: 0)) pass \(pass), fail \(failures.count)")
    }

    // MARK: - Script ops

    enum Op {
        case delete([Int])
        case replaceChildren([Int], Int?, Int?, String)
        case insertBefore([Int], String)
        case insertAfter([Int], String)
        case appendChild([Int], String)
        case setAttribute([Int], String, String)
        case removeAttribute([Int], String)
        case setText([Int], String)
        case setComment([Int], String)
        case setPI([Int], String)
        case setAttributeContent([Int], String, String)
    }

    // MARK: - The oracle

    final class OracleNode {
        enum Kind { case document, element, text, comment, pi }
        let kind: Kind
        var name: QName?
        var value: String
        var attributes: [(name: QName, value: String)] = []
        var children: [OracleNode] = []
        weak var parent: OracleNode?
        var declarations: [(prefix: String, uri: String)] = []

        init(_ kind: Kind, name: QName? = nil, value: String = "") {
            self.kind = kind; self.name = name; self.value = value
        }

        var elementChildren: [OracleNode] { children.filter { $0.kind == .element } }

        /// Copy any backend's node. A copy's TOP carries the source's
        /// whole in-scope scope (copy-namespaces="yes", XQUF insert's
        /// rule); an interior element carries what its own position
        /// adds to its parent's scope.
        static func copy(_ node: any XDMNode, top: Bool) -> OracleNode? {
            switch node.nodeKind {
            case .document:
                let d = OracleNode(.document)
                for c in node.children { if let k = copy(c, top: true) { d.append(k) } }
                return d
            case .element:
                let e = OracleNode(.element, name: node.nodeName)
                let scope = node.inScopeNamespaces.filter { $0.key != "xml" }
                let above = top ? [:] : (node.parent?.inScopeNamespaces ?? [:])
                e.declarations = scope.filter { above[$0.key] != $0.value }
                    .sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
                e.attributes = node.attributes.map { ($0.nodeName!, $0.stringValue) }
                for c in node.children { if let k = copy(c, top: false) { e.append(k) } }
                return e
            case .text: return OracleNode(.text, value: node.stringValue)
            case .comment: return OracleNode(.comment, value: node.stringValue)
            case .processingInstruction:
                return OracleNode(.pi, name: node.nodeName, value: node.stringValue)
            default: return nil
            }
        }

        func append(_ c: OracleNode) { c.parent = self; children.append(c) }
        func insert(_ c: OracleNode, at i: Int) { c.parent = self; children.insert(c, at: i) }
        func remove(_ c: OracleNode) { children.removeAll { $0 === c } }
    }

    static func oracleParse(_ xml: String) -> OracleNode {
        OracleNode.copy(try! XMLLoader.load(string: xml), top: true)!
    }

    static func oracleFragment(_ xml: String) -> [OracleNode] {
        let doc = try! XMLLoader.load(string: xml)
        let f = doc.children.first { $0.nodeKind == .element }!
        return f.children.compactMap { OracleNode.copy($0, top: true) }
    }

    static func locate(_ doc: OracleNode, _ path: [Int]) -> OracleNode {
        var node = doc.elementChildren[0]
        for i in path { node = node.elementChildren[i] }
        return node
    }

    static func oracleApply(_ doc: OracleNode, _ op: Op) {
        switch op {
        case .delete(let path):
            let n = locate(doc, path); n.parent!.remove(n)
        case .replaceChildren(let path, let from, let to, let xml):
            let n = locate(doc, path)
            let elements = n.elementChildren
            let start = from.map { f in n.children.firstIndex { $0 === elements[f] }! } ?? 0
            let end = to.map { t in n.children.firstIndex { $0 === elements[t] }! }
                ?? n.children.count - 1
            if end >= start { n.children.removeSubrange(start...end) }
            for (k, c) in oracleFragment(xml).enumerated() { n.insert(c, at: start + k) }
        case .insertBefore(let path, let xml):
            let n = locate(doc, path), p = n.parent!
            let at = p.children.firstIndex { $0 === n }!
            for (k, c) in oracleFragment(xml).enumerated() { p.insert(c, at: at + k) }
        case .insertAfter(let path, let xml):
            let n = locate(doc, path), p = n.parent!
            let at = p.children.firstIndex { $0 === n }! + 1
            for (k, c) in oracleFragment(xml).enumerated() { p.insert(c, at: at + k) }
        case .appendChild(let path, let xml):
            let n = locate(doc, path)
            for c in oracleFragment(xml) { n.append(c) }
        case .setAttribute(let path, let local, let value):
            let n = locate(doc, path)
            if let i = n.attributes.firstIndex(where: {
                $0.name.localName == local && $0.name.namespaceURI.isEmpty }) {
                n.attributes[i].value = value
            } else {
                n.attributes.append((QName(localName: local), value))
            }
        case .removeAttribute(let path, let local):
            locate(doc, path).attributes.removeAll {
                $0.name.localName == local && $0.name.namespaceURI.isEmpty }
        case .setText(let path, let text):
            // One XDM text node may be several adjacent oracle texts after
            // an insertion: set the first of the run, drop the rest.
            let n = locate(doc, path)
            guard let first = n.children.firstIndex(where: { $0.kind == .text }) else { return }
            var end = first + 1
            while end < n.children.count, n.children[end].kind == .text { end += 1 }
            n.children.removeSubrange(first + 1..<end)
            if text.isEmpty { n.children.remove(at: first) } else { n.children[first].value = text }
        case .setComment(let path, let text):
            locate(doc, path).children.first { $0.kind == .comment }?.value = text
        case .setPI(let path, let text):
            locate(doc, path).children.first { $0.kind == .pi }?.value = text
        case .setAttributeContent(let path, let local, let value):
            let n = locate(doc, path)
            if let i = n.attributes.firstIndex(where: {
                $0.name.localName == local && $0.name.namespaceURI.isEmpty }) {
                n.attributes[i].value = value
            }
        }
    }

    static func escape(_ s: String, attribute: Bool) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where attribute: out += "&quot;"
            case "\n" where attribute: out += "&#10;"
            case "\t" where attribute: out += "&#9;"
            case "\r": out += "&#13;"
            default: out.append(c)
            }
        }
        return out
    }

    /// Serialise with namespace FIXUP: declarations as carried, then
    /// whatever the element's and its attributes' names need, then
    /// `xmlns=""` for a no-namespace element under a default.
    static func serialise(_ n: OracleNode, scope: [String: String] = [:], into out: inout String) {
        switch n.kind {
        case .document:
            for c in n.children { serialise(c, scope: scope, into: &out) }
        case .element:
            var scope = scope
            var emit: [(String, String)] = []
            func bind(_ prefix: String, _ uri: String) {
                if (scope[prefix] ?? "") != uri { scope[prefix] = uri; emit.append((prefix, uri)) }
            }
            for (p, u) in n.declarations { bind(p, u) }
            bind(n.name!.prefix, n.name!.namespaceURI)
            for a in n.attributes where !a.name.prefix.isEmpty { bind(a.name.prefix, a.name.namespaceURI) }
            out += "<\(n.name!.lexicalForm)"
            for (p, u) in emit {
                out += p.isEmpty ? " xmlns=\"" : " xmlns:\(p)=\""
                out += escape(u, attribute: true) + "\""
            }
            for a in n.attributes {
                out += " \(a.name.lexicalForm)=\"\(escape(a.value, attribute: true))\""
            }
            if n.children.isEmpty { out += "/>"; return }
            out += ">"
            for c in n.children { serialise(c, scope: scope, into: &out) }
            out += "</\(n.name!.lexicalForm)>"
        case .text: out += escape(n.value, attribute: false)
        case .comment: out += "<!--\(n.value)-->"
        case .pi:
            out += n.value.isEmpty ? "<?\(n.name!.localName)?>" : "<?\(n.name!.localName) \(n.value)?>"
        }
    }

    /// The trusted answer: SCRIPT over the oracle, serialised, re-parsed
    /// by the scaffold.
    func oracle(_ xml: String, _ script: [Op]) -> SliceNode {
        let doc = Self.oracleParse(xml)
        for op in script { Self.oracleApply(doc, op) }
        var out = ""
        Self.serialise(doc, into: &out)
        return scaffold(out)
    }

    // MARK: - The substrate leg

    enum Backend { case scaffold, tree, piece }
    var backend = Backend.scaffold

    static func elementChildren(_ n: any XDMNode) -> [any XDMNode] {
        n.children.filter { $0.nodeKind == .element }
    }

    static func locate(_ root: PieceNode, _ path: [Int]) -> PieceNode {
        var node = elementChildren(root)[0]
        for i in path { node = elementChildren(node)[i] }
        return node as! PieceNode
    }

    /// The children of XML's document element, from the backend in
    /// force — §5: "a list of nodes from ANY backend".
    func fragment(_ xml: String) -> [any XDMNode] {
        switch backend {
        case .scaffold:
            return Self.elementChildren(scaffold(xml))[0].children
        case .tree:
            return Self.elementChildren(try! XMLLoader.load(string: xml))[0].children
        case .piece:
            let builder = PieceBuilder()
            builder.appendCopy(of: Self.elementChildren(scaffold(xml))[0])
            return builder.rootNode.children[0].children
        }
    }

    func substrateApply(_ root: PieceNode, _ op: Op) throws {
        func attribute(_ n: PieceNode, _ local: String) -> PieceNode? {
            n.attributes.first {
                $0.nodeName?.localName == local && ($0.nodeName?.namespaceURI ?? "").isEmpty
            } as? PieceNode
        }
        func firstChild(_ n: PieceNode, _ kind: NodeKind) -> PieceNode? {
            n.children.first { $0.nodeKind == kind } as? PieceNode
        }
        switch op {
        case .delete(let path): try Self.locate(root, path).delete()
        case .replaceChildren(let path, let from, let to, let xml):
            let n = Self.locate(root, path)
            let elements = Self.elementChildren(n).map { $0 as! PieceNode }
            try n.replaceChildren(from: from.map { elements[$0] }, to: to.map { elements[$0] },
                                  with: fragment(xml))
        case .insertBefore(let path, let xml): try Self.locate(root, path).insertBefore(fragment(xml))
        case .insertAfter(let path, let xml): try Self.locate(root, path).insertAfter(fragment(xml))
        case .appendChild(let path, let xml): try Self.locate(root, path).appendChild(fragment(xml))
        case .setAttribute(let path, let local, let value):
            try Self.locate(root, path).setAttribute(QName(localName: local), value)
        case .removeAttribute(let path, let local):
            let n = Self.locate(root, path)
            if let a = attribute(n, local) { try n.removeAttribute(a) }
        case .setText(let path, let text):
            try firstChild(Self.locate(root, path), .text)?.setContent(text)
        case .setComment(let path, let text):
            try firstChild(Self.locate(root, path), .comment)?.setContent(text)
        case .setPI(let path, let text):
            try firstChild(Self.locate(root, path), .processingInstruction)?.setContent(text)
        case .setAttributeContent(let path, let local, let value):
            try attribute(Self.locate(root, path), local)?.setContent(value)
        }
    }

    func substrate(_ xml: String, _ script: [Op]) throws -> PieceNode {
        let root = PieceDocument.editable(scaffold(xml))
        for op in script { try substrateApply(root, op) }
        return root
    }

    // MARK: - Comparison and XPath helpers

    /// The first difference from the document element down; nil when
    /// the trees agree. Adjacent text is COALESCED — the XDM view —
    /// and attributes compared as SETS.
    static func mismatch(_ a: any XDMNode, _ b: any XDMNode, path: String = "") -> String? {
        if a.nodeKind != b.nodeKind { return "\(path): kind \(a.nodeKind) vs \(b.nodeKind)" }
        if a.nodeName?.localName != b.nodeName?.localName
            || a.nodeName?.namespaceURI != b.nodeName?.namespaceURI {
            return "\(path): name \(String(describing: a.nodeName)) vs \(String(describing: b.nodeName))"
        }
        if [.text, .comment, .attribute, .processingInstruction].contains(a.nodeKind),
           a.stringValue != b.stringValue {
            return "\(path): value \(a.stringValue.debugDescription) vs \(b.stringValue.debugDescription)"
        }
        func key(_ n: any XDMNode) -> String {
            "{\(n.nodeName?.namespaceURI ?? "")}\(n.nodeName?.localName ?? "")=\(n.stringValue)"
        }
        let aa = Set(a.attributes.map(key)), ba = Set(b.attributes.map(key))
        if aa != ba { return "\(path): attributes \(aa.symmetricDifference(ba))" }
        enum Item { case text(String), node(any XDMNode) }
        func coalesced(_ n: any XDMNode) -> [Item] {
            var out: [Item] = []
            for c in n.children {
                if c.nodeKind == .text {
                    if case .text(let t)? = out.last { out[out.count - 1] = .text(t + c.stringValue) }
                    else { out.append(.text(c.stringValue)) }
                } else { out.append(.node(c)) }
            }
            return out
        }
        let ak = coalesced(a), bk = coalesced(b)
        if ak.count != bk.count { return "\(path): \(ak.count) children vs \(bk.count)" }
        for (k, (x, y)) in zip(ak, bk).enumerated() {
            switch (x, y) {
            case (.text(let s), .text(let t)):
                if s != t { return "\(path)/text()[\(k)]: \(s.debugDescription) vs \(t.debugDescription)" }
            case (.node(let m), .node(let n)):
                if let d = mismatch(m, n, path: "\(path)/\(m.nodeName?.localName ?? "\(m.nodeKind)")[\(k)]") {
                    return d
                }
            default: return "\(path)[\(k)]: text vs node"
            }
        }
        return nil
    }

    static func sameTree(_ a: any XDMNode, _ b: any XDMNode) -> String? {
        mismatch(elementChildren(a)[0], elementChildren(b)[0])
    }

    static func xp(_ expression: String, _ node: any XDMNode) -> XPathValue? {
        try! XPathDocument(root: node).query(expression).first
    }
    static func count(_ expression: String, _ node: any XDMNode) -> Int {
        Int(xp("count(\(expression))", node)?.double ?? -1)
    }
    static func string(_ expression: String, _ node: any XDMNode) -> String {
        xp("string(\(expression))", node)?.string ?? "<none>"
    }
    static func elements(_ node: any XDMNode) -> [any XDMNode] {
        try! XPathDocument(root: node).query("//*").compactMap(\.node)
    }

    /// Document order over every node, as the XPath union sorts it, as
    /// comparable triples.
    static func orderSignature(_ root: any XDMNode) -> [String] {
        try! XPathDocument(root: root).query("//node() | //@*").compactMap(\.node).map {
            let value = [.element, .document].contains($0.nodeKind) ? "" : $0.stringValue
            return "\($0.nodeKind)|\($0.nodeName?.localName ?? "")|\(value)"
        }
    }

    /// Every node's RECORD index in STRUCTURAL pre-order — independent
    /// of documentPosition, which is the thing under test.
    static func indexOrderSignature(_ root: PieceNode) -> [Int] {
        var out: [Int] = []
        func walk(_ n: any XDMNode) {
            out.append((n as! PieceNode).index)
            for a in n.attributes { out.append((a as! PieceNode).index) }
            for c in n.children { walk(c) }
        }
        walk(root)
        return out
    }

    /// Every element/attribute whose prefix does not resolve, at its own
    /// position, to the URI its record carries. Names carry their URI
    /// per record, so tree comparison cannot see carriage at all; this
    /// is the observation that can.
    static func namespaceCarriageDefects(_ root: any XDMNode) -> [String] {
        var out: [String] = []
        for element in elements(root) {
            for n in [element] + element.attributes {
                let name = n.nodeName!
                let bound = name.prefix.isEmpty && n.nodeKind == .attribute
                    ? "" : (element.inScopeNamespaces[name.prefix] ?? "")
                if bound != name.namespaceURI {
                    out.append("\(name.lexicalForm) carries \(name.namespaceURI), prefix resolves to \(bound)")
                }
            }
        }
        return out
    }

    static func attributeCountSignature(_ root: any XDMNode) -> [Int] {
        elements(root).map { $0.attributes.count }
    }

    /// The edited document through the piece SERIALISER — the route an
    /// output file takes — re-parsed by the scaffold.
    func serialisedAndReparsed(_ root: PieceNode) -> SliceNode {
        scaffold(Serializer.serialize(root, method: .xml))
    }

    static func names(_ n: any XDMNode) -> [String] {
        elementChildren(n).map { $0.nodeName!.localName }
    }

    // MARK: - Random scripts (seeded)

    struct SplitMix64 {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
    }

    static func elementPaths(_ doc: OracleNode) -> [[Int]] {
        var out: [[Int]] = []
        func walk(_ e: OracleNode, _ path: [Int]) {
            out.append(path)
            for (i, c) in e.elementChildren.enumerated() { walk(c, path + [i]) }
        }
        walk(doc.elementChildren[0], [])
        return out
    }

    /// N random ops over XML — the nine choices of the CL generator.
    static func randomScript(_ xml: String, _ n: Int, seed: UInt64) -> [Op] {
        let doc = oracleParse(xml)
        var rng = SplitMix64(state: seed)
        var script: [Op] = []
        for k in 0..<n {
            let paths = elementPaths(doc)
            let path = paths[rng.next(paths.count)]
            let node = locate(doc, path)
            let fragment = fragments[rng.next(fragments.count)]
            var op: Op?
            switch rng.next(9) {
            case 0: if !path.isEmpty { op = .delete(path) }       // never the root
            case 1: if !path.isEmpty { op = .insertBefore(path, fragment) }
            case 2: if !path.isEmpty { op = .insertAfter(path, fragment) }
            case 3: op = .appendChild(path, fragment)
            case 4: op = .setAttribute(path, ["id", "k", "new"][rng.next(3)], "v\(k)")
            case 5:
                if !node.attributes.isEmpty {
                    op = .removeAttribute(path, node.attributes[rng.next(node.attributes.count)].name.localName)
                }
            case 6:
                if node.children.contains(where: { $0.kind == .text }) {
                    op = .setText(path, rng.next(4) == 0 ? "" : "t\(k)")
                }
            default:
                let count = node.elementChildren.count
                if count == 0 { op = .appendChild(path, fragment) } else {
                    let from = rng.next(count)
                    op = .replaceChildren(path, from, from + rng.next(count - from), fragment)
                }
            }
            if let op { oracleApply(doc, op); script.append(op) }
        }
        return script
    }

    // MARK: - The overlay-vs-oracle check every script goes through

    @discardableResult
    func overlayVsOracle(_ name: String, _ xml: String, _ script: [Op]) -> PieceNode? {
        let expected = oracle(xml, script)
        let actual: PieceNode
        do { actual = try substrate(xml, script) } catch {
            ok(false, "\(name): substrate threw \(error)  script \(script)")
            return nil
        }
        let diff = Self.sameTree(actual, expected)
        ok(diff == nil, "\(name): overlay vs oracle: \(diff ?? "")  script \(script)")
        // Coalescing would hide an unmerged seam (XQUF §2.4.4): the
        // text-node counts must agree too.
        let (at, et) = (Self.count("//text()", actual), Self.count("//text()", expected))
        ok(at == et, "\(name): text nodes merged at seams (\(at) vs oracle \(et))  script \(script)")
        // Attributes compare as SETS, so a duplicate is invisible to the
        // tree comparison; the counts are what see it.
        let (aa, ea) = (Self.count("//@*", actual), Self.count("//@*", expected))
        ok(aa == ea, "\(name): attribute axis (\(aa) vs oracle \(ea))  script \(script)")
        ok(Self.attributeCountSignature(actual) == Self.attributeCountSignature(expected),
           "\(name): attributes per element \(Self.attributeCountSignature(actual)) vs \(Self.attributeCountSignature(expected))")
        // …and the serialiser, an external consumer independent of the
        // navigator, must reach the same document.
        let serialised = serialisedAndReparsed(actual)
        let sdiff = Self.sameTree(serialised, expected)
        ok(sdiff == nil, "\(name): serialised overlay vs oracle: \(sdiff ?? "")  script \(script)")
        return actual
    }

    // MARK: - Laws that need only the oracle and the builder

    func testOracleConsistency() {
        for (name, xml) in Self.documents {
            ok(Self.sameTree(oracle(xml, []), scaffold(xml)) == nil, "oracle identity on \(name)")
        }
        let nested = Self.xml("nested")
        ok(Self.count("//*", oracle(nested, [.delete([0])])) == 2, "oracle delete a")
        ok(Self.count("//*", oracle(nested, [.insertAfter([0], "<f><x/></f>")])) == 5, "oracle insert-after")
        ok(Self.string("/r/a/@id", oracle(nested, [.setAttribute([0], "id", "2")])) == "2",
           "oracle set-attribute")
        ok(Self.string("/r/a", oracle(nested, [.replaceChildren([0], 0, 0, "<f>new</f>")])) == "new",
           "oracle replace-children")
        ok(Self.count("//*", oracle(nested, [.appendChild([1], "<f><x/></f>"),
                                             .appendChild([1, 0], "<f><y/></f>")])) == 6,
           "oracle nested append (r a b c + x + y)")
        // The oracle must be able to FAIL: a wrong answer is caught.
        ok(Self.sameTree(oracle(nested, [.delete([0])]), scaffold(nested)) != nil,
           "the comparison sees a deletion (negative control)")
        report("oracle-consistency")
    }

    func testIdentityAndForwardingPreconditions() {
        // The scaffold half of the CL law writes sn-index; a SliceNode's
        // index is `let` here, and the scaffold is never edited or
        // forwarded in this design, so only its memo is pinned.
        let scaffoldDocument = try! ScaffoldLoader.load(string: "<r><a><b>t</b></a><c/></r>")
        ok(scaffoldDocument.node(at: 2) === scaffoldDocument.node(at: 2),
           "scaffold node(at:) memoises (identity is index)")
        let builder = PieceBuilder()
        builder.startElement(QName(localName: "r"))
        builder.startElement(QName(localName: "a")); builder.endElement()
        builder.startElement(QName(localName: "c")); builder.endElement()
        builder.endElement()
        let doc = builder.document
        let a = doc.node(at: 2)
        ok(a === doc.node(at: 2), "piece node(at:) memoises")
        ok(a.nodeName?.localName == "a", "piece record 2 is <a>")
        var memo: [ObjectIdentifier: String] = [ObjectIdentifier(a): "a"]
        a.index = 3
        ok(a.nodeName?.localName == "c", "piece nodeName follows a forwarded index")
        ok(memo[ObjectIdentifier(a)] == "a", "an identity-keyed memo survives forwarding")
        ok(doc.wrappers[2] === a, "the wrapper table does NOT follow by itself")
        doc.wrappers.swapAt(2, 3)
        ok(doc.node(at: 3) === a, "wrapper table permutable")
        doc.wrappers.swapAt(2, 3)
        a.index = 2
        memo.removeAll()
        report("identity-and-forwarding-preconditions")
    }

    func testBlitOfUneditedSubtree() {
        for (name, xml) in Self.documents {
            let root = scaffold(xml)
            for element in Self.elements(root) {
                let builder = PieceBuilder()
                builder.appendCopy(of: element)
                let copy = builder.rootNode.children[0]
                let diff = Self.mismatch(copy, element)
                ok(diff == nil, "blit of \(name)//\(element.nodeName!.localName): \(diff ?? "")")
                let source = (element as! SliceNode).document.source
                let adopted = builder.document.buffers.contains { buffer in
                    buffer.withUnsafeBufferPointer { b in
                        source.withUnsafeBufferPointer { s in b.baseAddress == s.baseAddress }
                    }
                }
                ok(adopted, "blit of \(name)//\(element.nodeName!.localName) adopts the scaffold's source buffer")
            }
        }
        report("blit-of-unedited-subtree")
    }

    func testTransformPathAgreesWithOracle() throws {
        let head = "<xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'><xsl:mode on-no-match='shallow-copy'/>"
        func run(_ name: String, _ xml: String, _ script: [Op], _ templates: String) {
            do {
                let compiled = try StylesheetCompiler.compile(source: head + templates + "</xsl:stylesheet>")
                let result = try Transformer(compiled).runPieces(on: scaffold(xml))
                let diff = Self.sameTree(result, oracle(xml, script))
                ok(diff == nil, "\(name): transform vs oracle: \(diff ?? "")")
            } catch { ok(false, "\(name): transform threw \(error)") }
        }
        run("delete-b", Self.xml("nested"), [.delete([0, 0])], "<xsl:template match='b'/>")
        run("set-attribute", Self.xml("nested"), [.setAttribute([0], "id", "2")],
            "<xsl:template match='a'><xsl:copy><xsl:attribute name='id'>2</xsl:attribute><xsl:apply-templates select='@*,node()'/></xsl:copy></xsl:template>")
        run("insert-after-a", Self.xml("nested"), [.insertAfter([0], "<f><x/></f>")],
            "<xsl:template match='a'><xsl:copy-of select='.'/><x/></xsl:template>")
        run("replace-children-of-a", Self.xml("nested"), [.replaceChildren([0], nil, nil, "<f>new</f>")],
            "<xsl:template match='a'><xsl:copy><xsl:apply-templates select='@*'/>new</xsl:copy></xsl:template>")
        run("remove-attribute", Self.xml("prolog"), [.removeAttribute([1], "k")], "<xsl:template match='b/@k'/>")
        run("append-into-c", Self.xml("nested"), [.appendChild([1], "<f><y a='1'>in</y></f>")],
            "<xsl:template match='c'><xsl:copy><xsl:apply-templates select='@*,node()'/><y a='1'>in</y></xsl:copy></xsl:template>")
        run("ns-preserving-delete", Self.xml("ns"), [.delete([0, 0])],
            "<xsl:template match='*[local-name()=\"b\"]'/>")
        run("mixed-insert-before", Self.xml("mixed"), [.insertBefore([1], "<f>lead<w/>trail</f>")],
            "<xsl:template match='b'>lead<w/>trail<xsl:copy-of select='.'/></xsl:template>")
        report("transform-path-agrees-with-oracle")
    }

    func testStaticPassSemanticsPinned() throws {
        throw XCTSkip("static-pass-semantics-pinned: SKIP — the Swift XSLT compiler has no static-exclusion pass (use-when / shadow attributes) to pin; its pinned answers are written out in testFilteredBlitMatchesStaticPass instead")
    }

    // MARK: - overlay-invisible-to-readers

    func testOverlayInvisibleToReaders() {
        overlayVsOracle("delete", Self.xml("nested"), [.delete([0])])
        overlayVsOracle("delete-leaf", Self.xml("nested"), [.delete([0, 0])])
        overlayVsOracle("insert-before-first", Self.xml("flat"), [.insertBefore([0], "<f><x/></f>")])
        overlayVsOracle("insert-after-last", Self.xml("flat"), [.insertAfter([2], "<f>text</f>")])
        overlayVsOracle("append-into-empty", Self.xml("flat"), [.appendChild([1], "<f><y a='1'>in</y><z/></f>")])
        overlayVsOracle("replace-all-children", Self.xml("mixed"), [.replaceChildren([], nil, nil, "<f>only</f>")])
        overlayVsOracle("replace-middle", Self.xml("flat"), [.replaceChildren([], 1, 1, "<f><p/><q/></f>")])
        overlayVsOracle("set-new-attr", Self.xml("nested"), [.setAttribute([0], "k", "v")])
        overlayVsOracle("set-existing-attr", Self.xml("flat"), [.setAttribute([0], "id", "9")])
        overlayVsOracle("remove-attr", Self.xml("prolog"), [.removeAttribute([1], "k")])

        // Attribute edits must be invisible through FOUR consumers: the
        // attribute axis, the whole-document count, `attributes`, and the
        // serialiser. Tree comparison is not one of them.
        func invisible(_ label: String, _ root: PieceNode?, _ path: [Int], _ local: String,
                       _ value: String, _ total: Int) {
            guard let root else { return }
            let element = Self.locate(root, path)
            let axis = "//*[local-name()='\(element.nodeName!.localName)']/@\(local)"
            ok(Self.count(axis, root) == 1, "\(label): the attribute axis sees ONE \(local)")
            ok(Self.string(axis, root) == value, "\(label): …and it is the LAST value written")
            ok(element.attributes.filter { $0.nodeName?.localName == local }.count == 1,
               "\(label): attributes yields exactly one \(local)")
            ok(Self.count("//@*", root) == total, "\(label): \(total) attributes in all")
            let serialised = serialisedAndReparsed(root)
            ok(Self.count(axis, serialised) == 1, "\(label): the SERIALISED document carries \(local) once")
            ok(Self.string(axis, serialised) == value, "\(label): …with the last value")
            ok(Self.count("//@*", serialised) == total, "\(label): …and the same total")
        }
        invisible("remove-then-set-same-attr",
                  overlayVsOracle("remove-then-set-same-attr", Self.xml("flat"),
                                  [.removeAttribute([0], "id"), .setAttribute([0], "id", "9")]),
                  [0], "id", "9", 1)
        invisible("set-set-same-attr",
                  overlayVsOracle("set-set-same-attr", Self.xml("flat"),
                                  [.setAttribute([0], "id", "8"), .setAttribute([0], "id", "9")]),
                  [0], "id", "9", 1)
        invisible("set-remove-set-new-attr",
                  overlayVsOracle("set-remove-set-new-attr", Self.xml("nested"),
                                  [.setAttribute([0], "k", "1"), .removeAttribute([0], "k"),
                                   .setAttribute([0], "k", "2")]),
                  [0], "k", "2", 1)
        if let root = overlayVsOracle("remove-attr-tombstone-invisible", Self.xml("prolog"),
                                      [.removeAttribute([1], "k")]) {
            let element = Self.locate(root, [1])
            ok(!element.attributes.contains { $0.nodeName?.localName == "k" },
               "tombstone: attributes does not enumerate the removed k")
            ok(Self.count("//b/@k", root) == 0, "tombstone: the attribute axis does not reach it")
            ok(Self.count("//@*", root) == 1, "tombstone: the total dropped by exactly one")
            ok(element.attributes.count == 1, "tombstone: E enumerates only the surviving j")
            ok(Self.count("//@*", serialisedAndReparsed(root)) == 1,
               "tombstone: the SERIALISED document carries one attribute")
        }
        overlayVsOracle("remove-attr-then-set-a-different-one", Self.xml("prolog"),
                        [.removeAttribute([1], "k"), .setAttribute([1], "new", "v")])

        // Attribute POSITION — invisible to set comparison, and what
        // separates replace-in-place from append-and-clobber.
        do {
            let root = PieceDocument.editable(scaffold("<r><a x='1' y='2' z='3'/></r>"))
            let a = Self.locate(root, [0])
            try a.setAttribute(QName(localName: "y"), "9")
            ok(a.attributes.map { $0.nodeName!.localName } == ["x", "y", "z"],
               "an existing-name set is an in-place repoint: POSITION preserved")
            ok(Self.string("/r/a/@y", root) == "9", "…carrying the new value")
            ok(Self.count("//@*", root) == 3, "…and no record was added")
            try a.setAttribute(QName(localName: "w"), "4")
            ok(a.attributes.map { $0.nodeName!.localName } == ["x", "y", "z", "w"],
               "a NEW name appends after the existing ones")
        } catch { ok(false, "attribute position: threw \(error)") }

        let nsScript: [Op] = [.appendChild([0], "<f xmlns:q='urn:q'><q:n q:m='1'/></f>")]
        if let root = overlayVsOracle("ns-fragment-into-ns-doc", Self.xml("ns"), nsScript) {
            func bindings(_ doc: any XDMNode) -> [[String]] {
                Self.elements(doc).map { $0.inScopeNamespaces.filter { $0.key != "xml" }
                    .map { "\($0.key)=\($0.value)" }.sorted() }
            }
            let expected = oracle(Self.xml("ns"), nsScript)
            ok(bindings(root) == bindings(expected),
               "ns-fragment-into-ns-doc: in-scope bindings \(bindings(root)) vs oracle \(bindings(expected))")
        }
        overlayVsOracle("text-adjacent-to-text", Self.xml("mixed"), [.insertAfter([0], "<f>more</f>")])
        overlayVsOracle("text-include-shape", Self.xml("mixed"), [.replaceChildren([], 0, 0, "<f>TEXT</f>")])

        // pd-replace-children's RANGE, every shape §5 admits.
        overlayVsOracle("replace-open-to", Self.xml("flat"), [.replaceChildren([], 1, nil, "<f><p/></f>")])
        overlayVsOracle("replace-open-from", Self.xml("flat"), [.replaceChildren([], nil, 0, "<f><q/></f>")])
        overlayVsOracle("replace-children-of-empty-element", Self.xml("flat"),
                        [.replaceChildren([1], nil, nil, "<f><z/></f>")])
        overlayVsOracle("replace-into-empty-with-nothing", Self.xml("flat"),
                        [.replaceChildren([1], nil, nil, "<f/>")])
        overlayVsOracle("delete-the-only-child-then-refill", Self.xml("nested"),
                        [.delete([0, 0]), .appendChild([0], "<f>after</f>")])

        // The derived forms against the primitive they expand to.
        func build(_ edit: (PieceNode) throws -> Void) -> PieceNode {
            let root = PieceDocument.editable(scaffold(Self.xml("flat")))
            do { try edit(root) } catch { ok(false, "derived form threw \(error)") }
            return root
        }
        var diff = Self.sameTree(
            build { try Self.locate($0, [1]).delete() },
            build { let b = Self.locate($0, [1]); try (b.parent as! PieceNode).replaceChildren(from: b, to: b, with: []) })
        ok(diff == nil, "derived delete ≡ its replace-children expansion: \(diff ?? "")")
        diff = Self.sameTree(
            build { try Self.locate($0, [1]).appendChild(self.fragment("<f><y a='1'>in</y><z/></f>")) },
            build { try Self.locate($0, [1]).replaceChildren(with: self.fragment("<f><y a='1'>in</y><z/></f>")) })
        ok(diff == nil, "derived appendChild into an empty element ≡ its expansion: \(diff ?? "")")

        // WITH from every backend §5 admits.
        for b in [Backend.scaffold, .tree, .piece] {
            backend = b
            overlayVsOracle("with/\(b): insert a fragment", Self.xml("nested"),
                            [.insertAfter([0], "<f><y a='1'>in</y><z/></f>")])
            overlayVsOracle("with/\(b): replace a middle range", Self.xml("flat"),
                            [.replaceChildren([], 1, 1, "<f>lead<w/>trail</f>")])
            overlayVsOracle("with/\(b): a namespaced fragment", Self.xml("ns"),
                            [.appendChild([1], "<f xmlns:q='urn:q'><q:n q:m='1'/></f>")])
        }
        backend = .scaffold

        // WITH as a DOCUMENT node: its children are the fragment.
        do {
            let expected = oracle(Self.xml("flat"), [.appendChild([1], "<f><x k='1'/></f>")])
            let root = PieceDocument.editable(scaffold(Self.xml("flat")))
            try Self.locate(root, [1]).appendChild([scaffold("<x k='1'/>")])
            let d = Self.sameTree(root, expected)
            ok(d == nil, "with = a document node inserts that document's CHILDREN: \(d ?? "")")
            ok(Self.count("//text()", root) == Self.count("//text()", expected), "…and merges text the same way")
        } catch { ok(false, "with = a document node: threw \(error)") }

        // Namespace carriage on insert from a FOREIGN document (§4.9).
        for (label, path, xml) in [
            ("no-ns fragment under a default-ns parent", [0, 0], "<f><x y='1'><z/></x></f>"),
            ("prefix shadowed at the insertion point", [0], "<f xmlns:p='urn:other'><p:s p:t='v'/></f>"),
            ("prefix already in scope with the same uri", [0], "<f xmlns:p='urn:p'><p:s/></f>"),
            ("default-ns fragment under a differently-defaulted parent", [0, 0], "<f xmlns='urn:e'><e1><e2/></e1></f>"),
        ] {
            if let root = overlayVsOracle("ns carriage: \(label)", Self.xml("ns"), [.appendChild(path, xml)]) {
                let defects = Self.namespaceCarriageDefects(root)
                ok(defects.isEmpty, "ns carriage: \(label) — every prefix resolves: \(defects)")
            }
        }
        // §14bis.4 — the UNDECLARATION arm, as its own requirement.
        if let root = overlayVsOracle("undeclaration arm (§14bis.4)", Self.xml("ns"),
                                      [.appendChild([0, 0], "<f><x y='1'><z/></x></f>")]) {
            let all = Self.elements(root)
            let b = Self.locate(root, [0, 0])
            let x = all.first { $0.nodeName?.localName == "x" }
            let z = all.first { $0.nodeName?.localName == "z" }
            ok(b.inScopeNamespaces[""] == "urn:d", "the precondition: b carries a non-empty default")
            ok(x != nil && z != nil, "the inserted x and its child z are in the tree")
            ok(x?.nodeName?.namespaceURI == "", "x's record says it is in NO namespace")
            ok((x?.inScopeNamespaces[""] ?? "") == "", "…and xmlns=\"\" holds AT x")
            ok((z?.inScopeNamespaces[""] ?? "") == "", "…and inside it, at z")
            let defects = Self.namespaceCarriageDefects(serialisedAndReparsed(root))
            ok(defects.isEmpty, "…and it survives serialise + re-parse: \(defects)")
        }
        // Harness controls: the random scripts must reach every op kind
        // the generator offers, and must actually CHANGE the documents —
        // a generator that emits nothing passes every script.
        var kinds = Set<String>(), changed = 0, scripts = 0
        for (name, xml) in Self.documents {
            for seed in 1...6 {
                let script = Self.randomScript(xml, 8, seed: UInt64(seed))
                for op in script { kinds.insert(String(describing: op).prefix { $0 != "(" }.description) }
                scripts += 1
                if Self.sameTree(oracle(xml, script), scaffold(xml)) != nil { changed += 1 }
                overlayVsOracle("random \(name)#\(seed)", xml, script)
            }
        }
        ok(kinds == ["delete", "insertBefore", "insertAfter", "appendChild", "setAttribute",
                     "removeAttribute", "setText", "replaceChildren"],
           "the random scripts reach every generated op kind (got \(kinds.sorted()))")
        ok(changed == scripts, "every random script changes its document (\(changed) of \(scripts))")
        report("overlay-invisible-to-readers")
    }

    // MARK: - content-repoint-is-structure-free

    func testContentRepointIsStructureFree() {
        func everyRunClean(_ root: PieceNode) -> Bool {
            !root.isRunDirty && Self.elements(root).allSatisfy { !($0 as! PieceNode).isRunDirty }
        }
        if let root = overlayVsOracle("set-text", Self.xml("mixed"), [.setText([1], "changed")]) {
            ok(everyRunClean(root), "no run dirty after a content repoint")
            ok(!root.isEdited, "a content-only edit leaves isEdited false (§4.3 / §6.8's guard)")
        }
        if let root = overlayVsOracle("set-attribute-existing", Self.xml("flat"), [.setAttribute([0], "id", "9")]) {
            ok(everyRunClean(root), "no run dirty after replacing an EXISTING attribute's value in place")
            ok(!root.isEdited, "…and isEdited stays false")
        }
        if let root = overlayVsOracle("set-comment-content", Self.xml("prolog"), [.setComment([], "rewritten")]) {
            ok(everyRunClean(root), "no run dirty after a COMMENT repoint")
            ok(Self.locate(root, []).children.first { $0.nodeKind == .comment }?.stringValue == "rewritten",
               "…and the comment reads its new content")
        }
        if let root = overlayVsOracle("set-pi-content", Self.xml("prolog"), [.setPI([], "other")]) {
            ok(everyRunClean(root), "no run dirty after a PI repoint")
        }
        if let root = overlayVsOracle("set-attribute-record-content", Self.xml("prolog"),
                                      [.setAttributeContent([1], "k", "9")]) {
            ok(everyRunClean(root), "no run dirty after an ATTRIBUTE repoint")
            ok(Self.string("/r/b/@k", root) == "9", "…and the attribute reads its new content")
        }
        if let root = overlayVsOracle("set-comment-empty-keeps-the-node", Self.xml("prolog"), [.setComment([], "")]) {
            ok(Self.locate(root, []).children.contains { $0.nodeKind == .comment },
               "an EMPTY comment is still a comment node")
            ok(everyRunClean(root), "…and emptying a comment is still structure-free")
        }
        if let root = overlayVsOracle("set-text-empty-deletes", Self.xml("mixed"), [.setText([0], "")]) {
            ok(Self.locate(root, [0]).isRunDirty, "deleting a text node by emptying it dirties its parent's run")
            ok(!Self.locate(root, [1]).isRunDirty, "…and leaves the sibling's run clean")
            ok(root.isEdited, "…and isEdited is now true — that repoint WAS an edit")
        }
        // Swift's typed side table (cache mode): a retained value WROTE
        // the old lexical form, so a repoint must drop it, or a cast to
        // the same type would answer from the stale value.
        do {
            let builder = PieceBuilder()
            builder.startElement(QName(localName: "r"))
            builder.appendText("5", retaining: .string("5"))
            builder.endElement()
            let root = PieceDocument.editable(builder.rootNode)
            let t = root.children[0].children[0] as! PieceNode
            ok(t.retainedAtomic != nil, "precondition: the built text retains its typed value")
            try t.setContent("6")
            ok(t.retainedAtomic == nil, "a content repoint drops the retained value it no longer matches")
        } catch { ok(false, "retained repoint: threw \(error)") }
        report("content-repoint-is-structure-free")
    }

    // MARK: - nested-insertion

    func testNestedInsertion() throws {
        overlayVsOracle("nursery-into-nursery", Self.xml("flat"),
                        [.insertAfter([0], "<f><x/></f>"), .appendChild([1], "<f><y/></f>"),
                         .appendChild([1, 0], "<f><z k='1'/></f>"), .delete([1, 0, 0]),
                         .appendChild([1, 0], "<f>leaf</f>")])
        overlayVsOracle("xinclude-shape: replace an element with a fragment, nested", Self.xml("nested"),
                        [.replaceChildren([], 0, 0, "<f><inc><i1/></inc>tail</f>"),
                         .replaceChildren([0], 0, 0, "<f><deeper><d1/></deeper></f>"),
                         .appendChild([0, 0, 0], "<f>leaf</f>")])
        // The returned handles — what XInclude's expand-one recurses into.
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("flat")))
            let parent = Self.locate(root, [1])
            let with = fragment("<f><i1 k='1'><g1/></i1><i2/></f>")
            let returned = try parent.replaceChildren(with: with)
            ok(returned.count == 2, "one handle per inserted top-level node (got \(returned.count))")
            ok(returned.allSatisfy { $0.document === parent.document },
               "…of the PARENT's document: inserted nodes are COPIES (§4.8)")
            ok(with.allSatisfy { $0 is SliceNode }, "…and the WITH nodes are untouched slice nodes")
            ok(returned.map { $0.nodeName!.localName } == ["i1", "i2"], "…in document order")
            ok(returned.allSatisfy { $0.parent === parent }, "…each a child of the parent")
            ok(zip(returned, parent.children).allSatisfy { $0 === $1 } && parent.children.count == 2,
               "…and they ARE the parent's child list, identity for identity")
            let inner = try returned[0].replaceChildren(with: fragment("<f><n1/><n2/></f>"))
            ok(inner.map { $0.nodeName!.localName } == ["n1", "n2"], "a returned handle is editable in turn")
            ok(Self.names(returned[0]) == ["n1", "n2"], "…and reading the handle back agrees")
            ok(returned[0].stringValue == "", "…the fragment's original grandchild g1 is gone")
        }
        // (a) the inserted record survives and absorbs the following text.
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("mixed")))
            let parent = Self.locate(root, [])
            let returned = try Self.locate(root, [0]).insertAfter(fragment("<f>more</f>"))
            ok(returned.count == 1, "one inserted text node yields exactly ONE handle")
            ok(returned.allSatisfy { r in r.parent === parent && parent.children.contains { $0 === r } },
               "…a LIVE child of the parent")
            ok(returned.first === parent.children[2], "…and it IS the surviving record at the seam")
            ok(parent.children.map(\.nodeKind) == [.text, .element, .text, .element, .text],
               "…the seam is ONE text node")
            ok(returned.first?.stringValue == "moremid", "…carrying both halves in order")
        }
        // (b) the PRE-EXISTING record survives (§14bis.3).
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("mixed")))
            let parent = Self.locate(root, [])
            let mid = parent.children[2]
            ok(mid.stringValue == "mid", "the pre-existing seam record is 'mid'")
            let returned = try Self.locate(root, [1]).insertBefore(fragment("<f>more</f>"))
            ok(returned.count == 1, "one handle for the one inserted text node")
            ok(returned.first === mid, "…the SURVIVING record, which EXISTED BEFORE THE CALL")
            ok(returned.first?.stringValue == "midmore", "…now carrying both halves in order")
            ok(parent.children.map(\.nodeKind) == [.text, .element, .text, .element, .text],
               "…and the seam is one text node")
        }
        // (c) two INSERTED text nodes merging into one yield ONE handle.
        do {
            let root = PieceDocument.editable(scaffold("<r><a/><b/></r>"))
            let parent = Self.locate(root, [])
            let returned = try Self.locate(root, [0]).insertAfter(fragment("<f>one</f>") + fragment("<f>two</f>"))
            ok(returned.count == 1, "two inserted texts that merge yield ONE handle (got \(returned.count))")
            ok(returned.first?.stringValue == "onetwo", "…addressing the merged content")
            ok(returned.first === parent.children[1], "…and it is the record actually in the tree")
            ok(parent.children.map(\.nodeKind) == [.element, .text, .element], "…one text node between")
        }
        report("nested-insertion")
    }

    // MARK: - root-rebuild-preserves-reads

    func testRootRebuildPreservesReads() throws {
        func check(_ name: String, _ xml: String, _ script: [Op]) {
            do {
                let before = try substrate(xml, script)
                let signature = Self.orderSignature(before)
                let expected = oracle(xml, script)
                let (after, _) = try before.rebuild(forward: true)
                ok(after === before, "\(name): forwarded root rebuild returns the same document node")
                let diff = Self.sameTree(after, expected)
                ok(diff == nil, "\(name): reads after root rebuild: \(diff ?? "")  script \(script)")
                ok(Self.orderSignature(after) == signature, "\(name): document order preserved  script \(script)")
                ok(Self.elements(after).allSatisfy { !($0 as! PieceNode).isRunDirty },
                   "\(name): no run dirty after root rebuild")
                ok(!after.isRunDirty, "\(name): …the document's own run included")
                ok(!after.isEdited, "\(name): edit layer gone after root rebuild")
                ok(after.stringValue == expected.stringValue,
                   "\(name): the DOCUMENT's string value reads only the live block (\(after.stringValue.debugDescription) vs \(expected.stringValue.debugDescription))")
                // Declarations are an index-keyed side table: a rebuild
                // that fails to move them leaves names unresolvable,
                // which tree comparison cannot see.
                let defects = Self.namespaceCarriageDefects(after)
                ok(defects.isEmpty, "\(name): every prefix still resolves after the rebuild: \(defects)")
                let indices = Self.indexOrderSignature(after)
                ok(indices == indices.sorted(), "\(name): record index order IS document order (§6.8): \(indices)")
            } catch { ok(false, "\(name): threw \(error)") }
        }
        check("nested-insertion (the §4.7 correction)", Self.xml("flat"),
              [.insertAfter([0], "<f><x/></f>"), .appendChild([1], "<f><y/></f>"),
               .appendChild([1, 0], "<f><z/></f>"), .appendChild([1, 0, 0], "<f>deep</f>")])
        check("nested insertion under a nested replace", Self.xml("nested"),
              [.replaceChildren([], 0, 0, "<f><inc><i1/></inc></f>"), .appendChild([0, 0], "<f><i2 k='1'/></f>"),
               .setAttribute([0, 0, 0], "id", "9"), .removeAttribute([0, 0, 0], "k")])
        for (name, xml) in Self.documents {
            for seed in 11...13 {
                check("\(name)#\(seed)", xml, Self.randomScript(xml, 6, seed: UInt64(seed)))
            }
        }
        report("root-rebuild-preserves-reads")
    }

    // MARK: - card-table-localises-blittability

    func testCardTableLocalisesBlittability() throws {
        let pristine = scaffold(Self.xml("deep"))
        let root = PieceDocument.editable(scaffold(Self.xml("deep")))
        try Self.locate(root, [0, 0, 0, 0]).appendChild(fragment("<f><n/></f>"))
        let (r, a, b, c, d) = (Self.locate(root, []), Self.locate(root, [0]), Self.locate(root, [0, 0]),
                               Self.locate(root, [0, 0, 0]), Self.locate(root, [0, 0, 0, 0]))
        let (e, f, g) = (Self.locate(root, [1]), Self.locate(root, [2]), Self.locate(root, [2, 0]))
        for n in [r, a, b, c, d] { ok(n.isRunDirty, "\(n.nodeName!.localName) dirty (contains the edit point)") }
        for n in [e, f, g] { ok(!n.isRunDirty, "\(n.nodeName!.localName) clean (does not contain it)") }
        let builder = PieceBuilder()
        builder.appendCopy(of: f)
        ok(Self.mismatch(builder.rootNode.children[0], Self.elementChildren(Self.elementChildren(pristine)[0])[2]) == nil,
           "clean subtree f copies identically to the unedited f (a walk copy: no piece→piece blit, §13)")
        let n = Self.locate(root, [0, 0, 0, 0, 0])
        ok(n.nodeName?.localName == "n", "the inserted n is at /r/a/b/c/d/n")
        ok(!n.isRunDirty, "a freshly inserted nursery element is clean")
        try n.appendChild(fragment("<f><m/></f>"))
        ok(n.isRunDirty, "nursery element n dirty after its child list changed")
        ok(d.isRunDirty, "…and its base ancestor d still dirty")
        for ancestor in [r, a, b, c] {
            ok(ancestor.isRunDirty, "\(ancestor.nodeName!.localName) still dirty (monotonicity, §4.3)")
        }
        for clean in [e, f] { ok(!clean.isRunDirty, "…and \(clean.nodeName!.localName) is still clean") }
        try e.setAttribute(QName(localName: "k"), "v")
        ok(e.isRunDirty, "attribute edit (a NEW name) dirties e")
        ok(!f.isRunDirty, "…and leaves f clean")
        try g.delete()
        ok(f.isRunDirty, "deleting g dirties f — the unlinked records are still inside f's run")

        // §4.4's worked example, on the consumer that breaks.
        do {
            let root = PieceDocument.editable(scaffold("<r><a/><b><c/></b><d>dt</d></r>"))
            let b = Self.locate(root, [1]), d = Self.locate(root, [2])
            try b.insertAfter(fragment("<f><n/></f>"))
            ok(!b.isRunDirty, "b is CLEAN after a sibling insertion")
            ok(!d.isRunDirty, "…and so is d")
            ok(Self.locate(root, []).isRunDirty, "…while r is dirty")
            ok(b.stringValue == "", "string-value(b) is empty — a clean run must not swallow d (got \(b.stringValue.debugDescription))")
            ok(d.stringValue == "dt", "string-value(d) is its own text")
            ok(Self.string("/r/b", root) == "", "…the same through XPath")
            ok(Self.locate(root, [2]).stringValue == "", "the inserted n carries no text")
            ok(Self.names(Self.locate(root, [])) == ["a", "b", "n", "d"], "…with the links correct")
        }
        // The three-way attribute control set.
        func after(_ edit: (PieceNode) throws -> Void) throws -> (PieceNode, PieceNode) {
            let root = PieceDocument.editable(scaffold("<r><a id='1' j='2'/><b/></r>"))
            let a = Self.locate(root, [0])
            try edit(a)
            return (root, a)
        }
        func noneDirty(_ root: PieceNode) -> Bool {
            Self.elements(root).allSatisfy { !($0 as! PieceNode).isRunDirty }
        }
        var (root2, a2) = try after { try $0.setAttribute(QName(localName: "id"), "9") }
        ok(!a2.isRunDirty, "set of an EXISTING name repoints in place — CLEAN")
        ok(noneDirty(root2), "…and no run anywhere is dirty")
        (root2, a2) = try after { try $0.setAttribute(QName(localName: "k"), "v") }
        ok(a2.isRunDirty, "set of a NEW name appends a record — DIRTY")
        ok(!Self.locate(root2, [1]).isRunDirty, "…while the sibling b stays clean")
        (root2, a2) = try after { a in
            try a.removeAttribute(a.attributes.first { $0.nodeName?.localName == "id" } as! PieceNode)
        }
        ok(!a2.isRunDirty, "remove tombstones — no card entry, CLEAN")
        ok(noneDirty(root2), "…and no run anywhere is dirty")

        // The two flags answer DIFFERENT questions.
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("prolog")))
            let b = Self.locate(root, [1])
            ok(!root.isEdited, "a freshly blitted document is not edited")
            try b.removeAttribute(b.attributes.first { $0.nodeName?.localName == "k" } as! PieceNode)
            ok(!b.isRunDirty, "a tombstone takes NO card entry")
            ok(noneDirty(root), "…no run anywhere is dirty")
            ok(root.isEdited, "…and yet isEdited is true: the two flags differ")
            try b.setAttribute(QName(localName: "k"), "2")
            ok(!b.isRunDirty, "reviving the tombstone is an in-place write — CLEAN")
            ok(!root.isEdited, "…and isEdited returns to false: EXACT, not sticky (§14bis.2)")
            ok(Self.count("//b/@*", root) == 2, "…with both attributes present again")
            try b.appendChild(fragment("<f><z/></f>"))
            ok(b.isRunDirty, "a structural edit on b dirties b's run")
            ok(root.isEdited, "…and isEdited is true again")
        }
        report("card-table-localises-blittability")
    }

    // MARK: - identity-across-operations

    func testIdentityAcrossOperations() throws {
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("deep")))
            let g = Self.locate(root, [2, 0]), d = Self.locate(root, [0, 0, 0, 0])
            let e = Self.locate(root, [1])
            let dIndex = d.index
            let memo: [ObjectIdentifier: String] = [ObjectIdentifier(g): "g", ObjectIdentifier(d): "d"]
            ok(d === root.document.node(at: dIndex), "identity is index identity before any edit")
            try e.insertAfter(fragment("<f><x/></f>"))
            ok(d === root.document.node(at: dIndex), "…and after an in-place insertion: nothing moved")
            try d.delete()
            ok(d.parent == nil, "a deleted subtree's root is parentless immediately")
            ok(d.nodeName?.localName == "d", "…but still readable through its handle (XQUF-shaped)")
            ok(d.stringValue == "deep", "…including its content")
            ok(g === Self.locate(root, [3, 0]), "g still identical after an insertion shifted its path")
            ok(e === Self.locate(root, [1]), "e still identical after edits around it")
            let document = g.document
            try root.rebuild(forward: true)
            ok(g.document === document && root.document === document,
               "a forwarded rebuild rewrites the index only — the document is never touched (§14bis.1)")
            ok(g === Self.locate(root, [3, 0]), "g identical across a forwarded root rebuild")
            ok(g.nodeName?.localName == "g", "g answers its name after the rebuild")
            ok(memo[ObjectIdentifier(g)] == "g", "an identity-keyed memo survives the rebuild")
            ok(d.index == -1, "a handle onto a deleted subtree carries the -1 marking after the rebuild")
            XCTAssertThrowsError(try d.setContent("x")) { ok($0 is StaleNodeError, "…and an edit on it throws StaleNodeError (§14bis.7)") }
        }
        // The "iff": an UNFORWARDED rebuild does not preserve identity.
        do {
            let root = PieceDocument.editable(scaffold(Self.xml("deep")))
            let f = Self.locate(root, [2]), g = Self.locate(root, [2, 0])
            try f.appendChild(fragment("<f><h/></f>"))
            let (f2, _) = try f.rebuild()
            ok(f2 !== f, "without forward, the rebuilt run's handle is NOT the old one")
            ok(g !== Self.locate(root, [2, 0]), "…nor are its descendants'")
            ok(g.index == -1 && f.index == -1, "…the old wrappers are marked stale (index -1)")
            for (label, edit) in [("delete", { try g.delete() }),
                                  ("appendChild", { _ = try g.appendChild([]) }),
                                  ("setAttribute", { _ = try g.setAttribute(QName(localName: "k"), "v") }),
                                  ("setContent", { _ = try g.setContent("x") }),
                                  ("rebuild", { _ = try g.rebuild() })] as [(String, () throws -> Void)] {
                XCTAssertThrowsError(try edit()) {
                    ok($0 is StaleNodeError, "…\(label) on the stale handle throws StaleNodeError")
                }
            }
            ok(Self.elementChildren(f2).first?.nodeName?.localName == "g", "…while the rebuilt block reads as before")
        }
        // Attribute handles under replace-in-place.
        do {
            let root = PieceDocument.editable(scaffold("<r><a id='1' j='2'/><b/><c/></r>"))
            let a = Self.locate(root, [0])
            let id = a.attributes[0] as! PieceNode, j = a.attributes[1] as! PieceNode
            ok(a.attributes.map { $0.nodeName!.localName } == ["id", "j"], "source attributes in source order")
            ok(id.stringValue == "1", "…and id reads its source value")
            let returned = try a.setAttribute(QName(localName: "id"), "9")
            ok(returned === id, "setAttribute of an EXISTING name returns the handle held before")
            ok(id.stringValue == "9", "…which reads the NEW value")
            ok(a.attributes.map { $0.nodeName!.localName } == ["id", "j"], "…POSITION preserved")
            try a.removeAttribute(id)
            ok(a.attributes.map { $0.nodeName!.localName } == ["j"], "a tombstoned attribute is absent")
            ok(id.index == -1, "…and its handle is marked stale while removed")
            let revived = try a.setAttribute(QName(localName: "id"), "5")
            ok(revived === id, "remove then set REVIVES the record — the original handle, not a fresh append")
            ok(id.stringValue == "5", "…reading the new value")
            ok(a.attributes.map { $0.nodeName!.localName } == ["id", "j"], "…in its original position")
            try a.removeAttribute(j)
            ok(a.attributes.map { $0.nodeName!.localName } == ["id"], "the removed-and-never-re-set j is gone")
            ok(Self.count("//a/@j", root) == 0, "…and from the attribute axis")
            // A read of j would TRAP here (the protocol cannot throw);
            // the marking and the throwing door are what a test can see.
            ok(j.index == -1, "…its handle carries the stale marking")
            XCTAssertThrowsError(try j.setContent("x")) { ok($0 is StaleNodeError, "…and an edit on it throws") }
        }
        report("identity-across-operations")
    }

    // MARK: - edits-refused-inside-read-extent

    func testEditsRefusedInsideReadExtent() throws {
        func fresh() -> PieceNode {
            PieceDocument.editable(scaffold("<r>lead<a id='1'>one</a>mid<b k='2'>two</b>tail</r>"))
        }
        let root = fresh()
        func text() -> PieceNode { Self.locate(root, []).children.first { $0.nodeKind == .text } as! PieceNode }
        var conditions: [(String, Error?)] = []
        func refused(_ label: String, _ edit: () throws -> Void) -> Bool {
            var caught: Error?
            ReadExtent.$documentOrder.withValue(true) {
                do { try edit() } catch { caught = error }
            }
            conditions.append((label, caught))
            return caught != nil
        }
        let x = { self.fragment("<f><x/></f>") }
        ok(refused("delete") { try Self.locate(root, [0]).delete() }, "delete refused in extent")
        ok(refused("appendChild") { try Self.locate(root, [0]).appendChild(x()) }, "append refused in extent")
        ok(refused("insertBefore") { try Self.locate(root, [0]).insertBefore(x()) }, "insert-before refused")
        ok(refused("insertAfter") { try Self.locate(root, [0]).insertAfter(x()) }, "insert-after refused")
        ok(refused("replaceChildren") { try Self.locate(root, [0]).replaceChildren(with: x()) }, "replace-children refused")
        ok(refused("setAttribute") { try Self.locate(root, [0]).setAttribute(QName(localName: "k"), "v") }, "set-attribute refused")
        ok(refused("removeAttribute") {
            let b = Self.locate(root, [1]); try b.removeAttribute(b.attributes[0] as! PieceNode)
        }, "remove-attribute refused")
        ok(refused("setContent") { try text().setContent("z") }, "set-content refused")
        ok(refused("regional rebuild") { try Self.locate(root, [0]).rebuild() }, "regional rebuild refused")
        ok(refused("root rebuild") { try root.rebuild(forward: true) }, "root rebuild refused")
        let wrong = conditions.filter { !(($0.1 as? BorrowConflict)?.kind == .editInsideReadExtent) }
        ok(wrong.isEmpty, "each refusal is BorrowConflict.editInsideReadExtent; these were not: \(wrong.map { "\($0.0): \(String(describing: $0.1))" })")
        // …and nothing landed while refused.
        ok(Self.names(Self.locate(root, [])) == ["a", "b"] && Self.count("//@*", root) == 2
           && text().stringValue == "lead", "no refused edit landed")
        // The general form: a withReadExtent borrow.
        var general: Error?
        withReadExtent(Self.locate(root, [0])) {
            do { try Self.locate(root, [1]).appendChild(x()) } catch { general = error }
        }
        ok((general as? BorrowConflict)?.kind == .conflictingBorrow,
           "a withReadExtent borrow refuses with the GENERAL kind, conflictingBorrow (§14bis.6)")
        // A read extent is SHARED: reads proceed inside it.
        ReadExtent.$documentOrder.withValue(true) {
            ok(Self.count("//*", root) > 0 && Self.string("/r/a", root) == "one",
               "reads inside the extent proceed — a shared borrow, not a lock")
        }
        // The engine's own extents: a query and a transform bind it.
        do {
            let compiled = try StylesheetCompiler.compile(source: """
                <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
                <xsl:template match='/'><x/></xsl:template></xsl:stylesheet>
                """)
            _ = try Transformer(compiled).runPieces(on: scaffold("<r/>"))
            ok(!ReadExtent.documentOrder, "the transform's extent ends with the transform")
        }
        // Positive controls: each op PROCEEDS and LANDS outside an extent.
        func lands(_ label: String, _ edit: () throws -> Void, _ verify: () -> Bool) {
            do { try edit(); ok(verify(), "\(label) lands outside any extent") }
            catch { ok(false, "\(label) threw outside any extent: \(error)") }
        }
        lands("append", { try Self.locate(root, [0]).appendChild(self.fragment("<f><c1/></f>")) },
              { Self.names(Self.locate(root, [0])) == ["c1"] })
        lands("insert-before", { try Self.locate(root, [0]).insertBefore(self.fragment("<f><c2/></f>")) },
              { Self.names(Self.locate(root, [])) == ["c2", "a", "b"] })
        lands("insert-after", { try Self.locate(root, [0]).insertAfter(self.fragment("<f><c3/></f>")) },
              { Self.names(Self.locate(root, [])) == ["c2", "c3", "a", "b"] })
        lands("set-attribute", { try Self.locate(root, [0]).setAttribute(QName(localName: "k"), "v") },
              { Self.string("//c2/@k", root) == "v" })
        lands("remove-attribute", {
            let c2 = Self.locate(root, [0]); try c2.removeAttribute(c2.attributes[0] as! PieceNode)
        }, { Self.count("//c2/@*", root) == 0 })
        lands("set-content", { try text().setContent("z") }, { text().stringValue == "z" })
        lands("replace-children", { try Self.locate(root, [0]).replaceChildren(with: self.fragment("<f><c4/></f>")) },
              { Self.names(Self.locate(root, [0])) == ["c4"] })
        lands("regional rebuild", { try Self.locate(root, [0]).rebuild() },
              { Self.locate(root, [0]).nodeName?.localName == "c2" && Self.names(Self.locate(root, [0])) == ["c4"] })
        lands("delete + root rebuild", {
            try Self.locate(root, [0]).delete(); try root.rebuild(forward: true)
        }, { Self.names(Self.locate(root, [])) == ["c3", "a", "b"] })
        report("edits-refused-inside-read-extent")
    }

    // MARK: - the two laws that skip, as in the CL suite

    func testPerRunBorrows() throws {
        guard PieceDocument.borrowGranularity == .run else {
            throw XCTSkip("per-run-borrows: SKIP — this build declares borrowGranularity = .root; per-run assertions apply only to .run (§14bis.5)")
        }
        XCTFail("borrowGranularity = .run: port the CL law's per-run assertions before declaring it")
    }

    func testParallelEqualsSerial() throws {
        throw XCTSkip("parallel-equals-serial: SKIP — not in the CL suite either: no second thread to run it on (docs/scaffold-mutation-spec.md §12, row three)")
    }

    // MARK: - regional-rebuild

    func testRegionalRebuild() throws {
        let xml = Self.xml("deep")
        let script: [Op] = [.appendChild([0, 0, 0, 0], "<f><n/></f>"), .appendChild([2], "<f><h/></f>")]
        let expected = oracle(xml, script)
        let root = try substrate(xml, script)
        let a = Self.locate(root, [0]), b = Self.locate(root, [0, 0]), c = Self.locate(root, [0, 0, 0])
        let d = Self.locate(root, [0, 0, 0, 0]), n = Self.locate(root, [0, 0, 0, 0, 0])
        let e = Self.locate(root, [1]), f = Self.locate(root, [2])
        let (bOld, cOld, dOld, nOld, eOld) = (b.index, c.index, d.index, n.index, e.index)
        ok(n.nodeName?.localName == "n", "the nursery child n is where the script put it")
        ok(nOld >= f.index, "…and its index is past the base records (\(nOld) vs f at \(f.index))")
        ok(b.isRunDirty, "b dirty before rebuild")
        ok(f.isRunDirty, "f dirty before rebuild")
        let (b2, map) = try b.rebuild()
        ok(b2 !== b, "unforwarded rebuild returns a NEW handle")
        ok(!b2.isRunDirty, "rebuilt run b' is clean")
        ok(a.isRunDirty, "ancestor a still dirty")
        ok(f.isRunDirty, "sibling subtree f untouched (still dirty for its own reason)")
        ok(!e.isRunDirty, "clean sibling e untouched")
        ok(e === Self.locate(root, [1]), "…and its handle undisturbed")
        ok(b2 === Self.locate(root, [0, 0]), "b' spliced in where b was")
        var diff = Self.sameTree(root, expected)
        ok(diff == nil, "reads unchanged after regional rebuild: \(diff ?? "")")
        ok(!b2.isRunDirty && root.isEdited, "the rebuilt run is clean while the DOCUMENT is still edited")
        ok(d.index == -1, "an unforwarded handle into the old block carries the -1 marking")
        ok(n.index == -1, "…and so does a handle onto a NURSERY record of that logical subtree")
        XCTAssertThrowsError(try d.setContent("x")) { ok($0 is StaleNodeError, "…and an edit on it throws StaleNodeError") }
        for (old, name) in [(bOld, "b"), (cOld, "c"), (dOld, "d"), (nOld, "n")] {
            let new = map(old)
            ok(new.map { root.document.node(at: $0).nodeName?.localName } == name,
               "map(\(old)) is the record that is now \(name) (got \(String(describing: new)))")
        }
        ok(map(eOld) == nil, "…and nil OUTSIDE the rebuilt subtree (e): not a blanket shift")
        let g = Self.locate(root, [2, 0])
        let (f2, fmap) = try f.rebuild(forward: true)
        ok(f2 === f, "forwarded rebuild keeps the run's handle identical")
        ok(g === Self.locate(root, [2, 0]), "…and its descendants' handles")
        ok(g.nodeName?.localName == "g", "…answering as before")
        ok(fmap(f.index) == nil && fmap(g.index) == nil, "…the map's domain is the OLD indices")
        ok(!f.isRunDirty, "f clean after rebuild")
        ok(Self.locate(root, []).isRunDirty, "…while r, whose child list the splice changed, is dirty")
        diff = Self.sameTree(root, expected)
        ok(diff == nil, "reads unchanged after forwarded rebuild: \(diff ?? "")")
        try root.rebuild(forward: true)
        ok(Self.elements(root).allSatisfy { !($0 as! PieceNode).isRunDirty }, "root rebuild leaves no run dirty")
        ok(!root.isEdited, "…and the document is no longer edited")
        diff = Self.sameTree(root, expected)
        ok(diff == nil, "reads unchanged after root rebuild: \(diff ?? "")")
        // §4.7's CORRECTION at the place it bites: a card entry on a
        // NURSERY record of the rebuilt run lies outside its physical
        // interval [E, run-end(E)). Dropping by interval leaves it behind
        // — unobservable through any reader (the record is garbage, and
        // a root rebuild clears every card), so the table is asserted
        // directly: no entry may name a record the rebuild retired.
        do {
            let root = try substrate(xml, [.appendChild([0, 0, 0, 0], "<f><n/></f>"),
                                           .appendChild([0, 0, 0, 0, 0], "<f><m/></f>")])
            let n = Self.locate(root, [0, 0, 0, 0, 0])
            let nOld = n.index
            ok(root.document.cards.contains(Int32(nOld)), "precondition: the nursery record n carries a card")
            let (_, map) = try Self.locate(root, [0, 0]).rebuild()
            ok(map(nOld) != nil, "…n is in the rebuilt run's logical subtree")
            let stale = root.document.cards.filter { map(Int($0)) != nil }
            ok(stale.isEmpty, "no card entry survives for a retired record (dropped by LOGICAL membership): \(stale)")
        }
        report("regional-rebuild")
    }

    // MARK: - the filtered blit

    func passThrough(_ attribute: any XDMNode) -> (name: QName, value: String)? {
        (attribute.nodeName!, attribute.stringValue)
    }

    func testFilteredBlitMatchesStaticPass() {
        // The answer the CL suite pins from apply-static-exclusions: the
        // use-when=false template pruned, the shadow `_priority`
        // substituted to priority=7, the shadow itself gone. Swift has no
        // static pass to compare against, so the answer is written out.
        let xsl = "http://www.w3.org/1999/XSL/Transform"
        let sheet = "<xsl:stylesheet xmlns:xsl='\(xsl)' version='3.0'><xsl:param name='p' static='yes' select='true()'/><xsl:template name='keep' use-when='$p'/><xsl:template name='drop' use-when='not($p)'><xsl:sequence select='1'/></xsl:template><xsl:template name='shadow' _priority='{if ($p) then 7 else 1}'/></xsl:stylesheet>"
        let pinned = scaffold("<xsl:stylesheet xmlns:xsl='\(xsl)' version='3.0'><xsl:param name='p' static='yes' select='true()'/><xsl:template name='keep' use-when='$p'/><xsl:template name='shadow' priority='7'/></xsl:stylesheet>")
        let source = scaffold(sheet)
        let builder = PieceBuilder()
        var keptSeen: [String] = [], attributesSeen: [(String, String)] = []
        builder.filteredBlit(Self.elementChildren(source)[0], keep: { element in
            guard element.nodeKind == .element else { return true }
            keptSeen.append(element.nodeName!.localName)
            return element.attributes.first { $0.nodeName?.localName == "name" }?.stringValue != "drop"
        }, attribute: { element, attribute in
            attributesSeen.append((element.nodeName!.localName, attribute.nodeName!.localName))
            return attribute.nodeName?.localName == "_priority"
                ? (QName(localName: "priority"), "7") : self.passThrough(attribute)
        })
        let actual = builder.rootNode
        ok(actual.nodeKind == .document, "the filtered blit yields a DOCUMENT piece node")
        let diff = Self.sameTree(actual, pinned)
        ok(diff == nil, "filtered blit reads as the pinned static pass: \(diff ?? "")")
        ok(keptSeen.contains("template"), "keep was called on the templates")
        ok(!keptSeen.contains("sequence"), "keep is NOT called below an omitted element")
        ok(!attributesSeen.contains { $0.0 == "sequence" }, "…nor is the attribute hook")
        ok(attributesSeen.contains { $0.1 == "_priority" }, "the attribute hook IS called per kept attribute")
        // §5's corrected contract, BOTH orders.
        for (label, attributes) in [("shadow first", "_priority='{if ($p) then 7 else 1}' priority='1'"),
                                    ("explicit first", "priority='1' _priority='{if ($p) then 7 else 1}'")] {
            let builder = PieceBuilder()
            builder.filteredBlit(Self.elementChildren(scaffold(
                "<xsl:stylesheet xmlns:xsl='\(xsl)' version='3.0'><xsl:param name='p' static='yes' select='true()'/><xsl:template name='t' \(attributes)/></xsl:stylesheet>"))[0],
                keep: { _ in true }, attribute: { _, attribute in
                    attribute.nodeName?.localName == "_priority"
                        ? (QName(localName: "priority"), "7") : self.passThrough(attribute)
                })
            let blitted = builder.rootNode
            ok(Self.string("//*[local-name()='template']/@priority", blitted) == "7",
               "\(label): the REWRITTEN priority wins over the pass-through of the same name")
            ok(Self.count("//*[local-name()='template']/@_priority", blitted) == 0, "\(label): …the shadow is gone")
            ok(Self.count("//*[local-name()='template']/@priority", blitted) == 1, "\(label): …exactly one priority")
            let pinned = scaffold("<xsl:stylesheet xmlns:xsl='\(xsl)' version='3.0'><xsl:param name='p' static='yes' select='true()'/><xsl:template name='t' priority='7'/></xsl:stylesheet>")
            let d = Self.sameTree(blitted, pinned)
            ok(d == nil, "\(label): …and the whole result matches the pinned pass: \(d ?? "")")
        }
        report("filtered-blit-matches-static-pass")
    }

    func testOverlayAndFilteredBlitAgree() throws {
        do {
            let xml = "<r><a k='1'><b/></a><drop><c/></drop><d _p='x'/></r>"
            let builder = PieceBuilder()
            builder.filteredBlit(Self.elementChildren(scaffold(xml))[0],
                                 keep: { $0.nodeKind != .element || $0.nodeName?.localName != "drop" },
                                 attribute: { _, a in
                                     a.nodeName?.localName == "_p"
                                         ? (QName(localName: "p"), "X") : (QName(localName: a.nodeName!.localName), a.stringValue)
                                 })
            let bulk = builder.rootNode
            let overlay = PieceDocument.editable(scaffold(xml))
            try Self.locate(overlay, [1]).delete()
            let d = Self.locate(overlay, [1])
            try d.setAttribute(QName(localName: "p"), "X")
            try d.removeAttribute(d.attributes.first { $0.nodeName?.localName == "_p" } as! PieceNode)
            var diff = Self.sameTree(bulk, overlay)
            ok(diff == nil, "bulk ≡ overlay before rebuild: \(diff ?? "")")
            try overlay.rebuild(forward: true)
            diff = Self.sameTree(bulk, overlay)
            ok(diff == nil, "bulk ≡ overlay after rebuild: \(diff ?? "")")
        }
        let xml = "<r xmlns:p='urn:p'><!--c--><?pi d?><a p:k='1' drop-me='x'>t1<b xmlns='urn:d'><![CDATA[y<z]]></b>t2</a><gone><deep/></gone><c/></r>"
        let source = scaffold(xml)
        let builder = PieceBuilder()
        builder.filteredBlit(Self.elementChildren(source)[0],
                             keep: { $0.nodeKind != .element || $0.nodeName?.localName != "gone" },
                             attribute: { _, a in a.nodeName?.localName == "drop-me" ? nil : self.passThrough(a) })
        let bulk = builder.rootNode
        let overlay = PieceDocument.editable(scaffold(xml))
        try Self.locate(overlay, [1]).delete()
        let a = Self.locate(overlay, [0])
        try a.removeAttribute(a.attributes.first { $0.nodeName?.localName == "drop-me" } as! PieceNode)
        let diff = Self.sameTree(bulk, overlay)
        ok(diff == nil, "filtered blit ≡ overlay with comments, a PI, CDATA, mixed text, namespaces: \(diff ?? "")")
        ok(Self.count("//text()", bulk) == Self.count("//text()", overlay), "…text nodes agree")
        ok(Self.count("//@*", bulk) == Self.count("//@*", overlay), "…attributes agree")
        ok(Self.count("//@drop-me", bulk) == 0, "an attribute hook answering nil DROPS the attribute")
        ok(Self.count("//gone", bulk) == 0, "keep answering false omits the whole run")
        ok(Self.count("//deep", bulk) == 0, "…including its descendants")
        ok(Self.count("//comment()", bulk) == 1, "the comment inside a kept run survives")
        ok(Self.count("//processing-instruction()", bulk) == 1, "…and the PI")
        let defects = Self.namespaceCarriageDefects(bulk)
        ok(defects.isEmpty, "…and every prefix resolves to its own URI: \(defects)")
        let sourceBuffer = source.document.source
        ok(builder.document.buffers.contains { buffer in
            buffer.withUnsafeBufferPointer { b in sourceBuffer.withUnsafeBufferPointer { b.baseAddress == $0.baseAddress } }
        }, "the filtered blit ADOPTS the source's buffers rather than copying content")
        report("overlay-and-filtered-blit-agree")
    }
}
