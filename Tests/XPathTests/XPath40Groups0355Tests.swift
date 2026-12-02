import XCTest
import XDM
import XPath
import XQuery

/// cl plan-0355: the repairs cl plan-0347 named (its R2 and R3), each cell
/// the CL engine's outcome under 4.0 (cl plan-0355/s1-engine-eval.tsv,
/// EVALUATE-XPATH :4.0), through the product route.
final class XPath40Groups0355Tests: XCTestCase {

    private func run40(_ text: String) throws -> [String] {
        try XPathExpression.compile(text, language: .xpath40).evaluate(XPathEnvironment()).map(\.stringValue)
    }

    private func code(_ text: String) -> String? {
        do { _ = try run40(text); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// (579) A Sequence JNode's children (spec:xdm-40#id-JNodes “JNodes”; the
    /// CL's DOM::%J-CHILDREN): one child per item of a jvalue of two or more
    /// items, jkey its position and jvalue the item — a map or array item the
    /// child's own value, its entries or members one level further down — so
    /// the child, descendant, sibling and item axes and fn:siblings read them.
    func testASequenceJNodesChildren() throws {
        XCTAssertEqual(try run40("count(jtree((1, 2))/*)"), ["2"])
        XCTAssertEqual(try run40("jtree((1, [ 2 ]))/* ! jkey()"), ["1", "2"])
        XCTAssertEqual(try run40("jtree(({ 'a': 1 }, [ 2, 3 ]))//* ! jkey()"), ["1", "a", "2", "1", "2"])
        XCTAssertEqual(try run40("jtree([ (1, 2, 3) ])/1/*[2]/.. ! jkey()"), ["1"])
        XCTAssertEqual(try run40("let $j := jtree((1, 2, 3)) return ($j/*[2]/following-sibling::*, $j/*[2]/preceding-sibling::*) ! jvalue()"),
                       ["3", "1"])
        XCTAssertEqual(try run40("let $j := jtree((1, 2)) return ($j/*[1] is $j/*[1], $j/*[1] << $j/*[2])"), ["true", "true"])
        XCTAssertEqual(try run40("let $j := jtree((1, 2, 3)) return siblings($j/*[2]) ! jvalue()"), ["1", "2", "3"])
        XCTAssertEqual(try run40("let $j := jtree((1, 2)) return every $i in 1 to 2 satisfies $j/item::*[$i] is $j/*[$i]"), ["true"])
        XCTAssertEqual(try run40("jtree([ 1, (2, 3), () ])/* ! count(item::*)"), ["1", "2", "0"])
        XCTAssertEqual(try run40("count(jtree((1, ()))/*), count(jtree(1)/*), count(jtree([ [ 1 ], [ 2 ] ])//*)"), ["0", "0", "4"])
    }

    /// (580) fn:update (spec:fn-40#func-update “fn:update”; the CL's
    /// FN:|update|): JNodes rebuilt as values and XNodes as a copy, each
    /// action, FOUP0003 for a selected node no attribute or child step
    /// reaches — the origin, the item axis's J, a node of another tree —
    /// and FOUP0004 for a replacement that cannot stand where it is put.
    func testUpdate() throws {
        XCTAssertEqual(code("fn:update([ 1 ], fn { .//item::* }, { 'replace': 9 })"), "FOUP0003")
        XCTAssertEqual(code("fn:update([ 1 ], fn { * }, { 'replace': jtree(8)/item::* })"), "FOUP0004")
        XCTAssertEqual(code("fn:update({ 'a': 1 }, fn { .//a }, { 'replace': jtree(8)/item::* })"), "FOUP0004")
        XCTAssertEqual(try run40("deep-equal(fn:update({ 'a': 1, 'b': 2 }, fn { .//b }), { 'a': 1 })"), ["true"])
        XCTAssertEqual(try run40("deep-equal(fn:update({ 'a': [ 1, 2 ] }, fn { .//a/* }, { 'value': fn { . + 1 } }), { 'a': [ 2, 3 ] })"), ["true"])
        XCTAssertEqual(try run40("deep-equal(fn:update([ 1, 2, 3 ], fn { *[2] }, { 'before': [ 'x' ], 'after': [ 'y', 'z' ] }), [ 1, 'x', 2, 'y', 'z', 3 ])"), ["true"])
        XCTAssertEqual(try run40("deep-equal(fn:update({ 'a': (1, 2) }, fn { a/*[1] }), { 'a': 2 })"), ["true"])
        XCTAssertEqual(try run40("map:keys(jvalue(fn:update(jtree({ 'a': 1, 'b': 2 }), fn { a })))"), ["b"])
        XCTAssertEqual(try run40("deep-equal(fn:update([ 1 ], fn { * }, { 'value': true#0 }), [ true() ])"), ["true"])
        XCTAssertEqual(code("fn:update([ 1 ], fn { * }, { 'rename': 'b' })"), "FOUP0004")
        XCTAssertEqual(code("fn:update({ 'a': 1 }, fn { a }, { 'replace': 1, 'value': 2 })"), "FOUP0004")
        XCTAssertEqual(code("fn:update({ 'a': 1 }, fn { . }, { 'replace': { 'b': 2 } })"), "FOUP0003")
        XCTAssertEqual(try run40("fn:update(parse-xml('<a><b/></a>')/a, fn { b }, { 'before': parse-xml('<x/>'), 'after': parse-xml('<y/>') })/* ! name()"),
                       ["x", "b", "y"])
        XCTAssertEqual(try run40("fn:update(parse-xml('<a x=\"1\"/>')/a, fn { @x }, { 'rename': xs:QName('y') })/@* ! (name(), string())"), ["y", "1"])
        XCTAssertEqual(code("fn:update(parse-xml('<a><b/></a>')/a, fn { parse-xml('<b/>')/b })"), "FOUP0003")
        XCTAssertEqual(code("fn:update(parse-xml('<a x=\"1\" y=\"2\"/>')/a, fn { @x }, { 'rename': xs:QName('y') })"), "FOUP0004")
    }

    /// (580) F&O 4.0's declared xnode() is xnode() (spec:xpath-40#id-generalized-node-types
    /// “Generalized Node Types”: `node() is equivalent to the choice type
    /// jnode() | xnode()'): an XNode of any kind and no JNode, so a function
    /// declared with it is an instance of a function test that names it and
    /// not of one that names node() where the parameter is contravariant or
    /// the result covariant.
    func testDeclaredXNode() throws {
        XCTAssertEqual(try run40("fn:idref(values := ?, node := ?) instance of function(xs:string*, xnode()) as xnode()*"), ["true"])
        XCTAssertEqual(try run40("fn:idref#2 instance of function(xs:string*, xnode()) as xnode()*"), ["true"])
        XCTAssertEqual(try run40("fn:idref#2 instance of function(xs:string*, xnode()) as node()*"), ["true"])
        XCTAssertEqual(try run40("fn:idref#2 instance of function(xs:string*, node()) as node()*"), ["false"])
        XCTAssertEqual(try run40("fn:name#1 instance of function(xnode()?) as xs:string"), ["true"])
        XCTAssertEqual(try run40("fn:name#1 instance of function(node()?) as xs:string"), ["false"])
        XCTAssertEqual(code("fn:name(jtree([ 1 ])/1)"), "XPTY0004")
        XCTAssertEqual(try run40("fn:name(parse-xml('<a/>')/a)"), ["a"])
    }
}
