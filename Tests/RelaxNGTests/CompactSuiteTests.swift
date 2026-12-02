import Foundation
import XCTest
import XDM
@testable import RelaxNG

/// jing-trang's compact-syntax test suite (Resources/compacttest.xml; BSD,
/// COPYING.jing-trang), driven as the CL engine's
/// test/relaxng/compact-driver.lisp drives it and compared case by case
/// with that engine's verdicts (Resources/compacttest-oracle.tsv).
///
/// A testCase holds a <compact> schema — <correct> (must TRANSLATE: the
/// suite is a syntax suite, and its correct cases include `foo` alone, an
/// undefined ref, and `x |= …` with no start) or <incorrect> (must be
/// rejected, by translation or by compilation) — and, for most, the <xml>
/// schema it must EQUAL. Equality is judged on the simplified form
/// (`Compiler.signature`), blind to annotations; a pair with no signature
/// on EITHER side (not a correct schema) is compared on the parsed IR and
/// tallied apart as parse-equivalent, so the weaker proof is visible.
final class CompactSuiteTests: XCTestCase {

    typealias S = SpecSuiteTests

    enum Resource { case text(String), element(any XDMNode) }

    static func resources(_ side: any XDMNode, text: Bool) -> [String: Resource] {
        var map: [String: Resource] = [:]
        func walk(_ n: any XDMNode, _ prefix: String) {
            for c in S.elements(n) {
                let name = c.attributes.first { $0.nodeName?.localName == "name" }?.stringValue ?? ""
                switch c.nodeName?.localName {
                case "resource":
                    if text { map[prefix + name] = .text(c.stringValue) }
                    else if let e = S.elements(c).first { map[prefix + name] = .element(e) }
                case "dir": walk(c, prefix + name + "/")
                default: break
                }
            }
        }
        walk(side, "")
        return map
    }

    static func compactResolver(_ map: [String: Resource]) -> CompactTextResolver {
        CompactTextResolver { uri in
            if case .text(let t)? = map[S.normalize(uri)] { return t }
            return nil
        }
    }

    /// The XML side's resources; an href it lacks that names X.rng is
    /// trang's translation of the compact side's X.rnc (compacttest 75 ships
    /// none).
    struct XMLSideResolver: RelaxNGResolver {
        let xml: [String: Resource]
        let compact: [String: Resource]
        func load(_ uri: String) throws -> (any XDMNode)? {
            let path = S.normalize(uri)
            if case .element(let e)? = xml[path] { return e }
            if path.hasSuffix(".rng"), case .text(let t)? = compact[String(path.dropLast(4)) + ".rnc"] {
                return try RelaxNGCompactSyntax.root(t)
            }
            return nil
        }
    }

    /// (kind, pass) for one testCase.
    static func verdict(_ tc: any XDMNode) -> (String, Bool, String) {
        let compact = S.named(tc, "compact").first!
        let xml = S.named(tc, "xml").first
        let compactMap = resources(compact, text: true)
        let resolver = compactResolver(compactMap)
        if let incorrect = S.named(compact, "incorrect").first {
            do {
                _ = try RelaxNGSchema(compact: incorrect.stringValue, resolver: resolver)
                return ("incorrect", false, "accepted")
            } catch is RelaxNGSchemaError {
                return ("incorrect", true, "")
            } catch {
                return ("incorrect", false, "\(error)")
            }
        }
        let text = S.named(compact, "correct").first!.stringValue
        let root: any XDMNode
        do { root = try RelaxNGCompactSyntax.root(text) } catch { return ("correct", false, "\(error)") }
        guard let xml else { return ("correct", true, "") }
        let xmlRoot = S.elements(S.named(xml, "correct").first!).first!
        let xmlResolver = XMLSideResolver(xml: resources(xml, text: false), compact: compactMap)
        let compactCompiler = Compiler(libraries: .standard, resolver: resolver)
        let xmlCompiler = Compiler(libraries: .standard, resolver: xmlResolver)
        let sig = try? compactCompiler.signature(root)
        let xsig = try? xmlCompiler.signature(xmlRoot)
        if sig == nil && xsig == nil {
            let p = try? compactCompiler.parseSignature(root)
            let xp = try? xmlCompiler.parseSignature(xmlRoot)
            return ("parse-equivalent", p != nil && p == xp, "\(p ?? "rejected")\n       vs \(xp ?? "rejected")")
        }
        return ("equivalent", sig == xsig, "\(sig ?? "rejected")\n       vs \(xsig ?? "rejected")")
    }

    func testCompactSuiteAgainstTheCLOracle() throws {
        let doc = try XMLLoader.load(contentsOf: try S.resource("compacttest.xml"))
        let oracle = try S.oracle("compacttest-oracle.tsv", answerColumn: 2, keyColumns: 2)
        var report = ""
        var pass = 0, total = 0, differences = 0
        var tally: [String: (Int, Int)] = [:]
        for (index, tc) in S.testCases(doc).enumerated() {
            let (kind, ok, detail) = Self.verdict(tc)
            total += 1
            if ok { pass += 1 }
            tally[kind, default: (0, 0)].0 += ok ? 1 : 0
            tally[kind, default: (0, 0)].1 += ok ? 0 : 1
            let key = "\(index + 1)\t\(kind)"
            if oracle[key] != (ok ? "t" : "nil") {
                differences += 1
                report += "  DIFF case \(index + 1) \(kind): swift \(ok ? "pass" : "fail"), CL \(oracle[key] ?? "absent (another kind)") — \(detail)\n"
            }
        }
        report = "RELAX NG compact (Swift): \(pass) pass, \(total - pass) fail of \(total); CL oracle: \(oracle.count) rows\n"
            + tally.keys.sorted().map { "  \($0): pass \(tally[$0]!.0) fail \(tally[$0]!.1)\n" }.joined() + report
        print(report)
        if let out = ProcessInfo.processInfo.environment["RELAXNG_COMPACT_REPORT"] {
            try report.write(toFile: out, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(total, oracle.count)
        XCTAssertEqual(differences, 0, "Swift and the CL engine disagree")
    }
}
