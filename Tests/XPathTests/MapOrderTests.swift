import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: maps keep their keys in insertion order, and map:put and
/// a use-last merge take the later key.
final class MapOrderTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testKeysInInsertionOrder() throws {
        XCTAssertEqual(try string("map:keys(map:merge((map{'z': 1}, map{'a': 2}, map{'m': 3})))"), "z a m")
        XCTAssertEqual(try string("map:keys(map:put(map:merge((map{'z': 1}, map{'a': 2})), 'z', 9))"), "z a")
        XCTAssertEqual(try string("map:keys(map:remove(map:merge((map{'z': 1}, map{'a': 2}, map{'m': 3})), 'a'))"), "z m")
    }

    func testTheLaterKeyWinsUnderUseLast() throws {
        XCTAssertEqual(try string("map:keys(map:merge((map{xs:untypedAtomic('abc'): 1}, map{'abc': 2}), "
                                  + "map{'duplicates': 'use-last'})) instance of xs:string"), "true")
        XCTAssertEqual(try string("map:keys(map:put(map{xs:untypedAtomic('abc'): 1}, 'abc', 2)) instance of xs:string"), "true")
    }
}
