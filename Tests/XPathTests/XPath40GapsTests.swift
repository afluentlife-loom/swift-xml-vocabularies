import XCTest
import XDM
import XQuery
@testable import XPath

/// plan-0122: four XPath 4.0 gaps the CL engine had already closed, each
/// cell's expected answer CL's, measured cold at a6083d9d
/// (plan-0122/s0-cells.tsv); and plan-0128's, the kept array: folds and
/// for-each-pair under 4.0 (plan-0128/s0-cells.tsv).
final class XPath40GapsTests: XCTestCase {
    static func answer(_ expr: String, _ language: XPathLanguage = .xpath40) -> String {
        do {
            return "OK " + (try XPathExpression.compile(expr, language: language).evaluate(XPathEnvironment())
                .map { item in
                    if case .array(let a) = item {
                        return "[" + a.members.map { $0.map(\.stringValue).joined(separator: " ") }.joined(separator: ", ") + "]"
                    }
                    return item.stringValue
                }.joined(separator: " "))
        } catch let e as XDMError {
            return "\(e.code)"
        } catch {
            return "\(error)"
        }
    }

    static func check(_ cells: [(String, String)], _ language: XPathLanguage = .xpath40,
                      file: StaticString = #filePath, line: UInt = #line) {
        for (query, expected) in cells {
            XCTAssertEqual(answer(query, language), expected, query, file: file, line: line)
        }
    }

    /// S1 (plan-0115 Q1): a map is a function item (spec:xpath-40#id-map-test “Map Types”), so
    /// fn:replace's $replacement may be one: "R is obtained by calling F,
    /// and then applying the function fn:string to the result" (F&O 4.0
    /// spec:fn-40#func-replace “fn:replace”), its entry for the match, by the direct call and the record
    /// path alike.
    func testAMapIsReplacesFunction() {
        Self.check([
            ("replace('abc', 'b', map{ 'b': 'X' })", "OK aXc"),
            ("regex('b')?replace('abc', map{ 'b': 'X' })", "OK aXc"),
            ("replace('abc', 'B', map{ 'b': 'X' }, 'i')", "OK aXc"),
            ("replace('abc', 'b', map{})", "OK ac"),
            ("regex('b')?replace('abc', map{})", "OK ac"),
            ("replace('abcb', 'b|c', map{ 'b': 'X', 'c': 'Y' })", "OK aXYX"),
            ("regex('b|c')?replace('abcb', map{ 'b': 'X', 'c': 'Y' })", "OK aXYX"),
            ("replace('abc', 'b', map{ 'b': 1 })", "OK a1c"),
            ("replace('abc', 'b', map{ xs:untypedAtomic('b'): 'X' })", "OK aXc"),
            ("replace('abc', 'b', map{ 1: 'X' })", "OK ac"),
            ("replace('abc', '(b)', map{ 'b': 'X' })", "OK aXc"),
            ("for-each('abc', replace(?, 'b', map{ 'b': 'X' }))", "OK aXc"),
            ("replace('abc', 'b', { 'b': 'X' })", "OK aXc"),
            // a function's answer is not a template, with the q flag or without
            ("replace('abc', 'b', map{ 'b': '$0' }, 'q')", "OK a$0c"),
            ("replace('abc', 'b', map{ 'b': '$0' })", "OK a$0c"),
            ("replace((), 'b', map{ 'b': 'X' })", "OK "),
            // fn:string of the entry
            ("replace('abc', 'b', map{ 'b': map{} })", "FOTY0014"),
            ("replace('abc', 'b', map{ 'b': ['X'] })", "FOTY0014"),
            ("replace('abc', 'b', map{ 'b': true#0 })", "FOTY0014"),
            ("replace('abc', 'b', map{ 'b': ('X', 'Y') })", "XPTY0004"),
            // an array matches neither alternative of `(xs:string | fn(…) as
            // item()?)?', so it is coerced to each in turn (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”)
            // and xs:string takes it atomized, 'X' (plan-0133, the conversion
            // before the body; CL at 60d59096 XPTY0004, "cannot convert
            // array(1 member)"; QUESTIONS); two maps are not one
            ("replace('abc', 'b', ['X'])", "OK aXc"),
            ("regex('b')?replace('abc', ['X'])", "OK aXc"),
            ("replace('abc', 'b', (map{ 'b': 'X' }, map{}))", "XPTY0004"),
        ])
        // 3.1's $replacement is xs:string: the map is atomized
        XCTAssertEqual(Self.answer("replace('abc', 'b', map{ 'b': 'X' })", .xpath31), "FOTY0013")
    }

    /// S2 (plan-0115 Q2): the 25 map: and array: 3.1 rows 4.0 keeps convert
    /// their arguments to F&O 4.0's declared types, read from the export's
    /// index, and hold a callback to the door and to its arity (XPath 4.0
    /// spec:xpath-40#id-function-coercion “Function Coercion”); 3.1 as before.
    func testTheKeptMapAndArrayRowsConvertUnder40() {
        Self.check([
            // a callback disjoint from the declared function type, or of higher arity
            ("array:for-each-pair([], [], function($a, $b, $p as xs:string) { 1 })", "XPTY0004"),
            ("array:sort([], (), function($m) as map(*) { map{} })", "XPTY0004"),
            ("array:sort([], (), function($a, $b) { 1 })", "XPTY0004"),
            // $collation as xs:string?: an integer is not cast
            ("array:sort(['b','a'], 1)", "XPTY0004"),
            // xs:integer positions: untyped cast, a node atomized, 2.0 relabelled
            ("array:subarray([1,2,3], xs:untypedAtomic('2'))", "OK [2, 3]"),
            ("array:subarray([1,2,3], parse-xml('<e>2</e>'))", "OK [2, 3]"),
            ("array:subarray([1,2,3], 2.0)", "OK [2, 3]"),
            ("array:put([1,2,3], xs:untypedAtomic('2'), 'x')", "OK [1, x, 3]"),
            ("array:remove([1,2,3], xs:untypedAtomic('2'))", "OK [1, 3]"),
            ("array:insert-before([1,2,3], xs:untypedAtomic('2'), 'x')", "OK [1, x, 2, 3]"),
            // refused as before, now by the conversion
            ("array:subarray([1,2,3], '2')", "XPTY0004"),
            ("array:size(map{})", "XPTY0004"),
            ("map:size(1)", "XPTY0004"),
            ("map:contains(map{'a': 1}, ())", "XPTY0004"),
            ("array:join((1, [2]))", "XPTY0004"),
            // the compatible callbacks answer
            ("array:for-each-pair([1,2], [3,4], function($a, $b) { $a + $b })", "OK [4, 6]"),
            ("array:for-each-pair([1,2], [3,4], op('+'))", "OK [4, 6]"),
            ("array:sort([3,1,2], (), function($m) { -$m })", "OK [3, 2, 1]"),
            ("array:fold-left([1,2,3], 0, function($a, $m) { $a + $m })", "OK 6"),
            ("array:fold-right([1,2], 0, function($m, $a) { $a + $m })", "OK 3"),
            ("map:contains(map{'a': 1}, parse-xml('<e>a</e>'))", "OK true"),
            // since plan-0128 the 4.0 bodies (testTheKeptFoldsCallAsThe40RowsDo)
            ("array:for-each-pair([1,2], [3,4], function($a, $b, $p) { $p })", "OK [1, 2]"),
            ("array:fold-left([1,2,3], 0, function($a) { $a + 1 })", "OK 3"),
            // the record's function field coerced as declared (David's
            // decision 350, cl plan-0234; until then `OK []'), CL's answer
            ("array:sort-by([], map{ 'key': function($m) as map(*) { map{} } })", "XPTY0004"),
        ])
        // 3.1 since plan-0129 (plan-0122 Q2) converts too, by F&O 3.1's
        // declared types (MapArrayConversion31Tests)
        Self.check([
            ("array:sort([], (), function($m) as map(*) { map{} })", "OK []"),
            ("array:sort(['b','a'], 1)", "XPTY0004"),
            ("array:subarray([1,2,3], xs:untypedAtomic('2'))", "OK [2, 3]"),
            ("array:put([1,2,3], xs:untypedAtomic('2'), 'x')", "OK [1, x, 3]"),
        ], .xpath31)
        // each of the 25 has its 4.0 row, declared as F&O 4.0 declares it
        let space = FunctionSpace.builtins40
        var kept: [String] = []
        for (prefix, namespace) in [("array", MapArrayLibrary.arrayNamespace), ("map", MapArrayLibrary.mapNamespace)] {
            for (key, signature) in FunctionSignaturesFO40.table.sorted(by: { $0.key < $1.key }) where key.hasPrefix("\(prefix):") {
                let local = String(key.dropFirst(prefix.count + 1).prefix { $0 != "#" })
                let arity = Int(key.split(separator: "#")[1])!
                guard Functions40.allRows.allSatisfy({ $0.namespace != namespace || $0.localName != local }),
                      FunctionSpace.builtins.resolve(namespace: namespace, localName: local, arity: arity) != nil,
                      let id = space.resolve(namespace: namespace, localName: local, arity: arity) else { continue }
                XCTAssertTrue(space.isLanguage40(id), key)
                XCTAssertEqual(space.signature(of: id, arity: arity).map { "\($0)" }, "\(signature)", key)
                kept.append(key)
            }
        }
        XCTAssertEqual(kept.count, 25, "\(kept)")
    }

    /// S3 (plan-0117 Q1): the 4.0 generator's take (spec:fn-40#random-number-generator-record “Record fn:random-number-generator-record”): its
    /// own number first, then each next generator's; $count converted to
    /// xs:nonNegativeInteger (cl TEST-RECORD-FIELD-ARGUMENTS' ten are in
    /// RecordFieldArgumentsTests). 3.1's generator has no take.
    func testTheGeneratorTakesUnder40() {
        Self.check([
            ("count(random-number-generator(1)?take(0))", "OK 0"),
            ("let $r := random-number-generator(1) return deep-equal($r?take(3), ($r?number, $r?next()?number, $r?next()?next()?number))", "OK true"),
            ("let $r := random-number-generator(1) return deep-equal($r?next()?take(2), ($r?next()?number, $r?next()?next()?number))", "OK true"),
            ("every $d in random-number-generator(1)?take(5) satisfies ($d instance of xs:double and $d ge 0 and $d lt 1)", "OK true"),
            ("deep-equal(random-number-generator(7)?take(4), random-number-generator(7)?take(4))", "OK true"),
            ("random-number-generator(1)?take(1) eq random-number-generator(1)?number", "OK true"),
            ("count(distinct-values(random-number-generator(1)?take(100)))", "OK 100"),
            ("count(random-number-generator()?take(3))", "OK 3"),
            ("count(fold-left(1 to 3, random-number-generator(1), function($r, $i) { $r?next() })?take(2))", "OK 2"),
            // $count by the coercion rules: a subtype, a node atomized and cast
            ("count(random-number-generator(1)?take(xs:byte(3)))", "OK 3"),
            ("count(random-number-generator(1)?take(parse-xml('<e>2</e>')))", "OK 2"),
            ("random-number-generator(1)?take(2e0)", "XPTY0004"),
            ("random-number-generator(1)?take((1, 2))", "XPTY0004"),
            // a function item of arity 1, by every route
            ("function-arity(random-number-generator(1)?take)", "OK 1"),
            ("count(for-each(2, random-number-generator(1)?take))", "OK 2"),
            ("count(apply(random-number-generator(1)?take, [2]))", "OK 2"),
            ("count(random-number-generator(1)?take(?)(2))", "OK 2"),
            ("random-number-generator(1)?take instance of fn(xs:nonNegativeInteger) as xs:double*", "OK true"),
            ("map:size(random-number-generator(1))", "OK 4"),
            ("string-join(sort(map:keys(random-number-generator(1))), ' ')", "OK next number permute take"),
        ])
        Self.check([
            ("map:size(random-number-generator(1))", "OK 3"),
            ("map:contains(random-number-generator(1), 'take')", "OK false"),
            ("map:contains(random-number-generator(1)?next(), 'take')", "OK false"),
            ("random-number-generator(1)?take(2)", "XPTY0004"),
        ], .xpath31)
    }

    /// S4 (plan-0117 Q2): fn:apply under 4.0 ignores excess arguments (F&O
    /// 4.0 spec:fn-40#func-apply “fn:apply”), FOAP0001 only when the arity is greater than the array's
    /// size; 3.1's equal arity stands. Six of plan-0117's seven cells (the
    /// seventh, a loaded module's function, is in plan-0122/s4-cells.txt)
    /// and this plan's.
    func testApplyIgnoresExcessArgumentsUnder40() {
        Self.check([
            ("map:size(apply(random-number-generator(1)?next, [1]))", "OK 4"),
            ("sort(apply(random-number-generator(1)?permute, [(1 to 3), (1 to 3)]))", "OK 1 2 3"),
            ("apply(regex('a')?matches, ['cat', 'cat'])", "OK true"),
            ("apply(regex('a')?tokenize, ['cat', 'cat'])", "OK c t"),
            ("local-name(apply(regex('a')?analyze-string, ['cat', 'cat']))", "OK analyze-string-result"),
            ("count(apply(regex('a')?matching-segments, ['cat', 'cat']))", "OK 1"),
            ("apply(concat#3, ['a', 'b', 'c', 'd'])", "OK abc"),
            ("apply(function($a) { $a * 2 }, [1, 2])", "OK 2"),
            ("apply(true#0, [1, 2])", "OK true"),
            ("apply(map{1: 'x'}, [1, 2])", "OK x"),
            ("apply(['x'], [1, 'y'])", "OK x"),
            ("apply(function($a as xs:integer) { $a }, ['1', 'x'])", "XPTY0004"),
            ("apply(function($a as xs:integer) { $a }, [xs:untypedAtomic('1'), 'x'])", "OK 1"),
            ("apply(substring(?, 2), ['abc', 'x'])", "OK bc"),
            // fewer members than the arity: FOAP0001, as in 3.1
            ("apply(concat#3, ['a', 'b'])", "FOAP0001"),
            ("apply(regex('a')?replace, ['cat'])", "FOAP0001"),
            ("apply(parse-csv('a,b')?get, [1])", "FOAP0001"),
            ("apply(function($a, $b) { $a }, [1])", "FOAP0001"),
            ("apply(concat#3, ['a', 'b', 'c'])", "OK abc"),
            ("apply(true#0, [])", "OK true"),
            ("apply(abs#1, [-1, error()])", "FOER0000"),
        ])
        Self.check([
            ("apply(random-number-generator(1)?next, [1])", "FOAP0001"),
            ("apply(random-number-generator(1)?permute, [(1 to 3), (1 to 3)])", "FOAP0001"),
            ("apply(concat#3, ['a', 'b', 'c', 'd'])", "FOAP0001"),
            ("apply(function($a) { $a * 2 }, [1, 2])", "FOAP0001"),
            ("apply(map{1: 'x'}, [1, 2])", "FOAP0001"),
            ("apply(concat#3, ['a', 'b'])", "FOAP0001"),
        ], .xpath31)
    }

    /// plan-0128 (plan-0122 Q1): under 4.0 the kept array:fold-left,
    /// fold-right and for-each-pair call their callback as the 4.0 rows do,
    /// "If F has lower arity than T, then F is wrapped in a new function that
    /// declares and ignores the additional argument" (spec:xpath-40#id-function-coercion “Function Coercion”), and
    /// for-each-pair passes $pos (spec:fn-40#func-array-for-each-pair “array:for-each-pair”); a higher arity is
    /// refused at the door before any call. 3.1 as before. The 27 known-bad
    /// cells of plan-0128/s0-cells.tsv, each CL's answer.
    func testTheKeptFoldsCallAsThe40RowsDo() {
        Self.check([
            // fold-left: arity 0 and 1, by every route
            ("array:fold-left([1,2,3], 10, true#0)", "OK true"),
            ("array:fold-left([1,2,3], 10, function($z) { $z + 1 })", "OK 13"),
            ("array:fold-left([1,2,3], -5, abs#1)", "OK 5"),
            ("array:fold-left([1,2,3], 'abc', substring(?, 2))", "OK "),
            ("array:fold-left([1,2], 'a', map{ 'a': 'b', 'b': 'c' })", "OK c"),
            ("array:fold-left([1,2], 1, [2, 1])", "OK 1"),
            ("array:fold-left#3([1,2,3], 10, function($z) { $z + 1 })", "OK 13"),
            ("[1,2,3] => array:fold-left(10, function($z) { $z + 1 })", "OK 13"),
            ("let $f := array:fold-left#3 return $f([1,2,3], 10, function($z) { $z + 1 })", "OK 13"),
            // fold-right: the member first
            ("array:fold-right([1,2,3], 10, true#0)", "OK true"),
            ("array:fold-right([1,2,3], 10, function($z) { $z + 1 })", "OK 2"),
            ("array:fold-right([-1,-2,-3], 0, abs#1)", "OK 1"),
            ("array:fold-right(['a','b'], 'z', map{ 'a': 'A', 'b': 'B' })", "OK A"),
            ("array:fold-right([2,1], 0, ['x', 'y'])", "OK y"),
            ("array:fold-right#3([1,2,3], 10, function($z) { $z + 1 })", "OK 2"),
            // for-each-pair: arity 0 and 1, and $pos
            ("array:for-each-pair(['a', 'b'], [1, 2], true#0)", "OK [true, true]"),
            ("array:for-each-pair(['a', 'b'], [1, 2], function($x) { $x })", "OK [a, b]"),
            ("array:for-each-pair(['a', 'b', number('NaN')], [1, 2, 4], is-NaN#1)", "OK [false, false, true]"),
            ("array:for-each-pair(['a', 'b'], [1, 2], map{ 'a': 1 })", "OK [1, ]"),
            ("array:for-each-pair(['a', 'b'], [1, 2], function($x, $y, $p) { $p })", "OK [1, 2]"),
            ("array:for-each-pair([ 1, 8, 2 ], [ 3, 4, 3 ], fn($member1, $member2, $pos) { $pos || ': ' || max(($member1, $member2)) })",
             "OK [1: 3, 2: 8, 3: 3]"),
            ("array:for-each-pair(['a', 'b'], [1, 2], concat#3)", "OK [a11, b22]"),
            ("array:for-each-pair(['a', 'b'], [1, 2], function($x, $y, $p as xs:integer) { $p * 10 })", "OK [10, 20]"),
            ("array:for-each-pair([1, 2, 3], [9], function($x, $y, $p) { $p })", "OK [1]"),
            ("array:for-each-pair#3(['a', 'b'], [1, 2], function($x, $y, $p) { $p })", "OK [1, 2]"),
            ("let $f := array:for-each-pair#3 return $f(['a', 'b'], [1, 2], function($x, $y, $p) { $p })", "OK [1, 2]"),
            ("array:for-each-pair([(1, 2), ()], [3, 4], function($x, $y, $p) { count($x) + $p })", "OK [3, 2]"),
            // refused as before: a lower arity whose argument does not convert,
            // a higher arity (the door's, on [] too), a disjoint $pos
            ("array:fold-left([1,2], 1, function($z as xs:string) { $z })", "XPTY0004"),
            ("array:fold-right(['a'], 1, function($z as xs:integer) { $z })", "XPTY0004"),
            ("array:for-each-pair(['a'], [1], function($x as xs:integer) { $x })", "XPTY0004"),
            ("array:fold-left([1,2], 1, ['x', 'y'])", "XPTY0004"),
            ("array:fold-left([1,2,3], 10, function($a, $m, $p) { $a + $m + $p })", "XPTY0004"),
            ("array:fold-left([], 10, function($a, $m, $p) { 1 })", "XPTY0004"),
            ("array:fold-right([1,2,3], 10, function($m, $a, $p) { $a + $m + $p })", "XPTY0004"),
            ("array:for-each-pair(['a'], [1], function($a, $b, $c, $d) { 1 })", "XPTY0004"),
            ("array:for-each-pair([], [], function($a, $b, $c, $d) { 1 })", "XPTY0004"),
            ("array:for-each-pair(['a'], [1], function($x, $y, $p as xs:string) { $p })", "XPTY0004"),
            // the exact arity as before
            ("array:fold-left(['b','c'], 'a', concat#2)", "OK abc"),
            ("array:fold-right([1,2,3], 0, function($m, $a) { $m - $a })", "OK 2"),
            ("array:for-each-pair(['a', 'b'], [1, 2], concat#2)", "OK [a1, b2]"),
            ("array:fold-left([], 7, function($z) { $z + 1 })", "OK 7"),
            ("array:for-each-pair([], [], function($x, $y, $p) { $p })", "OK []"),
        ])
        // 3.1: the 3.1 bodies, 3.1's arity (on an empty array too since
        // plan-0129)
        Self.check([
            ("array:fold-left([1,2,3], 10, function($z) { $z + 1 })", "XPTY0004"),
            ("array:fold-right([1,2,3], 10, true#0)", "XPTY0004"),
            ("array:for-each-pair(['a', 'b'], [1, 2], function($x, $y, $p) { $p })", "XPTY0004"),
            ("array:for-each-pair([-1, -2], [1, 2], abs#1)", "XPTY0004"),
            ("array:fold-left([1,2,3], 10, function($a, $m) { $a + $m })", "OK 16"),
            ("array:for-each-pair(['a', 'b'], [1, 2], concat#2)", "OK [a1, b2]"),
            // since plan-0129 3.1's coercion refuses another arity before the
            // body, on an empty array too (MapArrayConversion31Tests)
            ("array:fold-left([], 7, function($z) { $z + 1 })", "XPTY0004"),
            ("array:for-each-pair([], [], function($x, $y, $p) { $p })", "XPTY0004"),
        ], .xpath31)
    }
}
