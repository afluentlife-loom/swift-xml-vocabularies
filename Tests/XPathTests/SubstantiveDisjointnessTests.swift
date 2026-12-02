import XCTest
import XDM
import XQuery
@testable import XPath

/// plan-0100 S4: cl plan-0089's substantive disjointness, ported. THE TRUTH
/// TABLE is cl plan-0089 S2's (docs/investigations/plan-0089/s3-table.tsv at
/// cl 9ab8fc91), each expectation written there from the definition alone:
/// 94 of its 99 rows, the five left out naming an element's type annotation
/// (element(a, xs:integer) …) or a name union (element(a|b)), which this
/// port's SequenceType does not carry. Each row is judged both ways (the
/// relation is symmetric), and the table is falsified against two stubs, one
/// always answering disjoint and one never: each must be red.
final class SubstantiveDisjointnessTests: XCTestCase {
    typealias T = SequenceType
    static func a(_ n: String, _ o: T.Occurrence = .one) -> T { T(.atomic(n), o) }
    static func q(_ n: String) -> QName { QName(localName: n) }
    static let any = T(.anyItem, .zeroOrMore)

    /// (left, right, disjoint)
    static let table: [(T, T, Bool)] = [
        (a("integer"), a("string"), true),
        (a("integer", .zeroOrMore), a("string", .zeroOrMore), true),
        (a("integer", .optional), a("string", .optional), true),
        (a("integer"), a("integer", .oneOrMore), false),
        (a("integer"), a("decimal"), false),
        (a("decimal"), a("integer"), false),
        (a("integer"), a("double"), true),
        (a("anyURI"), a("string"), true),
        (a("untypedAtomic"), a("string"), true),
        (a("QName"), a("string"), true),
        (a("QName"), a("NOTATION"), true),
        (a("NCName"), a("token"), false),
        (a("anyAtomicType"), a("integer"), false),
        (a("numeric"), a("integer"), false),
        (a("numeric"), a("string"), true),
        (a("numeric", .optional), a("dayTimeDuration", .optional), true),
        (a("numeric", .optional), a("string", .zeroOrMore), true),
        (a("int"), a("negativeInteger"), true),
        (a("integer"), T(.emptySequence), true),
        (a("integer", .optional), T(.emptySequence), false),
        (a("error"), a("string"), false),
        (a("error", .optional), a("integer"), true),
        (a("integer", .oneOrMore), a("string", .optional), true),
        (a("integer", .oneOrMore), a("integer", .optional), false),
        (a("integer", .optional), a("decimal", .oneOrMore), false),
        (a("untypedAtomic"), a("anyAtomicType"), false),
        (a("string"), a("normalizedString"), false),
        (a("integer", .zeroOrMore), a("string", .oneOrMore), true),
        (a("double"), a("float"), true),
        (a("hexBinary"), a("base64Binary"), true),
        (T(.choice([.atomic("string"), .atomic("integer")])), a("integer"), false),
        (T(.choice([.atomic("string"), .atomic("integer")])), a("boolean"), true),
        (T(.choice([.atomic("string"), .atomic("integer")])), T(.choice([.atomic("boolean"), .atomic("decimal")])), false),
        (T(.enumeration(["a", "b"])), a("string"), false),
        (T(.enumeration(["a"])), T(.enumeration(["b"])), true),
        (T(.enumeration(["a", "b"])), T(.enumeration(["b", "c"])), false),
        (T(.enumeration(["a"])), a("NCName"), true),
        (T(.enumeration(["a"])), a("untypedAtomic"), true),
        (T(.enumeration(["a"])), a("anyAtomicType"), false),
        (T(.choice([.atomic("string"), .node(.element)])), T(.choice([.node(.attribute), .atomic("integer")])), true),
        (T(.choice([.atomic("string"), .node(.element)])), T(.node(nil)), false),
        (T(.node(.element)), T(.node(.attribute)), true),
        (T(.namedNode(.element, q("a"))), T(.namedNode(.element, q("b"))), true),
        (T(.namedNode(.element, q("a"))), T(.node(.element)), false),  // element(*)
        (T(.namedNode(.element, q("a"))), T(.node(.element)), false),  // element()
        (T(.node(nil)), T(.node(.text)), false),
        (T(.node(.element)), T(.node(.document)), true),
        (T(.namedNode(.document, q("a"))), T(.namedNode(.document, q("b"))), true),
        (T(.namedNode(.document, q("a"))), T(.node(.document)), false),
        (T(.namedNode(.processingInstruction, q("a"))), T(.namedNode(.processingInstruction, q("b"))), true),
        (T(.node(.comment)), T(.node(.text)), true),
        (T(.namedNode(.element, q("a"))), T(.anyItem), false),
        (T(.node(nil), .zeroOrMore), a("string", .zeroOrMore), true),
        (T(.namedNode(.element, q("a")), .optional), T(.namedNode(.element, q("b")), .zeroOrMore), true),
        (T(.namedNode(.attribute, q("a"))), T(.node(.attribute)), false),
        (T(.node(.namespace)), T(.node(nil)), false),
        (T(.namedNode(.attribute, q("a"))), T(.namedNode(.attribute, q("b"))), true),
        (T(.map(key: "integer", value: T(.node(nil)))), T(.map(key: "string", value: T(.node(nil)))), true),
        (T(.array(a("integer"))), T(.array(a("string"))), true),
        (T(.array(a("integer", .optional))), T(.array(a("string", .optional))), false),
        (T(.map(key: nil, value: nil)), T(.array(nil)), true),
        (T(.map(key: "integer", value: a("string"))), T(.map(key: "decimal", value: a("anyAtomicType"))), false),
        (T(.map(key: "integer", value: a("string"))), T(.map(key: "integer", value: a("integer"))), true),
        (T(.map(key: "integer", value: a("string", .optional))), T(.map(key: "integer", value: a("integer", .optional))), false),
        (T(.map(key: "string", value: a("integer"))), T(.map(key: "integer", value: a("integer"))), true),
        (T(.map(key: nil, value: nil), .optional), T(.array(nil), .optional), true),
        (T(.array(nil)), T(.array(a("string"))), false),
        (T(.array(a("integer", .zeroOrMore))), T(.array(a("string", .oneOrMore))), true),
        (T(.record([.init(name: "a", type: a("integer"))])), T(.record([.init(name: "a", type: a("string"))])), true),
        (T(.record([.init(name: "a", type: a("integer"))])), T(.map(key: "string", value: a("integer"))), false),
        (T(.record([.init(name: "a", type: a("integer"))])), T(.map(key: "string", value: a("string"))), true),
        (T(.record([.init(name: "a", type: a("integer")), .init(name: "b", type: a("integer"))])),
         T(.record([.init(name: "a", type: a("integer"))])), true),
        (T(.record([.init(name: "a", type: a("integer", .optional))])),
         T(.record([.init(name: "a", type: a("string", .optional))])), false),
        (T(.map(key: "integer", value: T(.node(nil))), .zeroOrMore), T(.map(key: "string", value: T(.node(nil))), .zeroOrMore), false),
        (T(.array(a("integer")), .oneOrMore), T(.array(a("string")), .oneOrMore), false),
        (T(.record([.init(name: "a", type: a("integer"))])), T(.map(key: "integer", value: any)), true),
        (T(.record([.init(name: "a", type: a("integer"))])), T(.map(key: nil, value: nil)), false),
        (T(.map(key: nil, value: nil)), T(.function(.wildcard)), false),
        (T(.array(nil)), T(.function(.typed(parameters: [a("integer")], result: any))), false),
        (T(.array(nil)), T(.function(.typed(parameters: [a("string")], result: any))), true),
        (T(.map(key: nil, value: nil)), T(.function(.typed(parameters: [a("string")], result: any))), false),
        (T(.map(key: nil, value: nil)), T(.function(.typed(parameters: [T(.node(.element))], result: any))), true),
        (T(.array(nil)), T(.function(.typed(parameters: [a("integer"), a("integer")], result: any))), true),
        (T(.function(.typed(parameters: [a("integer")], result: any))), T(.function(.typed(parameters: [a("string")], result: any))), false),
        (T(.function(.typed(parameters: [a("integer")], result: any))),
         T(.function(.typed(parameters: [a("integer"), a("integer")], result: any))), true),
        (T(.function(.wildcard)), T(.function(.typed(parameters: [a("string")], result: a("integer")))), false),
        (T(.function(.typed(parameters: [a("integer")], result: a("integer")))),
         T(.function(.typed(parameters: [a("integer")], result: a("string")))), false),
        (T(.function(.typed(parameters: [a("integer")], result: any))), a("integer"), true),
        (T(.function(.wildcard)), T(.map(key: nil, value: nil)), false),
        (T(.anyItem), a("string"), false),
        (any, T(.emptySequence), false),
        (T(.emptySequence), a("string", .oneOrMore), true),
        (T(.emptySequence), a("string", .optional), false),
        (T(.anyItem, .oneOrMore), T(.emptySequence), true),
    ]

    static func wrong(_ judge: (T, T) -> Bool) -> [String] {
        table.enumerated().flatMap { i, row -> [String] in
            [(row.0, row.1), (row.1, row.0)].compactMap { x, y in
                judge(x, y) == row.2 ? nil : "row \(i + 1): \(x) / \(y) expected \(row.2 ? "disjoint" : "not")"
            }
        }
    }

    func testTheTableIsTheDefinitions() {
        XCTAssertEqual(Self.table.count, 94)
        XCTAssertEqual(Self.table.filter(\.2).count, 50)
        XCTAssertEqual(Self.wrong(SequenceType.substantivelyDisjoint), [])
    }

    /// Red both ways against a stub: the table cannot be passed by a judge
    /// that does not judge.
    func testTheTableRefusesBothStubs() {
        XCTAssertEqual(Self.wrong { _, _ in true }.count, 2 * 44)
        XCTAssertEqual(Self.wrong { _, _ in false }.count, 2 * 50)
    }

    /// The four cases cl plan-0089 S4 booked, each refused before any call
    /// under XPath 4.0 and answered under 3.1 (cl plan-0089's S3 cells; the
    /// corpus's expected answers are the 3.1 ones). fn-filter-405 and
    /// fn-regex-032 as the corpus writes them; every-37 and some-37 too. And
    /// since plan-0115 S1 the three cl plan-0107 S2 booked at fn:replace's
    /// choice-typed $replacement, as the corpus writes them, FOTY0013 as at
    /// the record field (fn-regex-032): fn-replace-117, fn-replace-270, and
    /// fo-test-fn-replace-011, F&O 4.0's own #func-replace example, which F&O
    /// calls non-normative (cl docs/xslt-40-draft-errata.md item 18).
    func testTheSevenBookedCasesAreRefusedUnder40() throws {
        func run(_ expr: String, _ language: XPathLanguage) throws -> String {
            try XPathExpression.compile(expr, language: language).evaluate(XPathEnvironment())
                .map(\.stringValue).joined(separator: " ")
        }
        let cells = [
            ("every((1, 1, 1), xs:untypedAtomic#1)", ErrorCode.XPTY0004),
            ("some((0, 1, 0), xs:untypedAtomic#1)", .XPTY0004),
            ("fn:filter(10 to 20, fn($it as xs:integer, $pos as xs:double) as xs:boolean { $it gt 12 and $pos instance of xs:double })", .XPTY0004),
            ("fn:regex(\"[0-9]+\")?replace(\"2 plus 3 makes 5\", format-integer(?, 'w'))", .FOTY0013),
            ("fn:replace(\"X\", \".\", lower-case#1)", .FOTY0013),
            ("replace('AND so TO bed', '[A-Za-z]+', upper-case#1, 'i')", .FOTY0013),
            ("replace(\"abracadabra\", \"bra\", upper-case#1)", .FOTY0013),
        ]
        for (expr, code) in cells {
            XCTAssertThrowsError(try run(expr, .xpath40), expr) { e in
                XCTAssertEqual((e as? XDMError)?.code, code, "\(expr): \(e)")
            }
        }
        // the controls: a function test of one arity is never disjoint from
        // another of it; a subtype parameter; a 3.1 coercion delays to the call
        XCTAssertEqual(try run("count(filter(1 to 5, function($x as xs:integer) as xs:boolean { $x gt 2 }))", .xpath40),
                       "3")
        XCTAssertEqual(try run("let $g := function($f as function(xs:string) as item()*) { 0 } "
                               + "return $g(function($x as xs:integer) { $x })", .xpath31),
                       "0")
        XCTAssertThrowsError(try run("let $g := function($f as function(xs:string) as item()*) { 0 } "
                                     + "return $g(function($x as xs:integer) { $x })", .xpath40)) { e in
            XCTAssertEqual((e as? XDMError)?.code, .XPTY0004, "\(e)")
        }
    }
}
