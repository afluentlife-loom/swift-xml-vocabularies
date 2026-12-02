import XCTest
import XDM
import XPath
@testable import XSLT

/// xsl:param / xsl:with-param `as` (XSLT 3.0 §9.3, §9.10) — issue #19 L2.
/// One owner, `DeclaredType`, with a door per binding: a with-param's own
/// value XTTE0570, a value supplied to a parameter XTTE0590, a parameter's
/// default XTTE0600, and an implicitly mandatory one not supplied XTDE0700
/// (XTDE0050 for a stylesheet parameter).
final class ParameterTypeTests: XCTestCase {

    private func run(_ body: String, parameters: [String: XDMSequence] = [:]) throws -> String {
        try Transformer.transform(stylesheet: """
          <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
              xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs" version="3.0">
            \(body)
          </xsl:stylesheet>
          """, document: "<doc/>", parameters: parameters)
    }

    private func code(_ body: String, parameters: [String: XDMSequence] = [:]) -> String? {
        do {
            _ = try run(body, parameters: parameters)
            return nil
        } catch let error as XDMError {
            return error.code.value
        } catch XSLTError.staticError(let code, _) {
            return code.value
        } catch {
            return "other: \(error)"
        }
    }

    private let typedTemplate = """
      <xsl:template name="t">
        <xsl:param name="p" as="xs:integer"/>
        <out><xsl:value-of select="$p + 1, $p instance of xs:integer"/></out>
      </xsl:template>
    """

    // MARK: A supplied value meets the parameter's type

    func testSuppliedUntypedValueIsCastToTheDeclaredType() throws {
        // A with-param with content and no `as` is a TREE; the parameter's
        // `as` atomizes and casts it. Unconverted, $p was a document node.
        let out = try run(typedTemplate + """
          <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p">12</xsl:with-param></xsl:call-template></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<out>13 true</out>"), "got \(out)")
    }

    func testSuppliedValueIsPromoted() throws {
        let out = try run("""
          <xsl:template name="t"><xsl:param name="p" as="xs:double"/><out><xsl:value-of select="$p instance of xs:double"/></out></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p" select="1"/></xsl:call-template></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<out>true</out>"), "got \(out)")
    }

    func testSuppliedValueOfTheWrongTypeIsXTTE0590() {
        XCTAssertEqual(code(typedTemplate + """
          <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p" select="'x'"/></xsl:call-template></xsl:template>
        """), "XTTE0590")
    }

    func testAppliedTemplateParameterIsXTTE0590() {
        XCTAssertEqual(code("""
          <xsl:template match="doc"><xsl:param name="p" as="xs:date"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:apply-templates><xsl:with-param name="p" select="1"/></xsl:apply-templates></xsl:template>
        """), "XTTE0590")
    }

    func testTunnelledValueIsXTTE0590() {
        XCTAssertEqual(code("""
          <xsl:template match="doc"><xsl:param name="p" as="xs:integer" tunnel="yes"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:apply-templates><xsl:with-param name="p" select="'x'" tunnel="yes"/></xsl:apply-templates></xsl:template>
        """), "XTTE0590")
    }

    func testNextIterationValueIsXTTE0590() {
        XCTAssertEqual(code("""
          <xsl:template match="/"><xsl:iterate select="1 to 2"><xsl:param name="n" as="xs:integer" select="0"/>
            <xsl:next-iteration><xsl:with-param name="n" select="'x'"/></xsl:next-iteration>
          </xsl:iterate></xsl:template>
        """), "XTTE0590")
    }

    func testStylesheetParameterSuppliedWithTheWrongTypeIsXTTE0590() {
        XCTAssertEqual(code("""
          <xsl:param name="g" as="xs:integer" select="0"/>
          <xsl:template match="/"><out><xsl:value-of select="$g"/></out></xsl:template>
        """, parameters: ["g": [.atomic(.string("x"))]]), "XTTE0590")
    }

    // MARK: A parameter's own default meets its type

    func testDefaultOfTheWrongTypeIsXTTE0600() {
        XCTAssertEqual(code("""
          <xsl:template name="t"><xsl:param name="p" as="xs:integer" select="string(1)"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t"/></xsl:template>
        """), "XTTE0600")
    }

    func testAnUnusedBadDefaultIsNoError() throws {
        // Not refused at compile: a default is used only when nothing is
        // supplied, so a constant that cannot convert does not always fail.
        let out = try run("""
          <xsl:template name="t"><xsl:param name="p" as="xs:integer" select="'x'"/><out><xsl:value-of select="$p"/></out></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p" select="7"/></xsl:call-template></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<out>7</out>"), "got \(out)")
    }

    func testImplicitlyMandatoryParameterNotSuppliedIsXTDE0700() {
        XCTAssertEqual(code(typedTemplate + """
          <xsl:template match="/"><xsl:call-template name="t"/></xsl:template>
        """), "XTDE0700")
    }

    func testImplicitlyMandatoryStylesheetParameterIsXTDE0050() {
        XCTAssertEqual(code("""
          <xsl:param name="g" as="xs:integer"/>
          <xsl:template match="/"><out><xsl:value-of select="$g"/></out></xsl:template>
        """), "XTDE0050")
    }

    func testAnEmptyDefaultThatTheTypeAllowsIsBound() throws {
        let out = try run("""
          <xsl:template name="t"><xsl:param name="p" as="xs:integer?"/><out><xsl:value-of select="empty($p)"/></out></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t"/></xsl:template>
        """)
        XCTAssertTrue(out.hasSuffix("<out>true</out>"), "got \(out)")
    }

    // MARK: A with-param's own `as` is a variable's

    func testWithParamOwnTypeIsXTTE0570() {
        XCTAssertEqual(code("""
          <xsl:template name="t"><xsl:param name="p"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p" as="xs:integer" select="string(1)"/></xsl:call-template></xsl:template>
        """), "XTTE0570")
    }

    func testWithParamConstantOfTheWrongTypeIsRefusedStatically() {
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: """
          <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
              xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs" version="3.0">
            <xsl:template name="t"><xsl:param name="p"/></xsl:template>
            <xsl:template match="/"><xsl:call-template name="t"><xsl:with-param name="p" as="xs:integer" select="'x'"/></xsl:call-template></xsl:template>
          </xsl:stylesheet>
          """)) { error in
            guard case XSLTError.staticError(let code, _) = error else {
                return XCTFail("expected a static error, got \(error)")
            }
            XCTAssertEqual(code, .XTTE0570)
        }
    }
}
