import XCTest
@testable import XPath
@testable import XDM

/// fn:sort (F&O 3.1 §16.2.6) and array:sort (§17.3.17): one sorter,
/// deep-less-than over keys. Every expectation was arbitrated against
/// the CL engine (`fn:|sort|`, sort-key-item-less-p) on 2026-09-11;
/// the F&O examples are the REC's own.
final class SortTests: XCTestCase {

    private func strings(_ expression: String) throws -> String {
        let ir = try XPathParser.parse(
            "string-join(for $i in (\(expression)) return string($i), ' ')")
        return try XPathEvaluator.eval(ir, XPathEnvironment()).map(\.stringValue).joined()
    }

    private func expectCode(_ code: String, _ expression: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try strings(expression), file: file, line: line) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, code, file: file, line: line)
        }
    }

    func testTheRecsOwnExamples() throws {
        XCTAssertEqual(try strings("sort((1, 4, 6, 5, 3))"), "1 3 4 5 6")
        XCTAssertEqual(try strings("sort((1, -2, 5, 10, -10, 10, 8), (), abs#1)"), "1 -2 5 8 10 -10 10")
        XCTAssertEqual(try strings("array:flatten(array:sort([1, 4, 6, 5, 3]))"), "1 3 4 5 6")
    }

    func testStringsUnderTheCollationAndCodepointsByDefault() throws {
        let caseBlind = "http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive"
        XCTAssertEqual(try strings("sort(('b', 'B', 'a'), '\(caseBlind)')"), "a b B")
        XCTAssertEqual(try strings("sort(('b', 'B', 'a'))"), "B a b")
        // Strings, not numbers: fn:data of a string is the string.
        XCTAssertEqual(try strings("sort(('2', '10', '1'))"), "1 10 2")
    }

    func testNaNIsLeastAndTheSortIsStable() throws {
        XCTAssertEqual(try strings("sort((xs:double('NaN'), 1, -1))"), "NaN -1 1")
        // NaN LAST in the input: only the rule moves it first — with
        // the input order NaN-first, stability alone gave the answer.
        XCTAssertEqual(try strings("sort((1, -1, xs:double('NaN')))"), "NaN -1 1")
        // Equal keys keep input order: "bb" before "aa".
        XCTAssertEqual(try strings("sort(('bb', 'aa', 'c'), (), string-length#1)"), "c bb aa")
        XCTAssertEqual(try strings("sort((), (), abs#1)"), "")
    }

    func testKeysAreSequencesComparedLexicographically() throws {
        // fn:data flattens an array: [2,1] → (2,1), [1] → (1); (1) < (2,1).
        XCTAssertEqual(try strings("for $a in sort(([2,1],[1])) return array:size($a)"), "1 2")
        XCTAssertEqual(try strings("array:flatten(array:sort([(2,3), (1), (0)]))"), "0 1 2 3")
        // An empty key precedes every non-empty one.
        XCTAssertEqual(try strings("array:flatten(array:sort([(1), (), (0)]))"), "0 1")
    }

    func testIncomparableKeysAreXPTY0004() {
        // §16.2.6 Error Conditions; Saxon HE 12.9 agrees on all of these
        // (CL note at sort-key-item-less-p).
        expectCode("XPTY0004", "sort((1, 'a'))")
        expectCode("XPTY0004", "sort((1, xs:untypedAtomic('2')))")
        expectCode("XPTY0004", "array:sort(['one', 'two', 'three', (0), (2,3)])")
    }

    func testAKeyFunctionSeesAWholeArrayMember() throws {
        // array:sort's key takes the MEMBER (item()*); fn:sort's an item.
        // A named reference, because this port has no inline functions
        // yet: reverse#1 keys (1,9) as (9,1) and (2,0) as (0,2).
        XCTAssertEqual(try strings("array:flatten(array:sort([(1,9), (2,0)], (), reverse#1))"), "2 0 1 9")
        XCTAssertEqual(try strings("array:flatten(array:sort([(1), (2,0), (2)], (), count#1))"), "1 2 2 0")
    }

    func testAMapMemberCannotBeAKey() {
        // The default key is fn:data, and a map has no typed value.
        expectCode("FOTY0013", "array:sort([map{}, 1])")
    }
}
