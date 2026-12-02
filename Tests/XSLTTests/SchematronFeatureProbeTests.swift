import XCTest
import XDM
import XPath
@testable import XSLT

/// One probe per feature the Schematron stylesheets use — the three the
/// package carries (include.xsl, expand.xsl, compile.xsl) AND the
/// stylesheets compile.xsl generates. The inventory that chose them is in
/// the Schematron target's PROVENANCE.md; each probe is the smallest
/// stylesheet that needs the feature the way the Schematron stages do, so
/// a regression here names the feature rather than a conformance case.
final class SchematronFeatureProbeTests: XCTestCase {

    private func run(_ body: String, on document: String = "<r/>",
                     namespaces: String = "", exclude: String = "xs", output: String = "text",
                     parameters: [String: XDMSequence] = [:]) throws -> String {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:xs="http://www.w3.org/2001/XMLSchema" \(namespaces)
            exclude-result-prefixes="\(exclude)">
          <xsl:output method="\(output)" omit-xml-declaration="yes"/>\(body)
        </xsl:stylesheet>
        """
        return try Transformer.transform(stylesheet: sheet, document: document,
                                         parameters: parameters)
    }

    // MARK: stage 1 — include.xsl

    func testShallowCopyModeCopiesWhatNoTemplateMatches() throws {
        XCTAssertEqual(try run("""
          <xsl:mode on-no-match="shallow-copy"/>
          <xsl:template match="b"/>
        """, on: "<r a='1'><b/><c>t</c></r>", output: "xml"), "<r a=\"1\"><c>t</c></r>")
    }

    func testANamedShallowCopyMode() throws {
        XCTAssertEqual(try run("""
          <xsl:mode name="m" on-no-match="shallow-copy"/>
          <xsl:template match="/"><xsl:apply-templates mode="m"/></xsl:template>
        """, on: "<r><c/></r>", output: "xml"), "<r><c/></r>")
    }

    func testXMLBaseAttributeFromBaseURI() throws {
        // include.xsl stamps every element it moves with its own base URI
        let document = try XMLLoader.load(string: "<r><c xml:base='sub/'/></r>")
        document.documentURI = "file:///a/b.sch"
        let sheet = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="base-uri(/r), base-uri(//c)"/></xsl:template>
        </xsl:stylesheet>
        """)
        let result = try Transformer(sheet).run(on: document)
        XCTAssertEqual(result.stringValue, "file:///a/b.sch file:///a/sub/")
    }

    func testAttributeExceptAttribute() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/r"><xsl:value-of select="(@* except @xml:base) ! name()"/></xsl:template>
        """, on: "<r a='1' xml:base='x/' b='2'/>"), "a b")
    }

    func testTunnelParametersReachThroughATemplate() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="r">
            <xsl:with-param name="seen" select="('a','b')" tunnel="yes"/></xsl:apply-templates></xsl:template>
          <xsl:template match="r"><xsl:apply-templates select="c"/></xsl:template>
          <xsl:template match="c"><xsl:param name="seen" as="xs:string*" tunnel="yes" select="()"/>
            <xsl:value-of select="$seen"/></xsl:template>
        """, on: "<r><c/></r>"), "a b")
    }

    func testDocResolvesAndFindsAFragment() throws {
        let document = try XMLLoader.load(string: "<r/>")
        document.documentURI = "file:///s/main.sch"
        let sheet = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:variable name="uri" select="string(resolve-uri('lib.sch#two', base-uri(/r)))"/>
            <xsl:variable name="doc" select="doc(substring-before($uri || '#', '#'))"/>
            <xsl:value-of select="$doc//*[@id = substring-after($uri, '#')]/name(), base-uri($doc/*)"/>
          </xsl:template>
        </xsl:stylesheet>
        """)
        var transformer = Transformer(sheet)
        transformer.documents = { uri in
            guard uri == "file:///s/lib.sch" else { throw XDMError(.FODC0002, uri) }
            return "<lib><a id='one'/><b id='two'/></lib>"
        }
        XCTAssertEqual(try transformer.run(on: document).stringValue, "b file:///s/lib.sch")
    }

    func testErrorWithAPrefixedQNameRaisesThatCode() throws {
        // The CODE must be SCHX0002: a check that the message merely
        // contains the text passed while xs:QName('schx:…') was FORG0001
        // (whose message quotes the name). Codes carry no namespace in
        // this engine (catch matches by prefix, as the CL engine's does);
        // the Schematron driver only needs the code to arrive.
        XCTAssertThrowsError(try run("""
          <xsl:template match="/"><xsl:sequence select="error(xs:QName('schx:SCHX0002'), 'cycle')"/></xsl:template>
        """, namespaces: "xmlns:schx='urn:x-cl-xml-vocabularies:schematron'")) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "SCHX0002", "\(error)")
        }
    }

    func testCurrentIsTheItemInAForEachOverStrings() throws {
        // compile.xsl: tokenize(@diagnostics) ! …[@id = current()]
        XCTAssertEqual(try run("""
          <xsl:template match="/r"><xsl:for-each select="tokenize('b c')">
            <xsl:value-of select="$doc//d[@id = current()]/@n"/></xsl:for-each></xsl:template>
          <xsl:variable name="doc" select="/"/>
        """, on: "<r><d id='a' n='1'/><d id='b' n='2'/><d id='c' n='3'/></r>"), "23")
    }

    func testAStylesheetFunctionWithANodeParameter() throws {
        XCTAssertEqual(try run("""
          <xsl:function name="f:lang" as="xs:string"><xsl:param name="n" as="node()"/>
            <xsl:sequence select="string(($n/ancestor-or-self::*/@xml:lang)[last()])"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="f:lang(//c), '|', f:lang(/r)"/></xsl:template>
        """, on: "<r><s xml:lang='de'><c/></s></r>", namespaces: "xmlns:f='urn:f'"), "de | ")
    }

    // MARK: stage 2 — expand.xsl

    func testATemporaryTreeIsAppliedInAnotherMode() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:variable name="t"><xsl:apply-templates mode="a"/></xsl:variable>
            <xsl:apply-templates select="$t" mode="b"/></xsl:template>
          <xsl:mode name="a" on-no-match="shallow-copy"/>
          <xsl:mode name="b" on-no-match="shallow-copy"/>
          <xsl:template match="x" mode="a"><y/></xsl:template>
          <xsl:template match="y" mode="b"><z n="{count(/r/*)}"/></xsl:template>
        """, on: "<r><x/></r>", output: "xml"), "<r><z n=\"1\"/></r>")
    }

    func testAKeyOverAttributeValues() throws {
        XCTAssertEqual(try run("""
          <xsl:key name="k" match="p[@abstract = 'true']" use="@id"/>
          <xsl:template match="/"><xsl:value-of select="key('k', 'b')/@n"/></xsl:template>
        """, on: "<r><p id='a' abstract='true' n='1'/><p id='b' abstract='true' n='2'/><p id='b' n='3'/></r>"), "2")
    }

    func testPerformSortByDescendingLength() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:variable name="s" as="element()*">
            <xsl:perform-sort select="//p"><xsl:sort select="string-length(@name)" order="descending"/></xsl:perform-sort>
          </xsl:variable><xsl:value-of select="$s ! string(@name)"/></xsl:template>
        """, on: "<r><p name='a'/><p name='abc'/><p name='ab'/></r>"), "abc ab a")
    }

    func testAComputedAttributeNameAndNamespace() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/r"><r><xsl:for-each select="@*">
            <xsl:attribute name="{name()}" namespace="{namespace-uri()}" select="upper-case(.)"/>
          </xsl:for-each></r></xsl:template>
        """, on: "<r xmlns:q='urn:q' a='x' q:b='y'/>", output: "xml"),
        "<r xmlns:q=\"urn:q\" a=\"X\" q:b=\"Y\"/>")
    }

    func testFoldLeftOverANamedStylesheetFunctionReference() throws {
        XCTAssertEqual(try run("""
          <xsl:function name="f:sub" as="xs:string"><xsl:param name="t" as="xs:string"/><xsl:param name="p" as="element()"/>
            <xsl:sequence select="replace($t, '\\$' || $p/@name || '([^\\c]|$)', $p/@value || '$1')"/></xsl:function>
          <xsl:template match="/"><xsl:value-of select="fold-left(//p, '$ab + $a', f:sub#2)"/></xsl:template>
        """, on: "<r><p name='ab' value='2'/><p name='a' value='1'/></r>", namespaces: "xmlns:f='urn:f'"),
        "2 + 1")
    }

    func testANamedTemplateWithTunnelAndOrdinaryParameters() throws {
        XCTAssertEqual(try run("""
          <xsl:template name="t"><xsl:param name="n" as="node()*"/>
            <xsl:for-each select="$n"><xsl:apply-templates select="."/></xsl:for-each></xsl:template>
          <xsl:template match="c"><xsl:param name="p" tunnel="yes"/><xsl:value-of select="$p"/></xsl:template>
          <xsl:template match="/"><xsl:call-template name="t">
            <xsl:with-param name="n" select="//c"/><xsl:with-param name="p" select="'v'" tunnel="yes"/>
          </xsl:call-template></xsl:template>
        """, on: "<r><c/><c/></r>"), "vv")
    }

    // MARK: stage 3 — compile.xsl

    func testNamespaceAliasWritesXSLElements() throws {
        let out = try run("""
          <xsl:namespace-alias stylesheet-prefix="gen" result-prefix="xsl"/>
          <xsl:template match="/"><gen:stylesheet version="3.0"><gen:template match="/"/></gen:stylesheet></xsl:template>
        """, namespaces: "xmlns:gen='urn:gen'", output: "xml")
        let back = try XMLLoader.load(string: out)
        let root = back.children.first { $0.nodeKind == .element }
        XCTAssertEqual(root?.nodeName?.namespaceURI, StylesheetCompiler.xslNamespace, out)
        XCTAssertEqual(root?.children.first?.nodeName?.namespaceURI, StylesheetCompiler.xslNamespace, out)
        XCTAssertFalse(out.contains("urn:gen"), out)
    }

    func testXSLNamespaceInstructionDeclaresAPrefixTheOutputUses() throws {
        // sch:ns becomes a namespace node on the generated stylesheet, so
        // the generated XPath can say h:p
        let out = try run("""
          <xsl:template match="/"><out><xsl:namespace name="h" select="'urn:h'"/>
            <xsl:attribute name="match" select="'h:p'"/></out></xsl:template>
        """, output: "xml")
        XCTAssertEqual(out, "<out xmlns:h=\"urn:h\" match=\"h:p\"/>")
    }

    func testExcludeResultPrefixesDropsStylesheetOnlyNamespaces() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><o/></xsl:template>
        """, namespaces: "xmlns:q='urn:q'", exclude: "xs q", output: "xml"), "<o/>")
    }

    func testAComputedElementInAGivenNamespace() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:element name="{if (true()) then 'svrl:a' else 'svrl:b'}"
            namespace="http://purl.oclc.org/dsdl/svrl"/></xsl:template>
        """, namespaces: "xmlns:svrl='http://purl.oclc.org/dsdl/svrl'", output: "xml"),
        "<svrl:a xmlns:svrl=\"http://purl.oclc.org/dsdl/svrl\"/>")
    }

    func testForEachGroupWithCurrentGroupingKey() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each-group select="//l" group-by="@name">
            <xsl:if test="count(current-group()) gt 1"><xsl:value-of select="current-grouping-key()"/></xsl:if>
          </xsl:for-each-group></xsl:template>
        """, on: "<r><l name='a'/><l name='b'/><l name='a'/></r>"), "a")
    }

    func testCurrentInsideAPredicate() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:for-each select="//l">
            <xsl:if test="../l[@name = current()/@name] except ."><xsl:value-of select="@n"/></xsl:if>
          </xsl:for-each></xsl:template>
        """, on: "<r><l name='a' n='1'/><l name='b' n='2'/><l name='a' n='3'/></r>"), "13")
    }

    /// The step's attributes come back in DOCUMENT ORDER (XPath 3.1
    /// §3.3.1.1: E1/E2's nodes are deduplicated and sorted), and this
    /// loader orders an element's attributes by name, so `icon` precedes
    /// `see' (plan-0038 S3; until then the step's result was not sorted).
    func testCopyOfAnAttributeListInAParenthesisedStep() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><o><xsl:copy-of select="/r/d/(@see, @icon)"/></o></xsl:template>
        """, on: "<r><d see='s' icon='i' x='1'/></r>", output: "xml"), "<o icon=\"i\" see=\"s\"/>")
    }

    func testTokenizeWithOneArgument() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:value-of select="count(tokenize(' a  b '))"/></xsl:template>
        """), "2")
    }

    func testCopyOfXSLElementsUnaliased() throws {
        // xsl:* inside message content is copied as an INSTRUCTION
        let out = try run("""
          <xsl:template match="/"><o><xsl:copy-of select="//*:copy-of"/></o></xsl:template>
        """, on: "<r xmlns:x='http://www.w3.org/1999/XSL/Transform'><x:copy-of select='.'/></r>",
           output: "xml")
        XCTAssertTrue(out.contains("http://www.w3.org/1999/XSL/Transform"), out)
    }

    // MARK: the generated stylesheet

    func testDescendingPriorityPicksTheFirstRule() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//e" mode="p0"/></xsl:template>
          <xsl:template match="e" mode="p0" priority="2">first</xsl:template>
          <xsl:template match="*" mode="p0" priority="1">second</xsl:template>
        """, on: "<r><e/></r>"), "first")
    }

    func testNextMatchFiresEveryMatchingRule() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="//e" mode="g"/></xsl:template>
          <xsl:template match="e" mode="g" priority="2">1<xsl:next-match/></xsl:template>
          <xsl:template match="*" mode="g" priority="1">2<xsl:next-match/></xsl:template>
          <xsl:template match="*" mode="g" priority="-1000">w</xsl:template>
        """, on: "<r><e/></r>"), "12w")
    }

    func testTheWalkVisitsAttributesCommentsAndPIs() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:apply-templates select="." mode="m"/></xsl:template>
          <xsl:template match="document-node() | *" mode="m" priority="-1000"><xsl:apply-templates select="@* | node()" mode="m"/></xsl:template>
          <xsl:template match="@* | node()" mode="m" priority="-2000"/>
          <xsl:template match="@a | comment() | processing-instruction() | text()" mode="m" priority="1">[<xsl:value-of select="local-name()"/>]</xsl:template>
        """, on: "<r a='1'><!--c--><?p x?>t</r>"), "[a][][p][]")
    }

    func testPathAndDocumentURIOfRoot() throws {
        let document = try XMLLoader.load(string: "<r><e/><e a='1'/></r>")
        document.documentURI = "file:///d/i.xml"
        let sheet = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="path((//e)[2]/@a), document-uri(root())"/></xsl:template>
        </xsl:stylesheet>
        """)
        XCTAssertEqual(try Transformer(sheet).run(on: document).stringValue,
                       "/Q{}r[1]/Q{}e[2]/@a file:///d/i.xml")
    }

    func testDocumentOfARelativeURIAgainstTheStylesheet() throws {
        // pattern/@documents: document(('b.xml')) relative to the
        // instance's base URI, through the caller's resolver
        let document = try XMLLoader.load(string: "<r/>")
        document.documentURI = "file:///d/i.xml"
        let sheet = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="document(('b.xml', 'b.xml'), /r)/s/@n"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///elsewhere/gen.xsl")
        var transformer = Transformer(sheet)
        transformer.documents = { uri in
            guard uri == "file:///d/b.xml" else { throw XDMError(.FODC0002, uri) }
            return "<s n='ok'/>"
        }
        XCTAssertEqual(try transformer.run(on: document).stringValue, "ok")
    }

    func testAForEachOverAVisitEachLetExpression() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/r"><xsl:for-each select="let $s:items := (c) return if (empty($s:items)) then . else $s:items">
            <xsl:value-of select="name()"/></xsl:for-each></xsl:template>
        """, on: "<r><c/><c/></r>", namespaces: "xmlns:s='urn:s'"), "cc")
    }

    func testAVariableWithContentAndAnAsAttributeBindsTheNodes() throws {
        XCTAssertEqual(try run("""
          <xsl:variable name="v" as="node()*"><p xmlns="urn:h">x</p></xsl:variable>
          <xsl:template match="/"><xsl:value-of select="count($v/self::h:p)"/></xsl:template>
        """, namespaces: "xmlns:h='urn:h'"), "1")
    }

    func testAGlobalParameterOverriddenAtRunTime() throws {
        XCTAssertEqual(try run("""
          <xsl:param name="p" select="'schema'"/>
          <xsl:template match="/"><xsl:value-of select="$p"/></xsl:template>
        """, parameters: ["p": [.atomic(.string("run"))]]), "run")
    }

    func testAGlobalVariableReferencedFromAMatchPattern() throws {
        XCTAssertEqual(try run("""
          <xsl:variable name="n" select="'e'"/>
          <xsl:template match="/"><xsl:apply-templates select="//*" mode="m"/></xsl:template>
          <xsl:template match="*[local-name() = $n]" mode="m">hit</xsl:template>
          <xsl:template match="*" mode="m"/>
        """, on: "<r><e/><f/></r>"), "hit")
    }
}

/// xsl:perform-sort beyond the one shape expand.xsl uses: the content as
/// the input, and the static refusal of content beside @select.
final class PerformSortTests: XCTestCase {
    func testTheContentIsTheInputWithoutSelect() throws {
        XCTAssertEqual(try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="count(()), '|'"/><xsl:perform-sort>
            <xsl:sort select="." order="descending"/><xsl:sequence select="(3, 1, 2)"/></xsl:perform-sort>
          </xsl:template>
        </xsl:stylesheet>
        """, document: "<r/>"), "0 |3 2 1")
    }

    func testContentBesideSelectIsXTSE1040() throws {
        XCTAssertThrowsError(try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><xsl:perform-sort select="1"><xsl:sort/>x</xsl:perform-sort></xsl:template>
        </xsl:stylesheet>
        """, document: "<r/>")) { error in
            XCTAssertTrue(String(describing: error).contains("XTSE1040"), "\(error)")
        }
    }
}

/// xsl:key with a sequence constructor instead of @use (§20.2.1) — the
/// shape a Schematron schema's foreign xsl:key may take
/// (xslt-key-element-content-01) — and the static refusal of both / neither.
final class KeyContentTests: XCTestCase {
    private func sheet(_ key: String) -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(key)
          <xsl:variable name="suffix" select="'!'"/>
          <xsl:template match="/"><xsl:value-of select="key('k', 'b!')/@n"/></xsl:template>
        </xsl:stylesheet>
        """
    }

    func testTheContentGivesTheKeyValues() throws {
        XCTAssertEqual(try Transformer.transform(stylesheet: sheet("""
          <xsl:key name="k" match="p"><xsl:sequence select="@id || $suffix"/></xsl:key>
        """), document: "<r><p id='a' n='1'/><p id='b' n='2'/></r>"), "2")
    }

    func testUseAndContentTogetherOrNeitherIsXTSE1205() {
        for key in ["<xsl:key name='k' match='p' use='@id'><xsl:sequence select='1'/></xsl:key>",
                    "<xsl:key name='k' match='p'/>"] {
            XCTAssertThrowsError(try StylesheetCompiler.compile(source: sheet(key)), key) { error in
                XCTAssertEqual(Transformer.errorCodeQName(error), "err:XTSE1205", "\(error)")
            }
        }
    }
}

/// A stylesheet with no base URI of its own takes the principal source's
/// for the run (the CL engine's rule): document('b.xml') reads the file
/// beside the source — Schematron's pattern/@documents in a generated
/// stylesheet. One with a base keeps it.
final class SourceBaseFallbackTests: XCTestCase {
    private func run(stylesheetBase: String) throws -> String {
        let document = try XMLLoader.load(string: "<r/>")
        document.documentURI = "file:///d/i.xml"
        let sheet = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="static-base-uri(), document('b.xml')/s/@n"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: stylesheetBase)
        var transformer = Transformer(sheet)
        transformer.documents = { uri in
            guard uri.hasSuffix("/b.xml") else { throw XDMError(.FODC0002, uri) }
            return "<s n='\(uri)'/>"
        }
        return try transformer.run(on: document).stringValue
    }

    func testNoStylesheetBaseFallsBackToTheSource() throws {
        XCTAssertEqual(try run(stylesheetBase: ""), "file:///d/i.xml file:///d/b.xml")
    }

    func testAStylesheetBaseIsKept() throws {
        XCTAssertEqual(try run(stylesheetBase: "file:///s/gen.xsl"), "file:///s/gen.xsl file:///s/b.xml")
    }
}
