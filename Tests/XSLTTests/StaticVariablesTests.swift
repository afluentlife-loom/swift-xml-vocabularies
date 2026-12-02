import XCTest
import XDM
@testable import XSLT

/// `StaticVariables` — XPST0008 when the stylesheet compiles, for a
/// reference to no binding in scope; and every binding XSLT makes that it
/// must NOT refuse.
final class StaticVariablesTests: XCTestCase {

    private func compile(_ body: String) throws {
        _ = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0" \
        xmlns:err="http://www.w3.org/2005/xqt-errors" xmlns:f="urn:f">\(body)</xsl:stylesheet>
        """)
    }

    private func refuses(_ body: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try compile(body), file: file, line: line) { error in
            XCTAssertEqual(Transformer.errorCodeQName(error), "err:XPST0008", "\(error)", file: file, line: line)
        }
    }

    func testBindingsInScope() throws {
        XCTAssertNoThrow(try compile("""
          <xsl:param name="p" select="1"/>
          <xsl:template match="*[@n = $g]" mode="m"/>
          <xsl:template match="/"><xsl:param name="t"/><xsl:variable name="v" select="$p, $t, $g"/>
            <xsl:for-each select="1"><xsl:value-of select="$v, for $i in 1 return $i, let $a := 1, $b := $a return $b"/></xsl:for-each>
            <xsl:iterate select="1 to 3"><xsl:param name="acc" select="0"/>
              <xsl:on-completion select="$acc"/><xsl:next-iteration><xsl:with-param name="acc" select="$acc + ."/></xsl:next-iteration></xsl:iterate>
            <xsl:try><xsl:sequence select="1"/><xsl:catch select="$err:code, $err:description"/></xsl:try>
          </xsl:template>
          <xsl:function name="f:f"><xsl:param name="x"/><xsl:sequence select="$x"/></xsl:function>
          <xsl:accumulator name="a" initial-value="0"><xsl:accumulator-rule match="*" select="$value + 1"/></xsl:accumulator>
          <xsl:variable name="g" select="$p"/>
        """))
    }

    func testAReferenceToNothing() {
        refuses("<xsl:template match='/'><xsl:value-of select='$nope'/></xsl:template>")
    }

    func testAPatternSeesOnlyTheGlobals() {
        refuses("<xsl:template match='*[@n = $nope]'/>")
    }

    func testAVariableIsNotInScopeBeforeItIsDeclared() {
        refuses("<xsl:template match='/'><xsl:value-of select='$v'/><xsl:variable name='v' select='1'/></xsl:template>")
    }

    func testABindingDoesNotEscapeItsParent() {
        refuses("<xsl:template match='/'><xsl:if test='1'><xsl:variable name='v' select='1'/></xsl:if>"
                + "<xsl:value-of select='$v'/></xsl:template>")
    }

    func testAForVariableIsNotInScopeInItsOwnBinding() {
        refuses("<xsl:template match='/'><xsl:value-of select='for $i in $i return 1'/></xsl:template>")
    }
}

/// `DeclaredType` — an xsl:variable's `as`, converted to by the function
/// conversion rules (XTTE0570 when it cannot be), and a constant that
/// cannot be refused when the stylesheet compiles.
final class DeclaredTypeTests: XCTestCase {
    private func run(_ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0" \
        xmlns:xs="http://www.w3.org/2001/XMLSchema"><xsl:output method="text"/>\(body)</xsl:stylesheet>
        """, document: "<r n='4'/>")
    }

    func testTheValueIsConverted() throws {
        // untypedAtomic is cast; an integer is promoted to double
        XCTAssertEqual(try run("""
          <xsl:variable name="g" select="/r/@n" as="xs:integer"/>
          <xsl:template match="/"><xsl:variable name="d" select="1" as="xs:double"/>
            <xsl:value-of select="$g instance of xs:integer, $d instance of xs:double"/></xsl:template>
        """), "true true")
    }

    func testAValueThatCannotBeConvertedIsXTTE0570() {
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:variable name="v" select="/r" as="xs:boolean"/><xsl:value-of select="$v"/></xsl:template>
        """)) { error in XCTAssertEqual(Transformer.errorCodeQName(error), "err:XTTE0570", "\(error)") }
    }

    func testAConstantThatCannotBeConvertedIsRefusedAtCompile() {
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
          xmlns:xs="http://www.w3.org/2001/XMLSchema"><xsl:variable name="n" select="'x'" as="xs:integer"/></xsl:stylesheet>
        """)) { error in XCTAssertEqual(Transformer.errorCodeQName(error), "err:XTTE0570", "\(error)") }
    }
}
