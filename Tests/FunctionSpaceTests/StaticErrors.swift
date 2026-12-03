// LAW-STATUS: pending
import XCTest
import XDM
@testable import XPath
@testable import XSLT

/// LAW L2 — the errors that move from evaluation to parse (docs/function-space-spec.md §6.6).
///
/// Asserted on the CODE and the SPAN, never on the prose (brief §6.1).
/// A message is a presentation decision and will be re-worded; a code
/// is the contract with every caller, and a span is the contract with
/// every editor.
///
/// Spans are compared as UTF-16 offsets (what `SourceSpan` reports,
/// `Lexer.swift:170`) against the offsets of a substring of the source,
/// so each law reads as "the span covers exactly this text". Every
/// expression here is ASCII, which is what lets the two agree.
final class StaticErrorTests: XCTestCase {

    // MARK: - Helpers

    /// Parse, expecting a `ParseDiagnostic`.
    private func diagnostic(_ expression: String,
                            namespaces: [String: String] = Corpus.namespaces,
                            file: StaticString = #filePath, line: UInt = #line)
        -> ParseDiagnostic? {
        do {
            _ = try XPathParser.parse(expression, namespaces: namespaces)
            XCTFail("`\(expression)` parsed without a diagnostic", file: file, line: line)
            return nil
        } catch let diagnostic as ParseDiagnostic {
            return diagnostic
        } catch {
            XCTFail("`\(expression)` failed with \(type(of: error)) — \(error); "
                    + "a static function error must arrive as a ParseDiagnostic so that "
                    + "the recovering parser can collect it", file: file, line: line)
            return nil
        }
    }

    /// The span of `text` inside `source`, as the lexer would report it.
    private func span(of text: String, in source: String,
                      file: StaticString = #filePath, line: UInt = #line) -> SourceSpan? {
        guard let range = source.range(of: text) else {
            XCTFail("`\(text)` does not occur in `\(source)`", file: file, line: line)
            return nil
        }
        return SourceSpan(start: source.distance(from: source.startIndex,
                                                 to: range.lowerBound),
                          end: source.distance(from: source.startIndex, to: range.upperBound))
    }

    private func assertStatic(_ expression: String, code: String, covers text: String,
                              namespaces: [String: String] = Corpus.namespaces,
                              file: StaticString = #filePath, line: UInt = #line) {
        guard let diagnostic = diagnostic(expression, namespaces: namespaces,
                                          file: file, line: line) else { return }
        XCTAssertEqual(diagnostic.code.value, code, "`\(expression)`", file: file, line: line)
        guard let expected = span(of: text, in: expression, file: file, line: line) else { return }
        XCTAssertEqual(diagnostic.span, expected,
                       "`\(expression)`: the span should cover `\(text)`, and covers "
                       + "`\(Self.text(of: diagnostic.span, in: expression))`",
                       file: file, line: line)
    }

    private static func text(of span: SourceSpan, in source: String) -> String {
        let characters = Array(source)
        guard span.start >= 0, span.end <= characters.count, span.start <= span.end
        else { return "<span \(span.start)…\(span.end) outside the source>" }
        return String(characters[span.start..<span.end])
    }

    // MARK: - XPST0017: the name

    func testAnUnknownFunctionNameIsAStaticErrorSpanningTheName() throws {
        try pendingUntilD()
        // Today this parses cleanly and fails at evaluation, which is
        // the whole reason for the arc.
        assertStatic("no-such-function(1)", code: "XPST0017", covers: "no-such-function")
        assertStatic("fn:substrin('abc', 1)", code: "XPST0017", covers: "fn:substrin")
        assertStatic("Q{http://www.w3.org/2005/xpath-functions}substrin('a', 1)",
                     code: "XPST0017",
                     covers: "Q{http://www.w3.org/2005/xpath-functions}substrin")
    }

    func testAnUnknownNameInAReferenceIsAStaticError() throws {
        try pendingUntilD()
        assertStatic("no-such-function#1", code: "XPST0017", covers: "no-such-function")
    }

    /// A name outside every known namespace. XSLT 3.0 §3.9.1 makes
    /// this static when 1.0 behaviour is off, and the engine has no
    /// 1.0 behaviour (docs/function-space-spec.md §1, F11) — so there is no fallback binding
    /// to defer to.
    func testAnUnregisteredHostNamespaceNameIsAStaticError() throws {
        try pendingUntilD()
        assertStatic("my:not-registered(1)", code: "XPST0017", covers: "my:not-registered")
    }

    // MARK: - XPST0017: the arity

    func testTooManyArgumentsIsAStaticErrorSpanningTheWholeCall() throws {
        try pendingUntilD()
        assertStatic("count(1, 2, 3)", code: "XPST0017", covers: "count(1, 2, 3)")
    }

    func testTooFewArgumentsIsAStaticErrorSpanningTheWholeCall() throws {
        try pendingUntilD()
        assertStatic("substring('abc')", code: "XPST0017", covers: "substring('abc')")
    }

    /// The `expected` field is what an editor offers as the fix, and
    /// the spec (§6.6) fills it from `arities(of:)` — the spellings
    /// that DO exist. Phase 2's trie fills the same field for the
    /// unknown-NAME case; this law fixes the shape now so that
    /// completions land in a place already tested.
    func testAWrongArityDiagnosticOffersTheAritiesThatExist() throws {
        try pendingUntilD()
        guard let diagnostic = diagnostic("substring('abc')") else { return }
        XCTAssertEqual(Set(diagnostic.expected), ["fn:substring#2", "fn:substring#3"])
    }

    func testAWrongArityReferenceIsAStaticError() throws {
        try pendingUntilD()
        assertStatic("abs#7", code: "XPST0017", covers: "abs#7")
    }

    /// A variadic id accepts anything from its minimum up, and refuses
    /// below it (docs/function-space-spec.md §4.3, §6.1). `fn:concat` is the engine's only
    /// variadic name, and its minimum is 2 — the F&O rule, not the CL
    /// lambda list's 0 (F12).
    func testAVariadicFunctionRefusesFewerThanItsMinimum() throws {
        try pendingUntilD()
        assertStatic("concat('a')", code: "XPST0017", covers: "concat('a')")
        XCTAssertNoThrow(try XPathParser.parse("concat('a', 'b', 'c', 'd', 'e', 'f')"))
    }

    // MARK: - XPST0017: declared, not implemented

    /// `math:` is a namespace the CL side declares 14 functions in and
    /// this engine implements none of (F6). The spec keeps the row and
    /// refuses at PARSE with a distinct message (§3.2, §6.6) — so the
    /// failure names the gap instead of pretending the name is unknown.
    func testADeclaredButUnimplementedFunctionFailsAtParse() throws {
        try pendingUntilD()
        assertStatic("math:pi()", code: "XPST0017", covers: "math:pi")
        assertStatic("math:sqrt(4)", code: "XPST0017", covers: "math:sqrt")
    }

    // MARK: - XPST0081: the prefix

    /// The span here is the one place this suite deliberately asserts
    /// LESS than the spec's table says.
    ///
    /// Spec §4.2 makes an unbound prefix XPST0081 "span on the prefix,
    /// as name tests already do" — but name tests span the whole NAME
    /// token (`Parser.swift:688-701` passes `nameSpan`, not a prefix
    /// span), so the table and its own cited precedent disagree.
    /// Finding B-3 asks phase C to pin one; until then this asserts
    /// what both readings share: the span covers the prefix and stays
    /// inside the name.
    func testAnUnboundPrefixInACallIsXPST0081() throws {
        try pendingUntilD()
        let source = "nope:f(1)"
        guard let diagnostic = diagnostic(source) else { return }
        XCTAssertEqual(diagnostic.code.value, "XPST0081")
        let covered = Self.text(of: diagnostic.span, in: source)
        XCTAssertTrue(covered.hasPrefix("nope"), "the span covers `\(covered)`")
        XCTAssertTrue("nope:f".contains(covered), "the span covers `\(covered)`, "
                      + "which is not inside the function name")
    }

    func testAnUnboundPrefixInAReferenceIsXPST0081() throws {
        try pendingUntilD()
        guard let diagnostic = diagnostic("nope:f#1") else { return }
        XCTAssertEqual(diagnostic.code.value, "XPST0081")
    }

    /// A prefix BOUND to a namespace nobody registered is a different
    /// error from a prefix bound to nothing: the first names a
    /// function, the second names nothing at all.
    func testABoundPrefixWithNoFunctionIsXPST0017NotXPST0081() throws {
        try pendingUntilD()
        assertStatic("my:nothing-here(1)", code: "XPST0017", covers: "my:nothing-here")
    }

    // MARK: - The arrow, which re-arities after parsing (F1, docs/function-space-spec.md §4.4)

    func testAnArrowWithAnUnknownFunctionNamesTheFunction() throws {
        try pendingUntilD()
        assertStatic("'abc' => substrin(2)", code: "XPST0017", covers: "substrin")
    }

    /// The left operand counts. `substring#4` does not exist, and the
    /// arity that must be reported is 4 — three written plus one
    /// prepended — not 3.
    func testAnArrowResolvesAtArityPlusOne() throws {
        try pendingUntilD()
        assertStatic("'abc' => substring(2, 3, 4)", code: "XPST0017",
                     covers: "substring(2, 3, 4)")
        // And the counterpart: what LOOKS like the wrong arity is right
        // once the left operand is counted.
        XCTAssertNoThrow(try XPathParser.parse("'abcdef' => substring(2)"))
        XCTAssertNoThrow(try XPathParser.parse("'abcdef' => substring(2, 3)"))
    }

    /// `fn:count#1` written as an arrow with no arguments is arity 1.
    func testAnArrowWithNoArgumentsIsArityOne() throws {
        try pendingUntilD()
        XCTAssertNoThrow(try XPathParser.parse("(1, 2, 3) => count()"))
        assertStatic("(1, 2, 3) => count(4)", code: "XPST0017", covers: "count(4)")
    }

    // MARK: - The XSLT static errors (docs/function-space-spec.md §6.4, §6.6)

    private func compile(_ body: String, prefix: String = "xmlns:my=\"urn:my\"",
                         resolve: StylesheetCompiler.ModuleResolver? = nil) throws -> Error? {
        let source = """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            \(prefix) version="3.0">
              <xsl:output method="text"/>\(body)
            </xsl:stylesheet>
            """
        do {
            _ = try StylesheetCompiler.compile(source: source, resolve: resolve)
            return nil
        } catch {
            return error
        }
    }

    private func assertCompileCode(_ body: String, _ code: String,
                                   prefix: String = "xmlns:my=\"urn:my\"",
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        guard let error = try compile(body, prefix: prefix) else {
            return XCTFail("compiled without error; expected \(code)", file: file, line: line)
        }
        XCTAssertEqual(Corpus.specCode(of: error), code,
                       "got \(type(of: error)) — \(error)", file: file, line: line)
    }

    /// XTSE0740 — an `xsl:function` name must be in a namespace.
    func testAnUnprefixedStylesheetFunctionNameIsXTSE0740() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="nonamespace"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """, "XTSE0740")
    }

    /// XTSE0080 — and NOT XPST0017, which is what the assessment first
    /// said (docs/function-space-spec.md §11): a stylesheet may not declare into a reserved
    /// namespace, and that is a different complaint from a name that
    /// resolves to nothing.
    func testRedefiningABuiltInIsXTSE0080() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="fn:count"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """, "XTSE0080", prefix: "xmlns:fn=\"http://www.w3.org/2005/xpath-functions\"")
    }

    func testDeclaringIntoTheXSLNamespaceIsXTSE0080() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="xsl:mine"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """, "XTSE0080")
    }

    func testDeclaringIntoTheOtherReservedNamespacesIsXTSE0080() throws {
        try pendingUntilD()
        // The spec's list (§6.4): xsl, fn, xs, xsi, math, map, array, err, xml.
        for (prefix, uri) in [
            ("xs", "http://www.w3.org/2001/XMLSchema"),
            ("math", "http://www.w3.org/2005/xpath-functions/math"),
            ("map", "http://www.w3.org/2005/xpath-functions/map"),
            ("array", "http://www.w3.org/2005/xpath-functions/array"),
            ("err", "http://www.w3.org/2005/xqt-errors"),
        ] {
            try assertCompileCode("""
              <xsl:function name="\(prefix):mine"><xsl:param name="a"/>x</xsl:function>
              <xsl:template match="/"/>
            """, "XTSE0080", prefix: "xmlns:\(prefix)=\"\(uri)\"")
        }
    }

    /// XTSE0770 — two declarations of one (name, arity) at equal
    /// precedence.
    func testADuplicateStylesheetFunctionIsXTSE0770() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="my:f"><xsl:param name="a"/>one</xsl:function>
          <xsl:function name="my:f"><xsl:param name="a"/>two</xsl:function>
          <xsl:template match="/"/>
        """, "XTSE0770")
    }

    /// Different ARITIES are different functions (XSLT 3.0 §10.3) and are not a
    /// duplicate. The negative half of the law, without which the
    /// positive half is satisfied by refusing everything.
    func testTwoAritiesOfOneNameAreNotADuplicate() throws {
        try pendingUntilD()
        XCTAssertNil(try compile("""
          <xsl:function name="my:f"><xsl:param name="a"/>one</xsl:function>
          <xsl:function name="my:f"><xsl:param name="a"/><xsl:param name="b"/>two</xsl:function>
          <xsl:template match="/"/>
        """))
    }

    /// XTSE0760 — `xsl:param` in a function takes neither `select`
    /// nor content. Reported because it is one guard in the same pass
    /// (docs/function-space-spec.md §6.4), so it is in scope for this arc.
    func testAFunctionParameterWithASelectIsXTSE0760() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="my:f"><xsl:param name="a" select="1"/>x</xsl:function>
          <xsl:template match="/"/>
        """, "XTSE0760")
    }

    /// A call to a function the stylesheet does not declare is
    /// XPST0017 from the COMPILER now, not XTDE0000 from the transform.
    /// `Transformer.errorCodeQName` maps `ParseDiagnostic.code`
    /// (docs/function-space-spec.md §6.6), which is what lets `xsl:catch` and the W3C harness
    /// read the real code.
    func testAnUndeclaredStylesheetFunctionIsXPST0017AtCompile() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:template match="/"><xsl:value-of select="my:never-declared(1)"/></xsl:template>
        """, "XPST0017")
    }

    func testTheWrongArityOfADeclaredFunctionIsXPST0017AtCompile() throws {
        try pendingUntilD()
        try assertCompileCode("""
          <xsl:function name="my:one"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:one(1, 2)"/></xsl:template>
        """, "XPST0017")
    }

    /// ▶ CORRECTION (C, 2026-08-19): a law added for the review's
    /// largest finding. XSLT 3.0 §3.13 removes a `use-when="false"`
    /// element before compilation, so a call inside it must never be
    /// resolved. Today the engine ignores `use-when` entirely
    /// (`grep -rn "use-when" Sources/` is empty) and the call fails
    /// only when reached; after this arc it fails at COMPILE and takes
    /// the whole stylesheet with it — including the fallback branch
    /// the author wrote for exactly this case.
    ///
    /// Eight cases in the W3C corpus sit on this interaction
    /// (`version/version-026` is the clearest: `burnish('x',5)` under
    /// `use-when="function-available('burnish',2)"`, expecting
    /// `<out>fell back on burnish</out>`).
    ///
    /// The law is stated as the SPEC-CORRECT behaviour, not as
    /// today's. If phase C's correction to §6.4 is overturned and
    /// static exclusion is declared out of scope, this law is deleted
    /// rather than weakened — with those eight cases recorded as
    /// knowingly unreachable.
    func testACallInsideAFalseUseWhenIsNeverResolved() throws {
        try pendingUntilD()
        XCTAssertEqual(try Transformer.transform(stylesheet: Corpus.Sheet.wrap("""
          <xsl:template match="/">
            <xsl:value-of select="no-such-function('x')" use-when="false()"/>
            <xsl:value-of select="'fell back'" use-when="true()"/>
          </xsl:template>
        """), document: "<d/>"), "fell back")
    }

    /// The code has to survive the trip through the transformer's
    /// error channel, or `xsl:catch/@errors` and the W3C survey read
    /// `err:XTDE0000` for every static failure — which is what they
    /// read today (`Transformer.swift:1015` has no ParseDiagnostic arm).
    func testACompileTimeCodeSurvivesErrorCodeQName() throws {
        try pendingUntilD()
        guard let error = try compile("""
          <xsl:template match="/"><xsl:value-of select="my:never-declared(1)"/></xsl:template>
        """) else { return XCTFail("compiled without error") }
        XCTAssertEqual(Transformer.errorCodeQName(error), "err:XPST0017")
    }
}
