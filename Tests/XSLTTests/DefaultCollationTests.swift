import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `[xsl:]default-collation` (XSLT 3.0 §3.7.1): a lexical property of
/// the element it is written on, carried to evaluation as an IR stamp.
/// The CL engine (its `(:default-collation uri ir)` head) is the
/// reference; the W3C collations set's second column the measure.
final class DefaultCollationTests: XCTestCase {

    static let caseBlind = "http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive"
    static let codepoint = "http://www.w3.org/2005/xpath-functions/collation/codepoint"

    private func transform(_ stylesheet: String, _ document: String = "<r><a>x</a><a>X</a><b>y</b></r>") throws -> String {
        try Transformer.transform(stylesheet: stylesheet, document: document)
    }

    private func sheet(_ rootAttributes: String, _ body: String) -> String {
        """
        <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform" \(rootAttributes)>
          <xsl:output method="text"/>
          <xsl:template match="/">\(body)</xsl:template>
        </xsl:stylesheet>
        """
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value
            ?? { if case .staticError(let code, _)? = error as? XSLTError { return code.value }; return nil }()
    }

    func testTheStylesheetsDefaultReachesEveryCollationTakingFunction() throws {
        let result = try transform(sheet("default-collation=\"\(Self.caseBlind)\"", """
            <xsl:value-of select="compare('a', 'A')"/>,<xsl:value-of select="contains('ABC', 'b')"/>,<xsl:value-of select="count(distinct-values(('a', 'A', 'b')))"/>,<xsl:value-of select="index-of(('a', 'B', 'A'), 'A')"/>,<xsl:value-of select="deep-equal('a', 'A')"/>,<xsl:value-of select="max(('b', 'B', 'a'))"/>,<xsl:value-of select="starts-with('Hello', 'h')"/>
            """))
        // index-of under case-blind: positions 1 ("a") and 3 ("A") match "A".
        XCTAssertEqual(result, "0,true,2,1 3,true,b,true")
    }

    func testWithoutADeclarationTheDefaultIsCodepoint() throws {
        let result = try transform(sheet("", """
            <xsl:value-of select="compare('a', 'A')"/>,<xsl:value-of select="contains('ABC', 'b')"/>,<xsl:value-of select="default-collation()"/>
            """))
        XCTAssertEqual(result, "1,false,\(Self.codepoint)")
    }

    func testDefaultCollationReportsTheDeclaredURI() throws {
        let result = try transform(sheet("default-collation=\"\(Self.caseBlind)\"",
                                         "<xsl:value-of select=\"default-collation()\"/>"))
        XCTAssertEqual(result, Self.caseBlind)
    }

    func testAnInnerDeclarationOverridesAndIsLexical() throws {
        // xsl:template overrides the stylesheet; a literal result element
        // (xsl:default-collation) overrides the template; the sibling
        // after it is back under the template's.
        let stylesheet = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            default-collation="\(Self.caseBlind)">
              <xsl:output method="text"/>
              <xsl:template match="/" default-collation="\(Self.codepoint)">
                <xsl:value-of select="compare('a', 'A')"/>,<out xsl:default-collation="\(Self.caseBlind)"><xsl:value-of select="compare('a', 'A')"/></out>,<xsl:value-of select="compare('a', 'A')"/>,<xsl:value-of select="f:cmp()" xmlns:f="urn:f"/>
              </xsl:template>
              <xsl:function name="f:cmp" xmlns:f="urn:f">
                <xsl:sequence select="compare('a', 'A')"/>
              </xsl:function>
            </xsl:stylesheet>
            """
        // The function body is written under the STYLESHEET's default
        // (case-blind), whatever the caller's scope says: 0.
        XCTAssertEqual(try transform(stylesheet).trimmingCharacters(in: .whitespacesAndNewlines), "1,0,1,0")
    }

    func testAttributeValueTemplatesAreInScopeToo() throws {
        let result = try transform("""
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            default-collation="\(Self.caseBlind)">
              <xsl:output method="xml"/>
              <xsl:template match="/"><o c="{compare('a', 'A')}"/></xsl:template>
            </xsl:stylesheet>
            """)
        XCTAssertTrue(result.contains("<o c=\"0\"/>"), result)
    }

    func testForEachGroupGroupsUnderTheDefaultAndSortIsNotAffected() throws {
        let result = try transform(sheet("default-collation=\"\(Self.caseBlind)\"", """
            <xsl:for-each-group select="r/a" group-by="."><xsl:value-of select="count(current-group())"/></xsl:for-each-group>|<xsl:for-each select="('B', 'a')"><xsl:sort select="."/><xsl:value-of select="."/></xsl:for-each>|<xsl:for-each-group select="r/a" group-by="." collation="\(Self.codepoint)"><xsl:value-of select="count(current-group())"/></xsl:for-each-group>
            """))
        // Two <a> whose values differ only by case: ONE group under the
        // case-blind default, TWO under an explicit codepoint collation;
        // xsl:sort keeps codepoint order (§3.7.1: not affected) — B a.
        XCTAssertEqual(result, "2|Ba|11")
    }

    func testTheFirstRecognisedURIOfTheListWinsAndNoneIsXTSE0125() throws {
        XCTAssertEqual(try transform(sheet(
            "default-collation=\"http://example.com/nobody-knows \(Self.caseBlind) \(Self.codepoint)\"",
            "<xsl:value-of select=\"compare('a', 'A')\"/>")), "0")
        XCTAssertThrowsError(try transform(sheet(
            "default-collation=\"http://example.com/nobody-knows http://example.com/nor-this\"",
            "<xsl:value-of select=\"compare('a', 'A')\"/>"))) { error in
            XCTAssertEqual(code(error), "XTSE0125")
        }
    }
}
