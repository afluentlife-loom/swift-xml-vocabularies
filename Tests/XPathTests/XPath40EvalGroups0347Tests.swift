import XCTest
import XDM
import XPath
import XQuery

/// cl plan-0347 (decision 554): the evaluator takes what cl plan-0334's 4.0
/// reader reads and the qt4 band met as `unsupported', one group at a time,
/// each cell the CL engine's outcome under 4.0 (cl plan-0347/s1-engine-eval.tsv,
/// EVALUATE-XPATH :4.0), through the product route.
final class XPath40EvalGroups0347Tests: XCTestCase {

    private func run40(_ text: String) throws -> [String] {
        try XPathExpression.compile(text, language: .xpath40).evaluate(XPathEnvironment()).map(\.stringValue)
    }

    private func code(_ text: String) -> String? {
        do { _ = try run40(text); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// (I) The item axis (spec:xpath-40#axes “Axes”; the CL's DOM:J-ITEM-AXIS):
    /// from a JNode whose jvalue is one item, the one JNode J with jkey 1, that
    /// jvalue and jparent the origin — the same J by every route, after its
    /// origin and before the origin's children in document order, no child of
    /// it, so it has no siblings and `following' / `preceding' walk its
    /// ancestors' siblings alone; nothing from an empty jvalue; XPTY0004 from
    /// an XNode.
    func testTheItemAxis() throws {
        XCTAssertEqual(try run40("jtree(1)/item::* ! (jkey(), jvalue())"), ["1", "1"])
        XCTAssertEqual(try run40("count(jtree(())/item::*)"), ["0"])
        XCTAssertEqual(try run40("count(jtree([ 1, 2 ])/item::*)"), ["1"])
        XCTAssertEqual(try run40("let $j := jtree(1) return $j/item::* is $j/item::*"), ["true"])
        XCTAssertEqual(try run40("let $j := jtree(1) return ($j/item::*/parent::* is $j, $j/item::*/ancestor::* is $j)"),
                       ["true", "true"])
        XCTAssertEqual(try run40("let $j := jtree(1) return count($j/item::* intersect $j/*)"), ["0"])
        XCTAssertEqual(try run40("jtree(1)/item::*/item::*/item::* ! count(ancestor::*)"), ["3"])
        XCTAssertEqual(try run40("let $j := jtree({ 'a': 1, 'b': 2 }) return (count($j/item::*/preceding-sibling::*), count($j/item::*/following-sibling::*), count($j/item::*/preceding::*), count($j/item::*/following::*))"),
                       ["0", "0", "0", "0"])
        XCTAssertEqual(try run40("let $j := jtree([ [ 1 ], [ 2 ] ]) return ($j/2/item::*/preceding::* =!> jvalue()) ! (if (. instance of array(*)) then 'A' else .)"),
                       ["A", "1"])
        XCTAssertEqual(try run40("let $j := jtree([ 5 ]) return ($j/item::* | $j/*) ! jvalue() ! (if (. instance of array(*)) then 'A' else .)"),
                       ["A", "5"])
        XCTAssertEqual(try run40("count(jtree(1)/item::* ! siblings())"), ["1"])
        XCTAssertEqual(try run40("jtree(1)/item::{ 1 } =!> jvalue(), count(jtree(1)/item::{ 2 }), count(jtree(1)/item::a)"),
                       ["1", "0", "0"])
        XCTAssertEqual(try run40("jtree(1)/item::* instance of jnode(1, xs:integer)"), ["true"])
        XCTAssertEqual(code("parse-xml('<a/>')/item::*"), "XPTY0004")
        XCTAssertEqual(code("count(parse-xml('<a/>')/a/item::node())"), "XPTY0004")
    }

    /// (B) `A but with B' (spec:xpath-40#id-with-expression “The but with
    /// Operator”; the CL's EVAL-BUT-WITH): A coerced to record(*), a labeled
    /// record alone, B to map(*); B's entries replace A's; the merge coerced
    /// to A's label, so a key no field names or a value its field refuses is
    /// XPTY0004, and a value its field admits is cast or relabeled.
    func testButWith() throws {
        let d = "parts-of-dateTime(xs:date('2026-09-13'))"
        XCTAssertEqual(try run40("(\(d) but with { 'year': 2027 }) => build-dateTime()"), ["2027-09-13"])
        XCTAssertEqual(try run40("(\(d) but with { 'year': 2027 } but with { 'month': 10 }) => build-dateTime()"), ["2027-10-13"])
        XCTAssertEqual(try run40("(\(d) but with { 'year': 2027 } but with { 'year': 2028 }) => build-dateTime()"), ["2028-09-13"])
        XCTAssertEqual(try run40("(\(d) but with {}) => build-dateTime()"), ["2026-09-13"])
        XCTAssertEqual(try run40("(\(d) but with { 'year': 2027 }) instance of fn:dateTime-record"), ["true"])
        XCTAssertEqual(try run40("(\(d) but with { 'timezone': xs:duration('PT1H') })?timezone instance of xs:dayTimeDuration"), ["true"])
        XCTAssertEqual(try run40("let $k := parse-xml('<a>month</a>') return (\(d) but with { $k: 10 }) => build-dateTime()"), ["2026-10-13"])
        XCTAssertEqual(try run40("(\(d) but with { 'year': 2027.0 })?year"), ["2027"])
        XCTAssertEqual(try run40("42 otherwise (\(d) but with { 'year': 2027 })"), ["42"])
        for refused in ["\(d) but with { 'century': 19 }", "\(d) but with { 22: 19 }", "\(d) but with { 'year': 'x' }",
                        "\(d) but with [ 1982 ]", "\(d) but with ()", "\(d) but with ({ 'year': 1984 }, { 'month': 10 })",
                        "{ 'a': 2, 'b': 3 } but with { 'a': 1 }", "(\(d), \(d)) but with { 'year': 1 }"] {
            XCTAssertEqual(code(refused), "XPTY0004", refused)
        }
    }

    /// (X) `xnode()' (spec:xpath-40#id-generalized-node-types “Generalized
    /// Node Types”): as a step's node test every XNode of any kind on any
    /// axis and no JNode — the CL's (:kind-test :xnode) — and as a type a
    /// subtype of node() that no JNode matches.
    func testXNode() throws {
        XCTAssertEqual(try run40("count([ 1, xs:date('2002-02-02'), #xml:space, contains#2, {} ]/xnode())"), ["0"])
        XCTAssertEqual(try run40("count([ 1, (), jtree([]), parse-xml(\"<doc/>\"), ([], []) ]/child::xnode())"), ["0"])
        XCTAssertEqual(try run40("count(parse-xml('<a><b/>t<!--c--></a>')/a/xnode())"), ["3"])
        XCTAssertEqual(try run40("count(parse-xml('<a x=\"1\"><b/></a>')/a/@xnode())"), ["1"])
        XCTAssertEqual(try run40("count(parse-xml('<a><b/></a>')//xnode())"), ["2"])
        XCTAssertEqual(try run40("count(parse-xml('<a><b/></a>')/a/self::xnode())"), ["1"])
        XCTAssertEqual(try run40("parse-xml('<a/>') instance of xnode()"), ["true"])
        XCTAssertEqual(try run40("jtree({ 'a': 1 }) instance of xnode()"), ["false"])
        XCTAssertEqual(try run40("name#1 instance of function(xnode()?) as xs:string"), ["true"])
    }
}
