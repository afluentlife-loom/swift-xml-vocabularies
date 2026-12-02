import XCTest
import XDM
@testable import XSLT

/// The W3C XSLT 3.0 cases that went from pass to REFUSED when an
/// xsl:variable's `as` began to be enforced (390499b, `DeclaredType`).
/// Each refusal was an older gap the ignored `as` had been hiding, fixed
/// at its own owner; the stylesheets are the catalogue's, the expected
/// results the catalogue's (surveyed 2026-10-19 against main 64d3283).
final class DeclaredTypeCasePinTests: XCTestCase {

    /// STYLESHEET on SOURCE (or a stand-in node), from INITIAL when
    /// named — the survey's invocation, without the export.
    private func run(_ stylesheet: String, on source: String = "<stand-in/>",
                     initial: String? = nil) throws -> String {
        var transformer = Transformer(try StylesheetCompiler.compile(source: stylesheet))
        transformer.initialTemplate = initial
        let result = try transformer.run(on: try XMLLoader.load(string: source))
        return try Serializer.serialize(result, parameters: transformer.stylesheet.serialization)
    }

    private func assertSameTree(_ actual: String, _ expected: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(XSLTCorpusTests.sameTree(actual, expected),
                      "got \(actual.debugDescription)", file: file, line: line)
    }

    /// Exactly EXPECTED, past the XML declaration — where the namespaces
    /// are the point, since `sameTree` compares no declarations (which is
    /// how mode-0009 read "equiv" with its namespace node dropped).
    private func assertSerialized(_ actual: String, _ expected: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        var body = Substring(actual)
        if body.hasPrefix("<?xml"), let end = body.range(of: "?>") { body = body[end.upperBound...] }
        XCTAssertEqual(body.trimmingCharacters(in: .whitespacesAndNewlines), expected,
                       file: file, line: line)
    }

    // MARK: - namespace-node() and schema-element() in a sequence type

    func testCopyOf009() throws {
        assertSameTree(try run(#"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:xs="http://www.w3.org/2001/XMLSchema"
            xmlns:cc="http://copy2195.com/"
            exclude-result-prefixes="xs">
        <xsl:import-schema namespace="http://copy2195.com/">
            <xs:schema targetNamespace="http://copy2195.com/">
                <xs:element name="e">
                    <xs:complexType>
                             <xs:attribute name="a" type="xs:QName"/>
                     </xs:complexType>
                </xs:element>
            </xs:schema>
        </xsl:import-schema>
        <xsl:template match="/">
          <xsl:variable name="e" as="schema-element(cc:e)">
            <cc:e a="cc:qname-value" xsl:validation="strict"/>
          </xsl:variable>
          <out>
            <xsl:sequence select="copy-of($e/@*)"/>
          </out>
        </xsl:template>
        </xsl:stylesheet>
        """#, on: "<doc/>"),
        #"<out xmlns:cc="http://copy2195.com/" a="cc:qname-value"/>"#)
    }

    /// mode-0009 (0010, 0012 and 0013 differ only in @streamable).
    func testMode0009() throws {
        assertSerialized(try run(#"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
          xmlns:xs="http://www.w3.org/2001/XMLSchema"
          exclude-result-prefixes="xs">
          <xsl:mode name="c" on-no-match="shallow-copy" streamable="no"/>
          <xsl:mode name="d" on-no-match="shallow-skip" streamable="no"/>
          <xsl:mode name="s" on-no-match="text-only-copy" streamable="no"/>
          <xsl:variable name="temp" as="namespace-node()">
            <xsl:namespace name="a">http://abracadabra.com/</xsl:namespace>
          </xsl:variable>
          <xsl:template name="main">
            <out>
              <c><xsl:apply-templates select="$temp" mode="c"/></c>
              <d><xsl:apply-templates select="$temp" mode="d"/></d>
              <s><xsl:apply-templates select="$temp" mode="s"/></s>
            </out>
          </xsl:template>
        </xsl:stylesheet>
        """#, initial: "main"),
        #"<out><c xmlns:a="http://abracadabra.com/"/><d/><s/></out>"#)
    }

    /// The minimal form: xsl:namespace at the top of a sequence
    /// constructor is a parentless namespace node, and copying one into
    /// an element declares it — through xsl:sequence, xsl:copy-of and a
    /// shallow-copy mode alike.
    func testAParentlessNamespaceNodeAndItsCopy() throws {
        assertSerialized(try run(#"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:mode name="c" on-no-match="shallow-copy"/>
          <xsl:template match="/">
            <xsl:variable name="n" as="item()*"><xsl:namespace name="q">urn:q</xsl:namespace></xsl:variable>
            <out count="{count($n)}" kind="{$n instance of namespace-node()}" parent="{exists($n/..)}">
              <s><xsl:sequence select="$n"/></s><c><xsl:copy-of select="$n"/></c>
              <m><xsl:apply-templates select="$n" mode="c"/></m><e/>
            </out>
          </xsl:template>
        </xsl:stylesheet>
        """#),
        #"<out count="1" kind="true" parent="false"><s xmlns:q="urn:q"/><c xmlns:q="urn:q"/><m xmlns:q="urn:q"/><e/></out>"#)
    }

    // MARK: - a zero-length text node at depth zero

    /// construct-node-018 (019 and 020 put the same value-of in a PI and
    /// a comment): the zero-length text nodes are values of `as="text()"`
    /// variables, and are removed only when the value-of forms content.
    func testConstructNode018() throws {
        assertSameTree(try run(#"""
        <t:transform xmlns:t="http://www.w3.org/1999/XSL/Transform" version="2.0">
           <t:template match="doc">
        		    <t:text>
        </t:text>
        		    <t:variable name="zero-length-t1" as="text()">
          			    <t:value-of select="''"/>
        		    </t:variable>
        		    <t:variable name="zero-length-t2" as="text()">
          			    <t:text/>
        		    </t:variable>
           		<out>
                 <t:text>
        </t:text>
                 <t:value-of separator="-"
                             select="('Old', '', 'est', $zero-length-t1, 'att', '', 'rib', $zero-length-t2,'ute')"/>
                 <t:text>
        </t:text>
              </out>
        	  </t:template>
        </t:transform>
        """#, on: "<doc/>"),
        "\n<out>\nOld--est-att--rib-ute\n</out>")
    }

    func testMessage0304() throws {
        assertSameTree(try run(#"""
        <xsl:transform xmlns:xs="http://www.w3.org/2001/XMLSchema"
           xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="2.0" exclude-result-prefixes="xs">
           <xsl:template match="/">
              <xsl:variable name="zero-length-string" as="xs:string">
                 <xsl:value-of select="''"/>
              </xsl:variable>
              <xsl:variable name="zero-length-text" as="text()">
                 <xsl:text/>
              </xsl:variable>
              <out>
                 <xsl:message select="'Error Message:'">
                    <xsl:value-of
                       select="('a', '', 'b', $zero-length-string, 'c', $zero-length-text,'d', no-such-node,'e')"
                       separator="|"/>
                 </xsl:message>
              </out>
           </xsl:template>
           <xsl:template match="text()"/>
        </xsl:transform>
        """#, on: "<docs><message> This </message></docs>"),
        "<out/>")
    }

    /// The minimal form: one zero-length text node in a sequence; atomized
    /// to "" for `xs:string`; gone once it is content; and a zero-length
    /// STRING beside it is still a separated item.
    func testAZeroLengthTextNodeIsAnItemUntilItIsContent() throws {
        XCTAssertEqual(try run(#"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
          xmlns:xs="http://www.w3.org/2001/XMLSchema"><xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:variable name="t" as="item()*"><xsl:value-of select="''"/><xsl:text/></xsl:variable>
            <xsl:variable name="s" as="xs:string"><xsl:text/></xsl:variable>
            <xsl:variable name="e" as="element()"><e><xsl:sequence select="$t"/><xsl:copy-of select="$t"/></e></xsl:variable>
            <xsl:value-of select="count($t), $t instance of text()+, string-length($s), count($e/node())"/>
            <xsl:value-of select="('a', $t, 'b', '', 'c')" separator="-"/>
          </xsl:template>
        </xsl:stylesheet>
        """#), "2 true 0 0a-b--c")
    }

    // MARK: - an extension instruction performs fallback

    /// xslt-compat-013: `<ext:instruction>` with an empty xsl:fallback is
    /// an empty sequence, which `document-node(element(foo))?` allows. As
    /// a literal result element it was an element, and refused.
    func testXsltCompat013() throws {
        assertSameTree(try run(#"""
        <xsl:stylesheet
          version="2.0"
          xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
          xmlns:xs="http://www.w3.org/2001/XMLSchema"
          xmlns:ext="http://example.com/extensions"
          extension-element-prefixes="ext"
          exclude-result-prefixes="xs">
          <xsl:template match="/">
            <xsl:variable name="test" as="document-node(element(foo))?">
              <ext:instruction>
                <!-- Remove this and the error clears -->
                <xsl:fallback/>
              </ext:instruction>
            </xsl:variable>
            <xsl:if test="$test/foo[@bar]">
              <xsl:message>This is works fine</xsl:message>
            </xsl:if>
            <xsl:if test="$test/foo[@bar ne 'baz']">
              <xsl:message>This is works fine</xsl:message>
            </xsl:if>
            <xsl:if test="$test/foo[@bar eq 'baz']">
              <xsl:message>This throws "XPTY0020"</xsl:message>
            </xsl:if>
            <xsl:if test="$test/foo[@bar = 'baz']">
              <xsl:message>This also throws "XPTY0020"</xsl:message>
            </xsl:if>
            <xsl:variable name="works" as="element()?">
              <ext:instruction>
                <xsl:fallback/>
              </ext:instruction>
            </xsl:variable>
            <xsl:if test="$works[@bar eq 'baz']">
              <xsl:message>This is works fine</xsl:message>
            </xsl:if>
            <a/>
          </xsl:template>
        </xsl:stylesheet>
        """#, on: "<doc/>"),
        "<a/>")
    }

    /// The minimal form: every xsl:fallback child runs, each in its own
    /// scope; none is XTDE1450 when evaluated (and only then); the
    /// designation is scoped to its bearer, and a literal result element
    /// designates with xsl:extension-element-prefixes.
    func testAnExtensionInstructionPerformsFallback() throws {
        let stylesheet = #"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
          xmlns:x="urn:x"><xsl:output method="text"/>
          <xsl:template match="/" extension-element-prefixes="x">
            <x:i><xsl:fallback><xsl:variable name="v" select="1"/><xsl:value-of select="$v"/></xsl:fallback>
              <xsl:fallback><xsl:variable name="v" select="2"/><xsl:value-of select="$v"/></xsl:fallback></x:i>
            <xsl:if test="false()"><x:none/></xsl:if>
            <xsl:call-template name="t"/>
          </xsl:template>
          <xsl:template name="t">
            <xsl:value-of select="count(//x:literal)"/>
            <xsl:variable name="e" as="element()"><x:literal/></xsl:variable>
            <xsl:value-of select="name($e)"/>
            <w xsl:extension-element-prefixes="x"><x:i><xsl:fallback>3</xsl:fallback></x:i></w>
            BODY
          </xsl:template>
        </xsl:stylesheet>
        """#
        XCTAssertEqual(try run(stylesheet.replacingOccurrences(of: "BODY", with: "")),
                       "120x:literal3")
        XCTAssertThrowsError(try run(stylesheet.replacingOccurrences(
            of: "BODY", with: #"<w xsl:extension-element-prefixes="x"><x:none/></w>"#))) {
            XCTAssertEqual(Transformer.errorCodeQName($0), "err:XTDE1450", "\($0)")
        }
    }

    /// The minimal form: each kind test as a variable's `as`, and one
    /// that must still refuse.
    func testNamespaceNodeAndSchemaElementAsDeclaredTypes() throws {
        let stylesheet = #"""
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
          xmlns:p="urn:p"><xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:variable name="n" as="namespace-node()" select="/*/namespace::xml"/>
            <xsl:variable name="e" as="schema-element(p:e)"><p:e/></xsl:variable>
            <xsl:value-of select="name($n), local-name($e)"/>
          </xsl:template>
        </xsl:stylesheet>
        """#
        XCTAssertEqual(try run(stylesheet), "xml e")
        XCTAssertThrowsError(try run(stylesheet.replacingOccurrences(of: "<p:e/>", with: "<p:f/>"))) {
            XCTAssertEqual(Transformer.errorCodeQName($0), "err:XTTE0570", "\($0)")
        }
    }
}
