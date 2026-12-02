import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: the higher-order map and array functions (F&O 3.1
/// §17.1.10–11, §17.3.14–18), declared and routed but with no arm, so
/// each answered XPST0017 (QT3: 125 cases).
final class HigherOrderMapArrayTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    // Named references, not inline functions: this package's parser
    // has none (the QT3 bridge decodes the CL front end's).
    func testTheArrayFunctionsWorkOverMembers() throws {
        XCTAssertEqual(try string("array:for-each([1, (2, 3)], count#1) => array:flatten()"), "1 2")
        XCTAssertEqual(try string("array:filter([0, 1, 2], boolean#1) => array:flatten()"), "1 2")
        XCTAssertEqual(try string("array:fold-left(['a', 'b'], 'z', concat#2)"), "zab")
        XCTAssertEqual(try string("array:fold-right(['a', 'b'], 'z', concat#2)"), "abz")
        XCTAssertEqual(try string("array:for-each-pair([1, 2, 3], [10, 20], concat#2) => array:flatten()"), "110 220")
        XCTAssertThrowsError(try string("array:filter([1], abs#1)")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testTheMapFunctionsVisitEveryEntry() throws {
        XCTAssertEqual(try string("sum(map:for-each(map{1: 10, 2: 20}, concat#2) ! xs:integer(.))"), "330")
        XCTAssertEqual(try string("map:find(([map{'a': 1}, map{'b': map{'a': 2}}], 3), 'a') => array:flatten()"), "1 2")
        XCTAssertEqual(try string("array:size(map:find((), 'a'))"), "0")
    }
}
