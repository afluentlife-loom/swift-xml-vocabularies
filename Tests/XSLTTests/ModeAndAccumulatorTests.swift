import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// xsl:mode declarations (XSLT 3.0 §6.6, §6.7) and xsl:accumulator
/// (§18.2) — the first gap a downstream project reported,
/// on the tree that builds again. Every expectation below was measured
/// against the CL engine, whose `accumulators.lisp` and mode policies
/// are the reference; the error codes are the REC's.
final class ModeAndAccumulatorTests: XCTestCase {

    private func transform(_ stylesheet: String, _ document: String) throws -> String {
        try Transformer.transform(stylesheet: stylesheet, document: document)
    }

    private func sheet(_ declarations: String, method: String = "text") -> String {
        """
        <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:xs="http://www.w3.org/2001/XMLSchema"
                        exclude-result-prefixes="xs">
          <xsl:output method="\(method)"/>
          \(declarations)
        </xsl:stylesheet>
        """
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value
            ?? { if case .staticError(let code, _)? = error as? XSLTError { return code.value }; return nil }()
    }

    // MARK: - on-no-match

    func testShallowSkipDropsTextAndMarkupButReachesRules() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="shallow-skip"/>
            <xsl:template match="b">[<xsl:value-of select="."/>]</xsl:template>
            """), "<a>x<b>y</b>z<c>w</c></a>")
        XCTAssertEqual(result, "[y]")
    }

    func testShallowSkipVisitsAttributesBeforeChildren() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="shallow-skip"/>
            <xsl:template match="@*">(<xsl:value-of select="name()"/>)</xsl:template>
            <xsl:template match="b">[b]</xsl:template>
            """), "<a p='1'><b q='2'/></a>")
        XCTAssertEqual(result, "(p)[b]")
    }

    func testDeepSkipStopsAtTheFirstUnmatchedElement() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="deep-skip"/>
            <xsl:template match="b">[b]</xsl:template>
            """), "<a><b/></a>")
        // The document node's rule recurses; the unmatched <a> does not.
        XCTAssertEqual(result, "")
    }

    func testTextOnlyCopyIsTheDefaultSpelledOut() throws {
        let explicit = try transform(sheet("""
            <xsl:mode on-no-match="text-only-copy"/>
            <xsl:template match="b">[b]</xsl:template>
            """), "<a>x<b>y</b>z</a>")
        let absent = try transform(sheet("""
            <xsl:template match="b">[b]</xsl:template>
            """), "<a>x<b>y</b>z</a>")
        XCTAssertEqual(explicit, "x[b]z")
        XCTAssertEqual(absent, "x[b]z")
    }

    func testShallowCopyRebuildsTheTreeAroundRules() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="shallow-copy"/>
            <xsl:template match="b"><B/></xsl:template>
            """, method: "xml"), "<a p='1'>x<b>y</b><!--c--></a>")
        XCTAssertTrue(result.contains("<a p=\"1\">x<B/><!--c--></a>"), result)
    }

    func testDeepCopyCopiesTheUnmatchedSubtreeWhole() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="deep-copy"/>
            <xsl:template match="/">[<xsl:apply-templates select="a/b"/>]</xsl:template>
            """, method: "xml"), "<a><b q='2'>y<c/></b></a>")
        XCTAssertTrue(result.contains("[<b q=\"2\">y<c/></b>]"), result)
    }

    func testFailRefusesAnUnmatchedNodeWithXTDE0555() {
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:mode on-no-match="fail"/>
            <xsl:template match="/"><xsl:apply-templates/></xsl:template>
            """), "<a/>")) { error in
            XCTAssertEqual(code(error), "XTDE0555")
        }
    }

    func testAnUnknownOnNoMatchValueIsXTSE0020() {
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:mode on-no-match="skip-everything"/>
            """), "<a/>")) { error in
            XCTAssertEqual(code(error), "XTSE0020")
        }
    }

    // MARK: - on-multiple-match, named modes, tokens, default-mode

    func testUseLastRecoversAndFailRefusesAConflict() throws {
        let rules = """
            <xsl:template match="a">first</xsl:template>
            <xsl:template match="a">second</xsl:template>
            """
        XCTAssertEqual(try transform(sheet(rules), "<a/>"), "second")
        XCTAssertEqual(try transform(sheet("<xsl:mode on-multiple-match=\"use-last\"/>" + rules), "<a/>"),
                       "second")
        XCTAssertThrowsError(try transform(sheet("<xsl:mode on-multiple-match=\"fail\"/>" + rules),
                                           "<a/>")) { error in
            XCTAssertEqual(code(error), "XTDE0540")
        }
    }

    func testAPolicyBelongsToItsNamedMode() throws {
        // shallow-skip in mode m; the unnamed mode keeps the default.
        let result = try transform(sheet("""
            <xsl:mode name="m" on-no-match="shallow-skip"/>
            <xsl:template match="/">
              <xsl:apply-templates/>|<xsl:apply-templates mode="m"/>
            </xsl:template>
            <xsl:template match="b" mode="m">[b]</xsl:template>
            """), "<a>x<b>y</b>z</a>")
        XCTAssertEqual(result, "xyz|[b]")
    }

    func testHashAllAndHashCurrent() throws {
        let result = try transform(sheet("""
            <xsl:mode on-no-match="shallow-skip"/>
            <xsl:mode name="m" on-no-match="shallow-skip"/>
            <xsl:template match="/">
              <xsl:apply-templates select="a" mode="m"/>
            </xsl:template>
            <xsl:template match="a" mode="#all">(a:<xsl:apply-templates mode="#current"/>)</xsl:template>
            <xsl:template match="b" mode="m">[m]</xsl:template>
            <xsl:template match="b">[unnamed]</xsl:template>
            """), "<a><b/></a>")
        XCTAssertEqual(result, "(a:[m])")
    }

    func testDefaultModeGovernsRulesApplyTemplatesAndTheInitialMode() throws {
        let stylesheet = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            default-mode="m">
              <xsl:output method="text"/>
              <xsl:mode name="m" on-no-match="shallow-skip"/>
              <xsl:template match="b">[b in m]</xsl:template>
              <xsl:template match="b" mode="#unnamed">[b unnamed]</xsl:template>
            </xsl:stylesheet>
            """
        XCTAssertEqual(try transform(stylesheet, "<a>x<b/>z</a>"), "[b in m]")
    }

    // MARK: - accumulators

    private let counter = """
        <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
        <xsl:accumulator name="n" initial-value="0">
          <xsl:accumulator-rule match="item" select="$value + 1"/>
        </xsl:accumulator>
        """

    func testBeforeAndAfterValuesAlongADocumentOrderWalk() throws {
        let result = try transform(sheet(counter + """
            <xsl:template match="item">
              <xsl:value-of select="concat(accumulator-before('n'), '/', accumulator-after('n'), ' ')"/>
              <xsl:apply-templates/>
            </xsl:template>
            """), "<r><item/><item><item/></item></r>")
        // pre-descent 1 2 3; post-descent: the second item's subtree
        // contains the third, so its after value is 3.
        XCTAssertEqual(result, "1/1 2/3 3/3 ")
    }

    func testPhaseEndFiresOnTheSecondVisit() throws {
        let result = try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:accumulator name="n" initial-value="0">
              <xsl:accumulator-rule match="item" phase="end" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:template match="item">
              <xsl:value-of select="concat(accumulator-before('n'), '/', accumulator-after('n'), ' ')"/>
              <xsl:apply-templates/>
            </xsl:template>
            """), "<r><item/><item><item/></item></r>")
        // A downstream fold relies on exactly this: before(N) is
        // the value BEFORE N joins the ring.
        XCTAssertEqual(result, "0/1 1/3 1/2 ")
    }

    func testTheLastMatchingRuleOfAPhaseWins() throws {
        let result = try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:accumulator name="n" initial-value="0">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
              <xsl:accumulator-rule match="item[@big]" select="$value + 100"/>
            </xsl:accumulator>
            <xsl:template match="r"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """), "<r><item/><item big='1'/></r>")
        XCTAssertEqual(result, "101")
    }

    func testInitialValueSeesTheDocumentAsItsFocus() throws {
        let result = try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:accumulator name="n" initial-value="count(//item) * 10">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:template match="r"><xsl:value-of select="accumulator-before('n')"/></xsl:template>
            """), "<r><item/><item/></r>")
        XCTAssertEqual(result, "20")
    }

    func testARuleMayBeASequenceConstructorAndSeesGlobals() throws {
        let result = try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:variable name="step" select="5"/>
            <xsl:accumulator name="n" initial-value="0" as="xs:integer">
              <xsl:accumulator-rule match="item"><xsl:sequence select="$value + $step"/></xsl:accumulator-rule>
            </xsl:accumulator>
            <xsl:template match="r"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """), "<r><item/><item/></r>")
        XCTAssertEqual(result, "10")
    }

    func testAsConvertsByTheFunctionConversionRules() throws {
        let result = try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:accumulator name="d" initial-value="1" as="xs:double">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:template match="r"><xsl:value-of select="accumulator-after('d') instance of xs:double"/></xsl:template>
            """), "<r><item/></r>")
        XCTAssertEqual(result, "true")
        // A value no conversion reaches: XPTY0004 (the REC names no
        // XTTE code; CL `accumulator-rule-value`; XSLT30TS accumulator-038).
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
            <xsl:accumulator name="d" initial-value="0" as="xs:integer">
              <xsl:accumulator-rule match="item" select="$value, name(.)"/>
            </xsl:accumulator>
            <xsl:template match="r"><xsl:value-of select="accumulator-after('d')"/></xsl:template>
            """), "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "XPTY0004")
        }
    }

    func testMapValuedAccumulatorADownstreamShape() throws {
        // A downstream fold's shape: a map keyed by attribute, counted on
        // phase="end". map:put and map:get are the port's.
        let result = try transform("""
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            xmlns:xs="http://www.w3.org/2001/XMLSchema"
                            xmlns:map="http://www.w3.org/2005/xpath-functions/map">
              <xsl:output method="text"/>
              <xsl:mode use-accumulators="#all" on-no-match="shallow-skip"/>
              <xsl:accumulator name="ic" as="map(xs:string, xs:integer)" initial-value="map{}">
                <xsl:accumulator-rule match="trial[@outcome='ok']" phase="end"
                  select="map:put($value, string(@window), (map:get($value, string(@window)), 0)[1] + 1)"/>
              </xsl:accumulator>
              <xsl:template match="/log">
                <xsl:apply-templates/>
                <xsl:variable name="m" select="accumulator-after('ic')"/>
                <xsl:for-each select="map:keys($m)"><xsl:sort/>
                  <xsl:value-of select="concat(., '=', map:get($m, .), ' ')"/>
                </xsl:for-each>
              </xsl:template>
            </xsl:stylesheet>
            """, """
            <log><trial window="w1" outcome="ok"/><trial window="w2" outcome="ok"/>
                 <trial window="w1" outcome="miss"/><trial window="w1" outcome="ok"/></log>
            """)
        XCTAssertEqual(result, "w1=2 w2=1 ")
    }

    // MARK: - applicability and errors

    func testNoModeDeclarationMeansNoAccumulatorIsApplicable() {
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:accumulator name="n" initial-value="0">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:template match="/"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """), "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "XTDE3362")
        }
    }

    func testUseAccumulatorsNamesTheApplicableSet() throws {
        let declarations = """
            <xsl:accumulator name="n" initial-value="0">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:accumulator name="other" initial-value="0">
              <xsl:accumulator-rule match="item" select="$value + 1"/>
            </xsl:accumulator>
            <xsl:template match="/"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """
        XCTAssertEqual(try transform(sheet("<xsl:mode use-accumulators=\"n\"/>" + declarations),
                                     "<r><item/></r>"), "1")
        // A declaration WITHOUT the attribute: every accumulator (the
        // suite's reading, XSLT30TS accumulator-073).
        XCTAssertEqual(try transform(sheet("<xsl:mode on-no-match=\"shallow-copy\"/>" + declarations),
                                     "<r><item/></r>"), "1")
        // An explicit empty list names none.
        XCTAssertThrowsError(try transform(sheet("<xsl:mode use-accumulators=\"\"/>" + declarations),
                                           "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "XTDE3362")
        }
        // A token no declaration has: XTSE3300, statically.
        XCTAssertThrowsError(try transform(sheet("<xsl:mode use-accumulators=\"n missing\"/>" + declarations),
                                           "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "XTSE3300")
        }
    }

    func testUndeclaredNameIsXTDE3340AndAnAttributeContextIsXTDE3350() {
        XCTAssertThrowsError(try transform(sheet(counter + """
            <xsl:template match="/"><xsl:value-of select="accumulator-after('nope')"/></xsl:template>
            """), "<r/>")) { error in
            XCTAssertEqual(code(error), "XTDE3340")
        }
        XCTAssertThrowsError(try transform(sheet(counter + """
            <xsl:template match="/"><xsl:value-of select="r/@p/accumulator-after('n')"/></xsl:template>
            """), "<r p='1'/>")) { error in
            XCTAssertEqual(code(error), "XTDE3350")
        }
    }

    func testACycleIsXTDE3400AndAFailedWalkReRaisesItsError() {
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:mode use-accumulators="#all"/>
            <xsl:accumulator name="n" initial-value="0">
              <xsl:accumulator-rule match="item" select="accumulator-after('n') + 1"/>
            </xsl:accumulator>
            <xsl:template match="/"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """), "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "XTDE3400")
        }
        XCTAssertThrowsError(try transform(sheet("""
            <xsl:mode use-accumulators="#all"/>
            <xsl:accumulator name="n" initial-value="1 div 0">
              <xsl:accumulator-rule match="item" select="$value"/>
            </xsl:accumulator>
            <xsl:template match="/"><xsl:value-of select="accumulator-after('n')"/></xsl:template>
            """), "<r><item/></r>")) { error in
            XCTAssertEqual(code(error), "FOAR0001")
        }
    }

    func testDeclarationContentModelErrorsAreXTSE0010() {
        for declaration in [
            "<xsl:accumulator name=\"n\"><xsl:accumulator-rule match=\"item\" select=\"1\"/></xsl:accumulator>",
            "<xsl:accumulator name=\"n\" initial-value=\"0\"/>",
            "<xsl:accumulator name=\"n\" initial-value=\"0\"><xsl:accumulator-rule match=\"item\" select=\"1\"><xsl:sequence select=\"2\"/></xsl:accumulator-rule></xsl:accumulator>",
        ] {
            XCTAssertThrowsError(try transform(sheet(declaration), "<r/>"), declaration) { error in
                XCTAssertEqual(code(error), "XTSE0010", declaration)
            }
        }
    }

    func testADuplicateNameIsXTSE3350UnlessAHigherPrecedenceDeclarationSettlesIt() throws {
        // XSLT30TS accumulator-027: "Duplicate accumulator name is OK
        // provided there's another with higher precedence" — the
        // unless-clause of XTSE3350, answered at the principal module.
        let library = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
              <xsl:accumulator name="a" initial-value="0"><xsl:accumulator-rule match="item" select="$value + 83"/></xsl:accumulator>
              <xsl:accumulator name="a" initial-value="0"><xsl:accumulator-rule match="item" select="$value + 86"/></xsl:accumulator>
            </xsl:stylesheet>
            """
        func principal(declaringA: Bool) -> String {
            sheet("""
                <xsl:import href="lib.xsl"/>
                \(declaringA ? "<xsl:accumulator name=\"a\" initial-value=\"0\"><xsl:accumulator-rule match=\"item\" select=\"$value + 2\"/></xsl:accumulator>" : "")
                <xsl:mode use-accumulators="a"/>
                <xsl:template match="/"><xsl:value-of select="accumulator-after('a')"/></xsl:template>
                """)
        }
        let resolve: StylesheetCompiler.ModuleResolver = { _ in library }
        let settled = try StylesheetCompiler.compile(source: principal(declaringA: true), resolve: resolve)
        let result = try Transformer(settled).run(on: try XMLLoader.load(string: "<r><item/></r>"))
        XCTAssertEqual(Serializer.serialize(result, method: .text, characterMap: [:]), "2")
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: principal(declaringA: false),
                                                            resolve: resolve)) { error in
            XCTAssertEqual(code(error), "XTSE3350")
        }
    }
}
