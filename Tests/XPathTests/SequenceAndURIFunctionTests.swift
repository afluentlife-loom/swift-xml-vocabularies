import XCTest
@testable import XPath
@testable import XDM

/// The functions plan-0014 S4 found declared and not implemented, held
/// to F&O 3.1's own examples.
final class SequenceAndURIFunctionTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    func testInsertBeforeUnorderedAndTrace() throws {
        XCTAssertEqual(try string("insert-before(('a', 'b', 'c'), 0, 'z')"), "z a b c")
        XCTAssertEqual(try string("insert-before(('a', 'b', 'c'), 2, 'z')"), "a z b c")
        XCTAssertEqual(try string("insert-before(('a', 'b', 'c'), 4, ('z', 'y'))"), "a b c z y")
        XCTAssertEqual(try string("unordered(1 to 3)"), "1 2 3")
        XCTAssertEqual(try string("trace((1, 2), 'label')"), "1 2")
    }

    func testContainsToken() throws {
        XCTAssertEqual(try string("contains-token('red green blue ', 'red')"), "true")
        XCTAssertEqual(try string("contains-token(('red', 'green', 'blue'), ' red ')"), "true")
        XCTAssertEqual(try string("contains-token('red, green, blue', 'red')"), "false")
        XCTAssertEqual(try string("contains-token('red green blue', 'RED', "
            + "'http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive')"), "true")
        XCTAssertEqual(try string("contains-token('a b', ' ')"), "false")
    }

    func testTheURIEscapers() throws {
        let weather = "http://www.example.com/00/Weather/CA/Los%20Angeles#ocean"
        XCTAssertEqual(try string("encode-for-uri('\(weather)')"),
                       "http%3A%2F%2Fwww.example.com%2F00%2FWeather%2FCA%2FLos%2520Angeles%23ocean")
        XCTAssertEqual(try string("iri-to-uri('\(weather)')"), weather)
        XCTAssertEqual(try string("iri-to-uri('http://www.example.com/~bébé')"),
                       "http://www.example.com/~b%C3%A9b%C3%A9")
        XCTAssertEqual(try string("escape-html-uri('http://www.example.com/00/Weather/CA/Los Angeles#ocean')"),
                       "http://www.example.com/00/Weather/CA/Los Angeles#ocean")
        XCTAssertEqual(try string("escape-html-uri(\"javascript:window.open('http://www.example.com/~bébé');\")"),
                       "javascript:window.open('http://www.example.com/~b%C3%A9b%C3%A9');")
    }

    func testSecondsFromDuration() throws {
        XCTAssertEqual(try string("seconds-from-duration(xs:dayTimeDuration('P3DT10H12.5S'))"), "12.5")
        XCTAssertEqual(try string("seconds-from-duration(xs:dayTimeDuration('-PT256S'))"), "-16")
        XCTAssertEqual(try string("seconds-from-duration(())"), "")
    }
}

/// fn:deep-equal's relation on atomic values (F&O 3.1 §14.2.3).
final class DeepEqualAtomicTests: XCTestCase {
    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    func testDatesAndNaNAreEqualToThemselves() throws {
        XCTAssertEqual(try string("deep-equal(xs:date('1993-03-31'), xs:date('1993-03-31'))"), "true")
        // the same instant, written in two timezones
        XCTAssertEqual(try string("deep-equal(xs:dateTime('2001-01-01T12:00:00Z'), "
                                  + "xs:dateTime('2001-01-01T07:00:00-05:00'))"), "true")
        XCTAssertEqual(try string("deep-equal(xs:time('12:30:00'), xs:time('12:31:00'))"), "false")
        XCTAssertEqual(try string("deep-equal(xs:gYear('2001'), xs:gYear('2001'))"), "true")
        XCTAssertEqual(try string("deep-equal(xs:date('2001-01-01'), xs:dateTime('2001-01-01T00:00:00'))"), "false")
        // NaN is equal to NaN here, though `NaN eq NaN` is false
        XCTAssertEqual(try string("deep-equal(('a', xs:double('NaN')), ('a', xs:float('NaN')))"), "true")
        XCTAssertEqual(try string("xs:double('NaN') eq xs:double('NaN')"), "false")
        XCTAssertEqual(try string("index-of((xs:date('2001-01-01'), xs:date('2002-01-01')), xs:date('2002-01-01'))"), "2")
    }
}

/// op:gYear-equal and its siblings (F&O 3.1 §9.4.10-14).
final class GregorianEqualityTests: XCTestCase {
    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    func testUnequalValuesAreUnequalNotIncomparable() throws {
        XCTAssertEqual(try string("xs:gDay('---14Z') eq xs:gDay('---01Z')"), "false")
        XCTAssertEqual(try string("xs:gDay('---14Z') ne xs:gDay('---01Z')"), "true")
        XCTAssertEqual(try string("xs:gYear('2001') eq xs:gYear('2001')"), "true")
        XCTAssertEqual(try string("xs:gMonthDay('--12-25') = (xs:gMonthDay('--12-24'), xs:gMonthDay('--12-25'))"), "true")
        // instants, not fields: the same starting instant in two zones
        XCTAssertEqual(try string("xs:gYear('2001Z') eq xs:gYear('2001+00:00')"), "true")
        XCTAssertEqual(try string("xs:gDay('---01Z') eq xs:gDay('---01-01:00')"), "false")
        // no ordering
        XCTAssertThrowsError(try string("xs:gYear('2001') lt xs:gYear('2002')")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }
}
