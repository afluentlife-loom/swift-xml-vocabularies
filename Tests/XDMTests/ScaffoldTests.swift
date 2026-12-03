import XCTest
@testable import XDM

/// The slice scaffold: unit tests for the decisions, then a loader
/// DIFFERENTIAL in XSLTTests over every corpus document.
final class ScaffoldTests: XCTestCase {

    /// The DOCUMENT — nodes borrow it, so a test must hold this for as
    /// long as it uses any node from it.
    private func load(_ xml: String) throws -> ScaffoldDocument {
        try ScaffoldLoader.load(string: xml)
    }

    func testStructureAndNames() throws {
        let document = try load("<a><b x=\"1\"/><c>t</c></a>")
        let root = document.root
        let a = root.children[0]
        XCTAssertEqual(a.nodeName?.localName, "a")
        XCTAssertEqual(a.children.count, 2)
        XCTAssertEqual(a.children[0].nodeName?.localName, "b")
        XCTAssertEqual(a.children[0].attributes.first?.nodeName?.localName, "x")
        XCTAssertEqual(a.children[0].attributes.first?.stringValue, "1")
        XCTAssertEqual(a.children[1].stringValue, "t")
    }

    func testCleanTextIsASourceSlice() throws {
        // No copy for the common case — verified by the flag.
        let document = try load("<a>plain text</a>")
        let root = document.root
        let text = root.children[0].children[0] as! SliceNode
        XCTAssertEqual(text.document.flags[text.index] & 1, 0, "clean text was copied")
        XCTAssertEqual(text.stringValue, "plain text")
    }

    func testEntitiesDecodeAtScanIntoTheSideBuffer() throws {
        // The ditamap move: the token slices the DECODE buffer, one
        // flag bit records it, the raw form stays in source.
        let document = try load("<a>x &amp; y &#65;&#x42;</a>")
        let root = document.root
        let text = root.children[0].children[0] as! SliceNode
        XCTAssertEqual(text.document.flags[text.index] & 1, 1)
        XCTAssertEqual(text.stringValue, "x & y AB")
    }

    func testCDATAJoinsItsTextRun() throws {
        // One XDM text node per run, whatever mix of raw and CDATA
        // spelled it.
        let document = try load("<a>one<![CDATA[ <two> ]]>three</a>")
        let root = document.root
        let a = root.children[0]
        XCTAssertEqual(a.children.count, 1)
        XCTAssertEqual(a.children[0].stringValue, "one <two> three")
    }

    func testCommentsSplitTextRuns() throws {
        let document = try load("<a>one<!--c-->two</a>")
        let root = document.root
        let a = root.children[0]
        XCTAssertEqual(a.children.count, 3)
        XCTAssertEqual(a.children[1].nodeKind, .comment)
    }

    func testNamespacesResolveAtScan() throws {
        let document = try load(
            "<w:d xmlns:w=\"urn:w\" xmlns=\"urn:def\"><p/><w:p a=\"1\" w:b=\"2\"/></w:d>")
        let root = document.root
        let d = root.children[0]
        XCTAssertEqual(d.nodeName?.namespaceURI, "urn:w")
        XCTAssertEqual(d.children[0].nodeName?.namespaceURI, "urn:def",
                       "unprefixed element takes the default")
        let wp = d.children[1]
        XCTAssertEqual(wp.nodeName?.namespaceURI, "urn:w")
        XCTAssertEqual(wp.attributes[0].nodeName?.namespaceURI, "",
                       "unprefixed attribute is in NO namespace")
        XCTAssertEqual(wp.attributes[1].nodeName?.namespaceURI, "urn:w")
    }

    func testAttributeOrderIsSourceOrder() throws {
        // The thing XMLParser cannot do — its delegate receives a
        // dictionary. The scaffold reads the bytes.
        let document = try load("<a zebra=\"1\" alpha=\"2\" mid=\"3\"/>")
        let root = document.root
        XCTAssertEqual(root.children[0].attributes.map { $0.nodeName!.localName },
                       ["zebra", "alpha", "mid"])
    }

    func testAttributeValueNormalisation() throws {
        let document = try load("<a v=\"one\ntwo&#10;three\"/>")
        let root = document.root
        // Literal newline becomes a space; a CHARACTER REFERENCE to
        // newline survives — that is the XML 1.0 §3.3.3 distinction.
        XCTAssertEqual(root.children[0].attributes[0].stringValue, "one two\nthree")
    }

    func testDocumentOrderIsTokenOrder() throws {
        let document = try load("<a><b/><c><d/></c></a>")
        let root = document.root
        var positions: [Int] = []
        func walk(_ node: any XDMNode) {
            positions.append(node.documentPosition)
            for child in node.children { walk(child) }
        }
        walk(root)
        XCTAssertEqual(positions, positions.sorted(), "preorder = ascending positions")
    }

    func testIdentityIsIndexIdentity() throws {
        let document = try load("<a><b/></a>")
        let root = document.root
        let one = root.children[0].children[0]
        let two = root.children[0].children[0]
        XCTAssertTrue(one.isSameNode(as: two), "the wrapper cache is identity")
    }

    func testWellFormednessIsChecked() throws {
        XCTAssertThrowsError(try load("<a><b></a>"))       // mismatched close
        XCTAssertThrowsError(try load("<a x=1/>"))         // unquoted value
        XCTAssertThrowsError(try load("<a>&nope;</a>"))    // undefined entity
        XCTAssertThrowsError(try load("<a"))               // EOF in tag
        XCTAssertThrowsError(try load("<p:a xmlns:q=\"u\"/>"))  // undeclared prefix
    }

    func testXmlPrefixIsImplicit() throws {
        let document = try load("<a xml:space=\"preserve\"/>")
        let root = document.root
        XCTAssertEqual(root.children[0].attributes[0].nodeName?.namespaceURI,
                       "http://www.w3.org/XML/1998/namespace")
    }

    /// A String is characters already: an ISO-8859-1 declaration on one
    /// does not re-decode its UTF-8 (plan-0028 S1; the 6cf9ec03 export
    /// carries a Latin-1 file as its characters, declaration kept).
    func testAStringIsNotRedecodedByItsDeclaration() throws {
        let document = try load("<?xml version=\"1.0\" encoding=\"iso-8859-1\"?><page \u{FC}ss=\"\u{DF}\">p\u{E8}re</page>")
        let page = document.root.children[0]
        XCTAssertEqual(page.stringValue, "p\u{E8}re")
        XCTAssertEqual(page.attributes.first?.nodeName?.localName, "\u{FC}ss")
        XCTAssertEqual(page.attributes.first?.stringValue, "\u{DF}")
    }
}
