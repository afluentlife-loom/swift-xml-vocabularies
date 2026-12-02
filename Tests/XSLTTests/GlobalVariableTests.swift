import XCTest
import XDM
import XPath
@testable import XSLT

/// Top-level `xsl:variable` and `xsl:param`.
///
/// The largest gap against the W3C suite, and the one a HOST cares
/// about most: a top-level `xsl:param` is how a caller passes a value
/// into a transform, which is what makes one stylesheet serve a whole
/// application rather than one screen.
final class GlobalVariableTests: XCTestCase {

    private func text(_ body: String) -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          \(body)
        </xsl:stylesheet>
        """
    }

    func testGlobalVariableIsVisibleInATemplate() throws {
        let out = try Transformer.transform(stylesheet: text("""
          <xsl:variable name="v" select="'seen'"/>
          <xsl:template match="/"><xsl:value-of select="$v"/></xsl:template>
        """), document: "<d/>")
        XCTAssertEqual(out, "seen")
    }

    func testParameterDefaultsAndOverrides() throws {
        let sheet = text("""
          <xsl:param name="who" select="'world'"/>
          <xsl:template match="/">hello, <xsl:value-of select="$who"/></xsl:template>
        """)
        XCTAssertEqual(try Transformer.transform(stylesheet: sheet, document: "<d/>"),
                       "hello, world")
        XCTAssertEqual(try Transformer.transform(stylesheet: sheet, document: "<d/>",
                                                 parameters: ["who": [.atomic(.string("David"))]]),
                       "hello, David")
    }

    func testSuppliedNameThatIsNotDeclaredIsIgnored() throws {
        // §9.5. A caller's generic parameter bag must not fail on a
        // stylesheet that happens not to use one of its entries.
        XCTAssertEqual(
            try Transformer.transform(stylesheet: text("""
              <xsl:template match="/">ok</xsl:template>
            """), document: "<d/>", parameters: ["unused": [.atomic(.string("x"))]]),
            "ok")
    }

    func testForwardReferenceBetweenGlobals() throws {
        // Declaration order is not evaluation order: §9.5 lets a global
        // refer to one declared later.
        let out = try Transformer.transform(stylesheet: text("""
          <xsl:variable name="greeting" select="concat('hi ', $who)"/>
          <xsl:variable name="who" select="'late'"/>
          <xsl:template match="/"><xsl:value-of select="$greeting"/></xsl:template>
        """), document: "<d/>")
        XCTAssertEqual(out, "hi late")
    }

    func testCircularGlobalsAreReported() throws {
        XCTAssertThrowsError(try Transformer.transform(stylesheet: text("""
          <xsl:variable name="a" select="$b"/>
          <xsl:variable name="b" select="$a"/>
          <xsl:template match="/"><xsl:value-of select="$a"/></xsl:template>
        """), document: "<d/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTDE0640)
        }
    }

    func testGlobalSeesTheSourceDocument() throws {
        // Globals are evaluated before any template runs, with the
        // source document as the context item — not with no focus.
        let out = try Transformer.transform(stylesheet: text("""
          <xsl:variable name="n" select="count(//item)"/>
          <xsl:template match="/"><xsl:value-of select="$n"/></xsl:template>
        """), document: "<d><item/><item/><item/></d>")
        XCTAssertEqual(out, "3")
    }

    func testATemplateParameterShadowsAGlobalOfTheSameName() throws {
        // And the shadowing must reach the parameter's own DEFAULT: a
        // recursive template whose base case tests that parameter
        // recursed forever when the global won.
        let out = try Transformer.transform(stylesheet: text("""
          <xsl:param name="n" select="4"/>
          <xsl:template match="/"><xsl:call-template name="down">
            <xsl:with-param name="n" select="$n"/>
          </xsl:call-template></xsl:template>
          <xsl:template name="down">
            <xsl:param name="n"/>
            <xsl:param name="rest">
              <xsl:if test="$n > 1"><xsl:call-template name="down">
                <xsl:with-param name="n" select="$n - 1"/>
              </xsl:call-template></xsl:if>
            </xsl:param>
            <xsl:value-of select="$n"/><xsl:value-of select="$rest"/>
          </xsl:template>
        """), document: "<d/>")
        XCTAssertEqual(out, "4321")
    }

    func testStylesheetReportsItsParameterNames() throws {
        let compiled = try StylesheetCompiler.compile(source: text("""
          <xsl:param name="a"/><xsl:variable name="b" select="1"/><xsl:param name="c"/>
          <xsl:template match="/"/>
        """))
        XCTAssertEqual(compiled.parameterNames.sorted(), ["a", "c"])
    }
}

/// Findings from a fresh-eyes review (Fable 5, 2026-08-13).
final class ReviewFindingsTests: XCTestCase {

    func testElementStringValueExcludesCommentsAndPIs() throws {
        // XDM §5.3: only TEXT NODE descendants. The map-and-join
        // version leaked comment and PI content into string(), and
        // 3,382 differential cases never noticed because none of them
        // put a comment somewhere stringable. The CL oracle answers
        // "onetwo" here.
        let doc = try XMLLoader.load(string: "<a>one<!--SECRET--><?pi data?><b>two</b></a>")
        XCTAssertEqual(try XPathDocument(root: doc).string("string(/a)"), "onetwo")
    }

    func testSimplifiedStylesheet() throws {
        // §3.4: a literal result element carrying xsl:version IS a
        // stylesheet — equivalent to that element as the body of
        // match="/". The one-page case people actually write.
        let out = try Transformer.transform(stylesheet: """
        <table xsl:version="2.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
          <tr><td><xsl:value-of select="count(//i)"/></td></tr>
        </table>
        """, document: "<d><i/><i/></d>")
        XCTAssertTrue(out.contains("<table><tr><td>2</td></tr></table>"), out)
    }

    func testARequiredParameterMustBeSupplied() throws {
        // XTDE0700 — not a courtesy. Proceeding with the default
        // produced sixty silent wrong answers across the regex-syntax
        // corpus sets before this was enforced.
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:param name="p" required="yes"/>
          <xsl:template match="/"><xsl:value-of select="$p"/></xsl:template>
        </xsl:stylesheet>
        """
        XCTAssertThrowsError(try Transformer.transform(stylesheet: sheet,
                                                       document: "<d/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTDE0700)
        }
        XCTAssertEqual(
            try Transformer.transform(stylesheet: sheet, document: "<d/>",
                                      parameters: ["p": [.atomic(.string("ok"))]]),
            "ok")
    }

    func testARequiredTemplateParameterToo() throws {
        XCTAssertThrowsError(try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><xsl:call-template name="t"/></xsl:template>
          <xsl:template name="t"><xsl:param name="p" required="yes"/></xsl:template>
        </xsl:stylesheet>
        """, document: "<d/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTDE0700)
        }
    }
}
