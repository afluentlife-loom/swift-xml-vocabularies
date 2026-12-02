import XCTest
import XDM
import XPath
@testable import XSLT

/// A stylesheet function called from every place the compiler parses
/// XPath that is not a plain `select`: match patterns (template, key,
/// accumulator rule, xsl:number count/from, group-starting-with /
/// group-ending-with) and attribute value templates.
///
/// Each of these used to assemble its own static context, and only
/// `parse(_:on:)` passed the stylesheet's function space. From f044ffc
/// (function resolution moved to parse time) a pattern calling an
/// xsl:function was XPST0017 — the real-workload stylesheets' `f:level#1`
/// — and an AVT calling one had been since it existed. The context now
/// comes from one door per kind (`StylesheetCompiler.pattern(_:on:)`,
/// `.avt`, `.parse`), and the last test pins that nothing else in the
/// compiler calls a parse entry point directly.
final class StaticContextDoorTests: XCTestCase {

    private static let functions = """
      <xsl:function name="f:level" as="xs:integer">
        <xsl:param name="n" as="node()"/>
        <xsl:sequence select="xs:integer(($n/@level, 0)[1])"/>
      </xsl:function>
      <xsl:function name="f:upper" as="xs:string">
        <xsl:param name="s"/>
        <xsl:sequence select="upper-case(string($s))"/>
      </xsl:function>
    """

    private static let document = """
      <d><p level="1">a</p><p level="2">b</p><p>c</p><p level="1">d</p></d>
    """

    private func run(_ body: String, on xml: String = document,
                     modules: [String: String] = [:]) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:xs="http://www.w3.org/2001/XMLSchema"
                        xmlns:f="urn:f" exclude-result-prefixes="xs f" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml, resolve: { href in
            guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return text
        })
    }

    // MARK: - Template match patterns

    func testAFunctionCallIsAPattern() throws {
        // A function call as a whole pattern is not legal XSLT 3.0
        // (only id/key/doc/root head a pattern), so the minimal case
        // is the call as the predicate of one step — which is exactly
        // the workload's shape.
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="p[f:level(.) = 1]">[<xsl:value-of select="."/>]</xsl:template>
          <xsl:template match="p"/>
        """), "[a][d]")
    }

    func testAFunctionCallInsideANestedPredicate() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="d/p[. = ../p[f:level(.) = 2]]">(<xsl:value-of select="."/>)</xsl:template>
          <xsl:template match="p"/>
        """), "(b)")
    }

    func testAFunctionOnALaterStepAndInAUnion() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="d/p[f:level(.) = 2]/text() | p[not(@level)]">&lt;<xsl:value-of
            select="f:upper(.)"/>&gt;</xsl:template>
          <xsl:template match="p[@level]"><xsl:apply-templates/></xsl:template>
          <xsl:template match="text()"/>
        """), "<B><C>")
    }

    func testAFunctionFromAnImportedModule() throws {
        let module = """
          <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                          xmlns:xs="http://www.w3.org/2001/XMLSchema"
                          xmlns:f="urn:f" version="3.0">\(Self.functions)
          </xsl:stylesheet>
          """
        XCTAssertEqual(try run("""
          <xsl:import href="functions.xsl"/>
          <xsl:template match="p[f:level(.) = 1]">[<xsl:value-of select="."/>]</xsl:template>
          <xsl:template match="p"/>
        """, modules: ["functions.xsl": module]), "[a][d]")
        XCTAssertEqual(try run("""
          <xsl:include href="functions.xsl"/>
          <xsl:template match="p[f:level(.) = 2]">[<xsl:value-of select="."/>]</xsl:template>
          <xsl:template match="p"/>
        """, modules: ["functions.xsl": module]), "[b]")
    }

    func testAnUndeclaredFunctionInAPatternIsStillXPST0017() throws {
        XCTAssertThrowsError(try run(Self.functions + """
          <xsl:template match="p[f:nowhere(.) = 1]"/>
        """)) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code ?? (error as? XDMError)?.code,
                           .XPST0017, "\(error)")
        }
        // The wrong ARITY of a declared function is the same error.
        XCTAssertThrowsError(try run(Self.functions + """
          <xsl:template match="p[f:level(., 2) = 1]"/>
        """)) { error in
            XCTAssertEqual((error as? ParseDiagnostic)?.code ?? (error as? XDMError)?.code,
                           .XPST0017, "\(error)")
        }
    }

    // MARK: - The other pattern doors

    func testKeyMatch() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:key name="k" match="p[f:level(.) = 1]" use="'one'"/>
          <xsl:template match="/"><xsl:value-of select="key('k', 'one')" separator=","/></xsl:template>
        """), "a,d")
    }

    func testKeyUse() throws {
        // `use` is an expression, parsed through `parse(_:on:)` all
        // along — but EVALUATED in the key environment, which lacked
        // the function space, so this trapped at run time.
        XCTAssertEqual(try run(Self.functions + """
          <xsl:key name="k" match="p" use="f:upper(.)"/>
          <xsl:template match="/"><xsl:value-of select="key('k', 'C')"/></xsl:template>
        """), "c")
    }

    func testNumberCountAndFrom() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="/"><xsl:for-each select="//p">
            <xsl:number count="p[f:level(.) = 1]" level="any"/><xsl:text>;</xsl:text>
          </xsl:for-each></xsl:template>
        """), "1;1;1;2;")
        // `from` against the same pattern written without the call: what
        // numbering does before the first from-node is not this test's
        // question, only that the call reaches the same nodes.
        func numbered(from: String) throws -> String {
            try run(Self.functions + """
              <xsl:template match="/"><xsl:for-each select="//p">
                <xsl:number count="p" from="\(from)" level="any"/><xsl:text>;</xsl:text>
              </xsl:for-each></xsl:template>
            """)
        }
        let viaFunction = try numbered(from: "p[f:level(.) = 2]")
        XCTAssertEqual(viaFunction, try numbered(from: "p[@level = '2']"))
        XCTAssertEqual(viaFunction.split(separator: ";").count, 4, viaFunction)
    }

    func testAccumulatorRuleMatch() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:accumulator name="ones" initial-value="0" as="xs:integer">
            <xsl:accumulator-rule match="p[f:level(.) = 1]" select="$value + 1"/>
          </xsl:accumulator>
          <xsl:mode use-accumulators="ones"/>
          <xsl:template match="/"><xsl:value-of select="accumulator-after('ones')"/></xsl:template>
        """), "2")
    }

    func testGroupStartingAndEndingWith() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="/"><xsl:for-each-group select="//p"
              group-starting-with="p[f:level(.) = 1]">[<xsl:value-of select="current-group()"
              separator=""/>]</xsl:for-each-group></xsl:template>
        """), "[abc][d]")
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="/"><xsl:for-each-group select="//p"
              group-ending-with="p[f:level(.) = 2]">[<xsl:value-of select="current-group()"
              separator=""/>]</xsl:for-each-group></xsl:template>
        """), "[ab][cd]")
    }

    // MARK: - Attribute value templates

    func testAnAttributeValueTemplateCallsAStylesheetFunction() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="/"><xsl:variable name="x"><out a="{f:upper(//p[1])}-{f:level(//p[2])}"/></xsl:variable>
            <xsl:value-of select="$x/out/@a"/></xsl:template>
        """), "A-2")
    }

    /// The CL backlog's four cells (swift-avt-function-space): one
    /// function called from a select, a literal result element's AVT, an
    /// INSTRUCTION attribute's AVT (xsl:element/@name) and a text value
    /// template. Both AVT rows were XPST0017 until 978f305; the other two
    /// are the controls.
    func testEveryValueTemplateKindCallsAStylesheetFunction() throws {
        XCTAssertEqual(try run(Self.functions + """
          <xsl:template match="/" expand-text="yes"><xsl:variable name="x"><out
            a="{f:level(//p[2])}"><xsl:element name="e{f:level(//p[1])}"/>{f:upper('t')}<xsl:value-of
            select="f:level(//p[4])"/></out></xsl:variable>
            <xsl:value-of select="$x/out/@a, name($x/out/*), string($x/out)"/></xsl:template>
        """), "2 e1 T1")
    }

    func testAnAttributeValueTemplateTakesXPathDefaultNamespace() throws {
        // §5.1: xpath-default-namespace governs every XPath expression of
        // the element's scope, and an AVT's expressions are expressions.
        XCTAssertEqual(try run("""
          <xsl:template match="/" xpath-default-namespace="urn:n"><xsl:variable name="x"><out
            a="{count(//p)}"/></xsl:variable><xsl:value-of select="$x/*/@a"/></xsl:template>
        """, on: "<d xmlns='urn:n'><p/><p/></d>"), "2")
    }

    // MARK: - The pin: one door per kind

    /// Every direct call of a parse entry point in the XSLT target, by
    /// file. The compiler has exactly one of each — its doors — and the
    /// entry points themselves are where they are defined. A new
    /// `Pattern.compile(` or `XPathParser.parse(` written somewhere in
    /// the compiler is how a context comes to be assembled twice, and
    /// this is the test that goes red when it is.
    func testTheCompilerParsesThroughItsDoorsOnly() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/XSLT")
        #if os(iOS)
        try SourceTree.require(sources, "Sources/XSLT (a source check)")
        #endif
        let entryPoints = ["Pattern.compile(", "AttributeValueTemplate.parse(",
                           "XPathParser.parse(", "XPathParser.parseSequenceType("]
        var found: [String: Int] = [:]
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path).sorted()
        where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            let code = text.split(separator: "\n").filter {
                !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
            }.joined(separator: "\n")
            for entry in entryPoints {
                let count = code.components(separatedBy: entry).count - 1
                if count > 0 { found["\(file) \(entry)"] = count }
            }
        }
        XCTAssertEqual(found, [
            // the doors
            "Compiler.swift Pattern.compile(": 1,
            "Compiler.swift AttributeValueTemplate.parse(": 1,
            "Compiler.swift XPathParser.parse(": 1,
            "Compiler.swift XPathParser.parseSequenceType(": 1,
            // the STATIC-EXPRESSION door (§9.7): a different static
            // context by design — built-in functions only, static
            // variables only — for static variables and shadow attributes
            "StaticScope.swift XPathParser.parse(": 1,
            "StaticScope.swift AttributeValueTemplate.parse(": 1,
            // the DYNAMIC door (§10.4): xsl:evaluate's target expression,
            // whose static context is assembled at run time from the
            // instruction's and its namespace-context (plan-0028 S3)
            "Transformer.swift XPathParser.parse(": 1,
            // the entry points, each parsing its own expressions
            "Pattern.swift XPathParser.parse(": 1,
            "Instruction.swift XPathParser.parse(": 1,
        ])
    }
}
