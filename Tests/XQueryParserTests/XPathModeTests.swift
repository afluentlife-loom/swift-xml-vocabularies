import Foundation
import XCTest
@testable import XQueryParser

/// plan-0036 S4: XPath mode, over the XPath 3.1 REC's generated grammar
/// (plan-0031; plan-0036 D2), held to the CL engine's IR of every universe
/// body, assertion operand and environment select. Since plan-0038 S0 (D6;
/// David, 2026-10-29) the IR is qt3-xpath-oracle.json's (Resources/, from
/// the exporter's plan-0035 S1): the CL engine's XPath mode over the same
/// generated grammar, where it was the universe's (src/parser's). The texts
/// and static contexts are still the committed universe's
/// (Tests/XPathTests/Resources/qt3-universe.json).
final class XPathModeTests: XCTestCase {
    static let universe = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("XPathTests/Resources/qt3-universe.json")
    static let oracle = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Resources/qt3-xpath-oracle.json")

    func testTheUniverseIsTheCLXPathModesIR() throws {
        #if os(iOS)
        try SourceTree.require(Self.universe, "XPathTests/Resources/qt3-universe.json, 16 MB")
        #endif
        #if os(iOS)
        try SourceTree.require(Self.oracle, "Resources/qt3-xpath-oracle.json, 11 MB")
        #endif
        let doc = try JSON.parse(Data(contentsOf: Self.universe))
        let oracle = try JSON.parse(Data(contentsOf: Self.oracle))
        let rows = XQueryReader.onParserStack { Parity.xpathOracleRows(doc, oracle: oracle) }
        var same = 0
        var other: [String] = []
        for r in rows {
            switch r.outcome {
            case .same: same += 1
            case .noOracle: break
            default: other.append(r.name)
            }
        }
        // The counts are the oracle's own, its "parity" header (cases,
        // operands, selects), not numbers written here (cl plan-0218, David's
        // decision 332): a re-export that moves them is FrozenExportTests'
        // to catch; what this asserts is the agreement, row by row.
        XCTAssertEqual(rows.count, try parityCount(oracle, "cases", "operands", "selects"))
        XCTAssertEqual(same, rows.count - other.count)
        // K-FunctionProlog-63's set is XQuery-only, so the CL driver gave
        // it XQuery's predeclared `local', which the row says since cl
        // plan-0220 ("static-namespaces", read by Parity.xpathStatics; cl
        // plan-0234), so it agrees. MapConstructor-025, `map{$m?a:true()}':
        // this port keeps src/parser's reading, A.2.1's longest token, so
        // XPST0003 (David, 2026-10-29: "as long as the tests accept it"),
        // where the oracle reads the map — the one body the two CL readers
        // differ on (plan-0038 H0).
        XCTAssertEqual(other.sorted(), ["MapConstructor-025"])
    }

    /// XPath 3.1 A.2.1's longest token: `a:true' after `?' is a QName, and
    /// a KeySpecifier's name is an NCName (QT3 MapConstructor-025). The
    /// scannerless XQuery reader reads the key `a' and a map entry's `:',
    /// as the CL reader does in both its modes.
    func testALookupKeyIsAnNCNameToken() throws {
        let text = "map{$m?a:true()}"
        XCTAssertThrowsError(try XQueryReader.read(text, mode: .xpath)) {
            XCTAssertEqual(($0 as? ReadError)?.code, "XPST0003")
        }
        XCTAssertNoThrow(try XQueryReader.read(text, mode: .xquery))
        XCTAssertNoThrow(try XQueryReader.read("map{$m?a : true()}", mode: .xpath))
        XCTAssertNoThrow(try XQueryReader.read("$m?a", mode: .xpath))
    }

    /// SBCL prints a double halfway between two shortest spellings with
    /// the last digit rounded half up (QT3 fn-ceiling-double-7,
    /// fn-floor-double-7); Swift's own printing keeps the other.
    func testADoubleIsPrintedAsSBCLPrintsIt() {
        XCTAssertEqual(clDouble(1234567891234567.25), "1.2345678912345673e15")
        XCTAssertEqual(clDouble(1.0e-5), "1.0e-5")
        XCTAssertEqual(clDouble(1.5), "1.5")
        XCTAssertEqual(clDouble(1e7), "1.0e7")
        XCTAssertEqual(clDouble(9999999.0), "9999999.0")
        XCTAssertEqual(clDouble(0.001), "0.001")
        XCTAssertEqual(clDouble(-0.0), "-0.0")
        XCTAssertEqual(clDouble(1.7976931348623157e308), "1.7976931348623157e308")
        // A subnormal as SBCL prints it, its digit generation treating the
        // mantissa as 53 bits wide (sbclSubnormalDigits; cl plan-0334): until
        // then this printed the shortest, 5.0e-324 (plan-0036 S4). The value
        // by name: the literal 5e-324 is the same double, but an x86_64
        // build (the iOS simulator's second slice) warns that it underflows.
        XCTAssertEqual(clDouble(.leastNonzeroMagnitude), "4.9406564584124654e-324")
    }

    /// A string literal has no references in XPath (its [116]), and the
    /// namespace axis is a NamespaceNodeTest's default there (XPath 3.1 §3.3.5).
    func testWhatTheXPathGrammarReadsDifferently() throws {
        XCTAssertEqual(try XQueryReader.read("'&amp;'", mode: .xpath).0, .form("literal", [.str("&amp;")]))
        XCTAssertEqual(try XQueryReader.read("'&amp;'", mode: .xquery).0, .form("literal", [.str("&")]))
        XCTAssertEqual(try XQueryReader.read("namespace-node()", mode: .xpath).0,
                       .form("namespace", [.form("kind-test", [.kw("namespace-node")])]))
        XCTAssertThrowsError(try XQueryReader.read("namespace-node()", mode: .xquery)) {
            XCTAssertEqual(($0 as? ReadError)?.code, "XQST0134")
        }
        XCTAssertEqual(try XQueryReader.read("for $x in 1, $y in 2 return $x", mode: .xpath).0,
                       try XQueryReader.read("for $x in 1, $y in 2 return $x", mode: .xquery).0)
    }
}

/// plan-0046 S5: the XPath 4.0 mode, over the parser generated from the XPath
/// 4.0 draft's grammar JSON (Grammar.xpath40Mode), held to
/// qt4-xpath-oracle.json's "ir" — the CL reader's XPath 4.0 mode
/// (XQ::PARSE-XPATH-40) — on every body, assertion operand and environment
/// select, in the static context each case carries ("namespaces" and
/// "xquery-only", cl plan-0054 S6: the export now writes what plan-0046 S5's
/// qt4-static-contexts.json supplied). The ports' XPath 4.0 parity target
/// (David, 2026-10-29; plan-0037 R5).
final class XPath40ModeTests: XCTestCase {
    static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources")

    func testTheQT4OracleIsTheXPath40ModesIR() throws {
        #if os(iOS)
        try SourceTree.require(Self.resources.appendingPathComponent("qt4-xpath-oracle.json"), "Resources/qt4-xpath-oracle.json, 32 MB")
        #endif
        let oracle = try JSON.parse(Data(contentsOf: Self.resources.appendingPathComponent("qt4-xpath-oracle.json")))
        let rows = XQueryReader.onParserStack { Parity.xpath40OracleRows(oracle) }
        var same = 0, noOracle = 0
        var other: [String] = []
        for r in rows {
            switch r.outcome {
            case .same: same += 1
            case .noOracle: noOracle += 1
            default: other.append("\(r.kind) \(r.name): \(r.outcome.label) \(r.outcome.detail)")
            }
        }
        // the counts from the oracle's "parity" header, as above (cl
        // plan-0218, David's decision 332)
        XCTAssertEqual(rows.count, try parityCount(oracle, "cases", "operands", "selects"))
        // plan-0037 R2: the bodies the wire cannot carry, the export's
        // "untranslated"
        XCTAssertEqual(noOracle, try parityCount(oracle, "untranslated"))
        XCTAssertEqual(same, rows.count - noOracle - other.count)
        // MapConstructor-025a, `map{$m?a:true()}': this port keeps A.2.1's
        // longest token, XPST0003, in the 4.0 mode too (David, 2026-10-29:
        // the 3.1 tokenization stays "as long as the tests accept either
        // reading"), where the CL XPath mode reads the map
        XCTAssertEqual(other.count, 1 + Self.bookedQT4Rows.count, other.joined(separator: "\n"))
        XCTAssertTrue(other.contains { $0.hasPrefix("body MapConstructor-025a: differs") }, other.joined(separator: "\n"))
        // the booked rows, each by name and as it still differs
        for (name, outcome) in Self.bookedQT4Rows {
            XCTAssertTrue(other.contains { $0.hasPrefix("body \(name): \(outcome)") }, "\(name): \(outcome)")
        }
    }

    /// cl plan-0333 S2 (David's decisions 530 and 531; cl plan-0320 R4): the
    /// rows of the qt4tests pin 69636709 (cl plan-0228) this XPath 4.0 mode
    /// reads otherwise than the CL reader, booked by name until decision 531
    /// takes them: 26 but-with expressions (no s-xquery action for
    /// ButWithExpr), 30 the item axis, JAxes-335 and -336 (the CL reader a
    /// let, this one XPST0003), and fn-format-number-limits-007 (the least
    /// subnormal, which SBCL spells 4.9406564584124654e-324: see clDouble).
    /// cl plan-0334 takes them a production group at a time, each row
    /// unbooked by name as its group reads it (XPath40ReaderGroupsTests): the
    /// item axis its 30, the but-with expression its 26, xnode() as a step's
    /// node test JAxes-335 and -336, the least subnormal's spelling
    /// fn-format-number-limits-007 — none is left booked.
    static let bookedQT4Rows: [String: String] = [:]

    /// The four XPath-only adoptions are what the for, let, quantified and
    /// namespace-prolog rows need (plan-0046 D1). Since cl plan-0054 S6 the
    /// export carries them ("adopted-xpath"), so they are read, not written
    /// here (plan-0065 S3); every grammar names the engine revision it was
    /// exported at, and the three name the same one.
    func testTheXPathOnlyAdoptionsAreTheDrafts() throws {
        XCTAssertEqual(Grammar.xpath40.adoptedXPath, ["ForExpr", "LetExpr", "QuantifiedExpr", "XPath"])
        XCTAssertEqual(Grammar.xpath31.adoptedXPath, [])
        XCTAssertEqual(Grammar.xquery31.adoptedXPath, [])
        let revisions = Set([Grammar.xquery31, .xpath31, .xpath40].map(\.engineRevision))
        XCTAssertEqual(revisions.count, 1, "\(revisions)")
        XCTAssertEqual(revisions.first??.count, 8, "\(revisions)")
        let g = Grammar.xpath40Mode
        for name in [ProductionName.ForExpr, .LetExpr, .QuantifiedExpr, .XPath] {
            XCTAssertTrue(g.isDraft(try XCTUnwrap(g.index(of: name))), name.text)
        }
        // a name neither adopted nor the draft's alone is the REC's
        XCTAssertFalse(g.isDraft(try XCTUnwrap(g.index(of: .VarName))))
        // R1: `at $i' is the 3.1 VarName after `at', so XPST0003
        XCTAssertThrowsError(try XQueryReader.read("for $x at $i in 1 return $x", mode: .xpath40)) {
            XCTAssertEqual(($0 as? ReadError)?.code, "XPST0003")
        }
    }
}

/// The sum of the named members of an exported oracle's "parity" header —
/// the corpus counts the file states about itself (cl plan-0218, David's
/// decision 332).
func parityCount(_ oracle: JSON, _ members: String...) throws -> Int {
    try members.reduce(0) { sum, member in
        guard case .number(let text)? = oracle["parity"]?[member], let count = Int(text) else {
            throw ParityHeaderError(member: member)
        }
        return sum + count
    }
}

struct ParityHeaderError: Error { let member: String }
