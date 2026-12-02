import XCTest
@testable import XPath
@testable import XDM

/// fn:parse-json (F&O 3.1 §17.5.1), on the specification's examples.
final class ParseJSONTests: XCTestCase {
    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    private func code(_ source: String) -> String? {
        do { _ = try string(source); return nil }
        catch let error as XDMError { return error.code.value }
        catch { return "\(error)" }
    }

    func testValuesMapToTheirXDMCounterparts() throws {
        XCTAssertEqual(try string("parse-json('{\"x\":1, \"y\":[3,4,5]}')?x"), "1")
        XCTAssertEqual(try string("parse-json('{\"x\":1, \"y\":[3,4,5]}')?y?2"), "4")
        XCTAssertEqual(try string("parse-json('\"abcd\"')"), "abcd")
        XCTAssertEqual(try string("parse-json('1') instance of xs:double"), "true")
        XCTAssertEqual(try string("parse-json('true')"), "true")
        XCTAssertEqual(try string("count(parse-json('null'))"), "0")
        XCTAssertEqual(try string("array:size(parse-json('[1, null, 3]'))"), "3")
        XCTAssertEqual(try string("count(parse-json(()))"), "0")
    }

    func testDuplicatesAndErrors() throws {
        XCTAssertEqual(try string("parse-json('{\"a\":1, \"a\":2}')?a"), "1")
        XCTAssertEqual(try string("parse-json('{\"a\":1, \"a\":2}', map{'duplicates':'use-last'})?a"), "2")
        XCTAssertEqual(code("parse-json('{\"a\":1, \"a\":2}', map{'duplicates':'reject'})"), "FOJS0003")
        XCTAssertEqual(code("parse-json('{\"a\":1, \"a\":2}', map{'duplicates':'retain'})"), "FOJS0005")
        XCTAssertEqual(code("parse-json('{\"a\":}')"), "FOJS0001")
        XCTAssertEqual(try string("parse-json('[\"a\\\\u0041\"]', map{'escape':true()})?1"), "a\\\\u0041")
        // …and an escape the JSON text spells, unescaped by default
        XCTAssertEqual(try string("parse-json('[\"a\\u0041\"]')?1"), "aA")
    }
}
