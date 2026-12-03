import XCTest
import XDM
import XQuery
@testable import XPath

/// plan-0115: cl plan-0107's callback door, ported. The CL engine reads a
/// choice whose text holds a function type at the 4.0 call door
/// (%FN-40-CHECKABLE-TYPE since cl plan-0107 S2), so fn:replace's
/// $replacement and the compiled-regex record's replace field are one
/// coercion: spec:fn-40#compiled-regex-record “Record fn:compiled-regex-record” defines R?replace($s, $r) as "the same as the
/// result of fn:replace($s, R?pattern, $r, R?flags)". The cells are cl
/// plan-0107/s2-cells-after.tsv's, expression for expression.
final class CallbackDoorTests: XCTestCase {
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

    /// Of every fn: parameter the export's index declares a choice (until cl
    /// plan-0218, emitter version 5, those keys were left out, `choice-type'),
    /// the door reads one: fn:replace#3 and #4's $replacement, a choice whose
    /// first alternative is not a function test. Every other choice stays the
    /// body's (cl plan-0107 H3: exactly these two plans change).
    func testOnlyReplacesChoiceIsReadAtTheDoor() {
        var doors: [String] = []
        for (key, s) in FunctionSignaturesFO40.table.sorted(by: { $0.key < $1.key }) where key.hasPrefix("fn:") {
            let parts = key.dropFirst(3).split(separator: "#")
            guard parts.count == 2, let arity = Int(parts[1]) else { continue }
            for d in Functions40.functionParameters(String(parts[0]), arity: arity) {
                guard case .choice = s.parameters[d.position].itemType else { continue }
                doors.append("\(key)/\(d.position + 1) \(d.tests.count) \(d.otherFirst)")
            }
        }
        XCTAssertEqual(doors, ["fn:replace#3/3 1 true", "fn:replace#4/3 1 true"])
    }

    /// Under XPath 4.0 fn:replace and `fn:regex(…)?replace' agree on every
    /// callback: a compatible one answers, a substantively disjoint one is
    /// FOTY0013 (xs:string's atomization, the choice's first alternative).
    /// At 77744cd the five disjoint direct cells answered (abc, two plus
    /// three, aBRAcadaBRA, x, AND SO TO BED) where the record refused.
    func testTheParameterAndTheRecordFieldAgree() {
        let cells: [(direct: String, record: String, expected: String)] = [
            ("replace('abc', 'b', function($m) { 'X' })", "regex('b')?replace('abc', function($m) { 'X' })", "OK aXc"),
            ("replace('abc', 'b', function($m as xs:untypedAtomic, $g) { 'X' })",
             "regex('b')?replace('abc', function($m as xs:untypedAtomic, $g) { 'X' })", "OK aXc"),
            ("replace('abc', 'b', 'X')", "regex('b')?replace('abc', 'X')", "OK aXc"),
            ("replace('Chapter 9', '[0-9]+', fn { . + 1 })", "regex('[0-9]+')?replace('Chapter 9', fn { . + 1 })",
             "OK Chapter 10"),
            ("replace('Chapter 1', '[0-9]+', function($m) { $m + 1 })",
             "regex('[0-9]+')?replace('Chapter 1', function($m) { $m + 1 })", "OK Chapter 2"),
            ("replace('abc', 'z', function($m as xs:integer) { 'X' })",
             "regex('z')?replace('abc', function($m as xs:integer) { 'X' })", "FOTY0013"),
            ("replace('2 plus 3', '[0-9]+', format-integer(?, 'w'))",
             "regex('[0-9]+')?replace('2 plus 3', format-integer(?, 'w'))", "FOTY0013"),
            ("replace('abracadabra', 'bra', upper-case#1)", "regex('bra')?replace('abracadabra', upper-case#1)", "FOTY0013"),
            ("replace('X', '.', lower-case#1)", "regex('.')?replace('X', lower-case#1)", "FOTY0013"),
            ("replace('AND so TO bed', '[A-Za-z]+', upper-case#1, 'i')",
             "regex('[A-Za-z]+', 'i')?replace('AND so TO bed', upper-case#1)", "FOTY0013"),
        ]
        for cell in cells {
            XCTAssertEqual(Self.answer(cell.direct), cell.expected, cell.direct)
            XCTAssertEqual(Self.answer(cell.record), cell.expected, cell.record)
        }
        // XPath 3.1's fn:replace#3 declares $replacement xs:string: a
        // function is atomized there, FOTY0013, before and after
        XCTAssertEqual(Self.answer("replace('abc', 'b', function($m) { 'X' })", .xpath31), "FOTY0013")
        XCTAssertEqual(Self.answer("replace('abc', 'b', 'X')", .xpath31), "OK aXc")
    }

    /// plan-0115 S2: the port's own map: and array: 4.0 rows the door
    /// reaches, read from the export's index as the fn: rows are: plan-0109
    /// S3's ten, and no other.
    func testTheMapAndArrayRowsTheDoorReaches() {
        var reached: [String] = []
        for row in Functions40.allRows {
            guard let prefix = Functions40.doorPrefixes[row.namespace], prefix != "fn",
                  case .fixed(let arity) = row.arity else { continue }
            let doors = Functions40.functionParameters(row.localName, arity: arity, prefix: prefix)
            if !doors.isEmpty { reached.append("\(prefix):\(row.localName)#\(arity)/\(doors.map { $0.position + 1 })") }
        }
        XCTAssertEqual(reached.sorted(), [
            "array:build#2/[2]", "array:filter#2/[2]", "array:for-each#2/[2]", "array:index-where#2/[2]",
            "array:sort-with#2/[2]", "map:build#2/[2]", "map:build#3/[2, 3]", "map:build#4/[2, 3]",
            "map:filter#2/[2]", "map:for-each#2/[2]",
        ])
    }

    /// cl plan-0107's 15 disjoint map: and array: cells (its bare `map', an
    /// empty sequence in its probe, written `map{}'): under 4.0 the CL engine
    /// refuses all 15 before any call; here the 12 at the rows the door
    /// reaches are XPTY0004 (each answered at 915dce0), and since plan-0122
    /// S2 two more, array:for-each-pair#3 and array:sort#3, the 3.1 rows 4.0
    /// keeps, now given F&O 4.0's declared types (plan-0115 Q2, as David
    /// decided); and since cl plan-0234 the fifteenth, array:sort-by's
    /// record-typed $keys, left out of the index (`record-ref') until emitter
    /// version 5, carried since and read as map(*)* until David's decision
    /// 350 had its record's function field coerced as declared. Each
    /// callback is never called (the input is empty), so only the door can
    /// refuse it. The compatible cells answer.
    func testTheMapAndArrayCallbacksAreRefusedUnder40() {
        let refused = [
            "array:build((), function($x as empty-sequence()) { 1 })",
            "array:filter([], function($m) as xs:string { 'x' })",
            "array:for-each([], function($m, $p as xs:string) { $m })",
            "array:index-where([], function($m) as xs:string { 'x' })",
            "array:sort-with([], function($a, $b) as xs:string { 'x' })",
            "map:build((), function($x) as map(*) { map{} })",
            "map:build((), (), function($x as empty-sequence()) { 1 })",
            "map:build((), function($x) as map(*) { map{} }, (), map{})",
            "map:build((), (), function($x as empty-sequence()) { 1 }, map{})",
            "map:filter(map{}, function($k, $v) as xs:string { 'x' })",
            "map:filter(map{}, function($k as map(*), $v) { true() })",
            "map:for-each(map{}, function($k as map(*), $v) { 1 })",
            "array:for-each-pair([], [], function($a, $b, $p as xs:string) { 1 })",
            "array:sort([], (), function($m) as map(*) { map{} })",
            "array:sort-by([], map{ 'key': function($m) as map(*) { map{} } })",
        ]
        // since plan-0129 (plan-0122 Q2) 3.1's own coercion refuses the two
        // of higher arity than F&O 3.1's declared type (XPath 3.1 §3.1.5.3),
        // as the CL engine does (MapArrayConversion31Tests); 3.1 has no
        // disjointness, so the rest answer there
        let higherArityIn31: Set = [
            "array:for-each([], function($m, $p as xs:string) { $m })",
            "array:for-each-pair([], [], function($a, $b, $p as xs:string) { 1 })",
        ]
        for expr in refused {
            XCTAssertEqual(Self.answer(expr), "XPTY0004", expr)
            if higherArityIn31.contains(expr) {
                XCTAssertEqual(Self.answer(expr, .xpath31), "XPTY0004", expr)
            } else {
                XCTAssertNotEqual(Self.answer(expr, .xpath31), "XPTY0004", expr)
            }
        }
        let compatible = [
            ("array:build((1,2), function($x) { $x * 2 })?*", "OK 2 4"),
            ("array:filter([1,2,3], function($m) { $m > 1 })?*", "OK 2 3"),
            ("array:for-each([1,2], function($m) { $m + 1 })?*", "OK 2 3"),
            ("array:index-where([1,2,3], function($m) { $m > 1 })", "OK 2 3"),
            ("array:sort-with([3,1,2], function($a, $b) { compare($a, $b) })?*", "OK 1 2 3"),
            ("count(map:keys(map:build((1,2), function($x) { $x })))", "OK 2"),
            ("map:build((1,2), function($x) { $x }, function($x) { $x * 10 })?2", "OK 20"),
            ("map:keys(map:filter(map{1:2, 3:4}, function($k, $v) { $k > 1 }))", "OK 3"),
            ("map:for-each(map{1:2}, function($k, $v) { $k + $v })", "OK 3"),
        ]
        for (expr, expected) in compatible {
            XCTAssertEqual(Self.answer(expr), expected, expr)
        }
    }
}
