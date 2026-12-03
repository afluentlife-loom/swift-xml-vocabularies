import XCTest
import XDM
@testable import XPath

/// plan-0136 (David, 2026-11-09, plan-0130 Q2): spec:xpath-40#casting-to-record “Casting to a Record Type”
/// — "This can be either a simple record type, for example
/// record(x as xs:integer, y as item()*), or record(*), or the name of a
/// labeled record type" — and fn:atomic-type-annotation and fn:schema-type
/// (spec:fn-40#func-atomic-type-annotation “fn:atomic-type-annotation”, spec:fn-40#func-schema-type “fn:schema-type”), as the draft of 28 October 2026 and the CL
/// engine answer.
final class RecordCastsAndSchemaTypeTests: XCTestCase {

    /// A cast to a built-in labeled record type by name: each field cast or
    /// kept, a surplus entry dropped, a missing required field XPTY0004, the
    /// result labeled; 3.1 has no record types.
    func testACastToALabeledRecord() {
        XPath40GapsTests.check([
            ("map{'quotient': 1, 'remainder': 0} cast as fn:division-record instance of fn:division-record", "OK true"),
            ("(map{'quotient': '7', 'remainder': xs:untypedAtomic('1')} cast as fn:division-record)?quotient + 1", "OK 8"),
            ("map:size(map{'quotient': 1, 'remainder': 0, 'extra': 2} cast as fn:division-record)", "OK 2"),
            ("map{'quotient': 1} cast as fn:division-record", "XPTY0004"),
            ("map{'quotient': 'x', 'remainder': 0} cast as fn:division-record", "FORG0001"),
            ("1 cast as fn:division-record", "XPTY0004"),
            ("() cast as fn:division-record", "XPTY0004"),
            ("count(() cast as fn:division-record?)", "OK 0"),
            ("map{'quotient': 1, 'remainder': 0} castable as fn:division-record", "OK true"),
            ("map{'quotient': 1} castable as fn:division-record", "OK false"),
            ("parse-uri('http://a.example/') cast as fn:division-record", "XPTY0004"),
            ("string-join(map:keys(map{} cast as fn:dateTime-record), ' ')", "OK year month day hours minutes seconds timezone"),
        ])
        XCTAssertEqual(XPath40GapsTests.answer("map{} cast as fn:division-record", .xpath31), "XQST0052")
    }

    /// A simple record type and record(*): the retained entries in the
    /// operand's order, the added fields after; record(*) asserts a record.
    func testACastToASimpleRecordAndRecordStar() {
        XPath40GapsTests.check([
            ("map:size({'x': 1, 'y': 2, 'z': 3} cast as record(x as xs:integer, y as xs:integer))", "OK 2"),
            ("string-join(map:keys({'y': 2, 'z': 3} cast as record(x as xs:integer?, y as xs:integer?)), ' ')", "OK y x"),
            ("({'x': '5'} cast as record(x as xs:integer))?x + 1", "OK 6"),
            ("map{} cast as record(*)", "XPTY0004"),
            ("parse-uri('http://a.example/') cast as record(*) instance of fn:uri-structure-record", "OK true"),
        ])
    }

    /// fn:atomic-type-annotation: the record of the item's type annotation.
    func testAtomicTypeAnnotation() {
        XPath40GapsTests.check([
            ("atomic-type-annotation(true())?name = xs:QName('xs:boolean')", "OK true"),
            ("atomic-type-annotation(xs:numeric('23.2'))?name = xs:QName('xs:double')", "OK true"),
            ("atomic-type-annotation(parse-xml('<a>1</a>')/a)?name = xs:QName('xs:untypedAtomic')", "OK true"),
            ("atomic-type-annotation(xs:short(1))?base-type()?name = xs:QName('xs:int')", "OK true"),
            ("atomic-type-annotation(xs:short(1))?primitive-type()?name = xs:QName('xs:decimal')", "OK true"),
            ("atomic-type-annotation(1)?variety", "OK atomic"),
            ("atomic-type-annotation(1)?is-simple", "OK true"),
            ("atomic-type-annotation(23)?matches(93.7)", "OK false"),
            ("atomic-type-annotation(23)?constructor('42') + 1", "OK 43"),
            ("count(atomic-type-annotation(xs:QName('xs:a'))?constructor)", "OK 0"),
            ("atomic-type-annotation(23) instance of fn:schema-type-record", "OK true"),
            ("atomic-type-annotation(())", "XPTY0004"),
            ("atomic-type-annotation(abs#1)", "FOTY0013"),
        ])
        XCTAssertEqual(XPath40GapsTests.answer("atomic-type-annotation(1)", .xpath31), "XPST0017")
    }

    /// fn:schema-type: a built-in type's record by name, () for no such type.
    func testSchemaType() {
        XPath40GapsTests.check([
            ("schema-type(xs:QName('xs:long'))?primitive-type()?name = xs:QName('xs:decimal')", "OK true"),
            ("schema-type(xs:QName('xs:positiveInteger'))?base-type()?name = xs:QName('xs:nonNegativeInteger')", "OK true"),
            ("schema-type(xs:QName('xs:integer'))?matches(23)", "OK true"),
            ("schema-type(xs:QName('xs:numeric'))?variety", "OK union"),
            ("string-join(schema-type(xs:QName('xs:numeric'))?members()?name ! local-name-from-QName(.), ' ')",
             "OK double float decimal"),
            ("schema-type(xs:QName('xs:ENTITIES'))?variety", "OK list"),
            ("schema-type(xs:QName('xs:anyType'))?is-simple", "OK false"),
            ("count(schema-type(xs:QName('xs:anyType'))?base-type())", "OK 0"),
            ("schema-type(xs:QName('xs:untyped'))?base-type()?name = xs:QName('xs:anyType')", "OK true"),
            ("count(schema-type(xs:QName('xs:anySimpleType'))?variety)", "OK 0"),
            ("schema-type(xs:QName('xs:date'))?constructor('2020-01-02') instance of xs:date", "OK true"),
            ("count(schema-type(xs:QName('xs:nonesuch')))", "OK 0"),
            ("count(schema-type(QName('urn:x', 't')))", "OK 0"),
            ("schema-type('xs:integer')", "XPTY0004"),
            ("schema-type(xs:QName('xs:integer')) instance of fn:schema-type-record", "OK true"),
        ])
    }
}
