import XCTest
import XDM
import XPath
import XSLT
import Schematron   // NOT @testable: the suites run through the public door

/// The Schematron conformance suite (David Maus, MIT — Resources/
/// README-conformance.md) and the engine's own cases-2025, run as the CL
/// engine's test/schematron/driver.lisp runs them, and held to the CL
/// engine's answers (Resources/oracle/, exported by
/// tools/schematron-oracle.sh): per schema the outcome, the refusing stage,
/// the fired-rule / failed-assert / successful-report counts and every
/// finding; per case the verdict. A difference fails the test unless
/// `classified` names it, with the reason.
///
/// `SCHEMATRON_REPORT=<file>` writes the per-schema table there.
final class ConformanceSuiteTests: XCTestCase {

    static let ts = "tag:dmaus@dmaus.name,2019:Schematron:Testsuite"
    static let svrl = "http://purl.oclc.org/dsdl/svrl"
    static let x = "urn:x-cl-xml-vocabularies:schematron-test"

    /// The cases driver.lisp reports APART (its *contradictions* and
    /// *defects*): not counted in either total, on either side.
    static let apart: Set<String> = ["let-scope-pattern-01", "let-value-element-content-01"]

    /// (case, schema) → why the Swift answer differs from the CL one. Each
    /// is a CL defect listed for the orchestrator, or a deliberate
    /// difference; a Swift engine gap is fixed, never listed here.
    static let classified: [String: String] = [:]

    // MARK: the suite's files

    /// The test bundle's copies of Resources/ (conformance/, cases-2025/,
    /// oracle/ — each `.copy`'d whole, so at the bundle's root).
    static var resources: URL { Bundle.module.resourceURL! }

    static func caseFiles(_ suite: String) throws -> [URL] {
        let root = resources.appendingPathComponent(suite)
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var files: [URL] = []
        while let url = walker?.nextObject() as? URL {
            if url.pathExtension == "xml" { files.append(url) }
        }
        // driver.lisp sorts by namestring
        return files.sorted { $0.path < $1.path }
    }

    // MARK: the oracle

    struct OracleRow {
        let verdict: String, outcome: String, stage: String
        let fired: Int, failed: Int, reports: Int
    }

    static func tsv(_ name: String) throws -> [[String]] {
        let text = try String(contentsOf: resources.appendingPathComponent("oracle/\(name)"), encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .filter { !$0.hasPrefix("#") }.dropFirst()   // the provenance line, then the header
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    // MARK: one case

    struct SchemaResult {
        var outcome: String          // valid | invalid | error
        var stage = ""
        var fired = 0, failed = 0, reports = 0
        var findings: [[String]] = []
        var detail = ""
    }

    static func elements(_ node: any XDMNode) -> [any XDMNode] {
        node.children.filter { $0.nodeKind == .element }
    }
    static func child(_ node: any XDMNode, _ local: String, _ ns: String = ts) -> (any XDMNode)? {
        elements(node).first { $0.nodeName?.localName == local && $0.nodeName?.namespaceURI == ns }
    }
    static func children(_ node: any XDMNode, _ local: String, _ ns: String = ts) -> [any XDMNode] {
        elements(node).filter { $0.nodeName?.localName == local && $0.nodeName?.namespaceURI == ns }
    }
    static func attr(_ node: any XDMNode, _ name: String) -> String? {
        node.attributes.first { $0.nodeName?.localName == name }?.stringValue
    }

    /// An embedded element written to DIR/NAME as driver.lisp's
    /// WRITE-FILE writes it: the element alone, its in-scope namespaces
    /// declared on it.
    static func write(_ element: any XDMNode, _ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard let tree = element as? TreeNode else { throw XDMError(.FODC0002, "not a tree node") }
        try Data(Serializer.fragment(tree).utf8).write(to: url)
        return url
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "\t": out += "\\t"
            case "\n": out += "\\n"
            case "\\": out += "\\\\"
            default: out.append(c)
            }
        }
        return out
    }

    /// Does EXPRESSION hold on SVRL (its effective boolean value)?
    static func holds(_ expression: String, on svrl: TreeNode) throws -> Bool {
        var namespaces = XPathParser.predeclaredNamespaces
        namespaces["svrl"] = Self.svrl
        let ir = try XPathParser.parse("boolean((\(expression)))", namespaces: namespaces)
        return try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(svrl))).effectiveBooleanValue()
    }

    /// (verdict, per-schema results) for one testcase, as RUN-CASE decides.
    static func run(_ file: URL, work: URL) throws -> (id: String, verdict: String, schemas: [SchemaResult]) {
        let document = try XMLLoader.load(contentsOf: file)
        guard let tc = elements(document).first, let id = attr(tc, "id"),
              let docs = child(tc, "documents"), let primary = child(docs, "primary"),
              let schemas = child(tc, "schemas") else { throw XDMError(.FODC0002, "malformed testcase \(file.path)") }
        let dir = work.appendingPathComponent(id, isDirectory: true)
        let phase = attr(schemas, "phase") ?? ""
        let expect = attr(tc, "expect") ?? "valid"
        var parameters: [String: XDMSequence] = [:]
        for p in children(tc, "parameter", x) {
            parameters[attr(p, "name") ?? ""] = [.atomic(.string(attr(p, "value") ?? ""))]
        }
        let expectations = children(tc, "expectations").flatMap { children($0, "expectation") }
            .compactMap { attr($0, "test") }
        guard let instanceElement = elements(primary).first else { throw XDMError(.FODC0002, "no primary") }
        let instance = try write(instanceElement, attr(primary, "filename") ?? "document.xml", in: dir)
        for s in children(docs, "secondary") {
            if let e = elements(s).first { _ = try write(e, attr(s, "filename") ?? "", in: dir) }
        }
        var verdict = "pass"
        var results: [SchemaResult] = []
        for (k, schemaElement) in elements(schemas).enumerated() {
            let path = try write(schemaElement, "schema-\(k + 1).sch", in: dir)
            var result: SchemaResult
            var svrl: TreeNode?
            do {
                let compiled = try Schematron.compile(contentsOf: path, phase: phase)
                let validation = try compiled.validate(contentsOf: instance, parameters: parameters)
                svrl = validation.svrl
                let report = validation.report
                result = SchemaResult(outcome: report.isValid ? "valid" : "invalid",
                                      fired: report.firedRules, failed: report.failedAsserts.count,
                                      reports: report.successfulReports.count)
                result.findings = report.findings.map {
                    [$0.kind == .failedAssert ? "failed-assert" : "successful-report", $0.location, $0.test,
                     $0.id ?? "", $0.role ?? "", $0.flag ?? "", $0.severity ?? "", escape($0.text)]
                }
            } catch let error as SchematronError {
                result = SchemaResult(outcome: "error", stage: error.stage.rawValue, detail: error.message)
            }
            if verdict == "pass" {
                if result.outcome != expect {
                    verdict = "fail"
                } else if let svrl {
                    for x in expectations where verdict == "pass" {
                        if (try? holds(x, on: svrl)) != true { verdict = "fail" }
                    }
                }
            }
            results.append(result)
        }
        return (id, verdict, results)
    }

    // MARK: the suites against the oracle

    /// How GOT differs from the CL row WANT and its FINDINGS — empty when
    /// it does not.
    static func compare(_ got: SchemaResult, _ want: OracleRow, findings: [[String]]) -> [String] {
        // CL's "crash" is an error outside SCHEMATRON-ERROR; the Swift
        // driver has only the one error type
        let clOutcome = want.outcome == "crash" ? "error" : want.outcome
        var why: [String] = []
        if got.outcome != clOutcome || (want.outcome == "error" && got.stage != want.stage) {
            why.append("outcome \(got.outcome)/\(got.stage) vs CL \(want.outcome)/\(want.stage)"
                       + (got.detail.isEmpty ? "" : " — \(got.detail.prefix(240))"))
        }
        if (got.fired, got.failed, got.reports) != (want.fired, want.failed, want.reports) {
            why.append("counts \(got.fired)/\(got.failed)/\(got.reports) vs CL "
                       + "\(want.fired)/\(want.failed)/\(want.reports)")
        }
        if got.findings != findings { why.append("findings \(got.findings) vs CL \(findings)") }
        return why
    }

    func testBothSuitesAgainstTheCLOracle() throws {
        let oracle = try Self.tsv("cases.tsv")
        var expected: [String: OracleRow] = [:]
        for r in oracle where r.count >= 9 {
            expected["\(r[0])/\(r[1])/\(r[2])"] = OracleRow(verdict: r[3], outcome: r[4], stage: r[5],
                                                            fired: Int(r[6]) ?? 0, failed: Int(r[7]) ?? 0,
                                                            reports: Int(r[8]) ?? 0)
        }
        var expectedFindings: [String: [[String]]] = [:]
        for r in try Self.tsv("findings.tsv") where r.count >= 11 {
            expectedFindings["\(r[0])/\(r[1])/\(r[2])", default: []].append(Array(r[3...]))
        }
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("schematron-swift-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }

        var table = "suite\tcase\tschema\tverdict\toutcome\tstage\tfired\tfailed\treports\tcl\n"
        var differences: [String] = []
        var tallies: [String: (swift: Int, cl: Int, total: Int)] = [:]
        for suite in ["conformance", "cases-2025"] {
            let files = try Self.caseFiles(suite)
            XCTAssertEqual(files.count, suite == "conformance" ? 50 : 31, suite)
            for file in files {
                let (id, verdict, schemas) = try Self.run(file, work: work)
                // keyed by the testcase's own @id, as the oracle is
                var clVerdict = ""
                for (k, got) in schemas.enumerated() {
                    let key = "\(suite)/\(id)/\(k + 1)"
                    guard let want = expected[key] else {
                        differences.append("\(key): no oracle row"); continue
                    }
                    clVerdict = want.verdict
                    table += "\(suite)\t\(id)\t\(k + 1)\t\(verdict)\t\(got.outcome)\t\(got.stage)\t\(got.fired)"
                        + "\t\(got.failed)\t\(got.reports)\t\(want.outcome)/\(want.stage)\n"
                    let why = Self.compare(got, want, findings: expectedFindings[key] ?? [])
                    if !why.isEmpty, Self.classified[key] == nil {
                        differences.append("\(key): " + why.joined(separator: "; "))
                    }
                }
                if verdict != clVerdict, Self.classified["\(suite)/\(id)"] == nil {
                    differences.append("\(suite)/\(id): verdict \(verdict) vs CL \(clVerdict)")
                }
                guard !Self.apart.contains(id) else { continue }
                var t = tallies[suite] ?? (0, 0, 0)
                t.total += 1
                if verdict == "pass" { t.swift += 1 }
                if clVerdict == "pass" { t.cl += 1 }
                tallies[suite] = t
            }
        }
        if let out = ProcessInfo.processInfo.environment["SCHEMATRON_REPORT"] {
            try Data(table.utf8).write(to: URL(fileURLWithPath: out))
        }
        for (suite, t) in tallies.sorted(by: { $0.key < $1.key }) {
            print("schematron \(suite): Swift \(t.swift) pass of \(t.total), CL \(t.cl)")
        }
        XCTAssertEqual(tallies["conformance"]?.cl, 48, "the CL number this oracle was exported at")
        XCTAssertEqual(tallies["cases-2025"]?.cl, 31)
        XCTAssertTrue(differences.isEmpty, "\(differences.count) difference(s):\n" + differences.joined(separator: "\n"))
    }
}
