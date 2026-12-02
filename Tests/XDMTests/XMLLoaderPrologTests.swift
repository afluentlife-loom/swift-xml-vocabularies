import XCTest
@testable import XDM

/// Whitespace outside the document element is not a text node (XML 1.0
/// §2.8's Misc; XDM 3.1 §6.1: a document node's children are elements,
/// comments and processing instructions), even when whitespace-only text is
/// preserved inside it (plan-0028 S3).
final class XMLLoaderPrologTests: XCTestCase {

    func testPrologAndEpilogWhitespaceIsNotAChild() throws {
        let document = try XMLLoader.load(string: "\n  <?pi x?>\n<doc>\n  <a/>\n</doc>\n  ")
        XCTAssertEqual(document.children.map(\.nodeKind), [.processingInstruction, .element])
        // inside the element, whitespace-only text is kept as before
        XCTAssertEqual(document.children[1].children.map(\.nodeKind), [.text, .element, .text])
    }
    /// An XML 1.1 document XMLParser (libxml2, XML 1.0) refuses is read
    /// through the scaffold loader instead: a C0 control as a character
    /// reference, a name character 1.0 lacks (plan-0028 S3).
    func testAnXML11DocumentLoads() throws {
        let document = try XMLLoader.load(string:
            "<?xml version=\"1.1\"?><doc><r\u{0133}k><bell>&#7;</bell><nel>&#133;</nel></r\u{0133}k></doc>")
        let rijk = document.children[0].children[0]
        XCTAssertEqual(rijk.nodeName?.localName, "r\u{0133}k")
        XCTAssertEqual(rijk.children[0].stringValue, "\u{07}")
    }
}
