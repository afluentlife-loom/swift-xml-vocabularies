import XCTest
import XDM
import XPath
@testable import XSLT

/// Text value templates (XSLT 3.0 §5.6.2): `[xsl:]expand-text` read at one
/// inherited reader (`StylesheetCompiler.expandsText`), the text node
/// compiled at one arm (`textNode`) through the AVT parser and evaluated by
/// the AVT evaluator.
final class TextValueTemplateTests: XCTestCase {

    private func transform(_ body: String, on xml: String = "<d><p>x</p></d>") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs">
          <xsl:output omit-xml-declaration="yes"/>
          \(body)
        </xsl:stylesheet>
        """)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: xml))
        return try Serializer.serialize(result, parameters: compiled.serialization)
    }

    private func code(_ body: String) -> String? {
        do { _ = try transform(body); return nil } catch { return ShadowAttributeTests.code(of: error) }
    }

    func testOnExpandsAndOffIsLiteral() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r>{count(//p)} and {1 + 1}</r></xsl:template>
            """#), "<r>1 and 2</r>")
        for off in ["no", "false", "0"] {
            XCTAssertEqual(try transform("""
                <xsl:template match="/" expand-text="\(off)"><r>{count(//p)}</r></xsl:template>
                """), "<r>{count(//p)}</r>", off)
        }
        // Absent everywhere: the default is no.
        XCTAssertEqual(try transform(#"<xsl:template match="/"><r>{1}</r></xsl:template>"#), "<r>{1}</r>")
    }

    /// A "}" that closes a brace the EXPRESSION opened — a map or array
    /// constructor — does not end it (nor would an inline function body's,
    /// which this parser does not read yet)
    /// (sf-xml-to-json-002: `{xml-to-json(., map{'indent':true()})}`).
    func testTheExpressionsOwnBracesDoNotCloseIt() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r a="{map{'k':1}?k}">{            map{'a':array{2,3}}?a?2}|{map{'f':upper-case#1}?f('x')}|{'}'}</r></xsl:template>
            """#), "<r a=\"1\">3|X|}</r>")
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="yes"><r>{map{'k':1}</r></xsl:template>"#),
                       "XTSE0350")
    }

    /// "the innermost ancestor element that has such an attribute": from the
    /// xsl:stylesheet, through a literal result element's xsl:expand-text,
    /// overridden on a descendant either way.
    func testInheritedAndOverridden() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            expand-text="yes">
          <xsl:output omit-xml-declaration="yes"/>
          <xsl:template match="/">
            <r>{1}<a xsl:expand-text="no">{2}<b xsl:expand-text="yes">{3}</b></a><c>{4}</c></r>
          </xsl:template>
        </xsl:stylesheet>
        """)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(try Serializer.serialize(result, parameters: compiled.serialization),
                       "<r>1<a>{2}<b>3</b></a><c>4</c></r>")
        // On a literal result element the no-namespace spelling is an
        // ordinary attribute of the result, and governs nothing.
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/"><r expand-text="yes">{1}</r></xsl:template>
            """#), #"<r expand-text="yes">{1}</r>"#)
    }

    /// `{{` and `}}` are literal braces in a fixed part; a brace inside a
    /// string literal does not end the expression; an empty `{}` is "a
    /// zero-length string".
    func testDoubledBracesAndEmptyExpressions() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r>{{a}} {'}'} {} {(: c :)}x</r></xsl:template>
            """#), "<r>{a} }  x</r>")
    }

    /// "a child of an xsl:text instruction": its whitespace kept, the
    /// templates expanded; with expand-text off, literal.
    func testInsideXslText() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r><xsl:text> {name(/*)} </xsl:text></r></xsl:template>
            """#), "<r> d </r>")
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r><xsl:text expand-text="no">{1}</xsl:text></r></xsl:template>
            """#), "<r>{1}</r>")
    }

    /// The effective value by §5.7.2: a sequence joined with single spaces,
    /// whatever separator a containing xsl:value-of has; whitespace-only
    /// fixed parts significant.
    func testEffectiveValueAndSeparator() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r><xsl:value-of separator="-">{1 to 3}</xsl:value-of></r></xsl:template>
            """#), "<r>1 2 3</r>")
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><r>{1} {2}</r></xsl:template>
            """#), "<r>1 2</r>")
        XCTAssertEqual(try transform(#"""
            <xsl:template match="/" expand-text="yes"><xsl:message>{1}</xsl:message><r/></xsl:template>
            """#), "<r/>")
    }

    /// §5.6: XTSE0350 (an unclosed `{`), XTSE0370 (a lone `}`), "the
    /// appropriate XPath error code" for an expression's own static error,
    /// and XTSE0020 for an expand-text that is not boolean.
    func testErrorsByTheSpecsText() {
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="yes"><r>{1</r></xsl:template>"#), "XTSE0350")
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="yes"><r>a}b</r></xsl:template>"#), "XTSE0370")
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="yes"><r>{1 +}</r></xsl:template>"#), "XPST0003")
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="yes"><r>{$nope}</r></xsl:template>"#), "XPST0008")
        XCTAssertEqual(code(#"<xsl:template match="/" expand-text="maybe"><r>x</r></xsl:template>"#), "XTSE0020")
        // The same brace rules in an attribute value template, now coded.
        XCTAssertEqual(code(#"<xsl:template match="/"><r a="{1"/></xsl:template>"#), "XTSE0350")
        XCTAssertEqual(code(#"<xsl:template match="/"><r a="}"/></xsl:template>"#), "XTSE0370")
        // Off, the same text is data.
        XCTAssertNil(code(#"<xsl:template match="/"><r>{1 a}b</r></xsl:template>"#))
    }

    /// A shadow computes expand-text, through the one standard-attribute door.
    func testAShadowExpandText() throws {
        XCTAssertEqual(try transform(#"""
            <xsl:param name="E" static="yes" select="'yes'"/>
            <xsl:template match="/" _expand-text="{$E}"><r>{2 * 2}</r></xsl:template>
            """#), "<r>4</r>")
    }
}
