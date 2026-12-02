import XCTest
import XDM
import XPath
@testable import XSLT

/// document()'s base URIs (XSLT 3.0 §20.1) and fn:unparsed-text,
/// unparsed-text-lines, unparsed-text-available (F&O 3.1 §14.6), both
/// through the package's one RFC 3986 resolver; the text functions'
/// encoding rules at `TextResource.decode`. file: URIs only — offline.
final class ExternalResourceTests: XCTestCase {

    private func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return ShadowAttributeTests.code(of: error) }
    }

    // MARK: - document()

    /// Every URI asked of the documents seam, and a document that names it.
    private func document(_ template: String, source: String = "<d/>",
                          baseURI: String = "file:///sheets/main.xsl") throws -> (String, [String]) {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/">\(template)</xsl:template>
        </xsl:stylesheet>
        """, baseURI: baseURI)
        final class Asked: @unchecked Sendable { var uris: [String] = [] }
        let asked = Asked()
        var transformer = Transformer(compiled)
        transformer.documents = { uri in asked.uris.append(uri); return "<doc uri='\(uri)'/>" }
        let result = try transformer.run(on: try XMLLoader.load(string: source))
        return (result.stringValue, asked.uris)
    }

    /// A string resolves against the static base URI; a node's value
    /// against the node's own base URI (xml:base here); with $base-node,
    /// everything against $base-node's base URI.
    func testTheBaseURIOfEachReference() throws {
        let source = "<d xml:base='file:///data/in/'><ref>a.xml</ref><other xml:base='../elsewhere/'/></d>"
        XCTAssertEqual(try document("<xsl:value-of select=\"document('x.xml')/doc/@uri\"/>").0,
                       "file:///sheets/x.xml")
        XCTAssertEqual(try document("<xsl:value-of select=\"document(//ref)/doc/@uri\"/>",
                                    source: source).0, "file:///data/in/a.xml")
        XCTAssertEqual(try document("<xsl:value-of select=\"document('x.xml', //other)/doc/@uri\"/>",
                                    source: source).0, "file:///data/elsewhere/x.xml")
        XCTAssertEqual(try document("<xsl:value-of select=\"document(//ref, //other)/doc/@uri\"/>",
                                    source: source).0, "file:///data/elsewhere/a.xml")
        // an absolute reference is taken as is, dot segments removed
        XCTAssertEqual(try document("<xsl:value-of select=\"document('file:///z/./q/../y.xml')/doc/@uri\"/>").0,
                       "file:///z/y.xml")
    }

    /// No duplicates: one URI twice is one document; a sequence is each.
    func testTheResultHasNoDuplicates() throws {
        XCTAssertEqual(try document("<xsl:value-of select=\"count(document(('a.xml', 'a.xml', 'b.xml')))\"/>").0,
                       "2")
    }

    func testTheRefusals() {
        // a fragment identifier this processor does not interpret: a
        // pointer scheme it does not know, and one that is not XPointer
        XCTAssertEqual(code { _ = try self.document("<xsl:value-of select=\"document('a.xml#xpointer(//p)')\"/>") },
                       "XTDE1160")
        XCTAssertEqual(code { _ = try self.document("<xsl:value-of select=\"document('a.xml#1p')\"/>") },
                       "XTDE1160")
        // a relative reference with no base URI at all
        XCTAssertEqual(code {
            _ = try self.document("<xsl:value-of select=\"document('a.xml')\"/>", baseURI: "")
        }, "XTDE1162")
        // $base-node must be one node; a reference must be a string
        XCTAssertEqual(code { _ = try self.document("<xsl:value-of select=\"document('a.xml', 'b')\"/>") },
                       "XPTY0004")
        XCTAssertEqual(code { _ = try self.document("<xsl:value-of select=\"document(1)\"/>") },
                       "XPTY0004")
    }

    // MARK: - document()'s fragment identifiers (§20.1) — issue #19 L4

    private static let identified = """
        <!DOCTYPE t [ <!ATTLIST a id ID #REQUIRED> ]>
        <t><a id="a"><x/><y n="2"/></a><a id="b"/><p id="c"/><q xml:id="d"/></t>
        """

    /// TEMPLATE run with ids.xml (DTD-declared and xml:id IDs) available.
    private func fragment(_ template: String) throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/">\(template)</xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///sheets/main.xsl")
        var transformer = Transformer(compiled)
        transformer.documents = { _ in Self.identified }
        return try transformer.run(on: try XMLLoader.load(string: "<d/>")).stringValue
    }

    func testAShorthandPointerSelectsTheElementWithThatID() throws {
        XCTAssertEqual(try fragment("<xsl:value-of select=\"document('ids.xml#b')/@id\"/>"), "b")
        // xml:id needs no declaration
        XCTAssertEqual(try fragment("<xsl:value-of select=\"name(document('ids.xml#d'))\"/>"), "q")
    }

    func testAnUndeclaredIdAttributeIsNotAnID() throws {
        // p's `id` is not declared ID: nothing is selected, and nothing is an error
        XCTAssertEqual(try fragment("<xsl:value-of select=\"count(document('ids.xml#c'))\"/>"), "0")
        XCTAssertEqual(try fragment("<xsl:value-of select=\"count(document('ids.xml#nowhere'))\"/>"), "0")
    }

    func testTheElementSchemeIsAChildSequence() throws {
        XCTAssertEqual(try fragment("<xsl:value-of select=\"name(document('ids.xml#element(/1/3)'))\"/>"), "p")
        XCTAssertEqual(try fragment("<xsl:value-of select=\"document('ids.xml#element(a/2)')/@n\"/>"), "2")
        // an unknown scheme first is skipped; the element() part answers
        XCTAssertEqual(try fragment("<xsl:value-of select=\"name(document('ids.xml#other(x)element(/1/4)'))\"/>"), "q")
        XCTAssertEqual(try fragment("<xsl:value-of select=\"count(document('ids.xml#element(/1/9)'))\"/>"), "0")
    }

    func testSelectedNodesAreInDocumentOrderWithoutDuplicates() throws {
        XCTAssertEqual(try fragment("""
          <xsl:value-of select="document(('ids.xml#d', 'ids.xml#a', 'ids.xml#element(a)'))/name()"/>
        """), "a q")
    }

    func testAMalformedElementPointerIsXTDE1160() {
        XCTAssertEqual(code { _ = try self.fragment("<xsl:value-of select=\"document('ids.xml#element(/0)')\"/>") },
                       "XTDE1160")
        XCTAssertEqual(code { _ = try self.fragment("<xsl:value-of select=\"document('ids.xml#element(/1')\"/>") },
                       "XTDE1160")
    }

    // MARK: - fn:unparsed-text

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-l2-unparsed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String, _ bytes: [UInt8]) throws {
        try Data(bytes).write(to: directory.appendingPathComponent(name))
    }

    private func text(_ expression: String, loader: TextResource.Loader? = TextResource.fileLoader) throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="\(expression)" separator="|"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: directory.appendingPathComponent("main.xsl").absoluteString)
        var transformer = Transformer(compiled)
        transformer.textResources = loader
        return try transformer.run(on: try XMLLoader.load(string: "<d/>")).stringValue
    }

    /// Relative to the static base URI, through the resolver; absolute as is.
    func testUnparsedTextReadsAFile() throws {
        try file("a.txt", Array("héllo\nworld".utf8))
        XCTAssertEqual(try text("unparsed-text('a.txt')"), "héllo\nworld")
        XCTAssertEqual(try text("unparsed-text('sub/../a.txt')"), "héllo\nworld")
        let absolute = directory.appendingPathComponent("a.txt").absoluteString
        XCTAssertEqual(try text("unparsed-text('\(absolute)')"), "héllo\nworld")
        XCTAssertEqual(try text("count(unparsed-text(()))"), "0")
    }

    /// The encoding, by the spec's order: an XML media type's own rules
    /// (here, a .xml file's declaration), else $encoding, else the BOM
    /// heuristic, else UTF-8; a BOM is not part of the text.
    func testTheEncodingRules() throws {
        // $encoding: latin-1 bytes
        try file("l1.txt", [0x63, 0x61, 0x66, 0xE9])
        XCTAssertEqual(try text("unparsed-text('l1.txt', 'iso-8859-1')"), "café")
        // not UTF-8, nothing given: FOUT1200; given, and wrong: FOUT1190
        XCTAssertEqual(code { _ = try self.text("unparsed-text('l1.txt')") }, "FOUT1200")
        XCTAssertEqual(code { _ = try self.text("unparsed-text('l1.txt', 'utf-8')") }, "FOUT1190")
        XCTAssertEqual(code { _ = try self.text("unparsed-text('l1.txt', 'no-such-encoding')") }, "FOUT1190")
        // a UTF-16LE file with its BOM, no $encoding: the heuristic
        try file("u16.txt", [0xFF, 0xFE] + Array("hi".utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        XCTAssertEqual(try text("unparsed-text('u16.txt')"), "hi")
        // a UTF-8 BOM is dropped
        try file("bom.txt", [0xEF, 0xBB, 0xBF] + Array("x".utf8))
        XCTAssertEqual(try text("string-length(unparsed-text('bom.txt'))"), "1")
        // an XML resource: its declaration wins over $encoding
        try file("doc.xml", Array("<?xml version='1.0' encoding='ISO-8859-1'?><a>".utf8) + [0xE9]
                 + Array("</a>".utf8))
        XCTAssertEqual(try text("unparsed-text('doc.xml', 'utf-8')"),
                       "<?xml version='1.0' encoding='ISO-8859-1'?><a>é</a>")
        // external encoding information wins over everything
        let external: TextResource.Loader = { _ in
            TextResource(bytes: [0x63, 0x61, 0x66, 0xE9], encoding: "iso-8859-1")
        }
        XCTAssertEqual(try text("unparsed-text('anything', 'utf-8')", loader: external), "café")
        // a character XML does not permit: FOUT1190
        try file("nul.txt", [0x61, 0x00])
        XCTAssertEqual(code { _ = try self.text("unparsed-text('nul.txt')") }, "FOUT1190")
    }

    func testUnparsedTextRefusals() throws {
        try file("a.txt", Array("a".utf8))
        XCTAssertEqual(code { _ = try self.text("unparsed-text('a.txt#x')") }, "FOUT1170")
        XCTAssertEqual(code { _ = try self.text("unparsed-text('missing.txt')") }, "FOUT1170")
        XCTAssertEqual(code { _ = try self.text("unparsed-text('a.txt')", loader: nil) }, "FOUT1170")
    }

    /// Lines at \n, \r and \r\n; a final line ending adds no empty line,
    /// two adjacent ones are an empty line.
    func testUnparsedTextLines() throws {
        try file("lines.txt", Array("one\r\ntwo\rthree\n\nfive\n".utf8))
        XCTAssertEqual(try text("unparsed-text-lines('lines.txt')"), "one|two|three||five")
        try file("one.txt", Array("x".utf8))
        XCTAssertEqual(try text("count(unparsed-text-lines('one.txt'))"), "1")
    }

    /// True exactly when unparsed-text with the same arguments would not
    /// raise an error.
    func testUnparsedTextAvailable() throws {
        try file("a.txt", Array("a".utf8))
        try file("l1.txt", [0xE9])
        XCTAssertEqual(try text("unparsed-text-available('a.txt'), unparsed-text-available('missing.txt'), "
                                + "unparsed-text-available('l1.txt'), unparsed-text-available('l1.txt', 'iso-8859-1'), "
                                + "unparsed-text-available('a.txt#f')"),
                       "true|false|false|true|false")
    }
}
