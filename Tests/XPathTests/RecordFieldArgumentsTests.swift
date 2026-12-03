import XCTest
import XDM
import XQuery
@testable import XPath

/// plan-0117: cl plan-0112's record field items, ported. A built-in record's
/// function field item converts its own arguments to the field's declared
/// parameter types (Functions40.recordFieldArguments), as a dynamic call
/// converts the arguments of any function item (spec:xpath-40#id-eval-dynamic-function-call “Evaluating Dynamic Function Calls”), by the
/// direct call, a callback and a partial application alike. The cells are
/// cl TEST-RECORD-FIELD-ARGUMENTS' 14 and plan-0117 S1's known-bad ones,
/// each CL's answer measured at a6083d9d (plan-0117/s1-cells-before.tsv).
final class RecordFieldArgumentsTests: XCTestCase {
    static func answer(_ expr: String, _ language: XPathLanguage = .xpath40) -> String {
        do {
            return "OK " + (try XPathExpression.compile(expr, language: language).evaluate(XPathEnvironment())
                .map(\.stringValue).joined(separator: " "))
        } catch let e as XDMError {
            return "\(e.code)"
        } catch {
            return "\(error)"
        }
    }

    /// cl TEST-RECORD-FIELD-ARGUMENTS' 14 queries under 4.0. Since plan-0122
    /// S3 (plan-0117 Q1, as David decided) the 4.0 generator has take, so the
    /// ten take queries answer as in CL, as the four of the regex and CSV
    /// fields have since plan-0117; and since plan-0136 fn:schema-type is
    /// implemented and its record's `matches' converts its $v by the field's
    /// declared xs:anyAtomicType, so the fourteenth is CL's XPTY0004 (it was
    /// XPST0017, the function missing).
    func testTheFourteenQueries() {
        let cells: [(String, String)] = [
            // take, xs:nonNegativeInteger, by every route (CL's answers)
            ("random-number-generator(1)?take('x')", "XPTY0004"),
            ("random-number-generator(1)?take(-1)", "XPTY0004"),
            ("random-number-generator(1)?take(2.5)", "XPTY0004"),
            ("random-number-generator(1)?take(())", "XPTY0004"),
            ("apply(random-number-generator(1)?take, ['x'])", "XPTY0004"),
            ("for-each('x', random-number-generator(1)?take)", "XPTY0004"),
            ("random-number-generator(1)?take(?)('x')", "XPTY0004"),
            ("random-number-generator(1)?next()?take('x')", "XPTY0004"),
            ("count(random-number-generator(1)?take(xs:untypedAtomic('2')))", "OK 2"),
            ("count(random-number-generator(1)?take(2))", "OK 2"),
            // the port's fields, as in CL
            ("regex('a')?replace('cat', 1)", "XPTY0004"),
            ("regex('a')?replace('cat', 'o')", "OK cot"),
            ("parse-csv('a,b')?get(xs:untypedAtomic('1'), 2)", "OK b"),
            ("schema-type(xs:QName('xs:integer'))?matches(())", "XPTY0004"),
        ]
        for (query, expected) in cells {
            XCTAssertEqual(Self.answer(query), expected, query)
        }
    }

    /// plan-0117 S1's 14 known-bad cells: each a hand check refusing what
    /// the coercion rules cast, relabel or atomize to the declared type, by
    /// every route; CL answers each as here.
    func testTheFieldItemsConvertTheirArguments() {
        let cells: [(String, String)] = [
            // $r as xs:integer: an untyped row cast, 1.0 relabelled, a node atomized
            ("parse-csv('a,b')?get(xs:untypedAtomic('1'), 2)", "OK b"),
            ("apply(parse-csv('a,b')?get, [xs:untypedAtomic('1'), 2])", "OK b"),
            ("for-each-pair(xs:untypedAtomic('1'), 2, parse-csv('a,b')?get)", "OK b"),
            ("parse-csv('a,b')?get(?, 2)(xs:untypedAtomic('1'))", "OK b"),
            ("parse-csv('a,b')?get(1.0, 2)", "OK b"),
            ("parse-csv('a,b')?get(parse-xml('<e>1</e>'), 2)", "OK b"),
            // $c as (xs:integer | xs:string): an untyped column is cast to
            // the first alternative (FOCV0004, a column name, before)
            ("parse-csv('a,b')?get(1, xs:untypedAtomic('2'))", "OK b"),
            ("parse-csv('a,b')?get(1, 2.0)", "OK b"),
            // $s as xs:string: a node atomized and cast
            ("regex('a')?matches(parse-xml('<e>cat</e>'))", "OK true"),
            ("for-each(parse-xml('<e>cat</e>'), regex('a')?matches)", "OK true"),
            ("regex('a')?matches(?)(parse-xml('<e>cat</e>'))", "OK true"),
            ("string-join(regex(',')?tokenize(parse-xml('<e>a,b</e>')), '|')", "OK a|b"),
            // $r as (xs:string | fn(…))?: a node coerced to xs:string
            ("regex('a')?replace('cat', parse-xml('<e>o</e>'))", "OK cot"),
        ]
        for (query, expected) in cells {
            XCTAssertEqual(Self.answer(query), expected, query)
        }
        // and what stays refused, as before
        for query in ["parse-csv('a,b')?get('x', 2)", "parse-csv('a,b')?get(1, 1.5)", "parse-csv('a,b')?get(1, 2e0)",
                      "parse-csv('a,b')?get((), 2)", "regex('a')?matches(1)", "regex('a')?matches(())",
                      "regex('a')?replace('cat', ('o', 'u'))", "for-each(1, regex('a')?matches)"] {
            XCTAssertEqual(Self.answer(query), "XPTY0004", query)
        }
        XCTAssertEqual(Self.answer("regex('a')?replace('cat', upper-case#1)"), "FOTY0013")
        XCTAssertEqual(Self.answer("regex('a')?replace('cat', function($m) { 'o' })"), "OK cot")
    }

    /// Every field the table holds is read, each field item's arity is its
    /// field's, and the one door is replace's $r.
    func testEveryFieldIsRead() {
        var read: [String] = []
        for (record, fields) in Functions40.recordFieldParameters.sorted(by: { $0.key < $1.key }) {
            for (field, parameters) in fields.sorted(by: { $0.key < $1.key }) {
                read.append("\(record)?\(field) \(parameters.count)" + parameters.enumerated()
                    .compactMap { i, p in p.door.map { " door at \(i + 1), \($0.tests.count) test(s), otherFirst \($0.otherFirst)" } }
                    .joined())
            }
        }
        XCTAssertEqual(read, [
            "compiled-regex-record?analyze-string 1",
            "compiled-regex-record?matches 1",
            "compiled-regex-record?matching-segments 1",
            "compiled-regex-record?replace 2 door at 2, 1 test(s), otherFirst true",
            "compiled-regex-record?tokenize 1",
            "parsed-csv-structure-record?get 2",
            "random-number-generator-record?next 0",
            "random-number-generator-record?permute 1",
            "random-number-generator-record?take 1",
            // since plan-0136
            "schema-type-record?constructor 1",
            "schema-type-record?matches 1",
        ])
        for (expr, record) in [("regex('a')", "compiled-regex-record"), ("parse-csv('a,b')", "parsed-csv-structure-record"),
                               ("random-number-generator(1)", "random-number-generator-record")] {
            for (field, parameters) in Functions40.recordFieldParameters[record]! {
                XCTAssertEqual(Self.answer("function-arity(\(expr)?\(field))"), "OK \(parameters.count)", "\(record)?\(field)")
            }
        }
    }
}
