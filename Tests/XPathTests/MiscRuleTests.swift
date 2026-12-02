import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: map:merge's use-any, NaN in sort keys, a text
/// declaration with standalone, xml:id normalized, and schema tests with
/// no schema (XPST0008, after an unbound prefix's XPST0081).
final class MiscRuleTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testUseAnyIsAValidDuplicatesOption() throws {
        XCTAssertEqual(try string("map:merge((map{'a': 3}, map{'a': 4}), map{'duplicates': 'use-any'})?a"), "3")
    }

    func testNaNSortKeysAreEqualToEachOther() throws {
        XCTAssertEqual(try string("sort(([xs:float('NaN'), 2], [xs:float('NaN'), 1], [xs:float('NaN'), 2])) ! .?2"), "1 2 2")
        XCTAssertEqual(try string("sort((3, xs:double('NaN'), 1))"), "NaN 1 3")
    }

    func testATextDeclarationHasNoStandalone() {
        XCTAssertThrowsError(try string("parse-xml-fragment(\"<?xml version='1.0' encoding='utf-8' standalone='yes'?><a/>\")")) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FODC0006)
        }
    }

    func testXMLIDIsNormalized() throws {
        let doc = try XMLLoader.load(string: "<a xml:id='\n\t  x  '/>")
        XCTAssertEqual(doc.children.first?.attributes.first?.stringValue, "x")
    }

    func testSchemaTestsWithoutASchema() throws {
        func decode(_ json: String) throws -> XPathIR {
            try QT3ConformanceTests().decode(try JSONSerialization.jsonObject(with: json.data(using: .utf8)!))
        }
        XCTAssertThrowsError(try decode(#"""
            {"h": "child", "a": [{"h": "kind-test", "a": [{"h": "schema-element", "a": []}],
             "name": {"h": "qname", "a": ["", "x"], "uri": ""}}]}
            """#)) { XCTAssertEqual(($0 as? XDMError)?.code, .XPST0008) }
        XCTAssertThrowsError(try decode(#"""
            {"h": "child", "a": [{"h": "kind-test", "a": [{"h": "schema-attribute", "a": []}],
             "name": {"h": "qname", "a": ["p", "x"], "unbound": true, "prefix": "p"}}]}
            """#)) { XCTAssertEqual(($0 as? XDMError)?.code, .XPST0081) }
    }
}
