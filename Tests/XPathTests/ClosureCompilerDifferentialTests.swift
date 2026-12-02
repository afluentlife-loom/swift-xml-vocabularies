import XCTest
import Foundation
@testable import XPath
@testable import XDM

/// plan-0004 S3: the interpreter and the closure compiler side by side
/// (H1), with the compiler's fallbacks counted per IR case (H4).
///
/// Three sets, each enumerated before it is quantified:
///
///  - **qt3**: every case of the two QT3 exports the bridge decodes
///    (qt3-cases.json, qt3-regex-cases.json), in the harness's own
///    environment, tallied twice: all decoded cases, and the subset
///    the interpreter PASSES.
///  - **sources**: every single-line string literal in this target's
///    sources that parses as XPath, over a fixed document on both
///    backends (tree and scaffold).
///  - **vectors**: the canonical-piece vectors (XDMTests resources) on
///    both backends, under the path-bearing `sources` expressions and
///    a fixed list of probes.
///
/// Any disagreement fails the test. `XC_CASE=<text>` runs only the
/// cases whose label contains it.
final class ClosureCompilerDifferentialTests: XCTestCase {

    // MARK: - sources

    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    static let document = """
        <?xml version="1.0"?>
        <!-- a fixed document for the differential -->
        <lib xmlns:x="urn:x" version="2">
          <?pi data?>
          <book id="b1" year="2001" x:tag="t"><title>Alpha</title><price>10</price><tag>a</tag></book>
          <book id="b2" year="1999"><title lang="en">Beta</title><price>25.5</price>
            <author><name>N1</name></author><author><name>N2</name></author></book>
          <book id="b3"><title>Gamma</title><price>7</price><x:note>n</x:note></book>
          <empty/>
          <mixed>one <b>two</b> three</mixed>
        </lib>
        """

    /// The string literals of this target's sources that parse as
    /// XPath, unique, in a stable order.
    static func sourceExpressions() throws -> (literals: Int, expressions: [(String, XPathIR)]) {
        #if os(iOS)
        try SourceTree.require(here, "the XPath literals of this target's own .swift files")
        #endif
        let files = try FileManager.default.contentsOfDirectory(at: here,
                                                               includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let literal = try NSRegularExpression(pattern: #""((?:[^"\\\n]|\\.)*)""#)
        var seen = Set<String>()
        var texts: [String] = []
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            for match in literal.matches(in: source, range: range) {
                guard let r = Range(match.range(at: 1), in: source) else { continue }
                let raw = String(source[r])
                if raw.contains("\\(") || raw.contains("\\u{") { continue }
                let text = raw.replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\t", with: "\t")
                    .replacingOccurrences(of: "\\\\", with: "\\")
                if !text.isEmpty, seen.insert(text).inserted { texts.append(text) }
            }
        }
        let parsed = texts.compactMap { text in
            (try? XPathParser.parse(text)).map { (text, $0) }
        }
        return (texts.count, parsed)
    }

    /// Bounded work only: a literal from a SCALE test (`1 to 200000`,
    /// a long regex) is a test of the engine's limits, run where it was
    /// written, and would make this set minutes long.
    static func bounded(_ text: String) -> Bool {
        text.count <= 400 && text.range(of: #"\d{5,}"#, options: .regularExpression) == nil
    }

    static func environment(_ root: any XDMNode) -> XPathEnvironment {
        var env = XPathEnvironment(contextItem: .node(root), contextPosition: 1, contextSize: 1)
        env.currentDateTime = XSDDateTime(year: 2026, month: 10, day: 26, timezone: nil)
        return env
    }

    func testSourcesAgree() throws {
        let (literals, expressions) = try Self.sourceExpressions()
        let run = expressions.filter { Self.bounded($0.0) }
        var tally = DifferentialTally("sources")
        for backend in ["tree", "scaffold"] {
            let document = backend == "tree" ? try XPathDocument(string: Self.document)
                                             : try XPathDocument(scaffold: Self.document)
            let env = Self.environment(document.root)
            for (text, ir) in run where DifferentialTally.selected(text) {
                tally.run("[\(backend)] \(text)", ir, env, count: backend == "tree")
            }
            withExtendedLifetime(document) {}
        }
        print("""
            sources: \(literals) unique single-line literals, \(expressions.count) parse as \
            XPath, \(run.count) bounded, run on 2 backends
            \(tally.summary)
            """)
        XCTAssertEqual(tally.disagreements, [])
        XCTAssertGreaterThan(tally.evaluated, 0)
    }

    // MARK: - vectors

    static let probes = [
        "/", "/*", "//*", "//@*", "//text()", "//comment()", "//processing-instruction()",
        "//node()", "count(//node())", "//*/name()", "//*/local-name()", "//*/namespace-uri()",
        "//@*/string()", "//*[@*]", "//*[not(*)]/string()", "//*[1]", "//*[last()]",
        "//text()[normalize-space()]", "string(/)", "//*/namespace::*/string()",
        "//*/(@* | *)", "//node()/..", "(//*)[position() mod 2 = 0]", "//*/data(@*)",
        "for $e in //* return count($e/ancestor::*)", "//*[. = ../*[1]]",
        "every $n in //node() satisfies $n is $n", "//*/following-sibling::node()",
        "//*/preceding::node()", "//text()/string-length()", "/descendant::node()[3]",
        "//*/@*[1]/name()", "//*/base-uri()", "//*/path()", "//*/root()",
    ]

    func testVectorsAgree() throws {
        let directory = Self.here.deletingLastPathComponent()
            .appendingPathComponent("XDMTests/Resources/canonical-piece")
        #if os(iOS)
        try SourceTree.require(directory, "XDMTests' canonical-piece vectors and this target's own .swift files")
        #endif
        let vectors = try FileManager.default.contentsOfDirectory(at: directory,
                                                                 includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "xml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let pathBearing = try Self.sourceExpressions().expressions.filter { text, ir in
            Self.bounded(text) && Self.mentionsAPath(ir)
        }
        let probes = try Self.probes.map { ($0, try XPathParser.parse($0)) }
        let expressions = probes + pathBearing.filter { !Self.probes.contains($0.0) }
        var tally = DifferentialTally("vectors")
        var loaded: [String] = []
        for vector in vectors {
            let name = vector.deletingPathExtension().lastPathComponent
            let data = try Data(contentsOf: vector)
            for backend in ["tree", "scaffold"] {
                let document: XPathDocument
                do {
                    document = backend == "tree" ? try XPathDocument(data: data)
                                                 : try XPathDocument(scaffold: data)
                } catch {
                    loaded.append("\(name)/\(backend): not loaded (\(error))")
                    continue
                }
                loaded.append("\(name)/\(backend)")
                let env = Self.environment(document.root)
                for (text, ir) in expressions where DifferentialTally.selected(text) {
                    tally.run("[\(name)/\(backend)] \(text)", ir, env,
                              count: vector == vectors.first && backend == "tree")
                }
                withExtendedLifetime(document) {}
            }
        }
        print("""
            vectors: \(vectors.count) documents; \(Self.probes.count) probes + \
            \(expressions.count - probes.count) more path-bearing source expressions = \(expressions.count)
              \(loaded.joined(separator: "\n  "))
            \(tally.summary)
            """)
        XCTAssertEqual(vectors.count, 10)
        XCTAssertEqual(tally.disagreements, [])
    }

    static func mentionsAPath(_ ir: XPathIR) -> Bool {
        switch ir {
        case .path, .step, .root: return true
        default: return ir.children.contains(where: mentionsAPath)
        }
    }
}

extension QT3ConformanceTests {

    /// The QT3 set, through this class's own decoder and judge.
    func testClosureCompilerDifferential() throws {
        var all = DifferentialTally("qt3 (decoded)")
        var passing = DifferentialTally("qt3 (interpreter passes)")
        var cases = 0, undecoded = 0
        for resource in ["qt3-universe"] {
            let export = try QT3Export.load(resource)
            let documents = QT3Documents(export)
            let regexCache = RegexCache()
            for testCase in export.cases {
                let name = testCase["name"] as? String ?? "?"
                guard DifferentialTally.selected(name) else { continue }
                cases += 1
                guard testCase["unsupported"] == nil,
                      let node = testCase["ir"], let expect = testCase["expect"] as? [String: Any],
                      let ir = try? decode(node),
                      let env = try? environment(for: testCase, documents, regexCache: regexCache) else {
                    undecoded += 1
                    continue
                }
                // Only these orders are the implementation's to choose:
                // map:keys and map:for-each (F&O 3.1 §17.1), and `?*` over
                // a map (XPath 3.1 §3.11.3.1).
                let text = testCase["expr"] as? String ?? ""
                let unordered = ["keys", "for-each", "?*", "? *"].contains { text.contains($0) }
                let oracle = all.run(name, ir, env, unordered: unordered)
                if passes(oracle, expect) {
                    passing.run(name, ir, env, unordered: unordered)
                }
            }
        }
        print("""
            qt3: \(cases) cases in the two exports, \(undecoded) not decoded \
            (unsupported head, or a static error at decode)
            \(all.summary)
            \(passing.summary)
            """)
        XCTAssertEqual(all.disagreements, [])
    }

    /// The harness's verdict on the interpreter's outcome (runCorpus's
    /// rules, FOCH0002 for an unsupported collation not a pass).
    private func passes(_ outcome: XPathOutcome, _ expect: [String: Any]) -> Bool {
        switch outcome {
        case .error(let code):
            return errorCodes(expect).contains { $0.isEmpty || $0 == code }
        case .value(let result):
            return acceptsValue(expect) && ((try? satisfies(result, expect)) ?? false)
        }
    }
}
