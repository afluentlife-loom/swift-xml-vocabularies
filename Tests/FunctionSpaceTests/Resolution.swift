// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import XCTest
import XDM

/// LAW L4 — which declaration a call resolves to (docs/function-space-spec.md §6.4).
///
/// Only the laws whose ANSWER changes are here. Resolution as it
/// already works — forward references, mutual recursion, two arities
/// of one name — is guarded by the equivalence transcript
/// (`Corpus.sheets`), which asserts those answers do not move; writing
/// them twice would make the suite look thorough while testing one
/// thing.
///
/// What changes: `xsl:function` acquires IMPORT PRECEDENCE, which it
/// has none of today (spec F3 — the merge is `append(contentsOf:)` in
/// document order and the call is `first(where:)`, so today the
/// document order of the `xsl:import` element decides, which is not a
/// rule anybody wrote down).
final class ResolutionTests: XCTestCase {

    private func run(_ body: String, modules: [String: String],
                     document: String = "<d><i>1</i><i>2</i></d>") throws -> String {
        try Transformer.transform(stylesheet: Corpus.Sheet.wrap(body), document: document,
                                  resolve: { href in
            guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return text
        })
    }

    private static func library(_ body: String) -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:my="urn:my" version="3.0">\(body)
        </xsl:stylesheet>
        """
    }

    // MARK: - Import precedence (XSLT 3.0 §3.11.3, §10.3.1)

    /// The IMPORTING module wins. Today the imported one does, because
    /// `xsl:import` is written before the local declaration and the
    /// call takes the first match in document order.
    func testTheImportingModulesFunctionWins() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:import href="lib.xsl"/>
          <xsl:function name="my:f"><xsl:param name="a"/>mine</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:f"><xsl:param name="a"/>theirs</xsl:function>
        """)]), "mine")
    }

    /// …and still wins when the import is written LAST. Precedence is
    /// a property of the import relation, not of where the element sits
    /// (XSLT 3.0 §3.11.3); if this passes only in the order above, what was
    /// built is still document order wearing a new name.
    func testTheImportingModuleWinsWhereverTheImportIsWritten() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:f"><xsl:param name="a"/>mine</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
          <xsl:import href="lib.xsl"/>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:f"><xsl:param name="a"/>theirs</xsl:function>
        """)]), "mine")
    }

    /// `xsl:include` does NOT change precedence, so an included
    /// declaration of the same (name, arity) collides with a local one
    /// instead of losing to it — XTSE0770, the same code as two local
    /// declarations.
    func testAnIncludedDuplicateIsXTSE0770NotAnOverride() throws {
        try pendingUntilD()
        XCTAssertThrowsError(try run("""
          <xsl:include href="lib.xsl"/>
          <xsl:function name="my:f"><xsl:param name="a"/>mine</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:f"><xsl:param name="a"/>theirs</xsl:function>
        """)])) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XTSE0770")
        }
    }

    /// Two declarations at equal precedence are XTSE0770 UNLESS a
    /// third at higher precedence exists (XSLT 3.0 §10.3.1). The exception is
    /// the half a pre-pass gets wrong: it is not enough to detect the
    /// clash, the winner has to be looked for first.
    func testADuplicateIsForgivenWhenAHigherPrecedenceDeclarationExists() throws {
        try pendingUntilD()
        // Two imported libraries at the SAME precedence both declare
        // my:f#1 — a clash — but the principal module declares it too,
        // at higher precedence, so the clash is hidden and its
        // declaration wins.
        XCTAssertEqual(try run("""
          <xsl:import href="a.xsl"/>
          <xsl:import href="b.xsl"/>
          <xsl:function name="my:f"><xsl:param name="a"/>principal</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: [
            "a.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>a</xsl:function>
            """),
            "b.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>b</xsl:function>
            """),
        ]), "principal")
    }

    /// Two imports in one module are NOT equal precedence: the LATER
    /// one is higher, so this is not a clash and `b` wins.
    ///
    /// ▶ CORRECTION (C, 2026-08-19): this law asserted XTSE0770,
    /// encoding the spec's §6.4 rule as written ("importer's
    /// precedence − 1" for every import, which gives both imports the
    /// same number). Phase B flagged the doubt as finding B-6 and
    /// took the reading that made the pre-pass detect something; the
    /// conformance corpus in this checkout decides it the other way.
    /// `import/import-0202` states its own purpose — "With two
    /// imports, precedence goes to the last one. Import precedence for
    /// templates matching foo (f imports g) is (high) h, f, g (low)" —
    /// and expects a successful transform. So this law's EXPECTED
    /// RESULT changed, and §6.4 carries the matching correction. It is
    /// the only law in the review whose result moved rather than its
    /// premise.
    func testTheLaterOfTwoImportsWins() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:import href="a.xsl"/>
          <xsl:import href="b.xsl"/>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: [
            "a.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>a</xsl:function>
            """),
            "b.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>b</xsl:function>
            """),
        ]), "b")
    }

    /// The clash that IS a clash, so the law above cannot be satisfied
    /// by a processor that never reports XTSE0770 at all: one module,
    /// two declarations, nothing to order them by.
    func testTwoDeclarationsInOneImportedModuleCollide() throws {
        try pendingUntilD()
        XCTAssertThrowsError(try run("""
          <xsl:import href="a.xsl"/>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: [
            "a.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>one</xsl:function>
              <xsl:function name="my:f"><xsl:param name="a"/>two</xsl:function>
            """),
        ])) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XTSE0770")
        }
    }

    /// A losing declaration is not callable by any route (docs/function-space-spec.md §6.4
    /// phase 2: "Losers are not callable, not visible to
    /// `function-available`, not to `function-lookup`"). The overridden
    /// body must not be reachable through a function item either.
    func testALoserIsInvisibleToTheDynamicPaths() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:import href="lib.xsl"/>
          <xsl:function name="my:f"><xsl:param name="a"/>mine</xsl:function>
          <xsl:template match="/"><xsl:value-of select="for-each(1, my:f#1)"/>/<xsl:value-of
            select="function-available('my:f')"/></xsl:template>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:f"><xsl:param name="a"/>theirs</xsl:function>
        """)]), "mine/true")
    }

    /// ▶ CORRECTION (C, 2026-08-19): the review brief §3.5 enumerates
    /// four precedence cases; this suite covered (a), (b) and (d) and
    /// not **(c) — `a imports b`, `b imports c`, both `b` and `c`
    /// declare `my:f#1`, so `b` wins.** Precedence is transitive and
    /// nothing here exercised a chain deeper than one import, which is
    /// exactly where an implementation that subtracts 1 from the
    /// wrong module's precedence still passes everything else.
    func testPrecedenceIsTransitiveThroughAChainOfImports() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:import href="b.xsl"/>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: [
            "b.xsl": Self.library("""
              <xsl:import href="c.xsl"/>
              <xsl:function name="my:f"><xsl:param name="a"/>b</xsl:function>
            """),
            "c.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>c</xsl:function>
            """),
        ]), "b")
    }

    /// …and the principal module still beats both.
    func testThePrincipalModuleBeatsAWholeImportChain() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:import href="b.xsl"/>
          <xsl:function name="my:f"><xsl:param name="a"/>principal</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """, modules: [
            "b.xsl": Self.library("""
              <xsl:import href="c.xsl"/>
              <xsl:function name="my:f"><xsl:param name="a"/>b</xsl:function>
            """),
            "c.xsl": Self.library("""
              <xsl:function name="my:f"><xsl:param name="a"/>c</xsl:function>
            """),
        ]), "principal")
    }

    // MARK: - The pre-pass sees the whole tree before any body is parsed

    /// A call to a function declared in a module included AFTER the
    /// call's own module. It works today only because resolution is
    /// deferred to the call; with resolution at parse it works only
    /// if the pre-pass really ran over the flattened tree first.
    func testACallResolvesToAFunctionInALaterInclude() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of select="my:from-lib(41)"/></xsl:template>
          <xsl:include href="lib.xsl"/>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:from-lib"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
        """)]), "42")
    }

    /// A library function calling back into a function of the module
    /// that included it — the reference points forwards out of its own
    /// module, which no single-module compile can resolve.
    func testALibraryFunctionCallsBackIntoTheIncludingModule() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:include href="lib.xsl"/>
          <xsl:function name="my:local"><xsl:param name="n"/>
            <xsl:value-of select="$n * 2"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:outer(21)"/></xsl:template>
        """, modules: ["lib.xsl": Self.library("""
          <xsl:function name="my:outer"><xsl:param name="n"/>
            <xsl:value-of select="my:local($n)"/></xsl:function>
        """)]), "42")
    }

    /// A module that includes itself. The spec (§6.4 phase 1) says
    /// XTSE0180 by resolved-URI identity and notes that whether the
    /// compiler detects a cycle at all is unverified — "the first
    /// draft of the resolver recursed until it segfaulted". A test
    /// that segfaults takes the whole suite with it, so this asserts
    /// only that the compile TERMINATES with an error, and leaves the
    /// exact code to finding B-7.
    func testASelfIncludingModuleDoesNotRecurseForever() throws {
        try pendingUntilD()
        XCTAssertThrowsError(try run("""
          <xsl:include href="loop.xsl"/>
          <xsl:template match="/"/>
        """, modules: ["loop.xsl": Self.library("""
          <xsl:include href="loop.xsl"/>
        """)]))
    }
}
