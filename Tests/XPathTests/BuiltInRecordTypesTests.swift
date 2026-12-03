import XCTest
import XDM
@testable import XPath

/// plan-0130 (plan-0122 Q3, as David decided): F&O 4.0's 16 built-in labeled
/// record types (BuiltInRecords) are type names in an XPath 4.0
/// SequenceType, each matched by its label (spec:xpath-40#id-labeled-record-types “Labeled Record Types”), and
/// XPST0051 under 3.1 — inside a function test too. Each cell's expected
/// answer is CL's, measured cold at ebf5954a (plan-0130/s0-cells.tsv, the 143
/// known-bad).
final class BuiltInRecordTypesTests: XCTestCase {
    static func check(_ cells: [(String, String)], _ language: XPathLanguage,
                      file: StaticString = #filePath, line: UInt = #line) {
        XPath40GapsTests.check(cells, language, file: file, line: line)
    }

    /// Under 4.0: each name resolves; the producers label what they return;
    /// coercion labels what it converts, or refuses it.
    func testTheRecordNamesResolveUnder40() {
        Self.check([
            ("() instance of fn:array-sort-key-record?", "OK true"),
            ("1 instance of fn:array-sort-key-record", "OK false"),
            ("map{} instance of fn:array-sort-key-record", "OK false"),
            ("count(() treat as fn:array-sort-key-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}array-sort-key-record?", "OK true"),
            ("1 treat as fn:array-sort-key-record", "XPDY0050"),
            ("() instance of fn:attribute-conversion-plan-record?", "OK true"),
            ("1 instance of fn:attribute-conversion-plan-record", "OK false"),
            ("map{} instance of fn:attribute-conversion-plan-record", "OK false"),
            ("count(() treat as fn:attribute-conversion-plan-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}attribute-conversion-plan-record?", "OK true"),
            ("1 treat as fn:attribute-conversion-plan-record", "XPDY0050"),
            ("() instance of fn:captured-group-record?", "OK true"),
            ("1 instance of fn:captured-group-record", "OK false"),
            ("map{} instance of fn:captured-group-record", "OK false"),
            ("count(() treat as fn:captured-group-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}captured-group-record?", "OK true"),
            ("1 treat as fn:captured-group-record", "XPDY0050"),
            ("() instance of fn:compiled-regex-record?", "OK true"),
            ("1 instance of fn:compiled-regex-record", "OK false"),
            ("map{} instance of fn:compiled-regex-record", "OK false"),
            ("count(() treat as fn:compiled-regex-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}compiled-regex-record?", "OK true"),
            ("1 treat as fn:compiled-regex-record", "XPDY0050"),
            ("() instance of fn:dateTime-record?", "OK true"),
            ("1 instance of fn:dateTime-record", "OK false"),
            ("map{} instance of fn:dateTime-record", "OK false"),
            ("count(() treat as fn:dateTime-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}dateTime-record?", "OK true"),
            ("1 treat as fn:dateTime-record", "XPDY0050"),
            ("() instance of fn:division-record?", "OK true"),
            ("1 instance of fn:division-record", "OK false"),
            ("map{} instance of fn:division-record", "OK false"),
            ("count(() treat as fn:division-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}division-record?", "OK true"),
            ("1 treat as fn:division-record", "XPDY0050"),
            ("() instance of fn:element-conversion-plan-record?", "OK true"),
            ("1 instance of fn:element-conversion-plan-record", "OK false"),
            ("map{} instance of fn:element-conversion-plan-record", "OK false"),
            ("count(() treat as fn:element-conversion-plan-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}element-conversion-plan-record?", "OK true"),
            ("1 treat as fn:element-conversion-plan-record", "XPDY0050"),
            ("() instance of fn:load-xquery-module-record?", "OK true"),
            ("1 instance of fn:load-xquery-module-record", "OK false"),
            ("map{} instance of fn:load-xquery-module-record", "OK false"),
            ("count(() treat as fn:load-xquery-module-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}load-xquery-module-record?", "OK true"),
            ("1 treat as fn:load-xquery-module-record", "XPDY0050"),
            ("() instance of fn:location-record?", "OK true"),
            ("1 instance of fn:location-record", "OK false"),
            ("map{} instance of fn:location-record", "OK false"),
            ("count(() treat as fn:location-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}location-record?", "OK true"),
            ("1 treat as fn:location-record", "XPDY0050"),
            ("() instance of fn:matching-segment-record?", "OK true"),
            ("1 instance of fn:matching-segment-record", "OK false"),
            ("map{} instance of fn:matching-segment-record", "OK false"),
            ("count(() treat as fn:matching-segment-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}matching-segment-record?", "OK true"),
            ("1 treat as fn:matching-segment-record", "XPDY0050"),
            ("() instance of fn:parsed-csv-structure-record?", "OK true"),
            ("1 instance of fn:parsed-csv-structure-record", "OK false"),
            ("map{} instance of fn:parsed-csv-structure-record", "OK false"),
            ("count(() treat as fn:parsed-csv-structure-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}parsed-csv-structure-record?", "OK true"),
            ("1 treat as fn:parsed-csv-structure-record", "XPDY0050"),
            ("() instance of fn:random-number-generator-record?", "OK true"),
            ("1 instance of fn:random-number-generator-record", "OK false"),
            ("map{} instance of fn:random-number-generator-record", "OK false"),
            ("count(() treat as fn:random-number-generator-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}random-number-generator-record?", "OK true"),
            ("1 treat as fn:random-number-generator-record", "XPDY0050"),
            ("() instance of fn:schema-type-record?", "OK true"),
            ("1 instance of fn:schema-type-record", "OK false"),
            ("map{} instance of fn:schema-type-record", "OK false"),
            ("count(() treat as fn:schema-type-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}schema-type-record?", "OK true"),
            ("1 treat as fn:schema-type-record", "XPDY0050"),
            ("() instance of fn:sort-key-record?", "OK true"),
            ("1 instance of fn:sort-key-record", "OK false"),
            ("map{} instance of fn:sort-key-record", "OK false"),
            ("count(() treat as fn:sort-key-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}sort-key-record?", "OK true"),
            ("1 treat as fn:sort-key-record", "XPDY0050"),
            ("() instance of fn:uri-structure-record?", "OK true"),
            ("1 instance of fn:uri-structure-record", "OK false"),
            ("map{} instance of fn:uri-structure-record", "OK false"),
            ("count(() treat as fn:uri-structure-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}uri-structure-record?", "OK true"),
            ("1 treat as fn:uri-structure-record", "XPDY0050"),
            ("() instance of fn:validation-result-record?", "OK true"),
            ("1 instance of fn:validation-result-record", "OK false"),
            ("map{} instance of fn:validation-result-record", "OK false"),
            ("count(() treat as fn:validation-result-record*)", "OK 0"),
            ("() instance of Q{http://www.w3.org/2005/xpath-functions}validation-result-record?", "OK true"),
            ("1 treat as fn:validation-result-record", "XPDY0050"),
            ("fn:random-number-generator(0.5) instance of fn:random-number-generator-record", "OK true"),
            ("fn:random-number-generator(0.5)?next() instance of fn:random-number-generator-record", "OK true"),
            ("{'number':0.5, 'next': fn() as fn:random-number-generator-record { fn:random-number-generator() }, 'permute': fn($in){reverse($in)}, 'take': fn($n as xs:nonNegativeInteger) as xs:double* { () }} instance of fn:random-number-generator-record", "OK false"),
            ("fn:random-number-generator(0.5) instance of record(*)", "OK true"),
            ("parse-csv('a,b,c') instance of fn:parsed-csv-structure-record", "OK true"),
            ("parse-uri('http://example.com/') instance of fn:uri-structure-record", "OK true"),
            ("regex('a') instance of fn:compiled-regex-record", "OK true"),
            ("matching-segments('abc', 'b') instance of fn:matching-segment-record*", "OK true"),
            ("parts-of-dateTime(xs:date('2020-01-02')) instance of fn:dateTime-record", "OK true"),
            ("divide-decimals(7, 2) instance of fn:division-record", "OK true"),
            ("let $r as fn:dateTime-record := {'year': 2020} return $r instance of fn:dateTime-record", "OK true"),
            ("let $r as fn:dateTime-record := {'year': 2020, 'extra': 1} return map:size($r)", "XPTY0004"),
            ("let $r as fn:division-record := {'quotient': 'x', 'remainder': 2} return 1", "XPTY0004"),
            ("{'quotient': 1.0, 'remainder': 2.0} instance of fn:division-record", "OK false"),
            ("let $r as fn:uri-structure-record := {'uri':'http://www.w3.org/'} return $r instance of fn:uri-structure-record", "OK true"),
            ("(function($r as fn:division-record) { $r?quotient })({'quotient': 3, 'remainder': 0})", "OK 3"),
            ("(function() { () }) instance of function() as xs:nosuch?", "XPST0051"),
            ("(function($x) { () }) instance of function(xs:nosuch) as item()*", "XPST0051"),
            ("fn:random-number-generator(1) instance of record(number, next, permute, take)", "OK true"),
            ("map:put(fn:random-number-generator(1), 'number', 2) instance of fn:random-number-generator-record", "OK false"),
            ("fn:random-number-generator(1) instance of fn:division-record", "OK false"),
            ("fn:random-number-generator(1)?nosuch", "XPTY0004"),
            ("let $r as fn:division-record := {'quotient': 1, 'remainder': 2} return $r instance of record(*)", "OK true"),
            ("let $r as fn:division-record := {'quotient': 1} return 1", "XPTY0004"),
            ("let $r as fn:dateTime-record := {} return map:size($r)", "OK 7"),
            ("let $r as fn:division-record := 1 return 1", "XPTY0004"),
            ("(function() as fn:division-record { {'quotient': 1, 'remainder': 2} })() instance of fn:division-record", "OK true"),
            ("(matching-segments('abc', '(b)')[?groups?1])?groups?1 instance of fn:captured-group-record", "FORG0006"),
        ], .xpath40)
    }

    /// Under 3.1, and for a name no record or type has: XPST0051, inside a
    /// function test as well.
    func testAnUnknownNameInAFunctionTestIsXPST0051() {
        Self.check([
            ("(function() { () }) instance of function() as fn:array-sort-key-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:attribute-conversion-plan-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:captured-group-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:compiled-regex-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:dateTime-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:division-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:element-conversion-plan-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:load-xquery-module-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:location-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:matching-segment-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:parsed-csv-structure-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:random-number-generator-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:schema-type-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:sort-key-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:uri-structure-record?", "XPST0051"),
            ("(function() { () }) instance of function() as fn:validation-result-record?", "XPST0051"),
            ("(function() { () }) instance of function() as xs:nosuch?", "XPST0051"),
            ("(function($x) { () }) instance of function(xs:nosuch) as item()*", "XPST0051"),
            ("fn:random-number-generator#1 instance of function(xs:anyAtomicType?) as fn:random-number-generator-record", "XPST0051"),
        ], .xpath31)
        Self.check([
            ("(function() { () }) instance of function() as xs:nosuch?", "XPST0051"),
            ("(function($x) { () }) instance of function(xs:nosuch) as item()*", "XPST0051"),
            ("() instance of fn:no-such-record?", "XPST0051"),
            ("() instance of random-number-generator-record?", "XPST0051"),
        ], .xpath40)
        Self.check([
            ("() instance of fn:random-number-generator-record?", "XPST0051"),
            ("fn:random-number-generator(1) instance of map(*)", "OK true"),
        ], .xpath31)
    }

    /// The table: 16 records, each field read (a record named in one as its
    /// labeled type), and what the port's reader does not read widened to
    /// function(*).
    func testTheSixteenRecordsAndTheirFields() {
        XCTAssertEqual(BuiltInRecords.names.count, 16)
        XCTAssertEqual(BuiltInRecords.fields.reduce(0) { $0 + $1.fields.count }, 73)
        let next = BuiltInRecords.recordFields("random-number-generator-record").first { $0.name == "next" }
        XCTAssertEqual(next?.type, SequenceType(.function(.typed(parameters: [],
            result: SequenceType(.labeledRecord("random-number-generator-record"))))))
        let groups = BuiltInRecords.recordFields("matching-segment-record").first { $0.name == "groups" }
        XCTAssertEqual(groups?.type, SequenceType(.map(key: "anyAtomicType", value: SequenceType(.labeledRecord("captured-group-record")))))
        let order = BuiltInRecords.recordFields("sort-key-record").first { $0.name == "order" }
        XCTAssertEqual(order?.type, SequenceType(.enumeration(["ascending", "descending"]), .optional))
        var widened: [String] = []
        for record in BuiltInRecords.fields {
            for f in BuiltInRecords.recordFields(record.name) where f.type.itemType == .function(.wildcard) {
                widened.append("\(record.name).\(f.name)")
            }
        }
        XCTAssertEqual(widened.sorted(), ["compiled-regex-record.replace", "parsed-csv-structure-record.get"])
    }
}
