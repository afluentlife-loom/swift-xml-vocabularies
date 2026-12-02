import Foundation
import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The runner's per-case Unicode selection (`UnicodeDependencies`): the
/// catalogue's declared version where there is one, the default otherwise,
/// a version not shipped refused — and the choice reaches the engine
/// through the survey's own invocation.
final class UnicodeDependencyTests: XCTestCase {

    func testACaseRunsAtItsDeclaredVersion() throws {
        func version(_ suite: String, _ set: String, _ name: String) throws -> String {
            try UnicodeDependencies.database(suite: suite, set: set, testCase: name).version.description
        }
        XCTAssertEqual(try version("xslt30-test", "regex-classes", "regex-classes-001"), "6.0.0")
        XCTAssertEqual(try version("xslt30-test", "unicode-90", "unicode90-100"), "9.0.0")
        XCTAssertEqual(try version("qt3tests", "fn-normalize-unicode", "fn-normalize-unicode-11"), "5.2.0")
        XCTAssertEqual(try version("qt3tests", "fn-normalize-unicode", "fn-normalize-unicode-11-6-2"), "6.2.0")
        XCTAssertEqual(try version("qt3tests", "fn-upper-case", "fn-upper-case-19"), "7.0.0")
        // undeclared: the default
        XCTAssertEqual(try version("qt3tests", "fn-normalize-unicode", "fn-normalize-unicode-1"), "15.1.0")
        XCTAssertEqual(try version("xslt30-test", "attribute", "attribute-1101"), "15.1.0")
        // satisfied="false" is not guessed at
        let unsatisfiable = UnicodeDependencies.Row(suite: "s", set: "t", testCase: "*", version: "6.0", satisfied: false)
        XCTAssertThrowsError(try UnicodeDependencies.database(for: unsatisfiable))
    }

    /// Every version a catalogue declares is shipped: a catalogue that
    /// starts asking for another turns this red, rather than the case
    /// quietly running at the default.
    func testEveryDeclaredVersionIsShipped() throws {
        XCTAssertFalse(UnicodeDependencies.rows.isEmpty)
        for row in UnicodeDependencies.rows {
            XCTAssertNoThrow(try UnicodeDatabase.forVersion(row.version), "\(row)")
        }
    }

    /// The table is the catalogues' (skips without the corpus cache).
    func testTheTableIsARegenerationFromTheCatalogues() throws {
        #if os(iOS)
        // cl plan-0238: iPadOS has no Process; the extractor is a host
        // python3 over the host's corpus cache.
        throw XCTSkip("iPadOS: tools/unicode-dependencies.py is a host process over the host's corpus cache")
        #else
        let corpora = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"]
                          ?? NSHomeDirectory() + "/.cache").appendingPathComponent("cl-xml-vocabularies/corpora")
        guard FileManager.default.fileExists(atPath: corpora.path) else {
            throw XCTSkip("no corpus cache at \(corpora.path)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I",
                             UnicodeDependencies.root.appendingPathComponent("tools/unicode-dependencies.py").path,
                             corpora.path]
        let out = Pipe()
        process.standardOutput = out
        do { try process.run() } catch { throw XCTSkip("python3 not runnable: \(error)") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw XCTSkip("extractor exited \(process.terminationStatus)") }
        XCTAssertEqual(data, try Data(contentsOf: UnicodeDependencies.path),
                       "tools/unicode-dependencies.tsv is STALE — regenerate it (its header says how)")
        #endif
    }

    /// End to end through `W3CSuiteTests.run`: U+0560 is unassigned at 6.0
    /// and Ll at 15.1, so the same stylesheet answers by the case's set.
    func testTheSelectionReachesTheEngine() throws {
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template name="xsl:initial-template"><out><xsl:value-of select="matches('\u{0560}', '^\\p{Cn}$')"/></out></xsl:template>
        </xsl:stylesheet>
        """
        func run(set: String) throws -> String {
            let path = "/unicode-dependency/case.xsl"
            let json: [String: Any] = [
                "maxCasesPerSet": 1, "stylesheets": [path: stylesheet], "sources": [:],
                "cases": [["name": "\(set)-001", "set": set, "stylesheet": path, "expected": ""]],
            ]
            let corpus = try JSONDecoder().decode(
                W3CSuiteTests.Corpus.self, from: JSONSerialization.data(withJSONObject: json))
            return try W3CSuiteTests.run(corpus.cases[0], stylesheet: stylesheet, in: corpus)
        }
        XCTAssertTrue(try run(set: "regex-classes").hasSuffix("<out>true</out>"))
        XCTAssertTrue(try run(set: "some-other-set").hasSuffix("<out>false</out>"))
    }
}
