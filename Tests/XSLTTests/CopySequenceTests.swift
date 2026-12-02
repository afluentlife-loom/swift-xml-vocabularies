import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:copy`, `xsl:sequence`, `xsl:message` — and the focus change
/// underneath them.
///
/// The headline is the IDENTITY TEMPLATE, which is not one feature
/// among several: "copy everything, but change this one thing" is how
/// most real stylesheets are written, and without `xsl:copy` it cannot
/// be said at all.
final class CopySequenceTests: XCTestCase {

    private func run(_ stylesheet: String, on xml: String) throws -> String {
        try Transformer.transform(stylesheet: stylesheet, document: xml)
    }

    private func sheet(_ body: String, method: String = "xml") -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="\(method)"/>
          \(body)
        </xsl:stylesheet>
        """
    }

    // MARK: The identity template

    private let identity = """
      <xsl:template match="@*|node()">
        <xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy>
      </xsl:template>
    """

    func testIdentityTransformReproducesTheDocument() throws {
        let xml = "<a x=\"1\"><b>text</b><!--c--><d/></a>"
        let out = try run(sheet(identity), on: xml)
        XCTAssertTrue(out.hasSuffix(xml), "got \(out)")
    }

    func testIdentityWithOneOverride() throws {
        // The reason the identity template matters: everything is
        // preserved EXCEPT the rule that overrides it.
        let out = try run(sheet(identity + """
          <xsl:template match="b"><B><xsl:apply-templates/></B></xsl:template>
        """), on: "<a><b>text</b><c/></a>")
        XCTAssertTrue(out.hasSuffix("<a><B>text</B><c/></a>"), "got \(out)")
    }

    func testCopyIsShallow() throws {
        // No body: the children of the original are NOT copied. That is
        // the difference from xsl:copy-of, and the whole reason both
        // instructions exist.
        let out = try run(sheet("""
          <xsl:template match="/"><xsl:for-each select="//a"><xsl:copy/></xsl:for-each></xsl:template>
        """), on: "<a><b/></a>")
        XCTAssertTrue(out.hasSuffix("<a/>"), "got \(out)")
    }

    // MARK: Pattern memoisation

    func testAPatternWithAVariableIsNotMemoised() throws {
        // The general matcher caches what a pattern matched, per
        // document — an 11x speedup on the W3C suite. It must NOT
        // cache a pattern whose answer depends on a variable: the same
        // pattern legitimately matches different nodes as the variable
        // changes, and number-0403 in the W3C suite (`from="chapter[$v3]"`
        // with $v3 computed per invocation) is exactly that case.
        let document = try XMLLoader.load(string: "<c><a/><a/></c>")
        let pattern = try Pattern.compile("a[$n]")
        let first = try XCTUnwrap(document.children.first?.children.first)

        var one = XPathEnvironment(contextItem: .node(document))
        one.variables["n"] = [.atomic(.number(.integer(1)))]
        var two = XPathEnvironment(contextItem: .node(document))
        two.variables["n"] = [.atomic(.number(.integer(2)))]

        XCTAssertTrue(pattern.matches(first, one))
        XCTAssertFalse(pattern.matches(first, two), "a stale memo answered here")
        XCTAssertTrue(pattern.matches(first, one))
    }

    func testAPatternWithoutAVariableGivesTheSameAnswerTwice() throws {
        // The other half: caching is on for the common case, and the
        // second answer must equal the first.
        let document = try XMLLoader.load(string: "<c><a/><b/></c>")
        let pattern = try Pattern.compile("c/a")
        let a = try XCTUnwrap(document.children.first?.children.first)
        let env = XPathEnvironment(contextItem: .node(document))
        XCTAssertTrue(pattern.matches(a, env))
        XCTAssertTrue(pattern.matches(a, env))
    }

    // MARK: A focus that is not a node

    func testForEachOverAtomicValues() throws {
        // `1 to 4` selects four integers. Filtering the selection to
        // nodes made this loop run zero times and produce an empty
        // result — no error, just a wrong answer.
        let out = try run(sheet("""
          <xsl:template match="/"><xsl:for-each select="1 to 4"><xsl:value-of select="."/>|</xsl:for-each></xsl:template>
        """, method: "text"), on: "<doc/>")
        XCTAssertEqual(out, "1|2|3|4|")
    }

    func testPositionAndLastOverAnAtomicSelection() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><xsl:for-each select="('a','b','c')"><xsl:value-of select="position()"/>/<xsl:value-of select="last()"/><xsl:text> </xsl:text></xsl:for-each></xsl:template>
        """, method: "text"), on: "<doc/>")
        XCTAssertEqual(out, "1/3 2/3 3/3 ")
    }

    func testApplyTemplatesWithoutSelectNeedsANodeContext() throws {
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><xsl:for-each select="1 to 2"><xsl:apply-templates/></xsl:for-each></xsl:template>
        """), on: "<doc/>")) { error in
            // XSLT 3.0 §6.3 names the code: XTTE0510, not the axis step's
            // XPTY0020 (W3C apply-templates-002).
            XCTAssertEqual((error as? XDMError)?.code, .XTTE0510)
        }
    }

    // MARK: xsl:sequence

    func testSequenceOfAtomicsIsSpaceSeparated() throws {
        // §5.7.1: adjacent atomic values appended to a tree are
        // separated by one space. Without it, "1 2" would serialise as
        // "12" and a two-item sequence would be indistinguishable from
        // the number twelve.
        let out = try run(sheet("""
          <xsl:template match="/"><xsl:sequence select="1, 2, 3"/></xsl:template>
        """, method: "text"), on: "<doc/>")
        XCTAssertEqual(out, "1 2 3")
    }

    func testSequenceWithoutSelectUsesItsContent() throws {
        // @select is optional in 3.0 — the content is the constructor.
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:sequence><i>x</i></xsl:sequence></out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.hasSuffix("<out><i>x</i></out>"), "got \(out)")
    }

    func testSequenceOfNodesCopiesThem() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:sequence select="//b"/></out></xsl:template>
        """), on: "<a><b>1</b><b>2</b></a>")
        XCTAssertTrue(out.hasSuffix("<out><b>1</b><b>2</b></out>"), "got \(out)")
    }

    // MARK: xsl:message

    func testMessageDoesNotReachTheResult() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:message>diagnostic</xsl:message>kept</out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.contains("<out>kept</out>"), "got \(out)")
        XCTAssertFalse(out.contains("diagnostic"))
    }

    func testMessageTerminateStopsTheTransform() throws {
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><xsl:message terminate="yes">stop here</xsl:message><out/></xsl:template>
        """), on: "<doc/>")) { error in
            guard case .terminated(let text)? = error as? XSLTError else {
                return XCTFail("expected .terminated, got \(error)")
            }
            XCTAssertEqual(text, "stop here")
        }
    }

    /// terminate is an AVT (§23.1), read when the message runs; a value
    /// other than yes or no is XTDE0030 (plan-0042 S4: W3C message-0101).
    func testMessageTerminateIsComputed() throws {
        let stylesheet = sheet("""
          <xsl:param name="t" select="'no'"/>
          <xsl:template match="/"><out><xsl:message terminate="{$t}">m</xsl:message></out></xsl:template>
        """)
        XCTAssertTrue(try run(stylesheet, on: "<doc/>").contains("<out/>"))
        XCTAssertThrowsError(try run(stylesheet.replacingOccurrences(of: "'no'", with: "'yes'"), on: "<doc/>")) {
            guard case .terminated? = $0 as? XSLTError else { return XCTFail("expected .terminated, got \($0)") }
        }
        XCTAssertThrowsError(try run(stylesheet.replacingOccurrences(of: "'no'", with: "'maybe'"), on: "<doc/>")) {
            XCTAssertEqual(($0 as? XDMError)?.code, ErrorCode("XTDE0030"))
        }
    }

    /// §3.10: an XSLT element 3.0 does not define, under version="4.0",
    /// runs its xsl:fallback children; with none it is XTDE1450 when
    /// evaluated (W3C forwards-201..205).
    func testAnUnknownElementInForwardsCompatibleModeFallsBack() throws {
        XCTAssertTrue(try run(sheet("""
          <xsl:template match="/"><out><xsl:future version="4.0"><x/><xsl:fallback>a</xsl:fallback><xsl:fallback>b</xsl:fallback></xsl:future></out></xsl:template>
        """), on: "<doc/>").contains("<out>ab</out>"))
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><out><xsl:future version="4.0"/></out></xsl:template>
        """), on: "<doc/>")) {
            XCTAssertEqual(($0 as? XDMError)?.code, ErrorCode("XTDE1450"))
        }
    }

    /// xsl:assert (§23.2): a true test does nothing; a false one is
    /// XTMM9001, or the error-code it names, with its message.
    func testAssert() throws {
        XCTAssertTrue(try run(sheet("""
          <xsl:template match="/"><out><xsl:assert test="1 = 1">no</xsl:assert></out></xsl:template>
        """), on: "<doc/>").contains("<out/>"))
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><out><xsl:assert test="1 = 2" select="'said', 2"/></out></xsl:template>
        """), on: "<doc/>")) {
            XCTAssertEqual(($0 as? XDMError)?.code, ErrorCode("XTMM9001"))
            XCTAssertEqual(($0 as? XDMError)?.message, "said 2")
        }
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><out><xsl:assert test="false()" error-code="my:E1" xmlns:my="urn:my">m</xsl:assert></out></xsl:template>
        """), on: "<doc/>")) {
            XCTAssertEqual(($0 as? XDMError)?.code, ErrorCode(namespaceURI: "urn:my", localName: "E1", prefix: "my"))
        }
    }

    /// rollback-output (§8.3, default yes): a caught error leaves nothing
    /// of the try body's result; with no, what was written stays.
    func testTryRollsBackTheBodysOutput() throws {
        func out(_ rollback: String) throws -> String {
            try run(sheet("""
              <xsl:template match="/"><out><xsl:try \(rollback)>A<b/><xsl:value-of select="1 div 0"/><xsl:catch errors="*">B</xsl:catch></xsl:try>C</out></xsl:template>
            """), on: "<doc/>")
        }
        let rolledBack = try out(""), kept = try out(#"rollback-output="no""#)
        XCTAssertTrue(rolledBack.contains("<out>BC</out>"), rolledBack)
        XCTAssertTrue(kept.contains("<out>A<b/>BC</out>"), kept)
    }

    /// xsl:catch binds every $err: variable of §8.3; the locations are
    /// empty, as the CL engine's are for an XPath error (W3C try-002).
    func testCatchBindsTheLocationVariablesEmpty() throws {
        let out = try run(sheet("""
          <xsl:template match="/" xmlns:err="http://www.w3.org/2005/xqt-errors"><out><xsl:try select="1 div 0"><xsl:catch errors="*"><xsl:value-of select="count(($err:module, $err:line-number, $err:column-number, $err:additional)), $err:code"/></xsl:catch></xsl:try></out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.contains(">0 err:FOAR0001</out>"), "got \(out)")
    }

    // MARK: xsl:copy of an atomic value (§11.9.1) — issue #19 L1

    func testCopyOfAnAtomicIsTheItemNotText() throws {
        // The variable receives three INTEGERS. The copy used to write
        // text nodes — invisible under as="xs:integer*", whose function
        // conversion casts them back, so the `as` here is item()*.
        let out = try run(sheet("""
          <xsl:template match="/">
            <xsl:variable name="v" as="item()*">
              <xsl:for-each select="1 to 3"><xsl:copy/></xsl:for-each>
            </xsl:variable>
            <out><xsl:value-of select="count($v), $v[3] instance of xs:integer, $v[3] instance of node()"
                   xmlns:xs="http://www.w3.org/2001/XMLSchema"/></out>
          </xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.hasSuffix("<out>3 true false</out>"), "got \(out)")
    }

    func testAdjacentCopiedAtomicsAreSpaceSeparated() throws {
        // si-copy-002's shape: one atomic per xsl:copy, the separator
        // between them belongs to neither instruction.
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:for-each select="1, 2, 3"><xsl:copy/></xsl:for-each></out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.hasSuffix("<out>1 2 3</out>"), "got \(out)")
    }

    func testTextThenAtomicsSeparatesOnlyTheAtomics() throws {
        // si-copy-007's shape: copied TEXT nodes abut; atomics after them
        // are separated from each other and not from the text.
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:for-each select="//p/text(), 101, 102"><xsl:copy/></xsl:for-each></out></xsl:template>
        """), on: "<a><p>x</p><p>y</p></a>")
        XCTAssertTrue(out.hasSuffix("<out>xy101 102</out>"), "got \(out)")
    }

    func testAdjacentSequencedAtomicsAreSpaceSeparated() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:sequence select="1"/><xsl:sequence select="2"/>|<xsl:sequence select="3"/></out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.hasSuffix("<out>1 2|3</out>"), "got \(out)")
    }

    func testCopySelectCopiesTheSelectedItem() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:for-each select="//b"><xsl:copy select="data(@v)"/></xsl:for-each><xsl:copy select="//c"><xsl:attribute name="n" select="name()"/></xsl:copy></out></xsl:template>
        """), on: "<a><b v='-1.5'/><b v='2'/><c/></a>")
        XCTAssertTrue(out.hasSuffix("<out>-1.5 2<c n=\"c\"/></out>"), "got \(out)")
    }

    func testCopySelectOfNothingCopiesNothing() throws {
        let out = try run(sheet("""
          <xsl:template match="/"><out><xsl:copy select="//none">body</xsl:copy></out></xsl:template>
        """), on: "<doc/>")
        XCTAssertTrue(out.hasSuffix("<out/>"), "got \(out)")
    }

    func testCopySelectOfTwoItemsIsXTTE3180() throws {
        XCTAssertThrowsError(try run(sheet("""
          <xsl:template match="/"><xsl:copy select="1, 2"/></xsl:template>
        """), on: "<doc/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XTTE3180, "got \(error)")
        }
    }
}
