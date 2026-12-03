import XCTest
import XDM
import XQuery
@testable import XPath

/// plan-0133 (David, 2026-11-09, replacing plan-0129 Q1 and folding in Q2): no
/// built-in reaches its body without its declared signature's conversion.
/// XPath 3.1 §3.1.5.1, "Each argument value is converted to the corresponding
/// parameter type in F's signature by applying the function conversion
/// rules"; spec:xpath-40#id-coercion-rules “Coercion Rules”, "The coercion rules are rules used to convert a
/// supplied value to a required type, for example when converting an argument
/// of a function call to the declared type of the function parameter".
final class CallBoundaryConversionTests: XCTestCase {

    static let prefixes = [fnNamespace: "fn", MapArrayLibrary.mapNamespace: "map",
                           MapArrayLibrary.arrayNamespace: "array", MathLibrary.namespace: "math",
                           Constructors.namespaceURI: "xs"]

    /// The rows no pinned specification declares at their arity (plan-0133
    /// S1): item()* at each parameter, there being no declared type. None
    /// since the CL export at f6b127b7 (cl plan-0218): plan-0133's eight —
    /// csv-to-arrays#1-2, jposition#1, sort-by#1, subsequence-where#1-3,
    /// array:sort-by#1 — are no longer rows of the emitted FunctionTable (cl
    /// plans 0180 and 0182 retired three functions, cl plan-0149 left out the
    /// arities no static context has).
    static let undeclared31: Set<String> = []

    /// The census, both spaces: every row in the fn:, map:, array:, math: and
    /// xs: namespaces converts by a declared signature of its arity — under
    /// 3.1 the one its table states (XSLT's, the emitted, F&O 3.1's, the
    /// constructor form), under 4.0 F&O 4.0's where it declares one — and only
    /// the listed rows declare none.
    func testNoRowReachesItsBodyUnconverted() {
        for (version, space) in [("3.1", FunctionSpace.builtins), ("4.0", FunctionSpace.builtins40)] {
            var undeclared: Set<String> = []
            for index in 0..<space.count {
                let name = space.namesColumn[index]
                guard let prefix = Self.prefixes[name.namespaceURI] else { continue }
                let id = FunctionID(raw: Int32(index))
                switch (space.aritiesColumn[index], space.argumentPolicy(of: id)) {
                case (.variadic, .variadicArguments):
                    continue
                case (.fixed(let arity), .arguments(let s)):
                    let key = "\(prefix):\(name.localName)#\(arity)"
                    XCTAssertEqual(s.parameters.count, arity, "\(version) \(key)")
                    if version == "4.0", space.tier(of: id) == .host || space.resolve(namespace: name.namespaceURI,
                            localName: name.localName, arity: arity) == id,
                       // the index as declared40 reads it: its xnode() read back as
                       // .xnode from the draft's text since cl plan-0355
                       let declared = Functions40.fo40Signature(prefix, name.localName, arity: arity) {
                        XCTAssertEqual("\(s.parameters)", "\(declared.parameters)",
                                       "\(version) \(key)")
                    }
                    if version == "3.1", prefix != "xs",
                       space.resolve(namespace: name.namespaceURI, localName: name.localName, arity: arity) == id,
                       DeclaredSignatures.parsedXSLT(name.localName, arity: arity) == nil,
                       !(index < FunctionSignatures.byID.count && FunctionSignatures.byID[index] != nil),
                       DeclaredSignatures.parsedArguments(name.namespaceURI, name.localName, arity: arity) == nil,
                       arity > 0 {
                        undeclared.insert(key)
                    }
                default:
                    XCTFail("\(version) \(name) row \(index): its policy is not its declared signature")
                }
            }
            if version == "3.1" { XCTAssertEqual(undeclared, Self.undeclared31) }
        }
    }

    /// S1's 236 known-bad cells (plan-0133/s0-classified.tsv), each now the
    /// spec's answer — the conversion's code, or the body's answer past a
    /// conversion that passes; CL at 60d59096 answers so at 232 of them, and
    /// otherwise at fn:all-equal#2 and fn:all-different#2 with a function item
    /// (CL FOCH0002, its collation first: the conversion of $values comes
    /// before the body, FOTY0013) and fn:parts-of-dateTime with an untypedAtomic
    /// or an untyped node (CL XPTY0004: the draft casts to the choice's first
    /// alternative that takes it, xs:dateTime).
    static let knownBad: [(id: String, language: XPathLanguage, query: String, answer: String)] = [
        ("xs:ENTITIES#1-p1-w", .xpath40, "xs:ENTITIES(1)", "XPTY0004"),
        ("xs:IDREFS#1-p1-w", .xpath40, "xs:IDREFS(1)", "XPTY0004"),
        ("xs:NMTOKENS#1-p1-w", .xpath40, "xs:NMTOKENS(1)", "XPTY0004"),
        ("fn:fold-left#3-p3-a-", .xpath40, "fn:fold-left(1, 1, function($p0) { 1 })", "OK 1"),
        ("fn:fold-right#3-p3-a-", .xpath40, "fn:fold-right(1, 1, function($p0) { 1 })", "OK 1"),
        ("fn:sort#3-p3-e", .xpath40, "fn:sort(1, 'a', ())", "FOCH0002"),
        ("fn:sort#3-p3-a-", .xpath40, "fn:sort(1, 'a', function() { 'a' })", "FOCH0002"),
        ("fn:xml-to-json#2-p2-e", .xpath40, "fn:xml-to-json(parse-xml('<a>1</a>')/a, ())", "FOJS0006"),
        ("array:get#2-p2-u", .xpath40, "array:get([], xs:untypedAtomic('1'))", "FOAY0001"),
        ("array:get#2-p2-n", .xpath40, "array:get([], parse-xml('<a>1</a>')/a)", "FOAY0001"),
        ("array:get#2-p2-w", .xpath40, "array:get([], 1.0)", "FOAY0001"),
        ("fn:char#1-p1-n", .xpath40, "fn:char(parse-xml('<a>a</a>')/a)", "FOCH0005"),
        ("fn:char#1-p1-f", .xpath40, "fn:char(abs#1)", "FOTY0013"),
        ("fn:graphemes#1-p1-w", .xpath40, "fn:graphemes(1)", "XPTY0004"),
        ("fn:graphemes#1-p1-f", .xpath40, "fn:graphemes(abs#1)", "FOTY0013"),
        ("fn:graphemes#1-p1-t", .xpath40, "fn:graphemes(('a', 'a'))", "XPTY0004"),
        ("fn:items-at#2-p2-u", .xpath40, "fn:items-at(1, xs:untypedAtomic('1'))", "OK 1"),
        ("fn:items-at#2-p2-n", .xpath40, "fn:items-at(1, parse-xml('<a>1</a>')/a)", "OK 1"),
        ("fn:items-at#2-p2-w", .xpath40, "fn:items-at(1, 1.0)", "OK 1"),
        ("fn:slice#2-p2-w", .xpath40, "fn:slice(1, 1.0)", "OK 1"),
        ("fn:slice#3-p2-w", .xpath40, "fn:slice(1, 1.0, 1)", "OK 1"),
        ("fn:slice#3-p3-w", .xpath40, "fn:slice(1, 1, 1.0)", "OK 1"),
        ("fn:slice#4-p2-w", .xpath40, "fn:slice(1, 1.0, 1, 1)", "OK 1"),
        ("fn:slice#4-p3-w", .xpath40, "fn:slice(1, 1, 1.0, 1)", "OK 1"),
        ("fn:slice#4-p4-w", .xpath40, "fn:slice(1, 1, 1, 1.0)", "OK 1"),
        ("fn:characters#1-p1-w", .xpath40, "fn:characters(1)", "XPTY0004"),
        ("fn:characters#1-p1-f", .xpath40, "fn:characters(abs#1)", "FOTY0013"),
        ("fn:characters#1-p1-t", .xpath40, "fn:characters(('a', 'a'))", "XPTY0004"),
        ("fn:round#2-p2-u", .xpath40, "fn:round(1, xs:untypedAtomic('1'))", "OK 1"),
        ("fn:round#2-p2-n", .xpath40, "fn:round(1, parse-xml('<a>1</a>')/a)", "OK 1"),
        ("fn:round#2-p2-w", .xpath40, "fn:round(1, 1.0)", "OK 1"),
        ("fn:round#3-p2-u", .xpath40, "fn:round(1, xs:untypedAtomic('1'), 'floor')", "OK 1"),
        ("fn:round#3-p2-n", .xpath40, "fn:round(1, parse-xml('<a>1</a>')/a, 'floor')", "OK 1"),
        ("fn:round#3-p2-w", .xpath40, "fn:round(1, 1.0, 'floor')", "OK 1"),
        ("fn:round-half-to-even#2-p2-u", .xpath40, "fn:round-half-to-even(1, xs:untypedAtomic('1'))", "OK 1"),
        ("fn:round-half-to-even#2-p2-n", .xpath40, "fn:round-half-to-even(1, parse-xml('<a>1</a>')/a)", "OK 1"),
        ("fn:round-half-to-even#2-p2-w", .xpath40, "fn:round-half-to-even(1, 1.0)", "OK 1"),
        ("fn:op#1-p1-f", .xpath40, "fn:op(abs#1)", "FOTY0013"),
        ("fn:partition#2-p2-a+", .xpath40, "fn:partition(1, function($p0, $p1, $p2, $p3) { true() })", "XPTY0004"),
        ("fn:all-equal#2-p1-f", .xpath40, "fn:all-equal(abs#1, 'a')", "FOTY0013"),
        ("fn:all-equal#2-p2-w", .xpath40, "fn:all-equal('a', 1)", "XPTY0004"),
        ("fn:all-equal#2-p2-f", .xpath40, "fn:all-equal('a', abs#1)", "FOTY0013"),
        ("fn:all-equal#2-p2-t", .xpath40, "fn:all-equal('a', ('a', 'a'))", "XPTY0004"),
        ("fn:all-different#2-p1-f", .xpath40, "fn:all-different(abs#1, 'a')", "FOTY0013"),
        ("fn:all-different#2-p2-w", .xpath40, "fn:all-different('a', 1)", "XPTY0004"),
        ("fn:all-different#2-p2-f", .xpath40, "fn:all-different('a', abs#1)", "FOTY0013"),
        ("fn:all-different#2-p2-t", .xpath40, "fn:all-different('a', ('a', 'a'))", "XPTY0004"),
        ("fn:duplicate-values#2-p1-f", .xpath40, "fn:duplicate-values(abs#1, 'a')", "FOTY0013"),
        ("fn:duplicate-values#2-p2-w", .xpath40, "fn:duplicate-values('a', 1)", "XPTY0004"),
        ("fn:duplicate-values#2-p2-f", .xpath40, "fn:duplicate-values('a', abs#1)", "FOTY0013"),
        ("fn:duplicate-values#2-p2-t", .xpath40, "fn:duplicate-values('a', ('a', 'a'))", "XPTY0004"),
        ("fn:hash#2-p2-w", .xpath40, "fn:hash('a', 1)", "XPTY0004"),
        ("fn:hash#2-p2-f", .xpath40, "fn:hash('a', abs#1)", "FOTY0013"),
        ("fn:hash#2-p2-t", .xpath40, "fn:hash('a', ('a', 'a'))", "XPTY0004"),
        ("fn:hash#3-p2-w", .xpath40, "fn:hash('a', 1, map{})", "XPTY0004"),
        ("fn:hash#3-p2-f", .xpath40, "fn:hash('a', abs#1, map{})", "FOTY0013"),
        ("fn:hash#3-p2-t", .xpath40, "fn:hash('a', ('a', 'a'), map{})", "XPTY0004"),
        ("fn:hash#3-p3-w", .xpath40, "fn:hash('a', 'a', 1)", "XPTY0004"),
        ("fn:hash#3-p3-t", .xpath40, "fn:hash('a', 'a', (map{}, map{}))", "XPTY0004"),
        ("fn:collation-available#1-p1-w", .xpath40, "fn:collation-available(1)", "XPTY0004"),
        ("fn:collation-available#1-p1-f", .xpath40, "fn:collation-available(abs#1)", "FOTY0013"),
        ("fn:collation-available#1-p1-e", .xpath40, "fn:collation-available(())", "XPTY0004"),
        ("fn:collation-available#1-p1-t", .xpath40, "fn:collation-available(('a', 'a'))", "XPTY0004"),
        ("fn:compare#3-p3-w", .xpath40, "fn:compare('a', 'a', 1)", "XPTY0004"),
        ("fn:compare#3-p3-f", .xpath40, "fn:compare('a', 'a', abs#1)", "FOTY0013"),
        ("fn:compare#3-p3-t", .xpath40, "fn:compare('a', 'a', ('a', 'a'))", "XPTY0004"),
        ("fn:sort-with#2-p2-a+", .xpath40, "fn:sort-with(1, function($p0, $p1, $p2) { 1 })", "XPTY0004"),
        ("fn:highest#2-p2-w", .xpath40, "fn:highest(1, 1)", "XPTY0004"),
        ("fn:highest#2-p2-f", .xpath40, "fn:highest(1, abs#1)", "FOTY0013"),
        ("fn:highest#2-p2-t", .xpath40, "fn:highest(1, ('a', 'a'))", "XPTY0004"),
        ("fn:highest#3-p2-w", .xpath40, "fn:highest(1, 1, function($p0) { 'a' })", "XPTY0004"),
        ("fn:highest#3-p2-f", .xpath40, "fn:highest(1, abs#1, function($p0) { 'a' })", "FOTY0013"),
        ("fn:highest#3-p2-t", .xpath40, "fn:highest(1, ('a', 'a'), function($p0) { 'a' })", "XPTY0004"),
        ("fn:highest#3-p3-w", .xpath40, "fn:highest(1, 'a', 1)", "XPTY0004"),
        ("fn:highest#3-p3-t", .xpath40, "fn:highest(1, 'a', (function($p0) { 'a' }, function($p0) { 'a' }))", "XPTY0004"),
        ("fn:highest#3-p3-a+", .xpath40, "fn:highest(1, 'a', function($p0, $p1) { 'a' })", "XPTY0004"),
        ("fn:lowest#2-p2-w", .xpath40, "fn:lowest(1, 1)", "XPTY0004"),
        ("fn:lowest#2-p2-f", .xpath40, "fn:lowest(1, abs#1)", "FOTY0013"),
        ("fn:lowest#2-p2-t", .xpath40, "fn:lowest(1, ('a', 'a'))", "XPTY0004"),
        ("fn:lowest#3-p2-w", .xpath40, "fn:lowest(1, 1, function($p0) { 'a' })", "XPTY0004"),
        ("fn:lowest#3-p2-f", .xpath40, "fn:lowest(1, abs#1, function($p0) { 'a' })", "FOTY0013"),
        ("fn:lowest#3-p2-t", .xpath40, "fn:lowest(1, ('a', 'a'), function($p0) { 'a' })", "XPTY0004"),
        ("fn:lowest#3-p3-w", .xpath40, "fn:lowest(1, 'a', 1)", "XPTY0004"),
        ("fn:lowest#3-p3-t", .xpath40, "fn:lowest(1, 'a', (function($p0) { 'a' }, function($p0) { 'a' }))", "XPTY0004"),
        ("fn:lowest#3-p3-a+", .xpath40, "fn:lowest(1, 'a', function($p0, $p1) { 'a' })", "XPTY0004"),
        ("fn:parse-integer#1-p1-w", .xpath40, "fn:parse-integer(1)", "XPTY0004"),
        ("fn:parse-integer#1-p1-f", .xpath40, "fn:parse-integer(abs#1)", "FOTY0013"),
        ("fn:parse-integer#1-p1-t", .xpath40, "fn:parse-integer(('a', 'a'))", "XPTY0004"),
        ("fn:parse-integer#2-p1-w", .xpath40, "fn:parse-integer(1, 1)", "XPTY0004"),
        ("fn:parse-integer#2-p1-f", .xpath40, "fn:parse-integer(abs#1, 1)", "FOTY0013"),
        ("fn:parse-integer#2-p1-t", .xpath40, "fn:parse-integer(('a', 'a'), 1)", "XPTY0004"),
        ("fn:parse-integer#2-p2-w", .xpath40, "fn:parse-integer('a', 1.0)", "FORG0011"),
        ("fn:pad-string#2-p1-f", .xpath40, "fn:pad-string(abs#1, 1)", "FOTY0013"),
        ("fn:pad-string#2-p1-t", .xpath40, "fn:pad-string(('a', 'a'), 1)", "XPTY0004"),
        ("fn:pad-string#2-p2-w", .xpath40, "fn:pad-string('a', 1.0)", "OK a"),
        ("fn:pad-string#2-p2-e", .xpath40, "fn:pad-string('a', ())", "XPTY0004"),
        ("fn:pad-string#3-p1-f", .xpath40, "fn:pad-string(abs#1, 1, map{})", "FOTY0013"),
        ("fn:pad-string#3-p1-t", .xpath40, "fn:pad-string(('a', 'a'), 1, map{})", "XPTY0004"),
        ("fn:pad-string#3-p2-w", .xpath40, "fn:pad-string('a', 1.0, map{})", "OK a"),
        ("fn:pad-string#3-p2-e", .xpath40, "fn:pad-string('a', (), map{})", "XPTY0004"),
        ("fn:pad-string#3-p3-w", .xpath40, "fn:pad-string('a', 1, 1)", "XPTY0004"),
        ("fn:pad-string#3-p3-t", .xpath40, "fn:pad-string('a', 1, (map{}, map{}))", "XPTY0004"),
        ("fn:index-of-substring#2-p1-w", .xpath40, "fn:index-of-substring(1, 'a')", "XPTY0004"),
        ("fn:index-of-substring#2-p1-f", .xpath40, "fn:index-of-substring(abs#1, 'a')", "FOTY0013"),
        ("fn:index-of-substring#2-p1-t", .xpath40, "fn:index-of-substring(('a', 'a'), 'a')", "XPTY0004"),
        ("fn:index-of-substring#2-p2-w", .xpath40, "fn:index-of-substring('a', 1)", "XPTY0004"),
        ("fn:index-of-substring#2-p2-f", .xpath40, "fn:index-of-substring('a', abs#1)", "FOTY0013"),
        ("fn:index-of-substring#2-p2-t", .xpath40, "fn:index-of-substring('a', ('a', 'a'))", "XPTY0004"),
        ("fn:trim-space#1-p1-f", .xpath40, "fn:trim-space(abs#1)", "FOTY0013"),
        ("fn:trim-space#1-p1-t", .xpath40, "fn:trim-space(('a', 'a'))", "XPTY0004"),
        ("fn:trim-space#2-p1-f", .xpath40, "fn:trim-space(abs#1, map{})", "FOTY0013"),
        ("fn:trim-space#2-p1-t", .xpath40, "fn:trim-space(('a', 'a'), map{})", "XPTY0004"),
        ("fn:trim-space#2-p2-w", .xpath40, "fn:trim-space('a', 1)", "XPTY0004"),
        ("fn:trim-space#2-p2-t", .xpath40, "fn:trim-space('a', (map{}, map{}))", "XPTY0004"),
        ("fn:substring-before-last#2-p1-w", .xpath40, "fn:substring-before-last(1, 'a')", "XPTY0004"),
        ("fn:substring-before-last#2-p1-f", .xpath40, "fn:substring-before-last(abs#1, 'a')", "FOTY0013"),
        ("fn:substring-before-last#2-p1-t", .xpath40, "fn:substring-before-last(('a', 'a'), 'a')", "XPTY0004"),
        ("fn:substring-before-last#2-p2-w", .xpath40, "fn:substring-before-last('a', 1)", "XPTY0004"),
        ("fn:substring-before-last#2-p2-f", .xpath40, "fn:substring-before-last('a', abs#1)", "FOTY0013"),
        ("fn:substring-before-last#2-p2-t", .xpath40, "fn:substring-before-last('a', ('a', 'a'))", "XPTY0004"),
        ("fn:substring-before-last#3-p1-w", .xpath40, "fn:substring-before-last(1, 'a', 'a')", "XPTY0004"),
        ("fn:substring-before-last#3-p1-f", .xpath40, "fn:substring-before-last(abs#1, 'a', 'a')", "FOTY0013"),
        ("fn:substring-before-last#3-p1-t", .xpath40, "fn:substring-before-last(('a', 'a'), 'a', 'a')", "XPTY0004"),
        ("fn:substring-before-last#3-p2-w", .xpath40, "fn:substring-before-last('a', 1, 'a')", "XPTY0004"),
        ("fn:substring-before-last#3-p2-f", .xpath40, "fn:substring-before-last('a', abs#1, 'a')", "FOTY0013"),
        ("fn:substring-before-last#3-p2-t", .xpath40, "fn:substring-before-last('a', ('a', 'a'), 'a')", "XPTY0004"),
        ("fn:substring-before-last#3-p3-w", .xpath40, "fn:substring-before-last('a', 'a', 1)", "XPTY0004"),
        ("fn:substring-before-last#3-p3-f", .xpath40, "fn:substring-before-last('a', 'a', abs#1)", "FOTY0013"),
        ("fn:substring-before-last#3-p3-t", .xpath40, "fn:substring-before-last('a', 'a', ('a', 'a'))", "XPTY0004"),
        ("fn:substring-after-last#2-p1-w", .xpath40, "fn:substring-after-last(1, 'a')", "XPTY0004"),
        ("fn:substring-after-last#2-p1-f", .xpath40, "fn:substring-after-last(abs#1, 'a')", "FOTY0013"),
        ("fn:substring-after-last#2-p1-t", .xpath40, "fn:substring-after-last(('a', 'a'), 'a')", "XPTY0004"),
        ("fn:substring-after-last#2-p2-w", .xpath40, "fn:substring-after-last('a', 1)", "XPTY0004"),
        ("fn:substring-after-last#2-p2-f", .xpath40, "fn:substring-after-last('a', abs#1)", "FOTY0013"),
        ("fn:substring-after-last#2-p2-t", .xpath40, "fn:substring-after-last('a', ('a', 'a'))", "XPTY0004"),
        ("fn:substring-after-last#3-p1-w", .xpath40, "fn:substring-after-last(1, 'a', 'a')", "XPTY0004"),
        ("fn:substring-after-last#3-p1-f", .xpath40, "fn:substring-after-last(abs#1, 'a', 'a')", "FOTY0013"),
        ("fn:substring-after-last#3-p1-t", .xpath40, "fn:substring-after-last(('a', 'a'), 'a', 'a')", "XPTY0004"),
        ("fn:substring-after-last#3-p2-w", .xpath40, "fn:substring-after-last('a', 1, 'a')", "XPTY0004"),
        ("fn:substring-after-last#3-p2-f", .xpath40, "fn:substring-after-last('a', abs#1, 'a')", "FOTY0013"),
        ("fn:substring-after-last#3-p2-t", .xpath40, "fn:substring-after-last('a', ('a', 'a'), 'a')", "XPTY0004"),
        ("fn:substring-after-last#3-p3-w", .xpath40, "fn:substring-after-last('a', 'a', 1)", "XPTY0004"),
        ("fn:substring-after-last#3-p3-f", .xpath40, "fn:substring-after-last('a', 'a', abs#1)", "FOTY0013"),
        ("fn:substring-after-last#3-p3-t", .xpath40, "fn:substring-after-last('a', 'a', ('a', 'a'))", "XPTY0004"),
        ("fn:expanded-QName#1-p1-u", .xpath40, "fn:expanded-QName(xs:untypedAtomic('xs:a'))", "XPTY0117"),
        ("fn:expanded-QName#1-p1-n", .xpath40, "fn:expanded-QName(parse-xml('<a>xs:a</a>')/a)", "XPTY0117"),
        ("fn:parse-QName#1-p1-w", .xpath40, "fn:parse-QName(1)", "XPTY0004"),
        ("fn:parse-QName#1-p1-f", .xpath40, "fn:parse-QName(abs#1)", "FOTY0013"),
        ("fn:parse-QName#1-p1-t", .xpath40, "fn:parse-QName(('a', 'a'))", "XPTY0004"),
        ("fn:seconds#1-p1-u", .xpath40, "fn:seconds(xs:untypedAtomic('1.5'))", "OK PT1.5S"),
        ("fn:seconds#1-p1-n", .xpath40, "fn:seconds(parse-xml('<a>1.5</a>')/a)", "OK PT1.5S"),
        ("fn:seconds#1-p1-w", .xpath40, "fn:seconds(1e0)", "OK PT1S"),
        ("fn:unix-dateTime#1-p1-w", .xpath40, "fn:unix-dateTime(1.0)", "OK 1970-01-01T00:00:00.001Z"),
        ("map:build#4-p4-w", .xpath40, "map:build(1, function($p0, $p1) { 'a' }, function($p0, $p1) { 1 }, 1)", "XPTY0004"),
        ("map:build#4-p4-t", .xpath40, "map:build(1, function($p0, $p1) { 'a' }, function($p0, $p1) { 1 }, (map{}, map{}))", "XPTY0004"),
        ("map:merge#2-p2-w", .xpath40, "map:merge(map{}, 1)", "XPTY0004"),
        ("map:merge#2-p2-t", .xpath40, "map:merge(map{}, (map{}, map{}))", "XPTY0004"),
        ("map:filter#2-p2-a+", .xpath40, "map:filter(map{}, function($p0, $p1, $p2, $p3) { true() })", "XPTY0004"),
        ("map:for-each#2-p2-a+", .xpath40, "map:for-each(map{}, function($p0, $p1, $p2, $p3) { 1 })", "XPTY0004"),
        ("array:slice#2-p2-w", .xpath40, "array:slice([], 1.0)", "OK []"),
        ("array:slice#3-p2-w", .xpath40, "array:slice([], 1.0, 1)", "OK []"),
        ("array:slice#3-p3-w", .xpath40, "array:slice([], 1, 1.0)", "OK []"),
        ("array:slice#4-p2-w", .xpath40, "array:slice([], 1.0, 1, 1)", "OK []"),
        ("array:slice#4-p3-w", .xpath40, "array:slice([], 1, 1.0, 1)", "OK []"),
        ("array:slice#4-p4-w", .xpath40, "array:slice([], 1, 1, 1.0)", "OK []"),
        ("array:index-where#2-p2-a+", .xpath40, "array:index-where([], function($p0, $p1, $p2) { true() })", "XPTY0004"),
        ("array:index-of#3-p3-w", .xpath40, "array:index-of([], 1, 1)", "XPTY0004"),
        ("array:index-of#3-p3-f", .xpath40, "array:index-of([], 1, abs#1)", "FOTY0013"),
        ("array:index-of#3-p3-t", .xpath40, "array:index-of([], 1, ('a', 'a'))", "XPTY0004"),
        ("array:sort-with#2-p2-a+", .xpath40, "array:sort-with([], function($p0, $p1, $p2) { 1 })", "XPTY0004"),
        ("array:get#3-p2-w", .xpath40, "array:get([], 1.0, 1)", "OK 1"),
        ("array:for-each#2-p2-a+", .xpath40, "array:for-each([], function($p0, $p1, $p2) { 1 })", "XPTY0004"),
        ("array:filter#2-p2-a+", .xpath40, "array:filter([], function($p0, $p1, $p2) { true() })", "XPTY0004"),
        ("fn:deep-equal#3-p3-t", .xpath40, "fn:deep-equal(1, 1, ('a', 'a'))", "XPTY0004"),
        ("fn:year-from-dateTime#1-p1-u", .xpath40, "fn:year-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 2020"),
        ("fn:year-from-dateTime#1-p1-n", .xpath40, "fn:year-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 2020"),
        ("fn:month-from-dateTime#1-p1-u", .xpath40, "fn:month-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 1"),
        ("fn:month-from-dateTime#1-p1-n", .xpath40, "fn:month-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 1"),
        ("fn:day-from-dateTime#1-p1-u", .xpath40, "fn:day-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 2"),
        ("fn:day-from-dateTime#1-p1-n", .xpath40, "fn:day-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 2"),
        ("fn:hours-from-dateTime#1-p1-u", .xpath40, "fn:hours-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 3"),
        ("fn:hours-from-dateTime#1-p1-n", .xpath40, "fn:hours-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 3"),
        ("fn:minutes-from-dateTime#1-p1-u", .xpath40, "fn:minutes-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 4"),
        ("fn:minutes-from-dateTime#1-p1-n", .xpath40, "fn:minutes-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 4"),
        ("fn:seconds-from-dateTime#1-p1-u", .xpath40, "fn:seconds-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK 5"),
        ("fn:seconds-from-dateTime#1-p1-n", .xpath40, "fn:seconds-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK 5"),
        ("fn:timezone-from-dateTime#1-p1-u", .xpath40, "fn:timezone-from-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK "),
        ("fn:timezone-from-dateTime#1-p1-n", .xpath40, "fn:timezone-from-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK "),
        ("fn:parts-of-dateTime#1-p1-u", .xpath40, "fn:parts-of-dateTime(xs:untypedAtomic('2020-01-02T03:04:05'))", "OK (function item)"),
        ("fn:parts-of-dateTime#1-p1-n", .xpath40, "fn:parts-of-dateTime(parse-xml('<a>2020-01-02T03:04:05</a>')/a)", "OK (function item)"),
        ("fn:build-dateTime#1-p1-w", .xpath40, "fn:build-dateTime(1)", "XPTY0004"),
        ("fn:build-dateTime#1-p1-t", .xpath40, "fn:build-dateTime((map{}, map{}))", "XPTY0004"),
        ("fn:divide-decimals#3-p3-w", .xpath40, "fn:divide-decimals(1.5, 1.5, 1.0)", "OK (function item)"),
        ("fn:decode-from-uri#1-p1-w", .xpath40, "fn:decode-from-uri(1)", "XPTY0004"),
        ("fn:decode-from-uri#1-p1-f", .xpath40, "fn:decode-from-uri(abs#1)", "FOTY0013"),
        ("fn:decode-from-uri#1-p1-t", .xpath40, "fn:decode-from-uri(('a', 'a'))", "XPTY0004"),
        ("fn:parse-uri#1-p1-w", .xpath40, "fn:parse-uri(1)", "XPTY0004"),
        ("fn:parse-uri#1-p1-f", .xpath40, "fn:parse-uri(abs#1)", "FOTY0013"),
        ("fn:parse-uri#1-p1-t", .xpath40, "fn:parse-uri(('a', 'a'))", "XPTY0004"),
        ("fn:parse-uri#2-p1-w", .xpath40, "fn:parse-uri(1, map{})", "XPTY0004"),
        ("fn:parse-uri#2-p1-f", .xpath40, "fn:parse-uri(abs#1, map{})", "FOTY0013"),
        ("fn:parse-uri#2-p1-t", .xpath40, "fn:parse-uri(('a', 'a'), map{})", "XPTY0004"),
        ("fn:parse-csv#1-p1-w", .xpath40, "fn:parse-csv(1)", "XPTY0004"),
        ("fn:parse-csv#1-p1-f", .xpath40, "fn:parse-csv(abs#1)", "FOTY0013"),
        ("fn:parse-csv#1-p1-t", .xpath40, "fn:parse-csv(('a', 'a'))", "XPTY0004"),
        ("fn:parse-csv#2-p1-w", .xpath40, "fn:parse-csv(1, map{})", "XPTY0004"),
        ("fn:parse-csv#2-p1-f", .xpath40, "fn:parse-csv(abs#1, map{})", "FOTY0013"),
        ("fn:parse-csv#2-p1-t", .xpath40, "fn:parse-csv(('a', 'a'), map{})", "XPTY0004"),
        ("fn:csv-to-xml#1-p1-w", .xpath40, "fn:csv-to-xml(1)", "XPTY0004"),
        ("fn:csv-to-xml#1-p1-f", .xpath40, "fn:csv-to-xml(abs#1)", "FOTY0013"),
        ("fn:csv-to-xml#1-p1-t", .xpath40, "fn:csv-to-xml(('a', 'a'))", "XPTY0004"),
        ("fn:csv-to-xml#2-p1-w", .xpath40, "fn:csv-to-xml(1, map{})", "XPTY0004"),
        ("fn:csv-to-xml#2-p1-f", .xpath40, "fn:csv-to-xml(abs#1, map{})", "FOTY0013"),
        ("fn:csv-to-xml#2-p1-t", .xpath40, "fn:csv-to-xml(('a', 'a'), map{})", "XPTY0004"),
        ("fn:replace#4-p3-t", .xpath40, "fn:replace('a', 'a', ('a', 'a'), 'a')", "XPTY0004"),
        ("fn:min#2-p1-f", .xpath40, "fn:min(abs#1, 'a')", "FOTY0013"),
        ("fn:min#2-p2-w", .xpath40, "fn:min('a', 1)", "XPTY0004"),
        ("fn:min#2-p2-f", .xpath40, "fn:min('a', abs#1)", "FOTY0013"),
        ("fn:min#2-p2-t", .xpath40, "fn:min('a', ('a', 'a'))", "XPTY0004"),
        ("fn:max#2-p1-f", .xpath40, "fn:max(abs#1, 'a')", "FOTY0013"),
        ("fn:max#2-p2-w", .xpath40, "fn:max('a', 1)", "XPTY0004"),
        ("fn:max#2-p2-f", .xpath40, "fn:max('a', abs#1)", "FOTY0013"),
        ("fn:max#2-p2-t", .xpath40, "fn:max('a', ('a', 'a'))", "XPTY0004"),
        ("fn:remove#2-p2-t", .xpath40, "fn:remove(1, (1, 1))", "OK "),
        ("array:sort#3-p3-w", .xpath40, "array:sort([], 'a', 1)", "XPTY0004"),
        ("array:sort#3-p3-t", .xpath40, "array:sort([], 'a', (function($p0) { 'a' }, function($p0) { 'a' }))", "XPTY0004"),
        ("array:subarray#3-p3-e", .xpath40, "array:subarray([], 1, ())", "OK []"),
        ("pa-bound-wrong", .xpath31, "let $f := substring(?, 'x') return 1", "XPTY0004"),
        ("pa-bound-wrong", .xpath40, "let $f := substring(?, 'x') return 1", "XPTY0004"),
        ("pa-array-get-untyped", .xpath40, "let $f := array:get(?, xs:untypedAtomic('2')) return $f([1,2,3])", "OK 2"),
        ("pa-array-get-wrong", .xpath31, "let $f := array:get(?, 'x') return 1", "XPTY0004"),
        ("pa-array-get-wrong", .xpath40, "let $f := array:get(?, 'x') return 1", "XPTY0004"),
        ("pa-math-pow-wrong", .xpath31, "let $f := math:pow(?, 'x') return 1", "XPTY0004"),
        ("pa-math-pow-wrong", .xpath40, "let $f := math:pow(?, 'x') return 1", "XPTY0004"),
        ("dyn-apply-get-untyped", .xpath40, "fn:apply(array:get#2, [[1,2,3], xs:untypedAtomic('2')])", "OK 2"),
        ("array-call-decimal", .xpath40, "['a','b'](1.0)", "OK a"),
    ]

    func testTheKnownBadCellsAnswerTheSpec() {
        for cell in Self.knownBad {
            XCTAssertEqual(XPath40GapsTests.answer(cell.query, cell.language), cell.answer, "\(cell.id) \(cell.query)")
        }
    }

    /// Partial application converts its fixed arguments when it is applied
    /// (XPath 3.1 §3.1.5.1; 4.0 spec:xpath-40#id-partial-function-application “Partial Function Application”: "This may result in an error being
    /// raised"), by a static call and by a dynamic one of a built-in's
    /// function item, at both versions; the item it makes converts the rest
    /// when called.
    func testPartialApplicationConvertsItsFixedArguments() {
        for language in [XPathLanguage.xpath31, .xpath40] {
            XPath40GapsTests.check([
                ("let $f := substring(?, 'x') return 1", "XPTY0004"),
                ("let $f := array:get(?, 'x') return 1", "XPTY0004"),
                ("let $f := math:pow(?, 'x') return 1", "XPTY0004"),
                ("let $f := substring#2(?, 'x') return 1", "XPTY0004"),
                ("let $f := substring(?, xs:untypedAtomic('2')) return $f('abcd')", "OK bcd"),
                ("let $f := array:get(?, xs:untypedAtomic('2')) return $f([1,2,3])", "OK 2"),
                ("let $f := substring#2(?, xs:untypedAtomic('2')) return $f('abcd')", "OK bcd"),
                ("let $f := substring(?, 2) return $f(xs:untypedAtomic('abcd'))", "OK bcd"),
                ("let $f := substring(?, 2) return $f(1)", "XPTY0004"),
            ], language)
        }
    }

    /// An array or a map called as a function converts its argument as the
    /// function it is (XPath 3.1 §2.5.5.7: function(xs:integer) as item()*,
    /// function(xs:anyAtomicType) as item()*).
    func testAnArrayOrAMapCalledAsAFunctionConvertsItsKey() {
        for language in [XPathLanguage.xpath31, .xpath40] {
            XPath40GapsTests.check([
                ("['a','b'](xs:untypedAtomic('1'))", "OK a"),
                ("['a','b'](parse-xml('<a>2</a>')/a)", "OK b"),
                ("['a','b'](1e0)", "XPTY0004"),
                ("['a','b'](())", "XPTY0004"),
                ("['a','b']((1,2))", "XPTY0004"),
                ("['a','b'](abs#1)", "FOTY0013"),
                ("map{'1':'x'}(xs:untypedAtomic('1'))", "OK x"),
                ("map{1:'x'}(abs#1)", "FOTY0013"),
                ("map{1:'x'}(())", "XPTY0004"),
            ], language)
        }
        // a whole decimal is relabeled an xs:integer under 4.0 (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”), not 3.1
        XCTAssertEqual(XPath40GapsTests.answer("['a','b'](1.0)", .xpath40), "OK a")
        XCTAssertEqual(XPath40GapsTests.answer("['a','b'](1.0)", .xpath31), "XPTY0004")
    }

    /// The identity is not done (plan-0133 D3 f): a parameter declared item()*
    /// takes the value as it is, and at a built-in's boundary a function of
    /// the arity of a function(item()*, …) as item()* parameter is given as
    /// it is — its own signature kept — where a host's or an xsl:function's
    /// still wraps it (its body can ask the item's type). A narrower function
    /// type still wraps, and under 4.0 a function of lower arity is wrapped to
    /// ignore the rest (spec:xpath-40#id-function-coercion “Function Coercion”).
    func testTheIdentityConversionIsElided() throws {
        let name = QName(localName: "f")
        let own = FunctionSignature(parameters: [SequenceType(.atomic("integer"))], result: SequenceType(.atomic("integer")))
        let f = XDMFunction(name: name, arity: 1, declaredSignature: own, apply: { $0[0] })
        let any = SequenceType(.anyItem, .zeroOrMore)
        let identity = SequenceType(.function(.typed(parameters: [any], result: any)))
        func signature(_ item: Item) -> String {
            guard case .function(let g) = item else { return "not a function" }
            return "\((g.declaredSignature as? FunctionSignature).map { "\($0.parameters)" } ?? "none")"
        }
        for space in [FunctionSpace.builtins, .builtins40] {
            let atBuiltin = try Coercion.convert([[.function(f)]], to: FunctionSignature(parameters: [identity], result: any),
                                                 function: name, in: space, atBuiltin: true)
            XCTAssertEqual(signature(atBuiltin[0][0]), "\(own.parameters)")
            let atHost = try Coercion.convert([.function(f)], to: identity, function: name, position: 1, in: space)
            XCTAssertEqual(signature(atHost[0]), "\([any])")
            let narrower = SequenceType(.function(.typed(parameters: [SequenceType(.atomic("integer"))], result: any)))
            let wrapped = try Coercion.convert([[.function(f)]], to: FunctionSignature(parameters: [narrower], result: any),
                                               function: name, in: space, atBuiltin: true)
            XCTAssertEqual(signature(wrapped[0][0]), "\([SequenceType(.atomic("integer"))])")
            let value: XDMSequence = [.atomic(.number(.integer(1))), .atomic(.string("x"))]
            XCTAssertEqual(try Coercion.convert([value], to: FunctionSignature(parameters: [any], result: any),
                                                function: name, in: space).first?.count, 2)
        }
        XPath40GapsTests.check([
            ("array:fold-left([1,2,3], 0, function($a, $m) { $a + $m })", "OK 6"),
            ("array:fold-left([1,2,3], 0, function($a as xs:integer, $m as xs:integer) as xs:integer { $a + $m })", "OK 6"),
            ("filter((1,2), true#0)", "OK 1 2"),
            ("array:filter([1,2], true#0)", "OK [1, 2]"),
        ])
        XCTAssertEqual(XPath40GapsTests.answer("filter((1,2), true#0)", .xpath31), "XPTY0004")
    }

    /// Plan-0129 Q1, decided: array:get#2 and map:get#2, the 3.1 rows 4.0
    /// reaches as they are, convert by F&O 4.0's declared types, as CL answers.
    func testTheGetRowsConvertUnder40() {
        XPath40GapsTests.check([
            ("array:get([1,2,3], xs:untypedAtomic('2'))", "OK 2"),
            ("array:get([1,2,3], 2.0)", "OK 2"),
            ("array:get([1,2,3], parse-xml('<e>2</e>')/e)", "OK 2"),
            ("map:get(map{'2': 'x'}, xs:untypedAtomic('2'))", "OK x"),
            // not CL's: atomizing a function item is FOTY0013 (CL drops it)
            ("map:remove(map{'2': 'two'}, abs#1)", "FOTY0013"),
            ("map:contains(map{'2': 'two'}, abs#1)", "FOTY0013"),
        ])
    }

    /// fn:concat converts each argument by its variadic rule: F&O 3.1's
    /// xs:anyAtomicType? (two items XPTY0004), F&O 4.0's xs:anyAtomicType*.
    func testConcatConvertsEachArgument() {
        XCTAssertEqual(XPath40GapsTests.answer("concat('a', ('b','c'))", .xpath31), "XPTY0004")
        XCTAssertEqual(XPath40GapsTests.answer("concat('a', ('b','c'))", .xpath40), "OK abc")
        for language in [XPathLanguage.xpath31, .xpath40] {
            XCTAssertEqual(XPath40GapsTests.answer("concat('a', abs#1)", language), "FOTY0013")
            XCTAssertEqual(XPath40GapsTests.answer("concat('a', parse-xml('<a>b</a>')/a)", language), "OK ab")
        }
    }
}
