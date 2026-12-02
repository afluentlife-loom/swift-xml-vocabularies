import XCTest
import XDM
@testable import XPath

/// plan-0129 (plan-0122 Q2, plan-0128 Q2, as David decided): the 32 F&O 3.1
/// map: and array: rows convert their arguments under 3.1 by F&O 3.1's
/// declared types — "The function conversion rules are used to convert an
/// argument value to its expected type" (XPath 3.1 §3.1.5.2), and "If F and
/// the expected type have different arity, a type error is raised
/// [err:XPTY0004]" (§3.1.5.3) — each cell's expected answer CL's, measured
/// cold at ebf5954a (plan-0129/s0-cells.tsv). 4.0 unchanged.
final class MapArrayConversion31Tests: XCTestCase {
    static func check(_ cells: [(String, String)], _ language: XPathLanguage = .xpath31,
                      file: StaticString = #filePath, line: UInt = #line) {
        XPath40GapsTests.check(cells, language, file: file, line: line)
    }

    /// The 37 known-bad cells, each now CL's answer.
    func testTheRowsConvertUnder31() {
        Self.check([
            // an untypedAtomic cast and a node atomized at xs:integer
            ("array:subarray([1,2,3], xs:untypedAtomic('2'))", "OK [2, 3]"),
            ("array:subarray([1,2,3], parse-xml('<e>2</e>'))", "OK [2, 3]"),
            ("array:subarray([1,2,3], xs:untypedAtomic('two'))", "FORG0001"),
            ("array:subarray([1,2,3], 1, xs:untypedAtomic('2'))", "OK [1, 2]"),
            ("array:subarray([1,2,3], parse-xml('<e>2</e>'), 1)", "OK [2]"),
            ("array:get([1,2,3], xs:untypedAtomic('2'))", "OK 2"),
            ("array:get([1,2,3], parse-xml('<e>2</e>'))", "OK 2"),
            ("array:put([1,2,3], xs:untypedAtomic('2'), 'x')", "OK [1, x, 3]"),
            ("array:put([1,2,3], parse-xml('<e>2</e>'), 'x')", "OK [1, x, 3]"),
            ("array:insert-before([1,2,3], xs:untypedAtomic('2'), 'x')", "OK [1, x, 2, 3]"),
            ("array:remove([1,2,3], xs:untypedAtomic('2'))", "OK [1, 3]"),
            ("array:remove([1,2,3], (xs:untypedAtomic('1'), xs:untypedAtomic('2')))", "OK [3]"),
            ("array:remove([1,2,3], parse-xml('<e>2</e>'))", "OK [1, 3]"),
            // an xs:integer is not an xs:string?
            ("array:sort(['b','a'], 1)", "XPTY0004"),
            // a callback of another arity, refused before the body (on an
            // empty input, where the body never calls it)
            ("array:for-each([], true#0)", "XPTY0004"),
            ("array:for-each([], function($m, $p) { $m })", "XPTY0004"),
            ("array:for-each([], function($m, $p as xs:string) { $m })", "XPTY0004"),
            ("array:filter([], true#0)", "XPTY0004"),
            ("array:filter([], function($m, $p) { true() })", "XPTY0004"),
            ("array:fold-left([], 7, function($z) { $z + 1 })", "XPTY0004"),
            ("array:fold-left([], 7, true#0)", "XPTY0004"),
            ("array:fold-left([], 10, function($a, $m, $p) { 1 })", "XPTY0004"),
            ("array:fold-left([], 7, map{1: 2})", "XPTY0004"),
            ("array:fold-left([], 7, abs#1)", "XPTY0004"),
            ("array:fold-left#3([], 7, function($z) { $z + 1 })", "XPTY0004"),
            ("array:fold-right([], 7, function($z) { $z + 1 })", "XPTY0004"),
            ("array:fold-right([], 10, function($m, $a, $p) { 1 })", "XPTY0004"),
            ("array:fold-right([], 7, map{1: 2})", "XPTY0004"),
            ("array:for-each-pair([], [1], function($x) { $x })", "XPTY0004"),
            ("array:for-each-pair([], [], function($x, $y, $p) { $p })", "XPTY0004"),
            ("array:for-each-pair([], [], function($a, $b, $p as xs:string) { 1 })", "XPTY0004"),
            ("array:for-each-pair([], [], function($a, $b, $c, $d) { 1 })", "XPTY0004"),
            ("array:sort([], (), true#0)", "XPTY0004"),
            ("array:sort([], (), function($a, $b) { 1 })", "XPTY0004"),
            ("map:for-each(map{}, function($k) { $k })", "XPTY0004"),
            ("map:for-each(map{}, function($k, $v, $p) { $k })", "XPTY0004"),
            ("map:for-each(map{}, map{})", "XPTY0004"),
        ])
    }

    /// What the conversion keeps, as CL answers it.
    func testTheConversionKeepsWhatAgreed() {
        Self.check([
            ("array:subarray([1,2,3], 2.0)", "XPTY0004"),
            ("array:subarray([1,2,3], '2')", "XPTY0004"),
            ("array:subarray([1,2,3], ())", "XPTY0004"),
            ("array:sort(['b','a'], xs:untypedAtomic('http://www.w3.org/2005/xpath-functions/collation/codepoint'))", "OK [a, b]"),
            ("array:sort(['b','a'], ())", "OK [a, b]"),
            ("map:get(map{'2': 'two'}, parse-xml('<e>2</e>'))", "OK two"),
            ("map:get(map{'2': 'two'}, ('2', '3'))", "XPTY0004"),
            ("map:keys(map:put(map{}, parse-xml('<e>2</e>'), 1)) instance of xs:untypedAtomic", "OK true"),
            ("map:size(map:remove(map{'2': 'two', 3: 3}, parse-xml('<e>2</e>')))", "OK 1"),
            ("array:flatten((1, [2, [3]]))", "OK 1 2 3"),
            ("array:join(())", "OK []"),
            ("array:for-each([1,2], true#0)", "XPTY0004"),
            ("array:for-each([1,2], function($m) { $m * 2 })", "OK [2, 4]"),
            ("array:for-each(['a'], map{'a': 1})", "OK [1]"),
            ("array:for-each([1], function($m as xs:string) { $m })", "XPTY0004"),
            ("array:for-each([xs:untypedAtomic('2')], function($m as xs:integer) { $m + 1 })", "OK [3]"),
            ("array:filter([1,2], function($m) { xs:untypedAtomic('true') })", "OK [1, 2]"),
            ("array:filter([1,2], function($m) { parse-xml('<b>true</b>') })", "OK [1, 2]"),
            ("array:filter([1,2], function($m) { 1 })", "XPTY0004"),
            ("array:filter([1,2], function($m) { () })", "XPTY0004"),
            ("array:filter([1,2], [true(), false()])", "OK [1]"),
            ("array:fold-left([1,2,3], 10, function($a, $m) { $a + $m })", "OK 16"),
            ("array:fold-left([], 7, 1)", "XPTY0004"),
            ("array:sort([2,1,3], (), function($m) { -$m })", "OK [3, 2, 1]"),
            ("array:sort(['b','a'], (), function($m) { parse-xml('<k>' || $m || '</k>') })", "OK [a, b]"),
            ("array:sort([], (), function($m) as map(*) { map{} })", "OK []"),
            ("array:sort([1,2], (), function($m) { map{} })", "FOTY0013"),
            ("map:for-each(map{1:2}, function($k, $v) { $k + $v })", "OK 3"),
            ("map:for-each(map{1:2}, function($k as xs:string, $v) { $k })", "XPTY0004"),
            // not CL's: atomizing a function item is FOTY0013 (CL drops it)
            ("map:remove(map{'2': 'two'}, abs#1)", "FOTY0013"),
        ])
    }

    /// The census: each of the 32 rows converts by F&O 3.1's declared
    /// signature under 3.1; under 4.0 the two the 3.1 row answers (map:get#2,
    /// array:get#2) took their arguments as before until plan-0133 (David,
    /// 2026-11-09, plan-0129 Q1), and convert by F&O 4.0's since, as CL
    /// answers: array:get([1,2,3], xs:untypedAtomic('2')) and with 2.0 are 2.
    func testEachRowConvertsUnder31AndNot40() {
        var rows = 0
        for row in DeclaredSignatures.rows where row.prefix == "map" || row.prefix == "array" {
            let namespace = DeclaredSignatures.namespaces[row.prefix]!
            let key = "\(row.prefix):\(row.localName)#\(row.arity)"
            guard let id = FunctionSpace.builtins.resolve(namespace: namespace, localName: row.localName, arity: row.arity),
                  let declared = DeclaredSignatures.parsedArguments(namespace, row.localName, arity: row.arity) else {
                XCTFail(key); continue
            }
            guard case .arguments(let signature) = FunctionSpace.builtins.argumentPolicy(of: id) else {
                XCTFail("\(key) does not convert under 3.1"); continue
            }
            XCTAssertEqual("\(signature.parameters)", "\(declared.parameters)", key)
            if let id40 = FunctionSpace.builtins40.resolve(namespace: namespace, localName: row.localName, arity: row.arity),
               id40 == id {
                guard case .arguments(let s40) = FunctionSpace.builtins40.argumentPolicy(of: id40),
                      let declared40 = FunctionSignaturesFO40.signature("\(row.prefix):\(row.localName)", arity: row.arity)
                else { XCTFail("\(key): the 3.1 row does not convert under 4.0"); continue }
                XCTAssertEqual("\(s40.parameters)", "\(declared40.parameters)", key)
            }
            rows += 1
        }
        XCTAssertEqual(rows, 32)
        Self.check([
            ("array:get([1,2,3], xs:untypedAtomic('2'))", "OK 2"),
            ("array:get([1,2,3], 2.0)", "OK 2"),
            ("array:sort([], (), true#0)", "OK []"),
            ("array:fold-left([], 7, function($z) { $z + 1 })", "OK 7"),
            ("array:subarray([1,2,3], xs:untypedAtomic('2'))", "OK [2, 3]"),
        ], .xpath40)
    }
}
