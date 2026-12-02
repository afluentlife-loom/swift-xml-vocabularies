import XCTest
@testable import XPath
@testable import XDM

/// The namespace axis on EVERY node representation (XPath 3.1 §3.3.2.1,
/// XDM 3.1 §6.4), through its one owner, `NamespaceAxis`.
///
/// Until it had one owner only a `TreeNode` answered: on a scaffold or
/// a piece node `namespace::*` was EMPTY, and fn:in-scope-prefixes said
/// just `xml`. Each cell below loads one document four ways — the tree
/// loader, the scaffold scanner, a piece document blitted from the
/// scaffold, and a piece document walked from the tree — and requires
/// the four answers to be identical, and equal to the expectation.
final class NamespaceAxisRepresentationTests: XCTestCase {

    /// The four representations of XML, each as its document node.
    private func representations(_ xml: String) throws -> [(String, any XDMNode, AnyObject)] {
        let tree = try XMLLoader.load(string: xml)
        let scaffold = try ScaffoldLoader.load(string: xml)
        let blitted = PieceBuilder()
        blitted.appendCopy(of: scaffold.root)
        let walked = PieceBuilder()
        walked.appendCopy(of: tree)
        // The third element keeps each owner alive (a SliceNode holds its
        // document unowned).
        return [("tree", tree, tree), ("scaffold", scaffold.root, scaffold),
                ("piece/blit", blitted.rootNode, blitted.document),
                ("piece/walk", walked.rootNode, walked.document)]
    }

    private func answer(_ expression: String, _ root: any XDMNode) -> String {
        do {
            let env = XPathEnvironment(contextItem: .node(root))
            return try XPathEvaluator.eval(try XPathParser.parse(expression), env)
                .map(\.stringValue).joined(separator: "|")
        } catch {
            return "ERROR \(error)"
        }
    }

    /// EXPRESSION over XML in every representation: all equal EXPECTED.
    private func check(_ expression: String, _ xml: String, _ expected: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        for (name, root, owner) in try representations(xml) {
            withExtendedLifetime(owner) {
                XCTAssertEqual(answer(expression, root), expected,
                               "\(name): \(expression)", file: file, line: line)
            }
        }
    }

    static let doc = "<r xmlns:a='urn:a' xmlns='urn:d'><c xmlns:b='urn:b'/></r>"

    func testPrefixesAndURIsOnEveryRepresentation() throws {
        try check("/*/namespace::* ! name()", Self.doc, "|a|xml")
        try check("/*/namespace::* ! string()", Self.doc, "urn:d|urn:a|\(Namespaces.xml)")
        try check("/*/*/namespace::* ! name()", Self.doc, "|a|b|xml")
        try check("/*/*/namespace::* ! string()", Self.doc,
                  "urn:d|urn:a|urn:b|\(Namespaces.xml)")
    }

    func testXMLAlwaysAndEmptyOffAnElement() throws {
        try check("/*/namespace::* ! name()", "<r/>", "xml")
        try check("count(/namespace::*)", Self.doc, "0")
        try check("count(/*/@*/namespace::*)", "<r x='1' xmlns:a='urn:a'/>", "0")
        try check("count(/*/text()/namespace::*)", "<r xmlns:a='urn:a'>t</r>", "0")
    }

    func testAccessorsAndParent() throws {
        try check("local-name(/*/namespace::a)", Self.doc, "a")
        try check("namespace-uri(/*/namespace::a)", Self.doc, "")
        try check("name(/*/namespace::a/parent::*)", Self.doc, "r")
        try check("/*/namespace::a/.. is /*", Self.doc, "true")
    }

    func testIdentityOnEveryRepresentation() throws {
        try check("/*/namespace::a is /*/namespace::a", Self.doc, "true")
        try check("count(/*/namespace::a | /*/namespace::a)", Self.doc, "1")
        try check("/*/namespace::a is /*/*/namespace::a", Self.doc, "false")
        try check("count(//namespace::*)", Self.doc, "7")
    }

    func testTheFunctionsReadTheSameOwner() throws {
        // fn:in-scope-prefixes read only a TreeNode's bindings: a scaffold
        // or piece element answered `xml` alone.
        try check("string-join(in-scope-prefixes(/*/*), ',')", Self.doc, ",a,b,xml")
        try check("namespace-uri-for-prefix('b', /*/*)", Self.doc, "urn:b")
        try check("deep-equal(sort(in-scope-prefixes(/*/*)), sort(/*/*/namespace::* ! name()))",
                  Self.doc, "true")
    }

    /// `xmlns=""` (Namespaces 1.0) undeclares the default namespace.
    func testDefaultUndeclarationMakesNoNode() throws {
        let xml = "<r xmlns='urn:d'><c xmlns=''/></r>"
        try check("/*/*/namespace::* ! name()", xml, "xml")
        try check("string-join(in-scope-prefixes(/*/*), ',')", xml, "xml")
    }

    /// `xmlns:p=""` (Namespaces in XML 1.1 §5) undeclares a PREFIX: `p`
    /// is in scope on `r` and not on `c`, or on anything inside `c`.
    func testPrefixUndeclarationMakesNoNode() throws {
        let xml = "<?xml version='1.1'?>"
            + "<r xmlns:p='urn:p' xmlns:q='urn:q'><c xmlns:p=''><d/></c></r>"
        try check("/*/namespace::* ! name()", xml, "p|q|xml")
        try check("/*/*/namespace::* ! name()", xml, "q|xml")
        try check("/*/*/*/namespace::* ! name()", xml, "q|xml")
        try check("namespace-uri-for-prefix('p', /*/*/*)", xml, "")
    }

    /// count(namespace::*) on a deep element: every ancestor's
    /// declaration reaches it, re-declarations counted once, nearest wins.
    func testCountOnADeepElement() throws {
        var open = "", close = ""
        for level in 0..<40 {
            open += "<e\(level) xmlns:p\(level % 25)='urn:\(level)'>"
            close = "</e\(level)>" + close
        }
        let xml = open + "<leaf/>" + close
        // 25 distinct prefixes p0..p24 plus xml.
        try check("count(//leaf/namespace::*)", xml, "26")
        // p3 was declared at levels 3 and 28; level 28's is nearest.
        try check("string(//leaf/namespace::p3)", xml, "urn:28")
        try check("count(//*/namespace::*)", xml,
                  String((0..<41).map { min($0 + 1, 25) + 1 }.reduce(0, +)))
    }

    /// The axis is decided in ONE place: no XPath or XDM source outside
    /// the owner builds namespace nodes or reads the axis off a backend.
    func testTheAxisHasOneOwner() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        #if os(iOS)
        try SourceTree.require(sources, "Sources/ (a source check)")
        #endif
        var found: [String: Int] = [:]
        for module in ["XDM", "XPath", "XSLT"] {
            let dir = sources.appendingPathComponent(module)
            for file in try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
            where file.hasSuffix(".swift") {
                let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
                let code = text.split(separator: "\n").filter {
                    !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                }.joined(separator: "\n")
                for entry in ["NamespaceNode(", "NamespaceAxis.nodes(", "NamespaceAxis.bindings(",
                              "NamespaceAxis.parentless("] {
                    let count = code.components(separatedBy: entry).count - 1
                    if count > 0 { found["\(module)/\(file) \(entry)"] = count }
                }
            }
        }
        XCTAssertEqual(found, [
            // the owner: its own node constructor and its own calls
            "XDM/NamespaceAxis.swift NamespaceNode(": 2,   // an element's, a parentless one
            "XDM/NamespaceAxis.swift NamespaceAxis.nodes(": 0,
            "XDM/NamespaceAxis.swift NamespaceAxis.bindings(": 0,
            // the doors: the axis, and the namespace functions
            "XPath/Axis.swift NamespaceAxis.nodes(": 1,
            "XPath/NodeNameFunctions.swift NamespaceAxis.bindings(": 1,
            // the stylesheet's static context: its prefixes' bindings
            "XSLT/Compiler.swift NamespaceAxis.bindings(": 1,
            // xsl:namespace with no element to receive it (SequenceSink)
            "XSLT/Transformer.swift NamespaceAxis.parentless(": 1,
        ].filter { $0.value > 0 })
    }
}
