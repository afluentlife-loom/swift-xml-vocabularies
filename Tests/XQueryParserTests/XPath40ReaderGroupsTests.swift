import XCTest
@testable import XQueryParser

/// cl plan-0334 (David's decision 531): the XPath 4.0 mode grows toward the
/// CL reader's (XQ::PARSE-XPATH-40) one production group at a time, each
/// group the rows of qt4-xpath-oracle.json cl plan-0333 booked for it. The
/// expected wires are the CL reader's, written by the exporter's
/// XPATH-MODE-IR-JSON at cl df6607a2 in XPath's static context (cl
/// plan-0334/instruments/cells.lisp); under 3.1 each text stays as it was.
final class XPath40ReaderGroupsTests: XCTestCase {
    /// TEXT read under MODE and written as the exporter writes it, held to
    /// the CL wire WIRE.
    func assertWire(_ text: String, _ wire: String, mode: Mode = .xpath40,
                    file: StaticString = #filePath, line: UInt = #line) throws {
        let expected = try JSON.parse(wire)
        let ours = XQueryReader.onParserStack { Parity.xpathJSON(text, xml11: false, Parity.xpath40Statics(nil), mode: mode) }
        switch Parity.compare(ours, expected) {
        case .same: break
        case let other: XCTFail("\(text): \(other.label) \(other.detail)", file: file, line: line)
        }
    }

    static let refused = #"{"h":"static-error","a":["XPST0003"]}"#

    /// (I) THE ITEM AXIS: +AXIS-IR+'s ("item" . :item), offered by the
    /// draft's Axis under 4.0 only (cl plan-0197). Its name test is written
    /// as the exporter writes a step whose head is no 3.1 axis: the name a
    /// literal.
    func testTheItemAxis() throws {
        try assertWire("$j/item::*", #"{"h":"path","a":[{"h":"variable","a":["j"]},{"h":"item","a":[{"h":"wildcard","a":[]}]}]}"#)
        try assertWire("item::a", #"{"h":"item","a":[{"h":"literal","a":["a"]}]}"#)
        try assertWire("item::a[1]", #"{"h":"item","a":[{"h":"literal","a":["a"]},{"h":"integer","a":[1]}]}"#)
        try assertWire("item::(a|b)", #"{"h":"union","a":[{"h":"item","a":[{"h":"literal","a":["a"]}]},{"h":"item","a":[{"h":"literal","a":["b"]}]}]}"#)
        try assertWire("$x/item::{1}", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"item","a":[{"h":"dynamic-node-test","a":[{"h":"integer","a":[1]}]}]}]}"#)
        try assertWire("$x/item::jnode(*, xs:integer)", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"item","a":[{"h":"jnode-type","a":[{"h":"*","a":[]},{"h":"seq-type","a":[{"h":"atomic-type","a":[{"h":"literal","a":["xs"]},{"h":"literal","a":["integer"]}],"uri":"http://www.w3.org/2001/XMLSchema"}]}]}]}]}"#)
        try assertWire("$x/item::*/following-sibling-or-self::*", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"item","a":[{"h":"wildcard","a":[]}]},{"h":"union","a":[{"h":"self","a":[{"h":"wildcard","a":[]}]},{"h":"following-sibling","a":[{"h":"wildcard","a":[]}]}]}]}"#)
        try assertWire("a[item::a]", #"{"h":"child","a":[{"h":"name","a":["a"],"uri":""},{"h":"item","a":[{"h":"literal","a":["a"]}]}]}"#)
        try assertWire("@item::a", Self.refused)
        try assertWire("child::item::a", Self.refused)
        // not an axis under 3.1
        try assertWire("item::a", Self.refused, mode: .xpath)
        try assertWire("$j/item::*", Self.refused, mode: .xpath)
    }

    /// (B) THE BUT-WITH EXPRESSION: the ButWithExpr action, left to right
    /// through PARSER:BUT-WITH-EXPRESSION (cl plan-0209 S2), the operand
    /// alone when there is no `but with'. The grammar's two literals take
    /// no whitespace between them, so `butwith' is the operator too, as the
    /// CL reader reads it.
    func testTheButWithExpression() throws {
        try assertWire("$r but with $c", #"{"h":"but-with","a":[{"h":"variable","a":["r"]},{"h":"variable","a":["c"]}]}"#)
        try assertWire("$r but with $c but with $d", #"{"h":"but-with","a":[{"h":"but-with","a":[{"h":"variable","a":["r"]},{"h":"variable","a":["c"]}]},{"h":"variable","a":["d"]}]}"#)
        try assertWire("$a intersect $b but with $c", #"{"h":"intersect","a":[{"h":"variable","a":["a"]},{"h":"but-with","a":[{"h":"variable","a":["b"]},{"h":"variable","a":["c"]}]}]}"#)
        try assertWire("$a but with $b = $c", #"{"h":"=","a":[{"h":"but-with","a":[{"h":"variable","a":["a"]},{"h":"variable","a":["b"]}]},{"h":"variable","a":["c"]}]}"#)
        try assertWire("$a but with $b otherwise $c", #"{"h":"let","a":[[{"h":"binding","a":["Q{urn:cl-xml-vocabularies:implicit}value",{"h":"but-with","a":[{"h":"variable","a":["a"]},{"h":"variable","a":["b"]}]}]}],{"h":"if","a":[{"h":"call","ns":"","uri":"http://www.w3.org/2005/xpath-functions","name":"exists","a":[{"h":"variable","a":["Q{urn:cl-xml-vocabularies:implicit}value"]}]},{"h":"variable","a":["Q{urn:cl-xml-vocabularies:implicit}value"]},{"h":"variable","a":["c"]}]}]}"#)
        try assertWire("$a butwith $b", #"{"h":"but-with","a":[{"h":"variable","a":["a"]},{"h":"variable","a":["b"]}]}"#)
        try assertWire("$a but with", Self.refused)
        try assertWire("but", #"{"h":"child","a":[{"h":"name","a":["but"],"uri":""}]}"#)
        try assertWire("but(1)", #"{"h":"call","ns":"fn","uri":"http://www.w3.org/2005/xpath-functions","name":"but","a":[{"h":"integer","a":[1]}]}"#)
        // no operator under 3.1
        try assertWire("$r but with $c", Self.refused, mode: .xpath)
    }

    /// (X) xnode() AS A STEP'S NODE TEST: MATCH-SIMPLE-NODE-TEST offers the
    /// draft's AnyXNodeType beside its JNodeType, and NODE-TEST reads it (cl
    /// plan-0209 S2) — `xnode' is a reserved function name, so not a call.
    func testXNodeIsAStepsNodeTest() throws {
        try assertWire("$x/xnode()", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"child","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}]}"#)
        try assertWire("$array/child::xnode()", #"{"h":"path","a":[{"h":"variable","a":["array"]},{"h":"child","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}]}"#)
        try assertWire("$x/@xnode()", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"attribute","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}]}"#)
        try assertWire("$x/child::(a|xnode())", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"union","a":[{"h":"child","a":[{"h":"name","a":["a"],"uri":""}]},{"h":"child","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}]}]}"#)
        try assertWire("$x/item::xnode()", #"{"h":"path","a":[{"h":"variable","a":["x"]},{"h":"item","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}]}"#)
        try assertWire("item::xnode()", #"{"h":"item","a":[{"h":"kind-test","a":[{"h":"xnode","a":[]}]}]}"#)
        try assertWire("$x/xnode(a)", Self.refused)
    }

    /// (S) A SUBNORMAL'S SPELLING, the writer's (both modes): SBCL's
    /// FLONUM-TO-DIGITS over INTEGER-DECODE-FLOAT's significand shifted to
    /// 53 bits (sbclSubnormalDigits), the twelve subnormal cells' CL
    /// spellings; a normal double keeps the shortest digits. A subnormal is
    /// read from its text: as a literal an x86_64 build (the iOS
    /// simulator's second slice) warns that it underflows.
    func testASubnormalIsSpelledAsSBCLSpellsIt() throws {
        let cl: [(Double, String)] = [
            (.leastNonzeroMagnitude, "4.9406564584124654e-324"),
            (.leastNonzeroMagnitude * 2, "9.881312916824931e-324"),
            (.leastNonzeroMagnitude * 3, "1.4821969375237396e-323"),
            (Double("1e-320")!, "9.99988867182683e-321"),
            (Double("1e-310")!, "9.99999999999997e-311"),
            (Double("1.23456789e-315")!, "1.2345678910036845e-315"),
            (Double("2.225073858507201e-308")!, "2.225073858507201e-308"),  // the greatest subnormal
            (-.leastNonzeroMagnitude, "-4.9406564584124654e-324"),
            (.leastNormalMagnitude, "2.2250738585072014e-308"),
            (1e-300, "1.0e-300"),
        ]
        for (x, text) in cl { XCTAssertEqual(clDouble(x), text, "\(x)") }
        try assertWire("format-number(4.9E-324, \"0.0e0\")", #"{"h":"call","ns":"fn","uri":"http://www.w3.org/2005/xpath-functions","name":"format-number","a":[{"h":"number","a":[4.9406564584124654e-324]},{"h":"literal","a":["0.0e0"]}]}"#)
        try assertWire("1e-310", #"{"h":"number","a":[9.99999999999997e-311]}"#)
        try assertWire("1e-310", #"{"h":"number","a":[9.99999999999997e-311]}"#, mode: .xpath)
    }
}
