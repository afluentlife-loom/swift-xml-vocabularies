import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:analyze-string`, `xsl:next-match`, `xsl:processing-instruction`
/// — and the two context components they publish.
final class AnalyzeAndNextMatchTests: XCTestCase {

    private func run(_ body: String, on xml: String = "<d/>",
                     method: String = "text") throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="\(method)"/>\(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    // MARK: xsl:analyze-string

    func testMatchingAndNonMatchingAlternate() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:analyze-string select="'a1b22c'" regex="[0-9]+"
            ><xsl:matching-substring>[<xsl:value-of select="."/>]</xsl:matching-substring
            ><xsl:non-matching-substring>(<xsl:value-of select="."/>)</xsl:non-matching-substring
            ></xsl:analyze-string></xsl:template>
        """), "(a)[1](b)[22](c)")
    }

    func testTheContextItemIsTheSubstring() throws {
        // Not the node the instruction was reached with — without this
        // every branch emitted the source node's string value.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:analyze-string select="'x9'" regex="[0-9]"
            ><xsl:matching-substring><xsl:value-of select="."/></xsl:matching-substring
            ></xsl:analyze-string></xsl:template>
        """, on: "<d>SOURCE</d>"), "9")
    }

    func testAMissingBranchDropsThoseSubstrings() throws {
        // Which is how the instruction is used to KEEP only one side.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:analyze-string select="'keep1drop2'" regex="[0-9]"
            ><xsl:non-matching-substring><xsl:value-of select="."/>|</xsl:non-matching-substring
            ></xsl:analyze-string></xsl:template>
        """), "keep|drop|")
    }

    func testRegexGroupReadsTheCapturedGroups() throws {
        // Braces are DOUBLED: @regex is an attribute value template, so
        // `{4}` would be an XPath expression.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:analyze-string select="'2026-08'" regex="([0-9]{{4}})-([0-9]{{2}})"
            ><xsl:matching-substring><xsl:value-of select="regex-group(1)"/>/<xsl:value-of
              select="regex-group(2)"/>/<xsl:value-of select="regex-group(0)"/>/[<xsl:value-of
              select="regex-group(9)"/>]</xsl:matching-substring
            ></xsl:analyze-string></xsl:template>
        """), "2026/08/2026-08/[]")
    }

    func testRegexGroupIsEmptyOutsideAMatchingSubstring() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/">[<xsl:value-of select="regex-group(1)"/>]</xsl:template>
        """), "[]")
    }

    func testAPatternMatchingTheEmptyStringIsAnError() throws {
        // It would match at every position forever.
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:analyze-string select="'a'" regex="b*"
            ><xsl:matching-substring>x</xsl:matching-substring></xsl:analyze-string></xsl:template>
        """)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORX0003)
        }
    }

    // MARK: xsl:next-match

    func testNextMatchRunsTheTemplateBelow() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="b">A<xsl:next-match/>Z</xsl:template>
          <xsl:template match="*">*<xsl:value-of select="."/>*</xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//b"/></xsl:template>
        """, on: "<c><b>x</b></c>"), "A*x*Z")
    }

    func testNextMatchFallsBackToTheBuiltInRule() throws {
        // Nothing left below is not "nothing happens": the built-in
        // rule is what would have run had no template matched at all.
        XCTAssertEqual(try run("""
          <xsl:template match="b">A<xsl:next-match/>Z</xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//b"/></xsl:template>
        """, on: "<c><b>x</b></c>"), "AxZ")
    }

    func testNextMatchPassesParameters() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="b">A<xsl:next-match><xsl:with-param name="p" select="'P'"/>
            </xsl:next-match>Z</xsl:template>
          <xsl:template match="*"><xsl:param name="p" select="'?'"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//b"/></xsl:template>
        """, on: "<c><b>x</b></c>"), "APZ")
    }

    func testCallTemplateLeavesTheCurrentRuleIntact() throws {
        // §6.7: xsl:call-template does NOT change the current template
        // rule, so a next-match inside a called template continues the
        // chain of the rule that called it.
        XCTAssertEqual(try run("""
          <xsl:template match="b">A<xsl:call-template name="n"/>Z</xsl:template>
          <xsl:template name="n"><xsl:next-match/></xsl:template>
          <xsl:template match="*">*</xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//b"/></xsl:template>
        """, on: "<c><b>x</b></c>"), "A*Z")
    }

    func testNextMatchWithNoCurrentRuleIsAnError() throws {
        // A global variable is evaluated before any rule runs.
        XCTAssertThrowsError(try run("""
          <xsl:variable name="v"><xsl:next-match/></xsl:variable>
          <xsl:template match="/"><xsl:value-of select="$v"/></xsl:template>
        """)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTDE0560)
        }
    }

    // MARK: xsl:processing-instruction and fn:generate-id

    func testProcessingInstructionKeepsTheSeparatingSpace() throws {
        // `<?php echo?>` without it reparses as a PI named "phpecho".
        let out = try run("""
          <xsl:template match="/"><o><xsl:processing-instruction name="php"
            >echo 1;</xsl:processing-instruction></o></xsl:template>
        """, method: "xml")
        XCTAssertTrue(out.hasSuffix("<o><?php echo 1;?></o>"), "got \(out)")
    }

    func testGenerateIdIsStablePerNodeAndDistinctBetweenNodes() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of select="generate-id(//b[1]) = generate-id(//b[1])"
            />/<xsl:value-of select="generate-id(//b[1]) = generate-id(//b[2])"/></xsl:template>
        """, on: "<c><b/><b/></c>"), "true/false")
    }

    func testTranslateRemovesWhatHasNoCounterpart() throws {
        // The two rules that are easy to get backwards: a character
        // with no counterpart is REMOVED, and a repeated FROM
        // character takes its first mapping.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of select="translate('abcdef','bdf','XY')"/>/<xsl:value-of
            select="translate('aa','aa','xy')"/></xsl:template>
        """), "aXcYe/xx")
    }
}
