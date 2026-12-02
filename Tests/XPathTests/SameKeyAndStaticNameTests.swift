import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: op:same-key for the date/time and duration types (one
/// instant, one key), and the bridge's static errors for duplicate
/// inline-function parameters (XQST0039) and the xmlns namespace (XQST0070).
final class SameKeyAndStaticNameTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testOneInstantIsOneKey() throws {
        XCTAssertEqual(try string("map:size(map:merge((map{xs:time('17:00:00Z'): 1}, map{xs:time('12:00:00-05:00'): 2})))"), "1")
        XCTAssertEqual(try string("map:get(map{xs:dateTime('2020-01-01T00:00:00+01:00'): 'x'}, xs:dateTime('2019-12-31T23:00:00Z'))"), "x")
        XCTAssertEqual(try string("map:size(map:merge((map{xs:time('17:00:00'): 1}, map{xs:time('17:00:00Z'): 2})))"), "2")
        XCTAssertEqual(try string("map:size(map:merge((map{xs:date('2020-01-01Z'): 1}, map{xs:dateTime('2020-01-01T00:00:00Z'): 2})))"), "2")
        XCTAssertEqual(try string("map:size(map:merge((map{xs:yearMonthDuration('P1Y'): 1}, map{xs:duration('P12M'): 2})))"), "1")
        XCTAssertThrowsError(try XPathEvaluator.makeMap([
            (key: [.atomic(.time(XSDTime(hour: 17, minute: 0, second: 0, timezone: 0)))], value: []),
            (key: [.atomic(.time(XSDTime(hour: 12, minute: 0, second: 0, timezone: -300)))], value: [])])) {
            XCTAssertEqual(($0 as? XDMError)?.code, .XQDY0137)
        }
    }

    private func decode(_ json: String) throws -> XPathIR {
        try QT3ConformanceTests().decode(try JSONSerialization.jsonObject(with: json.data(using: .utf8)!))
    }

    func testDuplicateParametersAndTheXmlnsNamespace() {
        XCTAssertThrowsError(try decode(#"""
            {"h": "inline-fn", "a": [[{"h": "fn-param", "a": ["a", {"h": "empty-sequence", "a": []}]},
              {"h": "fn-param", "a": ["a", {"h": "empty-sequence", "a": []}]}], {"h": "empty-sequence", "a": []},
              {"h": "integer", "a": [1]}]}
            """#)) { XCTAssertEqual(($0 as? XDMError)?.code, .XQST0039) }
        XCTAssertThrowsError(try decode(#"""
            {"h": "child", "a": [{"h": "qname", "a": ["", "x"], "uri": "http://www.w3.org/2000/xmlns/"}]}
            """#)) { XCTAssertEqual(($0 as? XDMError)?.code, .XQST0070) }
    }
}
