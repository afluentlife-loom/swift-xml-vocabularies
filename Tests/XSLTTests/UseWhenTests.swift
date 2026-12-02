import XCTest
import XDM
import XPath
@testable import XSLT

/// CONDITIONAL ELEMENT INCLUSION (XSLT 3.0 §3.13.1): `use-when` on XSLT
/// elements, `xsl:use-when` on literal result elements, decided at the
/// compiler's one children door (`StylesheetCompiler.forEachChild`) by
/// `StaticScope.includes`, in the static context of §9.7.
final class UseWhenTests: XCTestCase {

    private func transform(_ body: String, staticParameters: [String: XDMSequence] = [:],
                           root: String = "") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:f="urn:f" exclude-result-prefixes="f" \(root)>
          \(body)
        </xsl:stylesheet>
        """, staticParameters: staticParameters)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        return Serializer.fragment(result)
    }

    private func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return ShadowAttributeTests.code(of: error) }
    }

    /// §3.10: under forwards-compatible behaviour a top-level XSLT element
    /// XSLT 3.0 does not allow there is ignored "and its content", so its
    /// use-when is never read (forwards-008); at 3.0 the same use-when is
    /// read, and its unknown function is XPST0017.
    func testAnIgnoredTopLevelElementsUseWhenIsNotRead() throws {
        func run(_ version: String) throws -> String {
            let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="\(version)">
              <xsl:template match="/"><ok/></xsl:template>
              <xsl:new-declaration use-when="fn:new-function()"><xsl:if/></xsl:new-declaration>
              <xsl:if version="5" test="$undeclared" use-when="undeclared()"/>
            </xsl:stylesheet>
            """)
            return Serializer.fragment(try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>")))
        }
        XCTAssertEqual(try run("4.0"), "<ok/>")
        XCTAssertEqual(code { _ = try run("3.0") }, "XPST0017")
    }

    func testTrueKeepsAndFalseExcludesADeclaration() throws {
        let body = """
          <xsl:template match="/" use-when="true()"><a/></xsl:template>
          <xsl:template match="/" priority="9" use-when="false()"><b/></xsl:template>
        """
        XCTAssertEqual(try transform(body), "<a/>")
    }

    /// An excluded element reports nothing: "no static or dynamic errors
    /// will be reported in respect of the element and its contents".
    func testAnExcludedSubtreeIsNotCompiled() throws {
        let body = """
          <xsl:template match="/">
            <o><xsl:no-such-instruction use-when="false()"/><xsl:value-of select="1"/></o>
          </xsl:template>
          <xsl:template name="t" use-when="false()"><xsl:value-of select="((("/></xsl:template>
        """
        XCTAssertEqual(try transform(body), "<o>1</o>")
    }

    /// On a literal result element the attribute is `xsl:use-when`, and it
    /// is never copied to the result; a no-namespace `use-when` there is an
    /// ordinary attribute.
    func testXslUseWhenOnALiteralResultElement() throws {
        let body = """
          <xsl:template match="/">
            <o><p xsl:use-when="false()"/><q xsl:use-when="true()"/><r use-when="false()"/></o>
          </xsl:template>
        """
        XCTAssertEqual(try transform(body), #"<o><q/><r use-when="false()"/></o>"#)
    }

    /// A static parameter decides it: supplied, and by its default. The
    /// declaration ABOVE is in scope (tree order), inside a template body too.
    func testAStaticParameter() throws {
        let body = """
          <xsl:param name="MODE" static="yes" select="'a'"/>
          <xsl:template match="/">
            <o><a xsl:use-when="$MODE = 'a'"/><b xsl:use-when="$MODE = 'b'"/></o>
          </xsl:template>
        """
        XCTAssertEqual(try transform(body), "<o><a/></o>")
        XCTAssertEqual(try transform(body, staticParameters: ["MODE": [.atomic(.string("b"))]]),
                       "<o><b/></o>")
    }

    /// A static variable declared BELOW the use-when is not in scope:
    /// XPST0008, raised as a static error of the stylesheet.
    func testALaterStaticVariableIsNotInScope() {
        XCTAssertEqual(code {
            _ = try self.transform("""
              <xsl:template match="/" use-when="$LATER"><a/></xsl:template>
              <xsl:variable name="LATER" static="yes" select="true()"/>
            """)
        }, "XPST0008")
    }

    func testFunctionAvailable() throws {
        let body = """
          <xsl:template match="/">
            <o>
              <yes xsl:use-when="function-available('concat')"/>
              <arity xsl:use-when="function-available('fn:substring', 3)"/>
              <no-arity xsl:use-when="function-available('substring', 7)"/>
              <unknown xsl:use-when="function-available('f:nothing')"/>
              <eqname xsl:use-when="function-available('Q{http://www.w3.org/2005/xpath-functions}count')"/>
            </o>
          </xsl:template>
        """
        XCTAssertEqual(try transform(body), "<o><yes/><arity/><eqname/></o>")
        // A stylesheet function is not available in a static expression
        // (§9.7: "stylesheet functions are not included in the context").
        XCTAssertEqual(try transform("""
          <xsl:function name="f:g"><xsl:sequence select="1"/></xsl:function>
          <xsl:template match="/"><o><g xsl:use-when="function-available('f:g')"/></o></xsl:template>
        """), "<o/>")
        // An undeclared prefix in the name: XTDE1400.
        XCTAssertEqual(code {
            _ = try self.transform("""
              <xsl:template match="/" use-when="function-available('nope:x')"><a/></xsl:template>
            """)
        }, "XTDE1400")
        // A name that is not an EQName: XTDE1400 too, not false
        // (extension-functions-0103), in every spelling.
        for name in ["fn:concat?", "1x", "fn:", ":x", "Q{http://www.w3.org/2005/xpath-functions}a b"] {
            XCTAssertEqual(code {
                _ = try self.transform("""
                  <xsl:template match="/" use-when="function-available('\(name)')"><a/></xsl:template>
                """)
            }, "XTDE1400", name)
        }
    }

    /// Errors in the expression are the static expression's own: an
    /// absent context item (XPDY0002), a non-static variable (XPST0008),
    /// a stylesheet function (XPST0017), a syntax error (XPST0003).
    func testAnErrorInTheConditionIsRaised() {
        XCTAssertEqual(code {
            _ = try self.transform(#"<xsl:template match="/" use-when=". = 1"><a/></xsl:template>"#)
        }, "XPDY0002")
        XCTAssertEqual(code {
            _ = try self.transform("""
              <xsl:variable name="v" select="true()"/>
              <xsl:template match="/" use-when="$v"><a/></xsl:template>
            """)
        }, "XPST0008")
        XCTAssertEqual(code {
            _ = try self.transform("""
              <xsl:function name="f:g"><xsl:sequence select="true()"/></xsl:function>
              <xsl:template match="/" use-when="f:g()"><a/></xsl:template>
            """)
        }, "XPST0017")
        XCTAssertEqual(code {
            _ = try self.transform(#"<xsl:template match="/"><a xsl:use-when="1 +"/></xsl:template>"#)
        }, "XPST0003")
    }

    /// On the outermost element: its children are excluded, the element
    /// and its attributes are not.
    func testOnTheStylesheetElement() throws {
        XCTAssertEqual(try transform(#"<xsl:template match="/"><a/></xsl:template>"#,
                                     root: #"use-when="false()""#), "")
        // its attributes still apply: an invalid default-collation is still
        // XTSE0125 (the element is kept)
        XCTAssertEqual(code {
            _ = try self.transform(#"<xsl:template match="/"><xsl:value-of select="'a' = 'b'"/></xsl:template>"#,
                                   root: #"use-when="true()" default-collation="urn:none""#)
        }, "XTSE0125")
    }

    /// An excluded xsl:import is never read (the resolver is not asked),
    /// and an excluded static variable binds nothing.
    func testAnExcludedImportAndAnExcludedStaticVariable() throws {
        var asked: [String] = []
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:import href="missing.xsl" use-when="false()"/>
          <xsl:variable name="V" static="yes" select="'one'"/>
          <xsl:variable name="V" static="yes" select="'two'" use-when="false()"/>
          <xsl:template match="/"><o _a="{$V}"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///s/main.xsl", resolve: { asked.append($0); return "" })
        XCTAssertEqual(asked, [])
        _ = compiled
    }

    /// `_use-when` is a shadow: its value template computes the condition
    /// (shadow-005), and the static base URI honours xml:base (use-when-0135).
    func testShadowUseWhenAndStaticBaseURI() throws {
        XCTAssertEqual(try transform("""
          <xsl:variable name="N" static="yes" select="2"/>
          <xsl:template match="/" _use-when="$N = {1 + 1}"><a/></xsl:template>
          <xsl:template match="/" priority="9" _use-when="$N = {1}"><b/></xsl:template>
        """), "<a/>")
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xml:base="http://example.com/dir/">
          <xsl:template match="/" use-when="static-base-uri() = 'http://example.com/sub/x'"
              xml:base="../sub/x"><a/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///s/main.xsl")
        XCTAssertEqual(Serializer.fragment(try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))),
                       "<a/>")
    }

    /// §9.6: a later static declaration of higher import precedence must be
    /// consistent with an earlier one of lower precedence (XTSE3450); an
    /// earlier one of HIGHER precedence is the one used.
    func testStaticVariablesAcrossImportPrecedence() throws {
        let modules = [
            "file:///s/low-false.xsl": """
              <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
                <xsl:variable name="inc" static="yes" select="false()"/>
              </xsl:stylesheet>
              """,
            "file:///s/low-true.xsl": """
              <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
                <xsl:variable name="inc" static="yes" select="true()"/>
              </xsl:stylesheet>
              """,
        ]
        func run(_ body: String) throws -> String {
            let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              \(body)
            </xsl:stylesheet>
            """, baseURI: "file:///s/main.xsl", resolve: { modules[$0] ?? "" })
            return Serializer.fragment(try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>")))
        }
        // imported (lower) and inconsistent, declared first: XTSE3450
        XCTAssertEqual(code {
            _ = try run("""
              <xsl:import href="low-false.xsl"/>
              <xsl:variable name="inc" static="yes" select="true()"/>
              <xsl:template match="/"><a/></xsl:template>
            """)
        }, "XTSE3450")
        // imported and consistent: fine
        XCTAssertEqual(try run("""
          <xsl:import href="low-true.xsl"/>
          <xsl:variable name="inc" static="yes" select="true()"/>
          <xsl:template match="/" use-when="$inc"><a/></xsl:template>
        """), "<a/>")
    }

    /// XTSE0090: `xsl:use-when` on an XSLT element is not the condition but
    /// an attribute in the XSLT namespace, which no XSLT element has.
    func testXslUseWhenOnAnXSLTElementIsXTSE0090() {
        XCTAssertEqual(code {
            _ = try self.transform(#"<xsl:template match="/"><xsl:value-of select="1" xsl:use-when="false()"/></xsl:template>"#)
        }, "XTSE0090")
    }
}
