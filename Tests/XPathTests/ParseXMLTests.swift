import XCTest
@testable import XPath
@testable import XDM

/// fn:parse-xml and fn:parse-xml-fragment (F&O 3.1 §14.7.1, §14.7.2) over
/// `ParseXML`, and the `document-node(element(N))` test (XPath 3.1
/// §2.5.5.3) that fn:parse-xml's declared result type is written in.
final class ParseXMLTests: XCTestCase {

    private func query(_ expression: String) throws -> String {
        try XPathDocument(string: "<doc/>").query(expression).map(\.string).joined(separator: " ")
    }

    private func code(_ expression: String) -> String? {
        do { _ = try query(expression); return nil } catch {
            return (error as? XDMError)?.code.value ?? "\(error)"
        }
    }

    func testParseXMLReturnsADocument() throws {
        // the spec's example: "a newly created document node, having an
        // alpha element as its only child"
        XCTAssertEqual(try query("""
            let $d := parse-xml('<alpha>abcd</alpha>')
            return ($d instance of document-node(element(alpha)), count($d/node()), string($d/alpha))
            """), "true 1 abcd")
        XCTAssertEqual(try query("count(parse-xml(()))"), "0")
        // whitespace is the document's, namespaces are the document's
        XCTAssertEqual(try query("""
            let $d := parse-xml('<p:a xmlns:p="urn:p"> <b/> </p:a>')
            return (namespace-uri($d/*), string-length(string($d/*)))
            """), "urn:p 2")
        // the declared encoding describes bytes a string does not have
        XCTAssertEqual(try query("""
            string(parse-xml('<?xml version="1.0" encoding="iso-8859-1"?><a>é</a>'))
            """), "é")
        // "The document URI of the returned node is absent"
        XCTAssertEqual(try query("count(document-uri(parse-xml('<a/>')))"), "0")
    }

    func testParseXMLRefusesWhatIsNotADocument() {
        XCTAssertEqual(code("parse-xml('<a>')"), "FODC0006")
        XCTAssertEqual(code("parse-xml('<a/><b/>')"), "FODC0006")
        XCTAssertEqual(code("parse-xml('text')"), "FODC0006")
        XCTAssertEqual(code("parse-xml('<p:a/>')"), "FODC0006")
    }

    func testParseXMLFragment() throws {
        // the spec's examples
        XCTAssertEqual(try query("""
            let $d := parse-xml-fragment('<alpha>abcd</alpha><beta>abcd</beta>')
            return ($d/*/local-name(), $d instance of document-node(element(alpha)))
            """), "alpha beta false")
        XCTAssertEqual(try query("""
            let $d := parse-xml-fragment('He was <i>so</i> kind')
            return (count($d/node()), $d/node()[1] instance of text(), string($d))
            """), "3 true He was so kind")
        // "all whitespace outside the text declaration is significant"
        XCTAssertEqual(try query("""
            string-length(string(parse-xml-fragment('<?xml encoding="utf-8"?> x ')))
            """), "3")
        XCTAssertEqual(try query("count(parse-xml-fragment('')/node())"), "0")
        XCTAssertEqual(try query("count(parse-xml-fragment(()))"), "0")
    }

    func testParseXMLFragmentRefuses() {
        XCTAssertEqual(code("parse-xml-fragment('<a>')"), "FODC0006")
        // a text declaration must declare its encoding
        XCTAssertEqual(code("parse-xml-fragment('<?xml version=\"1.0\"?><a/>')"), "FODC0006")
        // no entity but the predefined five
        XCTAssertEqual(code("parse-xml-fragment('&nbsp;')"), "FODC0006")
        XCTAssertEqual(try query("string(parse-xml-fragment('&lt;'))"), "<")
        // no DOCTYPE in an external parsed entity
        XCTAssertEqual(code("parse-xml-fragment('<!DOCTYPE a><a/>')"), "FODC0006")
    }

    func testDocumentNodeElementTest() throws {
        XCTAssertEqual(try query("""
            (parse-xml('<a/>') instance of document-node(element(a)),
             parse-xml('<a/>') instance of document-node(element(b)),
             parse-xml('<!--c--><a/>') instance of document-node(element(a)),
             parse-xml('<a/>') instance of document-node(element(*)),
             parse-xml-fragment('<a/><a/>') instance of document-node(element(a)),
             parse-xml-fragment(' <a/>') instance of document-node(element(a)))
            """), "true false true true false false")
    }
}
