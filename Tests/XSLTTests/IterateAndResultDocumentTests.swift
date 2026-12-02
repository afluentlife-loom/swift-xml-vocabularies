import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:iterate` and `xsl:result-document`.
final class IterateAndResultDocumentTests: XCTestCase {

    private func run(_ body: String, on xml: String = "<d><i>1</i><i>2</i><i>3</i></d>")
        throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml)
    }

    // MARK: xsl:iterate

    func testParametersCarryBetweenItems() throws {
        // The reason the instruction exists: a running total without
        // recursion.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:param name="total"
            select="0"/><xsl:value-of select="$total + ."/>|<xsl:next-iteration>
            <xsl:with-param name="total" select="$total + ."/></xsl:next-iteration>
          </xsl:iterate></xsl:template>
        """), "1|3|6|")
    }

    func testOnCompletionSeesTheFinalParameters() throws {
        // Reporting the total AFTER the loop is what the clause is
        // for, and the enclosing focus does not have it.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:param name="total"
            select="0"/><xsl:next-iteration><xsl:with-param name="total"
            select="$total + ."/></xsl:next-iteration><xsl:on-completion>total=<xsl:value-of
            select="$total"/></xsl:on-completion></xsl:iterate></xsl:template>
        """), "total=6")
    }

    func testBreakStopsTheLoopAndMayEmit() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:choose>
            <xsl:when test=". = 2"><xsl:break>stopped at <xsl:value-of
              select="."/></xsl:break></xsl:when>
            <xsl:otherwise><xsl:value-of select="."/>|</xsl:otherwise>
          </xsl:choose></xsl:iterate></xsl:template>
        """), "1|stopped at 2")
    }

    func testBreakSkipsOnCompletion() throws {
        // Running both would make xsl:break mean "and also finish".
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:if test=". = 2">
            <xsl:break/></xsl:if><xsl:value-of select="."/><xsl:on-completion>[done]
            </xsl:on-completion></xsl:iterate></xsl:template>
        """), "1")
    }

    func testBreakUnwindsFromInsideNestedInstructions() throws {
        // The signal is thrown rather than returned precisely so that
        // a break inside an xsl:if inside an xsl:for-each still leaves
        // the LOOP.
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:for-each select=".">
            <xsl:if test=". = 2"><xsl:break/></xsl:if></xsl:for-each>
            <xsl:value-of select="."/></xsl:iterate></xsl:template>
        """), "1")
    }

    func testPositionCountsItems() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><xsl:iterate select="//i"><xsl:value-of
            select="position()"/>/<xsl:value-of select="last()"/><xsl:text> </xsl:text></xsl:iterate></xsl:template>
        """), "1/3 2/3 3/3 ")
    }

    // MARK: xsl:result-document

    func testSecondaryDocumentsAreCollected() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><index><xsl:for-each select="//page">
            <link href="{@id}.html"><xsl:value-of select="@id"/></link>
            <xsl:result-document href="{@id}.html"><html><h1><xsl:value-of
              select="."/></h1></html></xsl:result-document>
          </xsl:for-each></index></xsl:template>
        </xsl:stylesheet>
        """
        let document = try XPathDocument(
            string: "<site><page id='a'>Alpha</page><page id='b'>Beta</page></site>",
            preserveWhitespace: false)
        let result = try Transformer(StylesheetCompiler.compile(source: sheet))
            .resultDocuments(from: document.root)

        // The principal result has the index and NOT the pages: a
        // shared builder is exactly how the content would have leaked
        // into it.
        XCTAssertEqual(result.principal.xmlString,
                       "<index><link href=\"a.html\">a</link><link href=\"b.html\">b</link></index>")
        XCTAssertEqual(result.secondary.map(\.href), ["a.html", "b.html"])
        XCTAssertEqual(result["b.html"]?.xmlString, "<html><h1>Beta</h1></html>")
    }

    func testTheOrderIsTheOrderTheyWereStarted() throws {
        // A slot is reserved before the body runs, so a NESTED
        // result-document does not finish first and appear first.
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><xsl:result-document href="outer.xml"><o>
            <xsl:result-document href="inner.xml"><i/></xsl:result-document>
          </o></xsl:result-document></xsl:template>
        </xsl:stylesheet>
        """
        let document = try XPathDocument(string: "<d/>")
        let result = try Transformer(StylesheetCompiler.compile(source: sheet))
            .resultDocuments(from: document.root)
        XCTAssertEqual(result.secondary.map(\.href), ["outer.xml", "inner.xml"])
    }

    // MARK: - N4: the principal result, URIs, and each result's parameters (XSLT 3.0 §25.1)

    private func results(_ body: String, top: String = "", base: String? = nil) throws
        -> TransformResult {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                        xmlns:my="urn:my" exclude-result-prefixes="my">\(top)
          <xsl:template match="/">\(body)</xsl:template>
        </xsl:stylesheet>
        """
        var transformer = Transformer(try StylesheetCompiler.compile(source: sheet))
        transformer.baseOutputURI = base
        return try transformer.resultDocuments(from: try XPathDocument(string: "<d/>").root)
    }

    private func code(_ error: Error) -> String? { (error as? XDMError)?.code.value }

    /// No href, or href="", is the base output URI: the principal result
    /// (result-document-0204 / -0212), not a secondary one.
    /// The same rule in PIECE mode (runPieces): the principal is the
    /// href-less result-document's, byte for byte what the tree sink
    /// gives, and a non-empty implicit result beside it is XTDE1490.
    func testPieceModeSubstitutesThePrincipalResult() throws {
        func both(_ body: String) throws -> (String, String) {
            let compiled = try StylesheetCompiler.compile(source: """
                <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                    xmlns:f="urn:f" exclude-result-prefixes="f">
                  <xsl:function name="f:doc"><xsl:result-document><fn/></xsl:result-document></xsl:function>
                  <xsl:template match="/">\(body)</xsl:template>
                </xsl:stylesheet>
                """)
            let source = try XPathDocument(string: "<d/>").root
            return (Serializer.serialize(try Transformer(compiled).run(on: source), method: .xml),
                    Serializer.serialize(try Transformer(compiled).runPieces(on: source), method: .xml))
        }
        let (tree, pieces) = try both("<xsl:result-document><out a='1'><i/></out></xsl:result-document>")
        XCTAssertTrue(tree.hasSuffix("<out a=\"1\"><i/></out>"), tree)
        XCTAssertEqual(pieces, tree)
        // Written inside a sequence body (a function): a tree fragment,
        // copied into pieces.
        let (fnTree, fnPieces) = try both("<xsl:sequence select=\"f:doc()\"/>")
        XCTAssertTrue(fnTree.hasSuffix("<fn/>"), fnTree)
        XCTAssertEqual(fnPieces, fnTree)
        XCTAssertThrowsError(try both("<x/><xsl:result-document><out/></xsl:result-document>")) {
            XCTAssertEqual(self.code($0), "XTDE1490")
        }
    }

    func testNoHrefIsThePrincipalResult() throws {
        for href in ["", " href=\"\""] {
            let result = try results("<xsl:result-document\(href)><out/></xsl:result-document>")
            XCTAssertEqual(result.principal.xmlString, "<out/>")
            XCTAssertTrue(result.secondary.isEmpty)
        }
        let both = try results("""
            <xsl:result-document href=""><p/></xsl:result-document>
            <xsl:result-document href="s.xml"><s/></xsl:result-document>
            """)
        XCTAssertEqual(both.principal.xmlString, "<p/>")
        XCTAssertEqual(both.secondary.map(\.href), ["s.xml"])
    }

    /// Each result's parameters: its format's output definition, the
    /// instruction's attributes over it (result-document-0202 / -0216).
    func testEachResultHasItsOwnSerialization() throws {
        let unnamed = try results("<xsl:result-document><o/></xsl:result-document>",
                                  top: "<xsl:output method='text'/>")
        XCTAssertEqual(unnamed.serialization.method, .text)
        let named = try results("""
            <xsl:result-document href="a" format="my:f"><o/></xsl:result-document>
            <xsl:result-document href="b" format="my:f" method="xml"
                                 omit-xml-declaration="no" doctype-system="o.dtd"><o/></xsl:result-document>
            """, top: "<xsl:output name='my:f' method='text' omit-xml-declaration='yes'/>")
        XCTAssertEqual(named.secondary[0].serialization.method, .text)
        XCTAssertEqual(named.secondary[0].serialization.omitXMLDeclaration, true)
        XCTAssertEqual(named.secondary[1].serialization.method, .xml)
        XCTAssertEqual(named.secondary[1].serialization.omitXMLDeclaration, false)
        XCTAssertEqual(named.secondary[1].serialization.doctypeSystem, "o.dtd")
        XCTAssertEqual(named.secondary[1].method, "xml")
        // XTDE1460: a format no xsl:output declares.
        XCTAssertThrowsError(try results(
            "<xsl:result-document href='a' format='my:none'><o/></xsl:result-document>")) {
            XCTAssertEqual(self.code($0), "XTDE1460", "\($0)")
        }
    }

    /// XTDE1490: two results with one URI — two hrefs alike, two without
    /// one, or one without beside a non-empty implicit result.
    func testTwoResultsWithOneURIAreXTDE1490() {
        for body in ["<xsl:result-document href='a'/><xsl:result-document href='a'/>",
                     "<xsl:result-document/><xsl:result-document href=''/>",
                     "<xsl:result-document><o/></xsl:result-document><implicit/>"] {
            XCTAssertThrowsError(try results(body), body) {
                XCTAssertEqual(self.code($0), "XTDE1490", "\(body): \($0)")
            }
        }
        // Against a base output URI, two spellings of one URI meet.
        XCTAssertThrowsError(try results(
            "<xsl:result-document href='x/a'/><xsl:result-document href='file:///o/x/a'/>",
            base: "file:///o/p.xml")) {
            XCTAssertEqual(self.code($0), "XTDE1490", "\($0)")
        }
    }

    /// XTDE1500: one absolute URI read and written in one transformation,
    /// in either order.
    func testWritingAResourceReadIsXTDE1500() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:param name="read-first" select="true()"/>
          <xsl:template match="/">
            <xsl:if test="$read-first"><xsl:sequence select="doc('file:///o/r.xml')"/></xsl:if>
            <xsl:result-document href="file:///o/r.xml"><r/></xsl:result-document>
            <xsl:if test="not($read-first)"><xsl:sequence select="doc('file:///o/r.xml')"/></xsl:if>
          </xsl:template>
        </xsl:stylesheet>
        """
        for first in [true, false] {
            var transformer = Transformer(try StylesheetCompiler.compile(source: sheet))
            transformer.documents = { _ in "<r/>" }
            XCTAssertThrowsError(try transformer.resultDocuments(
                from: try XPathDocument(string: "<d/>").root,
                parameters: ["read-first": [.atomic(.boolean(first))]])) {
                XCTAssertEqual(self.code($0), "XTDE1500", "read first \(first): \($0)")
            }
        }
    }

    /// A Transformer value run twice starts each run with no results: the
    /// collector is shared by its copies.
    func testASecondRunStartsClean() throws {
        let transformer = Transformer(try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/"><xsl:result-document href="a"><a/></xsl:result-document></xsl:template>
            </xsl:stylesheet>
            """))
        let document = try XPathDocument(string: "<d/>").root
        _ = try transformer.resultDocuments(from: document)
        XCTAssertEqual(try transformer.resultDocuments(from: document).secondary.count, 1)
    }
}

/// Recursion depth — the difference between an error and a crash.
final class RecursionDepthTests: XCTestCase {

    private func recursive(to depth: String) -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:call-template name="r">
            <xsl:with-param name="i" select="\(depth)"/></xsl:call-template></xsl:template>
          <xsl:template name="r"><xsl:param name="i"/>
            <xsl:if test="$i != 0"><xsl:call-template name="r">
              <xsl:with-param name="i" select="$i - 1"/></xsl:call-template>.</xsl:if>
          </xsl:template>
        </xsl:stylesheet>
        """
    }

    func testDeepRecursionSucceeds() throws {
        // 500 is the depth the W3C suite asks for (call-template-1001,
        // "test deep recursion") and it SIGSEGV'd: the default 8MB
        // stack ran out near 200 in release, 120 in debug, because one
        // XSLT level costs a dozen Swift frames. The traversal now
        // runs on a stack of its own.
        XCTAssertEqual(
            try Transformer.transform(stylesheet: recursive(to: "500"),
                                      document: "<d/>").count, 500)
        XCTAssertEqual(
            try Transformer.transform(stylesheet: recursive(to: "1500"),
                                      document: "<d/>").count, 1500)
    }

    func testRunawayRecursionIsAnErrorAndNotACrash() throws {
        // A stack big enough to hide an infinite recursion is a stack
        // that eventually loses to it, so the limit sits well inside
        // the stack — and what a caller gets is something they can
        // catch, log, and show.
        XCTAssertThrowsError(
            try Transformer.transform(stylesheet: recursive(to: "-1"),
                                      document: "<d/>")) { error in
            guard case .recursionLimit? = error as? XSLTError else {
                return XCTFail("expected .recursionLimit, got \(error)")
            }
        }
    }

    func testTheProcessSurvivesToRunTheNextTransform() throws {
        _ = try? Transformer.transform(stylesheet: recursive(to: "-1"), document: "<d/>")
        XCTAssertEqual(
            try Transformer.transform(stylesheet: recursive(to: "3"),
                                      document: "<d/>"), "...")
    }
}
