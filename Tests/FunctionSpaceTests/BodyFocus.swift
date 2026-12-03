// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import XCTest
import XDM

/// LAW L11 — what an `xsl:function` body can see (docs/function-space-spec.md §6.8).
///
/// XSLT 3.0 §10.3: the focus is ABSENT inside a function body. Today
/// `Focus.item` is non-optional and the body runs with
/// `.atomic(.string(""))` standing in for absence (spec F4,
/// `Transformer.swift:1415`), so `.` silently yields the empty string
/// instead of raising — a wrong answer that never announces itself.
/// The spec makes absence expressible, and this is the law that says
/// what expressing it is FOR.
final class BodyFocusTests: XCTestCase {

    private func run(_ body: String, document: String = "<d><i>1</i><i>2</i></d>") throws -> String {
        try Transformer.transform(stylesheet: Corpus.Sheet.wrap(body), document: document)
    }

    private func assertRaises(_ code: String, _ body: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try run(body), file: file, line: line) { error in
            XCTAssertEqual(Corpus.specCode(of: error), code,
                           "got \(type(of: error)) — \(error)", file: file, line: line)
        }
    }

    func testTheContextItemInAFunctionBodyIsXPDY0002() throws {
        try pendingUntilD()
        assertRaises("XPDY0002", """
          <xsl:function name="my:here"><xsl:param name="n"/>
            <xsl:value-of select="string(.)"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:here(1)"/></xsl:template>
        """)
    }

    /// A relative path is a use of the context item too, and the one
    /// an author writes by accident.
    func testARelativePathInAFunctionBodyIsXPDY0002() throws {
        try pendingUntilD()
        assertRaises("XPDY0002", """
          <xsl:function name="my:kids"><xsl:param name="n"/>
            <xsl:value-of select="count(i)"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:kids(1)"/></xsl:template>
        """)
    }

    /// `position()` and `last()` read the focus, which is absent — not
    /// 0, which is what a stand-in item would report.
    func testPositionInAFunctionBodyIsXPDY0002() throws {
        try pendingUntilD()
        assertRaises("XPDY0002", """
          <xsl:function name="my:where"><xsl:param name="n"/>
            <xsl:value-of select="position()"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:where(1)"/></xsl:template>
        """)
    }

    /// A node PASSED IN is not the focus and must keep working — the
    /// counterpart without which the laws above are satisfied by a
    /// function that refuses everything.
    func testANodeArgumentIsStillUsable() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:label"><xsl:param name="node"/>
            <xsl:value-of select="concat('[', string($node), ']')"/></xsl:function>
          <xsl:template match="/"><xsl:for-each select="//i"><xsl:value-of
            select="my:label(.)"/></xsl:for-each></xsl:template>
        """), "[1][2]")
    }

    /// The declaring module's base URI, not the principal module's
    /// (docs/function-space-spec.md §6.8: today `:1417-1418` uses the top-level module's for
    /// every function, "wrong for an imported library").
    func testAnImportedFunctionSeesItsOwnModulesBaseURI() throws {
        try pendingUntilD()
        let library = """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            xmlns:my="urn:my" version="3.0">
              <xsl:function name="my:base"><xsl:param name="n"/>
                <xsl:value-of select="static-base-uri()"/></xsl:function>
            </xsl:stylesheet>
            """
        let output = try Transformer.transform(stylesheet: Corpus.Sheet.wrap("""
          <xsl:import href="urn:lib:one"/>
          <xsl:function name="my:mine"><xsl:param name="n"/>
            <xsl:value-of select="static-base-uri()"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:base(1)"/>|<xsl:value-of
            select="my:mine(1)"/></xsl:template>
        """), document: "<d/>", resolve: { href in
            guard href == "urn:lib:one" else { throw XSLTError.notAStylesheet(href) }
            return library
        })
        let parts = output.components(separatedBy: "|")
        XCTAssertEqual(parts.count, 2, output)
        XCTAssertNotEqual(parts.first, parts.last,
                          "both functions reported the same static base URI (\(output)); "
                          + "an imported library's functions must see their own module's")
        XCTAssertTrue(parts.first?.contains("urn:lib:one") ?? false,
                      "the imported function reported `\(parts.first ?? "")`")
    }
}
