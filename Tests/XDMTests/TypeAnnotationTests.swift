import XCTest
@testable import XDM

/// Schema-aware slice 1: the type column is representation only, and
/// these tests pin the representation — defaults, the lazy column,
/// interning, and dynamic dispatch through the protocol.
final class TypeAnnotationTests: XCTestCase {

    func testUnvalidatedDefaults() throws {
        let doc = try ScaffoldLoader.load(string: "<d a='1'>text</d>")
        let element = doc.root.children[0]
        XCTAssertEqual(element.typeAnnotation, XSD.untyped)
        XCTAssertEqual(element.attributes[0].typeAnnotation, XSD.untypedAtomic)
        XCTAssertEqual(element.children[0].typeAnnotation, XSD.untypedAtomic)
        XCTAssertNil(doc.root.typeAnnotation, "document nodes carry no annotation")
    }

    func testAnnotationSticksAndSiblingsKeepTheDefault() throws {
        let document = try ScaffoldLoader.load(string: "<d><i>5</i><i>6</i></d>")
        let root = document.root
        let items = root.children[0].children
        let date = QName(namespaceURI: XSD.namespace, localName: "integer", prefix: "xs")
        (items[0] as! SliceNode).document.annotate((items[0] as! SliceNode).index,
                                                   type: date)
        XCTAssertEqual(items[0].typeAnnotation?.localName, "integer")
        XCTAssertEqual(items[1].typeAnnotation, XSD.untyped)
    }

    func testDispatchThroughTheProtocolReachesTheColumn() throws {
        // The trap this design dodged: an extension-only property
        // would answer the DEFAULT here and the annotation would be
        // unreachable through `any XDMNode`.
        let document = try ScaffoldLoader.load(string: "<d/>")
        let root = document.root
        let element = root.children[0] as! SliceNode
        element.document.annotate(element.index,
                                  type: QName(namespaceURI: XSD.namespace,
                                              localName: "date", prefix: "xs"))
        let erased: any XDMNode = element
        XCTAssertEqual(erased.typeAnnotation?.localName, "date")
    }

    func testTypeNamesInternOncePerDistinctType() throws {
        let document = try ScaffoldLoader.load(string: "<d><i/><i/><i/></d>")
        let root = document.root
        let integer = QName(namespaceURI: XSD.namespace, localName: "integer", prefix: "xs")
        for child in root.children[0].children {
            document.annotate((child as! SliceNode).index, type: integer)
        }
        XCTAssertEqual(document.typeNames.count, 2, "sentinel + one distinct type")
    }

    func testPieceColumnGrowsWithTheDocument() throws {
        let builder = PieceBuilder()
        builder.startElement(QName(localName: "doc"))
        builder.startElement(QName(localName: "when"))
        builder.appendText("2026-08-14")
        let when = builder.rootNode.children[0].children[0] as! PieceNode
        // Annotate while the builder is still appending — the growth path.
        when.document.annotate(when.index,
                               type: QName(namespaceURI: XSD.namespace,
                                           localName: "date", prefix: "xs"))
        builder.endElement()
        builder.startElement(QName(localName: "more"))
        builder.endElement()
        builder.endElement()
        let more = builder.rootNode.children[0].children[1]
        XCTAssertEqual(when.typeAnnotation?.localName, "date")
        XCTAssertEqual(more.typeAnnotation, XSD.untyped,
                       "records appended after the column exists keep the default")
    }

    func testTreeNodesAnswerTheDefaults() {
        let element = TreeNode(kind: .element, name: QName(localName: "x"))
        XCTAssertEqual(element.typeAnnotation, XSD.untyped)
        let text = TreeNode(kind: .text, content: "t")
        XCTAssertEqual(text.typeAnnotation, XSD.untypedAtomic)
    }
}
