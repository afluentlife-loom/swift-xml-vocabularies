import XCTest
import XDM
import XPath
@testable import Schematron

/// The CL engine's test/schematron/editions.lisp CHECK, over the ledger
/// this package carries (Resources/deltas.xml): every element that moved
/// between consecutive editions is claimed by a delta, every claim is a
/// move, every implemented row names test cases that exist, every
/// cases-2025 case is cited, every schema-evidence row claims something.
///
/// WHAT MOVED is the oracle's (Resources/oracle/editions.tsv): it is
/// computed from the editions' RELAX NG compact schemas by the CL
/// engine's simplifier and model canonicaliser, which this package's
/// RelaxNG target does not expose. The ledger half — the claims and the
/// cases — is checked here, so an edit to deltas.xml (copied from the
/// engine, guarded by DriftGuardTests) is judged on this side too.
final class EditionsLedgerTests: XCTestCase {

    static let ledgerNamespace = "urn:x-cl-xml-vocabularies:schematron-deltas"
    static let prefixes = ["sch": "http://purl.oclc.org/dsdl/schematron",
                           "svrl": "http://purl.oclc.org/dsdl/svrl"]

    private func xpath(_ expression: String, _ node: any XDMNode) throws -> XDMSequence {
        var namespaces = XPathParser.predeclaredNamespaces
        namespaces["d"] = Self.ledgerNamespace
        return try XPathEvaluator.eval(try XPathParser.parse(expression, namespaces: namespaces),
                                       XPathEnvironment(contextItem: .node(node)))
    }

    private func strings(_ expression: String, _ node: any XDMNode) throws -> [String] {
        try xpath(expression, node).map(\.stringValue)
    }

    /// `sch:rule` → `{uri}rule`, the form the oracle's model names take.
    private func clark(_ prefixed: String) -> String {
        let parts = prefixed.split(separator: ":", maxSplits: 1).map(String.init)
        return "{\(Self.prefixes[parts[0]] ?? "")}\(parts[1])"
    }

    func testTheLedgerClaimsEveryChangeAndOnlyChanges() throws {
        let ledger = try XMLLoader.load(contentsOf: try XCTUnwrap(SchematronStage.deltasURL))
        let caseIDs = Set(try ["conformance", "cases-2025"].flatMap {
            try ConformanceSuiteTests.caseFiles($0).map { $0.deletingPathExtension().lastPathComponent }
        })
        var pass = 0
        var failures: [String] = []
        func note(_ ok: Bool, _ what: String) {
            if ok { pass += 1 } else { failures.append(what) }
        }

        // one check per edition transition and schema
        for row in try ConformanceSuiteTests.tsv("editions.tsv") where row.count >= 6 {
            let (schema, from, to) = (row[0], row[1], row[2])
            let moved = Set(row[3...5].flatMap { $0.split(separator: " ").map(String.init) })
            let uri = Self.prefixes[schema == "schematron" ? "sch" : schema] ?? ""
            let claimed = Set(try strings(
                "distinct-values(//d:delta[@from='\(from)'][@to='\(to)'][@evidence='schema']/d:touches/@element)",
                ledger).map(clark).filter { $0.contains("\(uri)}") })
            let unclaimed = moved.subtracting(claimed).sorted()
            let overclaimed = claimed.subtracting(moved).sorted()
            note(unclaimed.isEmpty && overclaimed.isEmpty,
                 "\(schema) \(from)->\(to): unclaimed \(unclaimed), claimed but unchanged \(overclaimed)")
        }
        // one per implemented row: its test cases exist
        for row in try xpath("//d:delta[d:status/@value='implemented']", ledger) {
            guard case .node(let delta) = row else { continue }
            let id = try strings("string(@id)", delta).first ?? ""
            let tests = try strings("d:status/d:test/@case/string()", delta)
            let missing = tests.filter { !caseIDs.contains($0) }
            note(!tests.isEmpty && missing.isEmpty, "\(id): implemented, missing \(missing)")
        }
        // every case of the 2025 set is cited by the row it tests
        let own = try ConformanceSuiteTests.caseFiles("cases-2025").map { $0.deletingPathExtension().lastPathComponent }
        let cited = Set(try strings("//d:test/@case/string()", ledger))
        note(own.allSatisfy(cited.contains), "uncited cases-2025: \(own.filter { !cited.contains($0) })")
        // every schema-evidence row claims its elements
        for row in try xpath("//d:delta[@evidence='schema']", ledger) {
            guard case .node(let delta) = row else { continue }
            note(try xpath("exists(d:touches)", delta).effectiveBooleanValue(),
                 "\(try strings("string(@id)", delta).first ?? ""): schema evidence claims nothing")
        }
        print("schematron edition deltas: \(pass) pass, \(failures.count) fail")
        XCTAssertEqual(pass, 43, "the CL engine's number: test/schematron/editions.lisp CHECK")
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }
}
