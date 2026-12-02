import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// An OPTIONAL test over a downstream project's own stylesheets,
/// fixtures and oracles: stylesheets this package did not write, run
/// against outputs this package did not produce.
///
/// Set `XSLT_DOWNSTREAM_FIXTURES` to a directory laid out as
///
///     fold-NAME.xsl               a stylesheet
///     fixtures/NAME-log.xml       its source document
///     fixtures/NAME-oracle.txt    its expected serialised output
///
/// and every `fold-NAME.xsl` with both fixtures is run and compared.
/// Unset, the test is skipped. A stylesheet this port refuses with
/// XPST0017 (a function it does not implement yet) is reported in the
/// skip message rather than failed, so the next missing function reads
/// off the test output; any other refusal, or a different output, fails.
final class DownstreamFixtureTests: XCTestCase {

    private struct Case { let name: String; let stylesheet, source, oracle: URL }

    private func cases() throws -> [Case] {
        guard let path = ProcessInfo.processInfo.environment["XSLT_DOWNSTREAM_FIXTURES"],
              !path.isEmpty else {
            throw XCTSkip("optional: set XSLT_DOWNSTREAM_FIXTURES to run downstream fixtures")
        }
        let root = URL(fileURLWithPath: path)
        let fixtures = root.appendingPathComponent("fixtures")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("fold-") && $0.hasSuffix(".xsl") }
            .map { String($0.dropFirst("fold-".count).dropLast(".xsl".count)) }
            .sorted()
        return names.compactMap { name in
            let source = fixtures.appendingPathComponent("\(name)-log.xml")
            let oracle = fixtures.appendingPathComponent("\(name)-oracle.txt")
            guard FileManager.default.fileExists(atPath: source.path),
                  FileManager.default.fileExists(atPath: oracle.path) else { return nil }
            return Case(name: name, stylesheet: root.appendingPathComponent("fold-\(name).xsl"),
                        source: source, oracle: oracle)
        }
    }

    func testDownstreamStylesheetsMatchTheirOracles() throws {
        let cases = try cases()
        // A directory that is set but holds nothing runnable is a
        // misconfiguration, not a pass.
        XCTAssertFalse(cases.isEmpty, "XSLT_DOWNSTREAM_FIXTURES holds no fold-NAME.xsl with fixtures")
        var refused: [String] = []
        for c in cases {
            let stylesheet = try String(contentsOf: c.stylesheet, encoding: .utf8)
            let source = try String(contentsOf: c.source, encoding: .utf8)
            do {
                let mine = try Transformer.transform(stylesheet: stylesheet, document: source)
                XCTAssertEqual(mine, try String(contentsOf: c.oracle, encoding: .utf8), c.name)
            } catch let error as XDMError where error.code.value == "XPST0017" {
                refused.append("\(c.name): \(error.message)")
            }
        }
        if !refused.isEmpty {
            throw XCTSkip("\(cases.count - refused.count) of \(cases.count) ran; refused: "
                          + refused.joined(separator: "; "))
        }
    }
}
