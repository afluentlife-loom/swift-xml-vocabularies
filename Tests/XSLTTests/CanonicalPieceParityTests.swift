import XCTest
import XDM
@testable import XSLT

/// The serializer's half of the canonical piece document's parity leads
/// (docs/parity-leads-afl-pm.md, SPM8-SPM11): one matrix cell, Swift x
/// Swift, as cl-xml-vocabularies tools/canonical-piece-matrix.lisp computes
/// it — parse and write canonical bytes B, read B and serialise it as XML,
/// parse that XML and write again. EQUAL when the bytes come back: the
/// reader and the serializer lost nothing the tree held.
final class CanonicalPieceParityTests: XCTestCase {

    /// The XML `xpd read` writes for canonical BYTES.
    static func serialized(_ bytes: [UInt8]) throws -> String {
        let root = try CanonicalPiece.read(bytes)
        return try Serializer.serialize(root, parameters: SerializationParameters(omitXMLDeclaration: true))
    }

    /// The cell for INPUT: nil when equal, else what came back.
    static func cell(_ input: String) throws -> String? {
        let first = try ScaffoldLoader.load(string: input)
        let bytes = CanonicalPiece.write(first.root)
        let xml = try serialized(bytes)
        let again = try ScaffoldLoader.load(string: xml)
        return CanonicalPiece.write(again.root) == bytes ? nil : xml
    }

    /// SPM8. Serialization 3.1 §5: "CR, NEL and LINE SEPARATOR characters
    /// in text nodes MUST be output respectively as "&#xD;", "&#x85;", and
    /// "&#x2028;", or their equivalents; while CR, NL, TAB, NEL and LINE
    /// SEPARATOR characters in attribute nodes MUST be output respectively
    /// as "&#xD;", "&#xA;", "&#x9;", "&#x85;", and "&#x2028;"".
    func testLineEndsSurviveTheRoundTrip() throws {
        XCTAssertNil(try Self.cell("<a>x&#13;y&#xD;&#xA;z</a>"))
        XCTAssertNil(try Self.cell(#"<a b="&#9;&#10;&#13;"/>"#))
        let document = try ScaffoldLoader.load(string: "<a b=\"&#x85;&#x2028;\">&#x85;&#x2028;&#13;</a>")
        let xml = try Self.serialized(CanonicalPiece.write(document.root))
        XCTAssertEqual(xml, "<a b=\"&#133;&#8232;\">&#133;&#8232;&#13;</a>")
    }

    /// SPM9. Serialization 3.1 §5: "The result of serialization MUST be
    /// such that the reconstructed tree is the same as the result tree
    /// except for the following permitted differences" — and a changed
    /// prefix on a node name is not among them. Two spellings of one
    /// expanded name each keep their prefix.
    func testEachNameKeepsItsPrefix() throws {
        XCTAssertNil(try Self.cell(#"<r xmlns:xsd="urn:s" xmlns:xs="urn:s"><xsd:a/><xs:a xs:t="1" xsd:t2="2"/></r>"#))
        XCTAssertNil(try Self.cell(#"<r xmlns="urn:d" xmlns:db="urn:d"><para/><db:para/><para/></r>"#))
        let document = try ScaffoldLoader.load(string: #"<r xmlns="urn:d" xmlns:db="urn:d"><para/><db:para/></r>"#)
        let read = try CanonicalPiece.read(CanonicalPiece.write(document.root))
        let names = read.children.first?.children.map { $0.nodeName?.lexicalForm ?? "" }
        XCTAssertEqual(names, ["para", "db:para"])
    }

    /// SPM10. A prefix declared twice on one element is not XML (XML 1.0
    /// §3.1, WFC: Unique Att Spec; Namespaces in XML 1.0 §6.3). S9 removed
    /// the corpus's way of making the conflict; this is the serializer's
    /// own guard, for a tree whose carried declaration contradicts its
    /// name's prefix: both writers write the prefix once, the name's
    /// binding, so the output parses and the name reads back as itself.
    func testAPrefixIsDeclaredOnce() throws {
        let builder = PieceBuilder()
        builder.startElement(QName(namespaceURI: "urn:catalog", localName: "e"))
        builder.declareNamespace("", "urn:functions")
        builder.declareNamespace("t", "urn:catalog")
        builder.endElement()
        let pieces = try Serializer.serialize(builder.rootNode,
                                              parameters: SerializationParameters(omitXMLDeclaration: true))
        let tree = TreeNode(kind: .document)
        let element = TreeNode(kind: .element, name: QName(namespaceURI: "urn:catalog", localName: "e"))
        element.namespaceDeclarations[""] = "urn:functions"
        element.namespaceDeclarations["t"] = "urn:catalog"
        _ = tree.appendChild(element)
        let trees = try Serializer.serialize(tree, parameters: SerializationParameters(omitXMLDeclaration: true))
        for xml in [pieces, trees] {
            XCTAssertEqual(xml.components(separatedBy: "xmlns=").count, 2, xml)
            let document = try ScaffoldLoader.load(string: xml)
            XCTAssertEqual(document.root.children.first?.nodeName?.namespaceURI, "urn:catalog", xml)
        }
    }

    /// SPM11. Serialization 3.1 §5: "the non-whitespace control characters
    /// #x1 through #x1F and #x7F through #x9F in text nodes and attribute
    /// nodes MUST be output as character references"; with version 1.0,
    /// #x1 to #x1F are no Char at all, which is [err:SERE0006].
    func testControlCharactersAreReferences() throws {
        let document = try ScaffoldLoader.load(string: #"<a b="&#x7F;&#x9F;">&#x80;&#x1;</a>"#)
        let bytes = CanonicalPiece.write(document.root)
        let root = try CanonicalPiece.read(bytes)
        XCTAssertThrowsError(try Self.serialized(bytes)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .SERE0006)
        }
        XCTAssertEqual(try Serializer.serialize(root, parameters: SerializationParameters(
                           omitXMLDeclaration: true, version: "1.1")),
                       #"<a b="&#127;&#159;">&#128;&#1;</a>"#)
        // Without the C0 character, version 1.0 writes the rest as references.
        XCTAssertNil(try Self.cell(#"<a b="&#x7F;&#x9F;">&#x80;&#x85;</a>"#))
    }
}
