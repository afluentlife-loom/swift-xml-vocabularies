import XCTest
import XDM
@testable import XQuery
import XQueryParser
import XSLT
@testable import XPath

/// plan-0135 (David, 2026-11-09, plan-0130 Q1): the engine owns its bindings.
/// A binding carries its declared SequenceType, read once at parse by the one
/// reader — a name that is no type is XPST0051 then, a syntax error XPST0003 —
/// and the engine applies it: spec:xpath-40#id-let-expressions “Let Expressions”, "its value is converted to
/// the declared type by applying the coercion rules"; XQuery 3.1 §3.12.1,
/// "if the value bound to the variable does not match the declared type
/// according to the rules for SequenceType matching, a type error is raised
/// [err:XPTY0004]"; XSLT 3.0 §10.3.2 and §10.3.3 for xsl:function.
final class OwnedBindingsTests: XCTestCase {

    static func module(_ text: String) -> String {
        do {
            let m = try XQueryReader.onParserStack { Result { try XQueryModule.compile(text, XQueryStaticContext()) } }.get()
            return "OK " + (try m.evaluate(XPathEnvironment())).map(\.stringValue).joined(separator: " ")
        } catch let e as XDMError {
            return "\(e.code)"
        } catch {
            return "\(error)"
        }
    }

    static let sheet = """
        <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform" \
        xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:f="urn:plan-0135" \
        xmlns:fn="http://www.w3.org/2005/xpath-functions" exclude-result-prefixes="#all">\
        <xsl:output method="text"/>BODY</xsl:stylesheet>
        """

    static func transform(_ body: String) -> String {
        do {
            return "OK " + (try Transformer.transform(stylesheet: sheet.replacingOccurrences(of: "BODY", with: body),
                                                      document: "<doc/>"))
        } catch let e as XDMError {
            return "\(e.code)"
        } catch {
            // an XSLTError or a parse diagnostic: its code, as it names it
            let text = "\(error)"
            for code in ["XPST0051", "XPST0003", "XTTE0570", "XTTE0590", "XTTE0600", "XTTE0780", "XPTY0004"]
            where text.contains(code) { return code }
            return text
        }
    }

    /// Every XPath 4.0 binding form refuses a declared type that names no
    /// type, when the expression is read: reached or not (the project's
    /// rule: errors caught at parse), and inside a map type. Until plan-0135
    /// the binding ran untyped (bindings40 dropped a type it could not read).
    func testAnUnknownTypeIsStaticAtEveryBinding() {
        let forms = ["let $x as T := 1 return $x", "for $x as T in 1 return $x",
                     "some $x as T in 1 satisfies true()", "every $x as T in 1 satisfies true()",
                     "for member $x as T in [1] return $x", "for key $x as T in map{1: 1} return $x",
                     "for value $x as T in map{1: 1} return $x"]
        for form in forms {
            for type in ["xs:nonesuch", "fn:nonesuch-record", "map(xs:string, xs:nonesuch)"] {
                let q = form.replacingOccurrences(of: "T", with: type)
                XCTAssertEqual(XPath40GapsTests.answer(q), "XPST0051", q)
                XCTAssertEqual(XPath40GapsTests.answer("if (false()) then (\(q)) else 2"), "XPST0051", q)
            }
        }
        // a syntax error is the parser's, and XPath 3.1 has no typed let
        XCTAssertEqual(XPath40GapsTests.answer("let $x as xs:integer+? := 1 return $x"), "XPST0003")
        XCTAssertEqual(XPath40GapsTests.answer("let $x as xs:integer := 1 return $x", .xpath31), "XPST0003")
    }

    /// The engine coerces a 4.0 binding: a let its value, a for, some or
    /// every each item; a record type labels the map or refuses it.
    func testTheEngineCoercesA40Binding() {
        XPath40GapsTests.check([
            ("let $x as xs:integer := xs:untypedAtomic('1') return $x", "OK 1"),
            ("let $x as xs:double := 1 return $x instance of xs:double", "OK true"),
            ("let $x as xs:integer := 'a' return $x", "XPTY0004"),
            ("for $x as xs:integer in (xs:untypedAtomic('1'), 2) return $x + 1", "OK 2 3"),
            ("for $x as xs:integer in (1, 'a') return $x", "XPTY0004"),
            ("some $x as xs:integer in xs:untypedAtomic('1') satisfies $x eq 1", "OK true"),
            ("every $x as xs:double in (1, 2) satisfies $x instance of xs:double", "OK true"),
            ("for member $x as xs:integer in [xs:untypedAtomic('1')] return $x", "OK 1"),
            ("for key $x as xs:string in map{xs:untypedAtomic('a'): 1} return $x instance of xs:string", "OK true"),
            ("for value $x as xs:integer in map{1: xs:untypedAtomic('7')} return $x", "OK 7"),
            ("let $r as fn:division-record := map{'quotient': 1} return 1", "XPTY0004"),
            ("let $r as fn:division-record := map{'quotient': 1, 'remainder': 0} return $r instance of fn:division-record",
             "OK true"),
        ])
        // the binding is the IR's own, not a call of an inline function
        guard let e = try? XPathExpression.compile("let $x as xs:integer := 1 return $x", language: .xpath40),
              case .let(let bindings, _) = e.body else { return XCTFail("not a let") }
        XCTAssertEqual(bindings.first.map { "\($0.type.map { "\($0)" } ?? "none")" },
                       "\(SequenceType(.atomic("integer")))")
        if case .dynamicCall = bindings[0].value { XCTFail("the value is still wrapped in a call") }
    }

    /// Not decided (plan-0100 Q2): a 4.0 let declared a map, array or function
    /// test is read (its names checked, above) and not coerced, as before.
    func testTheMapAndFunctionBindingsAreLeftAsTheyWere() {
        XPath40GapsTests.check([
            ("let $x as map(xs:string, xs:integer) := map{'a': xs:untypedAtomic('1')} return $x?a instance of xs:integer",
             "OK false"),
            ("let $f as function(xs:integer) as xs:integer := upper-case#1 return 1", "OK 1"),
        ])
    }

    /// XPath 4.0's coercion casts a map entry's and an array member's
    /// untypedAtomic (spec:xpath-40#id-coercion-rules “Coercion Rules”: "The coercion rules now apply recursively to the
    /// members of an array and the entries in a map"); 3.1 keeps it.
    func testA40MemberIsCoerced() {
        XPath40GapsTests.check([
            ("(function($x as map(xs:string, xs:integer)) { $x?a })(map{'a': xs:untypedAtomic('1')}) + 1", "OK 2"),
            ("(function() as array(xs:integer) { [xs:untypedAtomic('1')] })()?1 instance of xs:integer", "OK true"),
        ])
        XCTAssertEqual(XPath40GapsTests.answer(
            "(function($x as map(xs:string, xs:integer)) { $x })(map{'a': xs:untypedAtomic('1')})", .xpath31), "XPTY0004")
    }

    /// XQuery 3.1's typed bindings match, as before: a quantified one's
    /// type is now the binding's own, applied by the engine.
    func testXQuery31BindingsMatch() {
        XCTAssertEqual(Self.module("some $x as xs:integer in xs:untypedAtomic('1') satisfies true()"), "XPTY0004")
        XCTAssertEqual(Self.module("some $x as xs:integer in (1, 2) satisfies $x eq 2"), "OK true")
        XCTAssertEqual(Self.module("let $x as xs:double := 1 return $x"), "XPTY0004")
        XCTAssertEqual(Self.module("some $x as xs:nonesuch in 1 satisfies true()"), "XPST0051")
        XCTAssertEqual(Self.module("declare function local:f($x as xs:integer) { $x }; local:f(xs:untypedAtomic('1'))"),
                       "OK 1")
    }

    /// XSLT: an `as' naming no type is XPST0051 when the stylesheet
    /// compiles, reached or not; xsl:function's parameter types convert its
    /// arguments (XPTY0004) and its `as' its result (XTTE0780) — neither was
    /// applied until plan-0135.
    func testXSLTOwnsItsDeclaredTypes() {
        XCTAssertEqual(Self.transform(
            #"<xsl:template match="/"><xsl:variable name="x" as="xs:nonesuch" select="1"/><xsl:value-of select="$x"/></xsl:template>"#),
            "XPST0051")
        XCTAssertEqual(Self.transform(
            #"<xsl:template name="t"><xsl:param name="x" as="xs:nonesuch"/></xsl:template><xsl:template match="/">2</xsl:template>"#),
            "XPST0051")
        XCTAssertEqual(Self.transform(
            #"<xsl:function name="f:f"><xsl:param name="x" as="fn:division-record"/><xsl:sequence select="1"/></xsl:function><xsl:template match="/">2</xsl:template>"#),
            "XPST0051")
        let f = #"<xsl:function name="f:f" as="item()*"><xsl:param name="x" as="xs:integer"/><xsl:sequence select="$x"/></xsl:function>"#
        XCTAssertEqual(Self.transform(f + #"<xsl:template match="/"><xsl:value-of select="f:f(xs:untypedAtomic('2')) + 1"/></xsl:template>"#),
                       "OK 3")
        XCTAssertEqual(Self.transform(f + #"<xsl:template match="/"><xsl:value-of select="f:f('a')"/></xsl:template>"#),
                       "XPTY0004")
        let r = #"<xsl:function name="f:g" as="xs:integer"><xsl:param name="v"/><xsl:sequence select="$v"/></xsl:function>"#
        XCTAssertEqual(Self.transform(r + #"<xsl:template match="/"><xsl:value-of select="f:g('a')"/></xsl:template>"#),
                       "XTTE0780")
        XCTAssertEqual(Self.transform(r + #"<xsl:template match="/"><xsl:value-of select="f:g(xs:untypedAtomic('4')) + 1"/></xsl:template>"#),
                       "OK 5")
        XCTAssertEqual(Self.transform(
            #"<xsl:function name="f:h" as="xs:integer+?"><xsl:sequence select="1"/></xsl:function><xsl:template match="/">2</xsl:template>"#),
            "XPST0003")
    }
}
