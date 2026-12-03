// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import XCTest
import XDM

/// LAW L6 — the cold paths (docs/function-space-spec.md §6.7).
///
/// The point of one id space is that the dynamic routes see exactly
/// what the static route sees. `fn:function-lookup` and
/// `fn:function-available` do not exist in this engine at all today
/// (`XPST0017` at evaluation for both), so every law here is new
/// behaviour, and the ones named in `Corpus.sanctioned` are the only
/// cases in the whole corpus permitted to turn from an error into a
/// value.
final class DynamicPathTests: XCTestCase {

    /// Expected values are written as EXPRESSIONS evaluated the same
    /// way rather than as literal renderings: `Corpus.canonical` is a
    /// debugging spelling, not a contract, and a suite that hard-codes
    /// it fails the day somebody improves the rendering. `try value("3")`
    /// says "an xs:integer 3" without saying how one is printed.
    private func value(_ expression: String) throws -> String {
        Corpus.canonical(try XPathEvaluator.eval(
            try XPathParser.parse(expression, namespaces: Corpus.namespaces),
            XPathEnvironment()))
    }

    /// ▶ CORRECTION (C, 2026-08-19): the `function-available` laws
    /// below evaluate in a bare `XPathEnvironment()`, whose
    /// `staticNamespaces` defaults to `[:]`
    /// (`XPathEnvironment.swift:90`) — while the spec (§6.7) says
    /// `$name` is "resolved against `env.staticNamespaces`". Taken
    /// literally, `function-available('fn:abs')` is XTDE1400 in this
    /// environment: the prefix that resolves for every CALL in the
    /// same expression (the parser falls back to
    /// `Constructors.predeclaredNamespaces`, `Parser.swift:928`) is
    /// unbound for the function that asks about it.
    ///
    /// The laws are left asserting the FALLBACK, because that is the
    /// only reading under which `function-available('fn:abs')` and
    /// `fn:abs(1)` agree about what `fn:` means — but the spec has to
    /// say it. Filed as a spec finding (see the matching ▶ CORRECTION
    /// in §6.7); if C's reading is overturned, every law in this
    /// section needs `environment.staticNamespaces` populated instead,
    /// which is a two-line change here and a real decision there.
    private func valueInXSLTStaticContext(_ expression: String) throws -> String {
        var environment = XPathEnvironment()
        environment.staticNamespaces = Corpus.namespaces
        return Corpus.canonical(try XPathEvaluator.eval(
            try XPathParser.parse(expression, namespaces: Corpus.namespaces), environment))
    }

    /// The same question asked the other way: with the prefixes
    /// explicitly in the static context, the answer may not depend on
    /// which reading of §6.7 wins.
    func testFunctionAvailableAgreesWhetherOrNotThePrefixIsInTheStaticContext() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-available('fn:abs')"),
                       try valueInXSLTStaticContext("function-available('fn:abs')"))
    }

    private func run(_ body: String, document: String = "<d><i>1</i><i>2</i></d>") throws -> String {
        try Transformer.transform(stylesheet: Corpus.Sheet.wrap(body), document: document)
    }

    // MARK: - fn:function-lookup

    /// The same function the static reference names — asserted by
    /// CALLING both, because two items that merely agree about their
    /// name may still be two different closures.
    func testFunctionLookupFindsTheSameFunctionAsAStaticReference() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-lookup(xs:QName('fn:abs'), 1)(-3)"),
                       try value("abs#1(-3)"))
        XCTAssertEqual(try value("function-name(function-lookup(xs:QName('fn:abs'), 1))"),
                       try value("function-name(abs#1)"))
        XCTAssertEqual(try value("function-arity(function-lookup(xs:QName('fn:concat'), 3))"),
                       try value("3"))
    }

    /// A name that resolves to nothing is the EMPTY SEQUENCE, not an
    /// error (F&O §16.2.4). This is the one place the space's `resolve`
    /// returning nil is not a diagnostic.
    func testFunctionLookupOfAnUnknownNameIsEmpty() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-lookup(xs:QName('fn:no-such-function'), 1)"), try value("()"))
        XCTAssertEqual(try value("function-lookup(xs:QName('fn:abs'), 7)"), try value("()"))
    }

    /// A variadic id looked up at a concrete arity gives an item of
    /// THAT arity (docs/function-space-spec.md §6.1: "a named reference `concat#3` is an item
    /// of arity 3 whose id is `concat`'s").
    func testFunctionLookupOfAVariadicNameTakesTheArityAsked() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-lookup(xs:QName('fn:concat'), 2)('a', 'b')"),
                       try value("concat#2('a', 'b')"))
        XCTAssertEqual(try value("function-lookup(xs:QName('fn:concat'), 4)('a', 'b', 'c', 'd')"),
                       try value("concat('a', 'b', 'c', 'd')"))
    }

    /// Tier 2 is visible to the dynamic paths (XSLT 3.0 §3.11.3).
    func testFunctionLookupSeesAStylesheetFunction() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:inc"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="function-lookup(xs:QName('my:inc'), 1)(41)"/></xsl:template>
        """), "42")
    }

    // MARK: - fn:function-available

    func testFunctionAvailableAnswersForBuiltIns() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-available('fn:abs')"), try value("true()"))
        XCTAssertEqual(try value("function-available('fn:abs', 1)"), try value("true()"))
        XCTAssertEqual(try value("function-available('fn:abs', 7)"), try value("false()"))
        XCTAssertEqual(try value("function-available('fn:no-such-function')"), try value("false()"))
    }

    /// An unprefixed name is in `fn:` (docs/function-space-spec.md §6.7), the same default the
    /// parser applies to a call.
    func testAnUnprefixedNameIsInTheFunctionNamespace() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-available('abs')"), try value("true()"))
    }

    /// DECLARED but not implemented answers FALSE. `math:pi` has a row
    /// in the table and no implementation (docs/function-space-spec.md §3.2), and
    /// `function-available` asks what this processor can call, not what
    /// the table knows — otherwise a stylesheet's own availability
    /// guard would route it into an XPST0017 it was written to avoid.
    func testAnUnimplementedRowIsNotAvailable() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-available('math:pi')"), try value("false()"))
    }

    /// Not a QName, or a prefix bound to nothing: XTDE1400 (docs/function-space-spec.md §6.7).
    func testABadNameIsXTDE1400() throws {
        try pendingUntilD()
        for expression in ["function-available('not a qname')",
                           "function-available('nope:f')"] {
            XCTAssertThrowsError(try value(expression), expression) { error in
                XCTAssertEqual(Corpus.specCode(of: error), "XTDE1400", expression)
            }
        }
    }

    func testFunctionAvailableSeesAStylesheetFunctionByArity() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:one"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="function-available('my:one', 1)"/>/<xsl:value-of
            select="function-available('my:one', 2)"/>/<xsl:value-of
            select="function-available('my:undeclared')"/></xsl:template>
        """), "true/false/false")
    }

    // MARK: - Partial application and named references over the space

    func testPartialApplicationKeepsTheFunctionsIdentity() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-name(substring('abcdef', ?, 2))"),
                       try value("function-name(substring#3)"))
        XCTAssertEqual(try value("function-arity(substring('abcdef', ?, 2))"),
                       try value("1"))
        XCTAssertEqual(try value("substring('abcdef', ?, 2)(2)"), try value("'bc'"))
    }

    /// A partial application of a LOOKED-UP function — the two cold
    /// paths composed, which is where an id that was only half-carried
    /// shows up.
    func testAPartialApplicationOfALookedUpFunctionWorks() throws {
        try pendingUntilD()
        XCTAssertEqual(
            try value("let $f := function-lookup(xs:QName('fn:substring'), 3) "
                      + "return $f('abcdef', ?, 2)(2)"),
            try value("'bc'"))
    }

    /// A stylesheet function as a VALUE, passed to a built-in that
    /// invokes it. `my:f#1` is XPST0017 at evaluation today
    /// (`FunctionRegistry.functionItem` lets only fn:/map:/array:/xs:
    /// through), so tier 2 becoming referenceable is new behaviour.
    func testAStylesheetFunctionIsUsableAsAFunctionItem() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:double"><xsl:param name="n"/>
            <xsl:value-of select="$n * 2"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="string-join(for-each((1, 2, 3), my:double#1), ',')"/></xsl:template>
        """), "2,4,6")
    }
}
