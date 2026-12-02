import XCTest
import XDM
import XPath
@testable import XSLT

/// xsl:output's `standalone` and `omit-xml-declaration`, read at the
/// serializer's one XML-declaration owner (`Serializer.xmlDeclaration`)
/// by both sinks. Serialization 3.1 §4 and [err:SEPM0009].
final class OutputDeclarationTests: XCTestCase {

    private func output(_ attributes: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="xml" \(attributes)/>
          <xsl:template match="/"><a/></xsl:template>
        </xsl:stylesheet>
        """, document: "<d/>")
    }

    private let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"

    func testStandaloneYesIsWritten() throws {
        for spelling in ["yes", "true", "1", " yes "] {
            XCTAssertEqual(try output("standalone=\"\(spelling)\""),
                           "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<a/>",
                           spelling)
        }
    }

    func testStandaloneNoIsWritten() throws {
        for spelling in ["no", "false", "0"] {
            XCTAssertEqual(try output("standalone=\"\(spelling)\""),
                           "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n<a/>",
                           spelling)
        }
    }

    /// The control: omit, and absent, write no standalone declaration.
    func testStandaloneOmitWritesNone() throws {
        XCTAssertEqual(try output("standalone=\"omit\""), declaration + "<a/>")
        XCTAssertEqual(try output(""), declaration + "<a/>")
    }

    func testOmitXMLDeclarationOmitsIt() throws {
        XCTAssertEqual(try output("omit-xml-declaration=\"yes\""), "<a/>")
        XCTAssertEqual(try output("omit-xml-declaration=\"yes\" standalone=\"omit\""), "<a/>")
        XCTAssertEqual(try output("omit-xml-declaration=\"no\" standalone=\"yes\""),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<a/>")
    }

    /// SEPM0009: "the omit-xml-declaration parameter has the value yes,
    /// true or 1, and the standalone attribute has a value other than
    /// omit". A serialization error — raised by serializing, not by
    /// compiling: the tree is still there for a caller who does not.
    func testOmittingTheDeclarationWithStandaloneIsSEPM0009() throws {
        for standalone in ["yes", "no"] {
            XCTAssertThrowsError(try output(
                "omit-xml-declaration=\"yes\" standalone=\"\(standalone)\"")) { error in
                XCTAssertEqual((error as? XDMError)?.code, .SEPM0009, "\(error)")
            }
        }
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output omit-xml-declaration="yes" standalone="yes"/>
          <xsl:template match="/"><a/></xsl:template>
        </xsl:stylesheet>
        """)
        let tree = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(Serializer.fragment(tree), "<a/>")
    }

    /// output-0282a: a value outside the domain is a static error.
    func testAStandaloneValueOutsideTheDomainIsXTSE0020() throws {
        XCTAssertThrowsError(try output("standalone=\"TRUE\"")) { error in
            guard case XSLTError.staticError(let code, _)? = error as? XSLTError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(code.value, "XTSE0020")
        }
    }

    /// Both sinks, one owner: the pieces serializer writes the same bytes.
    func testThePiecesSinkWritesTheSameDeclaration() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output standalone="yes"/>
          <xsl:template match="/"><a><b/></a></xsl:template>
        </xsl:stylesheet>
        """)
        let source = try XMLLoader.load(string: "<d/>")
        let tree = try Serializer.serialize(try Transformer(compiled).run(on: source),
                                            parameters: compiled.serialization)
        let pieces = try Serializer.serialize(try Transformer(compiled).runPieces(on: source),
                                              parameters: compiled.serialization)
        XCTAssertEqual(tree, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<a><b/></a>")
        XCTAssertEqual(pieces, tree)
    }

    /// The method-only door keeps its old output.
    func testTheMethodOnlyDoorIsUnchanged() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output standalone="yes"/>
          <xsl:template match="/"><a/></xsl:template>
        </xsl:stylesheet>
        """)
        let tree = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(Serializer.serialize(tree, method: compiled.outputMethod), declaration + "<a/>")
    }

    // MARK: - version, doctype-system, SEPM0009's second arm, SEPM0004

    /// Tree and pieces, under the stylesheet's own parameters, for TEMPLATE.
    private func both(_ outputAttributes: String, _ template: String) throws -> (String, String) {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output \(outputAttributes)/>
          <xsl:template match="/">\(template)</xsl:template>
        </xsl:stylesheet>
        """)
        let source = try XMLLoader.load(string: "<d/>")
        return (try Serializer.serialize(try Transformer(compiled).run(on: source),
                                         parameters: compiled.serialization),
                try Serializer.serialize(try Transformer(compiled).runPieces(on: source),
                                         parameters: compiled.serialization))
    }

    private func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return ShadowAttributeTests.code(of: error) }
    }

    /// SEPM0009's second arm: omit-xml-declaration with a version other
    /// than 1.0 and a doctype-system. Each half alone is not an error.
    func testOmittingTheDeclarationOfAnXML11DocumentWithADoctypeIsSEPM0009() throws {
        XCTAssertEqual(code {
            _ = try self.both(#"omit-xml-declaration="yes" version="1.1" doctype-system="a.dtd""#, "<a/>")
        }, "SEPM0009")
        XCTAssertEqual(try both(#"omit-xml-declaration="yes" version="1.1""#, "<a/>").0, "<a/>")
        XCTAssertEqual(try both(#"omit-xml-declaration="yes" doctype-system="a.dtd""#, "<a/>").0,
                       "<!DOCTYPE a SYSTEM \"a.dtd\">\n<a/>")
        XCTAssertEqual(try both(#"version="1.1" doctype-system="a.dtd""#, "<a/>").0,
                       "<?xml version=\"1.1\" encoding=\"UTF-8\"?>\n<!DOCTYPE a SYSTEM \"a.dtd\">\n<a/>")
    }

    /// The document type declaration: before the FIRST ELEMENT (after a
    /// comment that precedes it), named for it; PUBLIC with doctype-public;
    /// doctype-public alone is ignored. Both sinks write the same bytes.
    func testTheDocumentTypeDeclaration() throws {
        let (tree, pieces) = try both(#"doctype-system="s.dtd" doctype-public="-//P//EN""#,
                                      "<xsl:comment>c</xsl:comment><x:a xmlns:x='urn:x'/>")
        XCTAssertEqual(tree, declaration + "<!--c--><!DOCTYPE x:a PUBLIC \"-//P//EN\" \"s.dtd\">\n"
                       + "<x:a xmlns:x=\"urn:x\"/>")
        XCTAssertEqual(pieces, tree)
        XCTAssertEqual(try both(#"doctype-public="-//P//EN""#, "<a/>").0, declaration + "<a/>")
    }

    /// SEPM0004: doctype-system, or standalone other than omit, with text
    /// nodes or more than one element as children of the root. The
    /// controls: one element (with a comment beside it), and standalone
    /// omit with two elements.
    func testAStandaloneOrDoctypeDocumentMustBeWellFormedIsSEPM0004() throws {
        for attributes in [#"standalone="yes""#, #"standalone="no""#, #"doctype-system="s.dtd""#] {
            for template in ["<a/><b/>", "<a/>text", "<xsl:text>t</xsl:text>"] {
                XCTAssertEqual(code { _ = try self.both(attributes, template).0 }, "SEPM0004",
                               "\(attributes) \(template)")
                XCTAssertEqual(code { _ = try self.both(attributes, template).1 }, "SEPM0004",
                               "pieces: \(attributes) \(template)")
            }
            XCTAssertNil(code { _ = try self.both(attributes, "<xsl:comment>c</xsl:comment><a/>") },
                         attributes)
        }
        XCTAssertEqual(try both(#"standalone="omit""#, "<a/><b/>").0, declaration + "<a/><b/>")
    }

    // MARK: - xsl:output across modules (OutputDefinition)

    private func compile(_ principal: String, modules: [String: String]) throws -> Stylesheet {
        try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(principal)
          <xsl:template match="/"><a/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///s/main.xsl", resolve: { href in
            guard let body = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              \(body)
            </xsl:stylesheet>
            """
        })
    }

    /// An imported module's xsl:output applies where nothing of higher
    /// precedence says otherwise, attribute by attribute; an included
    /// module's is at the including module's precedence.
    func testAnImportedOrIncludedXslOutputIsMerged() throws {
        let imported = try compile(#"<xsl:import href="lib.xsl"/><xsl:output standalone="yes"/>"#,
                                   modules: ["file:///s/lib.xsl":
                                       #"<xsl:output method="text" standalone="no"/>"#])
        XCTAssertEqual(imported.outputMethod, .text)
        XCTAssertEqual(imported.standalone, .yes)
        let included = try compile(#"<xsl:include href="lib.xsl"/>"#,
                                   modules: ["file:///s/lib.xsl": #"<xsl:output omit-xml-declaration="yes"/>"#])
        XCTAssertTrue(included.omitXMLDeclaration)
        // through a nested import, and a later import over an earlier one
        let nested = try compile(#"<xsl:import href="a.xsl"/><xsl:import href="b.xsl"/>"#, modules: [
            "file:///s/a.xsl": #"<xsl:import href="deep.xsl"/><xsl:output version="1.1"/>"#,
            "file:///s/deep.xsl": #"<xsl:output method="text" version="1.0"/>"#,
            "file:///s/b.xsl": #"<xsl:output version="1.0"/>"#,
        ])
        XCTAssertEqual(nested.outputMethod, .text)
        XCTAssertEqual(nested.outputVersion, "1.0")
    }

    /// XTSE1560: two values for one attribute at the same precedence —
    /// unless a declaration of higher precedence gives one. A named
    /// xsl:output is another output definition, and does not conflict.
    func testConflictingValuesAtOnePrecedenceAreXTSE1560() throws {
        XCTAssertEqual(code {
            _ = try self.compile(#"<xsl:output method="xml"/><xsl:output method="text"/>"#, modules: [:])
        }, "XTSE1560")
        XCTAssertEqual(code {
            _ = try self.compile(#"<xsl:include href="lib.xsl"/><xsl:output standalone="yes"/>"#,
                                 modules: ["file:///s/lib.xsl": #"<xsl:output standalone="no"/>"#])
        }, "XTSE1560")
        // the same value twice is no conflict
        XCTAssertNil(code {
            _ = try self.compile(#"<xsl:output method="xml"/><xsl:output method=" xml "/>"#, modules: [:])
        })
        // resolved by a higher-precedence declaration
        let resolved = try compile(#"<xsl:import href="lib.xsl"/><xsl:output method="text"/>"#,
                                   modules: ["file:///s/lib.xsl":
                                       #"<xsl:output method="xml"/><xsl:output method="text"/>"#])
        XCTAssertEqual(resolved.outputMethod, .text)
        // a named definition is not the unnamed one
        let named = try compile(#"<xsl:output method="xml"/><xsl:output name="other" method="text"/>"#,
                                modules: [:])
        XCTAssertEqual(named.outputMethod, .xml)
    }

    // MARK: - the newline after the declaration (a host option)

    /// Tree and pieces for TEMPLATE under xsl:output OUTPUTATTRIBUTES, with
    /// `newlineAfterXMLDeclaration` set to NEWLINE (nil: left at its default).
    private func both(_ outputAttributes: String, _ template: String,
                      newline: Bool?) throws -> (String, String) {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output \(outputAttributes)/>
          <xsl:template match="/">\(template)</xsl:template>
        </xsl:stylesheet>
        """)
        var parameters = compiled.serialization
        if let newline { parameters.newlineAfterXMLDeclaration = newline }
        let source = try XMLLoader.load(string: "<d/>")
        return (try Serializer.serialize(try Transformer(compiled).run(on: source),
                                         parameters: parameters),
                try Serializer.serialize(try Transformer(compiled).runPieces(on: source),
                                         parameters: parameters))
    }

    /// The default writes the newline — every byte-compared result keeps
    /// its bytes — on both sinks and through the stylesheet's own parameters.
    func testTheNewlineAfterTheDeclarationIsWrittenByDefault() throws {
        XCTAssertTrue(SerializationParameters().newlineAfterXMLDeclaration)
        for newline in [nil, true] as [Bool?] {
            let (tree, pieces) = try both(#"standalone="yes""#, "<a/>", newline: newline)
            XCTAssertEqual(tree, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<a/>")
            XCTAssertEqual(pieces, tree)
        }
    }

    /// Off omits that newline and nothing else: the declaration's own
    /// bytes, and the doctype's line after it, are unchanged.
    func testTheNewlineAfterTheDeclarationCanBeLeftOut() throws {
        let (tree, pieces) = try both(#"standalone="yes""#, "<a/>", newline: false)
        XCTAssertEqual(tree, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><a/>")
        XCTAssertEqual(pieces, tree)
        let (doctype, doctypePieces) = try both(#"doctype-system="a.dtd""#, "<a/>", newline: false)
        XCTAssertEqual(doctype,
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE a SYSTEM \"a.dtd\">\n<a/>")
        XCTAssertEqual(doctypePieces, doctype)
    }

    /// omit-xml-declaration="yes" writes no declaration, so no newline,
    /// whatever the option says.
    func testTheNewlineOptionDoesNotTouchAnOmittedDeclaration() throws {
        for newline in [nil, true, false] as [Bool?] {
            let (tree, pieces) = try both(#"omit-xml-declaration="yes""#, "<a/>", newline: newline)
            XCTAssertEqual(tree, "<a/>")
            XCTAssertEqual(pieces, "<a/>")
        }
    }
    /// The declaration's newline is not written before a result that starts
    /// with TEXT, where it would be content (Serialization 3.1 §2, indent=no;
    /// plan-0028 S3): "1234 5678" stays "1234 5678", and an element result
    /// keeps its newline.
    func testNoNewlineBeforeLeadingText() throws {
        let text = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/">1234 5678<a/></xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertEqual(text, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>1234 5678<a/>")
        XCTAssertEqual(try output(""), declaration + "<a/>")
        // with indent=yes whitespace may be added, and the newline is
        // (whitespace-022, against the CL engine's serializer)
        let indented = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output indent="yes"/>
              <xsl:template match="/">test</xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertEqual(indented, declaration + "test")
    }
    /// indent="yes" (Serialization 3.1 §5.1.4), the CL engine's rule:
    /// whitespace only into element-only content, two spaces a level, none
    /// into mixed content or under xml:space="preserve" (plan-0028 S3).
    func testIndentGoesIntoElementOnlyContent() throws {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output indent="yes"/>
              <xsl:template match="/"><a><b><c/></b><m>x<i/>y</m><p xml:space="preserve"><q/></p></a></xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertEqual(out, declaration
            + "<a>\n  <b>\n    <c/>\n  </b>\n  <m>x<i/>y</m>\n  <p xml:space=\"preserve\"><q/></p>\n</a>")
    }
    /// xsl:output's suppress-indentation (§26.1): element names, the
    /// default namespace applying to an unprefixed one; nothing is added
    /// inside such an element (plan-0042 S3).
    func testSuppressIndentation() throws {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output indent="yes" suppress-indentation="b"/>
              <xsl:template match="/"><a><b><c/></b><d><c/></d></a></xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertEqual(out, declaration + "<a>\n  <b><c/></b>\n  <d>\n    <c/>\n  </d>\n</a>")
    }
    /// indent="yes" with the html method indents too, as the CL engine
    /// does; never inside pre (plan-0042 S2: W3C output-0106, +3, 0 lost).
    func testHTMLIndentsUnderIndentYes() throws {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output method="html" html-version="5" indent="yes"/>
              <xsl:template match="/"><html><body><div><p>x</p></div><pre><b>y</b></pre></body></html></xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertTrue(out.hasSuffix("<body>\n    <div>\n      <p>x</p>\n    </div>\n    <pre><b>y</b></pre>\n  </body>\n</html>"), out)
    }
    /// disable-output-escaping (XSLT 3.0 §26.2) on xsl:text and
    /// xsl:value-of: the text is written as it is, and only that text;
    /// in an attribute it is ignored (plan-0028 S3).
    func testDisableOutputEscaping() throws {
        let out = try Transformer.transform(stylesheet: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:output omit-xml-declaration="yes"/>
              <xsl:template match="/"><out a="{'&lt;'}"><xsl:text disable-output-escaping="yes">&lt;b/&gt;</xsl:text>&lt;<xsl:value-of select="'&amp;nbsp;'" disable-output-escaping="yes"/></out></xsl:template>
            </xsl:stylesheet>
            """, document: "<d/>")
        XCTAssertEqual(out, "<out a=\"&lt;\"><b/>&lt;&nbsp;</out>")
    }
}
