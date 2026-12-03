import XCTest
import XDM
@testable import XPath
import XSLT

/// plan-0019 S3: fn:serialize (F&O 3.1 §14.7.3), declared and not
/// implemented until then (101 QT3 cases). The parameters and the json
/// and adaptive methods are XPath's; markup is the XSLT serializer's,
/// installed as `XPathEnvironment.serializer`.
final class SerializeTests: XCTestCase {

    private func string(_ source: String, writer: Bool = true) throws -> String {
        var env = XPathEnvironment()
        if writer { env.serializer = Serializer.xpathSerializer }
        return try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined()
    }

    private func code(_ source: String) -> String? {
        do { _ = try string(source); return nil } catch { return (error as? XDMError)?.code.value }
    }

    func testTheXMLMethodNormalizesTheSequence() throws {
        XCTAssertEqual(try string("serialize((1, true()))"), "1 true")
        XCTAssertEqual(try string("serialize(1 to 3, map{'item-separator': '|'})"), "1|2|3")
        XCTAssertEqual(try string("serialize(parse-xml('<a x=\"1\">t&amp;</a>'))"), "<a x=\"1\">t&amp;</a>")
        XCTAssertEqual(try string("serialize(parse-xml('<a/>'), map{'omit-xml-declaration': false()})"),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?><a/>")
        XCTAssertEqual(try string("serialize('$', map{'use-character-maps': map{'$': '£'}})"), "£")
        XCTAssertEqual(code("serialize(name#1)"), "SENR0001")
        XCTAssertEqual(code("serialize(parse-xml('<a x=\"1\"/>')/a/@x)"), "SENR0001")
        // With no writer installed, atomic values still serialize; nodes cannot.
        XCTAssertEqual(try string("serialize((1, 2))", writer: false), "1 2")
    }

    func testTheElementFormOfTheParameters() throws {
        let ns = "xmlns:output='http://www.w3.org/2010/xslt-xquery-serialization'"
        func params(_ body: String) -> String {
            "parse-xml(\"<output:serialization-parameters \(ns)>\(body)</output:serialization-parameters>\")/*"
        }
        XCTAssertEqual(try string("serialize(1 to 3, \(params("<output:item-separator value='|'/>")))"), "1|2|3")
        XCTAssertEqual(code("serialize(1, \(params("<output:indent value='maybe'/>")))"), "SEPM0017")
        XCTAssertEqual(code("serialize(1, \(params("<output:outdent value='yes'/>")))"), "SEPM0017")
        XCTAssertEqual(code("serialize(1, \(params("<output:indent value='yes'/><output:indent value='no'/>")))"), "SEPM0019")
        XCTAssertEqual(code("serialize(1, \(params("<output:use-character-maps><output:character-map character='$' map-string='a'/><output:character-map character='$' map-string='b'/></output:use-character-maps>")))"), "SEPM0018")
        XCTAssertEqual(code("serialize(1, parse-xml('<serialization-parameters/>')/*)"), "XPTY0004")
    }

    func testTheJSONMethod() throws {
        XCTAssertEqual(try string("serialize([1, 'a/b', true(), ()], map{'method': 'json'})"), "[1,\"a\\/b\",true,null]")
        XCTAssertEqual(try string("serialize(map{'k': [1]}, map{'method': 'json'})"), "{\"k\":[1]}")
        XCTAssertEqual(try string("serialize('\u{1D11E}', map{'method': 'json', 'encoding': 'ISO-8859-1'})"), "\"\\uD834\\uDD1E\"")
        XCTAssertEqual(code("serialize((1, 2), map{'method': 'json'})"), "SERE0023")
        XCTAssertEqual(code("serialize(xs:double('NaN'), map{'method': 'json'})"), "SERE0020")
        XCTAssertEqual(code("serialize(map{xs:QName('foo'): 1, 'foo': 2}, map{'method': 'json'})"), "SERE0022")
        XCTAssertEqual(code("serialize([1], map{'method': 'json', 'indent': 'true'})"), "XPTY0004")
    }

    func testTheAdaptiveMethod() throws {
        XCTAssertEqual(try string("serialize((map{2: false(), 1: true()}, 'a'), map{'method': 'adaptive', 'item-separator': ';'})"),
                       "map{1:true(),2:false()};\"a\"")
    }
}
