import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The survey harness's text resources (`W3CSuiteTests.suiteTextResource`):
/// an unparsed-text reference in a case whose stylesheet is keyed by an
/// absolute path — the export's shape — reaches the file, through the
/// survey's own invocation (`W3CSuiteTests.run`).
final class SurveyTextResourceTests: XCTestCase {

    func testTheSurveyInvocationReadsTextResources() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("survey-text-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("one\ntwo\n".utf8).write(to: directory.appendingPathComponent("lines.txt"))
        try Data([0xE9]).write(to: directory.appendingPathComponent("latin.txt"))

        let stylesheetPath = directory.appendingPathComponent("case.xsl").path
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template name="xsl:initial-template">
            <xsl:value-of select="unparsed-text-lines('lines.txt'), unparsed-text-available('none.txt'),
                                  unparsed-text('latin.txt', 'iso-8859-1')" separator="|"/>
          </xsl:template>
        </xsl:stylesheet>
        """
        let json: [String: Any] = [
            "maxCasesPerSet": 1, "stylesheets": [stylesheetPath: stylesheet], "sources": [:],
            "cases": [["name": "t", "set": "s", "stylesheet": stylesheetPath]],
        ]
        let corpus = try JSONDecoder().decode(
            W3CSuiteTests.Corpus.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(try W3CSuiteTests.run(corpus.cases[0], stylesheet: stylesheet, in: corpus),
                       "one|two|false|é")
    }

    /// The source document keeps the URI the export keys it by, so a
    /// reference relative to one of its nodes resolves beside it (§20.1;
    /// document-0116, -0120, -0204), as it did for the oracle, which read
    /// the file. The stylesheet lives elsewhere, so the static base URI
    /// cannot stand in.
    func testTheSourceDocumentKeepsItsURI() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("survey-source-\(UUID().uuidString)")
        let data = directory.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("<r>beside</r>".utf8).write(to: data.appendingPathComponent("other.xml"))
        let sourcePath = data.appendingPathComponent("source.xml").path
        let source = "<doc><ref>other.xml</ref></doc>"
        let stylesheetPath = directory.appendingPathComponent("case.xsl").path
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:value-of select="document(doc/ref), document('other.xml', doc/ref), base-uri(doc)"
                          separator="|"/>
          </xsl:template>
        </xsl:stylesheet>
        """
        let json: [String: Any] = [
            "maxCasesPerSet": 1, "stylesheets": [stylesheetPath: stylesheet],
            "sources": [sourcePath: source],
            "cases": [["name": "t", "set": "s", "stylesheet": stylesheetPath, "source": sourcePath]],
        ]
        let corpus = try JSONDecoder().decode(
            W3CSuiteTests.Corpus.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(try W3CSuiteTests.run(corpus.cases[0], stylesheet: stylesheet, in: corpus),
                       "beside|beside|" + URL(fileURLWithPath: sourcePath).absoluteString)
    }

    /// A bare absolute path and a file: URI name the same file; another
    /// scheme is no resource.
    func testTheLoaderTakesPathsAndFileURIs() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("survey text \(UUID().uuidString).xml")
        try Data("<a/>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let byPath = try W3CSuiteTests.suiteTextResource(file.path)
        let byURI = try W3CSuiteTests.suiteTextResource(file.absoluteString)
        XCTAssertEqual(byPath?.bytes, Array("<a/>".utf8))
        XCTAssertEqual(byURI?.bytes, byPath?.bytes)
        XCTAssertEqual(byPath?.mediaType, "application/xml")
        XCTAssertNil(try W3CSuiteTests.suiteTextResource("http://example.com/a.txt"))
    }
}
