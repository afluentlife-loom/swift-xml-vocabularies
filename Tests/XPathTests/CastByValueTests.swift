import XCTest
import XDM
@testable import XPath

/// plan-0019 S2: casts F&O 3.1 §19.1 decides by the source VALUE, the
/// binary types by their octets, and the lexical spaces and limits the
/// constructor had been lax about. Each of these went through the
/// source's lexical form before, and answered FORG0001 or a wrong value
/// (QT3 prod/CastExpr, CastableExpr, xs/*: 434 cases).
final class CastByValueTests: XCTestCase {

    private func eval(_ source: String) throws -> [Item] {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
    }

    private func string(_ source: String) throws -> String {
        try eval(source).map(\.stringValue).joined(separator: ",")
    }

    private func code(_ source: String) -> String? {
        do { _ = try eval(source); return nil } catch { return (error as? XDMError)?.code.value }
    }

    func testANumberIsABooleanByValue() throws {
        XCTAssertEqual(try string("xs:float('1e5') cast as xs:boolean"), "true")
        XCTAssertEqual(try string("(5 + 5) cast as xs:boolean"), "true")
        XCTAssertEqual(try string("xs:float('NaN') cast as xs:boolean"), "false")
        XCTAssertEqual(try string("xs:double('-0') cast as xs:boolean"), "false")
        XCTAssertEqual(try string("xs:decimal('10.01') castable as xs:boolean"), "true")
        XCTAssertEqual(try string("true() cast as xs:double"), "1")
        XCTAssertEqual(try string("xs:byte(true())"), "1")
        XCTAssertEqual(try string("xs:decimal(false())"), "0")
    }

    func testTheDateTimeFamilyCastsByComponent() throws {
        XCTAssertEqual(try string("xs:dateTime('1999-05-31T13:20:00-05:00') cast as xs:time"), "13:20:00-05:00")
        XCTAssertEqual(try string("xs:dateTime('-1999-05-31T13:20:00+14:00') cast as xs:date"), "-1999-05-31+14:00")
        XCTAssertEqual(try string("xs:dateTime('1999-05-31T13:20:00') cast as xs:gMonthDay"), "--05-31")
        XCTAssertEqual(try string("xs:date('1999-05-31Z') cast as xs:gYear"), "1999Z")
        XCTAssertEqual(try string("xs:date('1999-05-31') cast as xs:dateTime"), "1999-05-31T00:00:00")
    }

    func testADurationCastKeepsOnlyTheTargetsHalf() throws {
        XCTAssertEqual(try string("xs:duration('PT10H') cast as xs:yearMonthDuration"), "P0M")
        XCTAssertEqual(try string("xs:duration('P1Y2M3DT10H30M23S') cast as xs:dayTimeDuration"), "P3DT10H30M23S")
        XCTAssertEqual(try string("xs:yearMonthDuration('P1Y2M') cast as xs:dayTimeDuration"), "PT0S")
        // …and each half's lexical space is its own.
        XCTAssertEqual(code("xs:yearMonthDuration('P731D')"), "FORG0001")
        XCTAssertEqual(code("xs:dayTimeDuration('P1Y12M1D')"), "FORG0001")
    }

    func testTheBinaryTypesCastThroughTheirOctets() throws {
        XCTAssertEqual(try string("xs:hexBinary(xs:base64Binary('AA=='))"), "00")
        XCTAssertEqual(try string("xs:base64Binary(xs:hexBinary('0f3c'))"), "Dzw=")
        XCTAssertEqual(try string("xs:hexBinary('0fb7')"), "0FB7")
        XCTAssertEqual(try string("xs:base64Binary('aaa a')"), "aaaa")
        for bad in ["xs:hexBinary('FFF')", "xs:hexBinary('0xFF')", "xs:base64Binary('Ay==')",
                    "xs:base64Binary('AP9=')", "xs:base64Binary('qrvM====')", "xs:base64Binary('AQI')"] {
            XCTAssertEqual(code(bad), "FORG0001", bad)
        }
    }

    func testTheBinaryTypesCompareByOctetsAndOnlyWithThemselves() throws {
        XCTAssertEqual(try string("xs:hexBinary('FF') eq xs:hexBinary('ff')"), "true")
        XCTAssertEqual(try string("xs:hexBinary('FF') gt xs:hexBinary('aa')"), "true")
        XCTAssertEqual(try string("xs:base64Binary('/w==') gt xs:base64Binary('qg==')"), "true")
        XCTAssertEqual(code("xs:hexBinary('00') lt xs:base64Binary('AAI=')"), "XPTY0004")
        XCTAssertEqual(code("'' lt xs:hexBinary('0002')"), "XPTY0004")
    }

    func testTheFloatingAndYearLexicalSpacesAreXSDs() throws {
        for bad in ["xs:double('inf')", "xs:float('nan')", "xs:double('-InF')", "xs:double('0x1p3')",
                    "xs:gYear('02004')", "xs:date('00004-08-01')"] {
            XCTAssertEqual(code(bad), "FORG0001", bad)
        }
        XCTAssertEqual(try string("xs:double('+INF')"), "INF")
        XCTAssertEqual(try string("xs:double(' 1e2 ')"), "100")
    }

    func testPastTheDeclaredLimitsIsFODTNotFORG() throws {
        XCTAssertEqual(code("'99999999999999999999999999999' cast as xs:gYear"), "FODT0001")
        XCTAssertEqual(code("'25252734927766555-07-29' cast as xs:date"), "FODT0001")
        XCTAssertEqual(code("'P768614336404564651Y' cast as xs:duration"), "FODT0002")
        // The arithmetic that reaches the limit raises rather than trapping.
        XCTAssertEqual(code("xs:yearMonthDuration('P768614336404564650Y0M') + xs:yearMonthDuration('P768614336404564650Y1M')"),
                       "FODT0002")
        XCTAssertEqual(code("xs:float('NaN') cast as xs:decimal"), "FOCA0002")
        XCTAssertEqual(code("1e308 cast as xs:decimal"), "FOCA0001")
        XCTAssertEqual(try string("1e7 cast as xs:decimal"), "10000000")
    }

    func testWhitespaceIsXMLWhitespaceByScalar() throws {
        // "\r\n" is one Swift Character; the collapse must still see two.
        XCTAssertEqual(try string("'&#13;&#10;&#9; foobar &#10;&#13;&#9;' cast as xs:NMTOKEN"
                                  .replacingOccurrences(of: "&#13;", with: "\r")
                                  .replacingOccurrences(of: "&#10;", with: "\n")
                                  .replacingOccurrences(of: "&#9;", with: "\t")), "foobar")
        XCTAssertEqual(try string("concat('b', xs:anyURI(' '), 'b')"), "bb")
    }

    func testAbstractTargetsAndOperandErrors() throws {
        XCTAssertEqual(code("'x' cast as xs:NOTATION"), "XPST0080")
        XCTAssertEqual(code("() castable as xs:anyAtomicType?"), "XPST0080")
        // castable answers about the cast, not about its operand.
        XCTAssertEqual(code("concat('2007-01-3', 1 div 0) castable as xs:date"), "FOAR0001")
        XCTAssertEqual(code("xs:untypedAtomic('an arbitrary string') cast as xs:QName"), "FORG0001")
    }

    func testDateTimeStampIsADateTimeWithARequiredTimezone() throws {
        XCTAssertEqual(try string("xs:dateTimeStamp(xs:date('2011-07-28+01:00'))"), "2011-07-28T00:00:00+01:00")
        XCTAssertEqual(code("xs:dateTimeStamp('2011-07-28T12:34:56')"), "FORG0001")
        XCTAssertEqual(try string("xs:dateTimeStamp('2011-07-28T12:34:56Z') instance of xs:dateTime"), "true")
        XCTAssertEqual(try string("hours-from-dateTime(xs:dateTimeStamp('2011-07-28T12:34:56-08:00'))"), "12")
    }

    func testAFloatComparesWithADecimalAsAFloat() throws {
        XCTAssertEqual(try string("xs:float(3.1) eq 3.1"), "true")
        XCTAssertEqual(try string("xs:float(3.1) eq xs:double(3.1)"), "false")
    }

    func testMapKeysAreTheSameKeyOnlyWhenMathematicallyEqual() throws {
        // op:same-key is exact, not eq's promotion (QT3 map-put-023)…
        XCTAssertEqual(try string("map{xs:float('1.0'):0, xs:double('1.00000000001'):1} "
                                  + "=> map:put(xs:decimal('1.0000000000100000000001'), 2) => map:size()"), "3")
        // …so a float cast to a decimal is its exact value, the same key.
        XCTAssertEqual(try string("map{1 div xs:float(3): 'f'}?((1 div xs:float(3)) cast as xs:decimal)"), "f")
        XCTAssertEqual(try string("xs:float('0.1') cast as xs:decimal"), "0.100000001490116119384765625")
        // eq itself still promotes.
        XCTAssertEqual(try string("deep-equal(xs:decimal(1.01), xs:float(1.01))"), "true")
        XCTAssertEqual(try string("distinct-values((0.1, xs:float(0.1)))"), "0.1")
    }
}
