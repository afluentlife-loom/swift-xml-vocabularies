import XCTest
@testable import XPath
@testable import XDM

/// Argument placeholders — XPath 3.1 §3.1.5.
///
/// `f(?, 2)` is not a call: it is a function ITEM of the remaining
/// arity with the supplied arguments already bound. The parse gap
/// this closes was the survey's top refusal (20 cases); the feature
/// behind it is ordinary higher-order plumbing, which is why the
/// evaluator side is two closures and no new machinery.
final class PartialApplicationTests: XCTestCase {

    func query(_ expression: String) throws -> [String] {
        let doc = try XPathDocument(string: "<d><i>alpha</i><i>beta</i><i>gamma</i></d>")
        return try doc.query(expression).map(\.string)
    }

    func testPlaceholderMakesAFunctionOfTheRemainingArity() throws {
        XCTAssertEqual(try query("contains(?, 'e')('beta')"), ["true"])
        XCTAssertEqual(try query("concat('a', ?, 'c')('B')"), ["aBc"])
    }

    func testSeveralPlaceholdersFillLeftToRight() throws {
        XCTAssertEqual(try query("let $f := substring(?, 2, ?) return $f('abcdef', 3)"),
                       ["bcd"])
    }

    func testUsableWhereverAFunctionItemIs() throws {
        XCTAssertEqual(try query("for-each(('x','y'), concat('<', ?, '>'))"),
                       ["<x>", "<y>"])
        XCTAssertEqual(try query("let $p := contains(?, 'e') return //i[$p(.)]/string()"),
                       ["beta"])
    }

    func testArityIsTheNumberOfPlaceholders() throws {
        XCTAssertEqual(try query("function-arity(substring(?, 2, ?))"), ["2"])
        XCTAssertEqual(try query("function-arity(concat('a', ?, 'c'))"), ["1"])
    }

    func testDynamicCallTakesPlaceholdersToo() throws {
        // The placeholder applies to a call on a function ITEM, not
        // only to a named function — the same production serves both
        // argument lists, which is why parseArgument exists.
        XCTAssertEqual(
            try query("let $f := concat#3, $g := $f('[', ?, ']') return $g('mid')"),
            ["[mid]"])
    }

    func testLookupSyntaxIsUnaffected() throws {
        // `?` is also map/array lookup. A placeholder is only `?`
        // followed by `,` or `)`; everything else stays lookup.
        XCTAssertEqual(try query("map{'a':1}?a"), ["1"])
        XCTAssertEqual(try query("[10,20]?2"), ["20"])
        XCTAssertEqual(try query("map{'a':1,'b':2}?* => count()"), ["2"])
    }
}
