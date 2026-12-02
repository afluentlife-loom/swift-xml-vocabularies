import XCTest
import XDM
import XPath
import XQuery

/// plan-0053: JNodes (design B), through the product route. A 4.0
/// expression meets them in paths over maps and arrays and through fn:jtree;
/// a 3.1 expression never holds one.
final class JNodeTests: XCTestCase {

    private func run40(_ text: String) throws -> [String] {
        try XPathExpression.compile(text, language: .xpath40).evaluate(XPathEnvironment()).map(\.stringValue)
    }

    private func code(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// XPath 3.1 keeps XPTY0019 for a map left of `/' and has no fn:jtree.
    func testA31ExpressionHoldsNoJNode() throws {
        XCTAssertEqual(code { try XPathExpression.compile("map{'a':1}/a").evaluate(XPathEnvironment()) }, "XPTY0019")
        XCTAssertEqual(code { try XPathExpression.compile("jtree([1])") }, "XPST0017")
    }

    /// XPath 4.0: the implicit wrapping, the selectors, the selector
    /// interpretation, the axes, the type tests and the three functions.
    func testJNodesUnder40() throws {
        XCTAssertEqual(try run40("{'a':1, 'b':2}/b => jvalue()"), ["2"])
        XCTAssertEqual(try run40("[10, 20, 30]/2 => jvalue()"), ["20"])
        XCTAssertEqual(try run40("jtree({'a':1, 'b':2})/b/preceding-sibling::* ! jkey()"), ["a"])
        XCTAssertEqual(try run40("count([[1, 2], [3]]//jnode(*, xs:integer))"), ["3"])
        XCTAssertEqual(try run40("jtree([1]) instance of jnode(())"), ["true"])
        XCTAssertEqual(try run40("jtree([1]) instance of node()"), ["true"])
        XCTAssertEqual(try run40("let $j := jtree([1, 2]) return $j/*[2] is $j/2"), ["true"])
        XCTAssertEqual(try run40("{'x': {'y': 5}}/x ! map:size(.)"), ["1"])
        XCTAssertEqual(try run40("path(jtree([1, {'k': [7]}])//k)"), ["/2/k"])
        XCTAssertEqual(code { try XPathExpression.compile("jtree([1])/@a", language: .xpath40).evaluate(XPathEnvironment()) },
                       "XPTY0004")
    }

    /// cl plan-0234 (David's decision 351): array:members gives JNodes, as
    /// `jtree($array)/child::*' does, and array:of-members, its $input coerced
    /// to `jnode()*', reads their jvalues — so a value record, which
    /// array:members gave until then, is refused at the door, and so is any
    /// other non-JNode (fn:jkey's and fn:jvalue's `jnode()?' too).
    func testArrayMembersAreJNodes() throws {
        XCTAssertEqual(try run40("array:members(['a', ('b', 'c')]) ! (. instance of jnode(), jkey(), count(jvalue()))"),
                       ["true", "1", "1", "true", "2", "2"])
        XCTAssertEqual(try run40("array:of-members(array:members(['a', ('b', 'c'), []])) => array:size()"), ["3"])
        XCTAssertEqual(try run40("deep-equal(array:of-members(array:members([1, (), [2]])), [1, (), [2]])"), ["true"])
        XCTAssertEqual(try run40("array:of-members(()) => array:size()"), ["0"])
        for refused in ["array:of-members({'value': 1})", "array:of-members(1)", "jkey(1)", "jvalue({'a': 1})"] {
            XCTAssertEqual(code { try XPathExpression.compile(refused, language: .xpath40).evaluate(XPathEnvironment()) },
                           "XPTY0004", refused)
        }
    }
}
