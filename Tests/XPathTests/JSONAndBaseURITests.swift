import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: parse-xml, parse-xml-fragment and json-to-xml take the
/// static base URI as their document's base URI (and no document URI);
/// xml-to-json escapes the solidus; assert-xml compares the one
/// significant top-level child, as the CL judge does.
final class JSONAndBaseURITests: XCTestCase {

    private func string(_ source: String) throws -> String {
        var env = XPathEnvironment()
        env.staticBaseURI = "http://example.com/base/"
        return try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined(separator: " ")
    }

    func testConstructedDocumentsTakeTheStaticBaseURI() throws {
        XCTAssertEqual(try string("base-uri(json-to-xml('true'))"), "http://example.com/base/")
        XCTAssertEqual(try string("base-uri(parse-xml('<a/>'))"), "http://example.com/base/")
        XCTAssertEqual(try string("base-uri(parse-xml-fragment('<a/>'))"), "http://example.com/base/")
        XCTAssertEqual(try string("count(document-uri(parse-xml('<a/>')))"), "0")
    }

    func testXMLToJSONEscapesTheSolidus() throws {
        XCTAssertEqual(try string(#"xml-to-json(json-to-xml('"a/b"'))"#), #""a\/b""#)
    }

    func testAssertXMLComparesTheSignificantChild() throws {
        let doc = try XMLLoader.load(string: "<a>x</a>")
        let judge = QT3ConformanceTests()
        XCTAssertTrue(try judge.matchesXML([.node(doc)], ["kind": "xml", "value": "<a>x</a>\n   "]))
        XCTAssertFalse(try judge.matchesXML([.node(doc)], ["kind": "xml", "value": "<a>x</a>\n<b/>"]))
    }
}
