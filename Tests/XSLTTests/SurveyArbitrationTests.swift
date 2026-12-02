import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The survey's arbitrated disagreements (`W3CSuiteTests.arbitrated`): a
/// verdict holds only for the answer it names — an error by its code, an
/// assertion over the parsed result, a pattern over the serialization —
/// through the survey's own invocation.
final class SurveyArbitrationTests: XCTestCase {

    private func holds(_ verdict: W3CSuiteTests.Verdict, _ template: String,
                       path: String = "/survey-arbitration/case.xsl") throws -> Bool {
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template name="xsl:initial-template">\(template)</xsl:template>
        </xsl:stylesheet>
        """
        let json: [String: Any] = [
            "maxCasesPerSet": 1, "stylesheets": [path: stylesheet], "sources": [:],
            "cases": [["name": "t", "set": "s", "stylesheet": path, "expected": "<wrong/>"]],
        ]
        let corpus = try JSONDecoder().decode(
            W3CSuiteTests.Corpus.self, from: JSONSerialization.data(withJSONObject: json))
        return W3CSuiteTests.satisfies(verdict, corpus.cases[0], stylesheet: stylesheet, in: corpus)
    }

    func testEachVerdictHoldsForItsAnswerOnly() throws {
        let raises = #"<xsl:sequence select="error(QName('http://www.w3.org/2005/xqt-errors', 'XTDE1400'))"/>"#
        XCTAssertTrue(try holds(.error("XTDE1400"), raises))
        XCTAssertFalse(try holds(.error("XPST0017"), raises))
        XCTAssertFalse(try holds(.error("XTDE1400"), "<out>3</out>"))

        XCTAssertTrue(try holds(.assertion("/out = '3'"), "<out>3</out>"))
        XCTAssertFalse(try holds(.assertion("/out = '3'"), "<out/>"))
        XCTAssertFalse(try holds(.assertion("/out = '3'"), raises))

        XCTAssertTrue(try holds(.serializationMatches("<out>3</out>$"), "<out>3</out>"))
        XCTAssertFalse(try holds(.serializationMatches("<out>3</out>$"), "<out>3</out><more/>"))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("survey-arbitration-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "<?xml version=\"1.0\"?><out>3</out>".write(
            to: directory.appendingPathComponent("case.out"), atomically: true, encoding: .utf8)
        let path = directory.appendingPathComponent("case.xsl").path
        XCTAssertTrue(try holds(.catalogueFile("case.out"), "<out>3</out>", path: path))
        XCTAssertFalse(try holds(.catalogueFile("case.out"), "<out>4</out>", path: path))
        XCTAssertFalse(try holds(.catalogueFile("missing.out"), "<out>3</out>", path: path))
    }

    /// Every row names the answer and the sentence that requires it, and
    /// is keyed set/name as the survey dumps a case.
    func testEveryArbitrationIsComplete() {
        XCTAssertEqual(W3CSuiteTests.arbitrated.count, 108)
        for (key, arbitration) in W3CSuiteTests.arbitrated {
            XCTAssertEqual(key.split(separator: "/").count, 2, key)
            XCTAssertFalse(arbitration.sentence.isEmpty, key)
            XCTAssertFalse(arbitration.oracle.isEmpty, key)
        }
    }
}
