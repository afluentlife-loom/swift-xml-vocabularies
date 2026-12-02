import Foundation
import XCTest
@testable import XQueryParser

/// plan-0036 S3: XQuery mode held to the CL reader's IR. The committed
/// sample (Resources/xquery-sample.json, by plan-0036/sample.py) has a row
/// for every IR head, member, node key, static-error code and library
/// module shape of the version-4 export; the whole export (21 MB,
/// committed beside the universe by plan-0042 S0) is read from the source
/// tree, or from the file QT3_XQUERY_CASES names.
final class ParityTests: XCTestCase {
    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    static func load(_ url: URL) throws -> JSON {
        try JSON.parse(Data(contentsOf: url))
    }

    /// The committed sample: from the source tree, or on iPadOS from the
    /// bundle (cl plan-0238), since a device cannot reach the tree.
    static var sample: URL {
        #if os(iOS)
        Bundle.module.url(forResource: "xquery-sample", withExtension: "json")!
        #else
        here.appendingPathComponent("Resources/xquery-sample.json")
        #endif
    }

    static func rows(_ doc: JSON) -> [Parity.Row] {
        XQueryReader.onParserStack { Parity.xqueryRows(doc) }
    }

    /// The rows this reader is known to read otherwise than the CL reader,
    /// by name, with why. cl plan-0320 S2 (the re-pin to cl 798983a4): cl
    /// plan-0246 (decision 435) refuses a raw RestrictedChar in XQuery text
    /// where XML 1.1's rules apply with XPST0003, and this reader reads it
    /// as character data; the row's expectation is any-of(XPST0003,
    /// `<foo>&#x7f;</foo>'), so its verdict does not move. Booked until
    /// this reader took cl plan-0246's rule (cl plan-0320 R3), as it has
    /// since cl plan-0335 (decision 532; RawControlTests): none booked. Each
    /// booked row must still differ.
    static let booked: [String: String] = [:]

    static func notSame(_ rows: [Parity.Row]) -> [String] {
        rows.compactMap {
            switch $0.outcome {
            case .same, .noOracle: return nil
            default: return "\($0.name): \($0.outcome.label) \($0.outcome.detail)"
            }
        }
    }

    /// notSame without the booked rows, each booked row present in ROWS
    /// still differing.
    static func notSameUnbooked(_ rows: [Parity.Row]) -> [String] {
        let differing = Set(rows.filter { if case .same = $0.outcome { return false }; if case .noOracle = $0.outcome { return false }; return true }.map(\.name))
        for name in booked.keys where rows.contains(where: { $0.name == name }) {
            XCTAssertTrue(differing.contains(name), "\(name) is booked but now reads as the CL reader: unbook it")
        }
        return notSame(rows.filter { booked[$0.name] == nil })
    }

    func testTheXQuerySampleIsTheCLReadersIR() throws {
        let doc = try Self.load(Self.sample)
        let rows = Self.rows(doc)
        // 164 at the 750c870b export (plan-0094 S1), 160 again at 9ab8fc91
        // (plan-0100 S1), 159 at 798983a4 (cl plan-0320 S2: the 1.1 row
        // XML10-5ed-Included-char-1-new, now XPST0003, is the smallest
        // static-error row and takes K2-Literals-2's and
        // XML10-5ed-Included-char-1's features)
        XCTAssertEqual(rows.count, 159)
        XCTAssertEqual(Self.notSameUnbooked(rows), [])
    }

    /// The comparison is not vacuous: each row held to its neighbour's IR,
    /// almost every row differs.
    func testAShiftedOracleDiffers() throws {
        let doc = try Self.load(Self.sample)
        guard case .object(var members) = doc, let i = members.firstIndex(where: { $0.0 == "cases" }),
              case .array(let cases) = members[i].1 else { return XCTFail("no cases") }
        let shifted: [JSON] = cases.enumerated().map { k, c in
            guard case .object(var m) = c, let j = m.firstIndex(where: { $0.0 == "ir" }) else { return c }
            m[j].1 = cases[(k + 1) % cases.count]["ir"] ?? .null
            return .object(m)
        }
        members[i].1 = .array(shifted)
        let differing = Self.notSame(Self.rows(.object(members))).count
        XCTAssertGreaterThan(differing, cases.count * 9 / 10)
    }

    /// The whole XQuery export (plan-0036 H1's 7,894; 7,888 since the
    /// b256e6c4 export, cl plan-0234, moved the six Lookup / UnaryLookup
    /// cases cl plan-0222 lets the XPath route pass into the XPath
    /// universes): the committed one, or the file QT3_XQUERY_CASES names.
    func testTheWholeXQueryExport() throws {
        let path = ProcessInfo.processInfo.environment["QT3_XQUERY_CASES"]
            ?? Self.here.deletingLastPathComponent()
                .appendingPathComponent("XPathTests/Resources/qt3-xquery-cases.json").path
        #if os(iOS)
        try SourceTree.require(URL(fileURLWithPath: path), "the QT3 XQuery export, 21 MB")
        #endif
        let rows = Self.rows(try Self.load(URL(fileURLWithPath: path)))
        let same = rows.filter { if case .same = $0.outcome { return true } else { return false } }.count
        // 7,887 at 798983a4 (cl plan-0320 S2): the one booked row; 7,888
        // since cl plan-0335 unbooked it
        XCTAssertGreaterThanOrEqual(same, 7_888)
        XCTAssertEqual(Self.notSameUnbooked(rows), [])
    }

    /// plan-0100 S1: the 9ab8fc91 exporter peels cl plan-0088 S3's stamp
    /// (cl plan-0096), so a row whose prolog declares a namespace is written
    /// as before 750c870b — its prolog, settings and body split out, no
    /// (:prolog-namespaces …) in "ir" — and Parity writes no stamp
    /// (plan-0094 S1's prologNamespacesStamp gone).
    func testAModuleDeclaringANamespaceIsWrittenWithoutTheStamp() throws {
        func members(_ expr: String) throws -> [(String, JSON)] {
            let doc = JSON.object([("environments", .object([]))])
            let row = JSON.object([("name", .string("t")), ("expr", .string(expr))])
            return try XQueryReader.onParserStack { Parity.xqueryMembers(doc, row) }.get()
        }
        let a = try members("declare namespace eg = \"http://example.com\";\n declare %eg:sequential variable $foo := \"bar\";\n $foo")
        XCTAssertEqual(a.map(\.0), ["namespaces", "prolog", "ir"])
        XCTAssertEqual(a.last?.1.text, #"{"h":"variable","a":["foo"]}"#)
        let k = try members("declare namespace output = \"http://www.w3.org/2010/xslt-xquery-serialization\";\n declare namespace b = \"urn:b\";\n declare default element namespace \"urn:p\";\n declare option output:method \"xml\";\n <e/>")
        XCTAssertEqual(k.map(\.0), ["namespaces", "settings", "ir"])
        XCTAssertNotEqual(k[2].1["h"]?.string, "prolog-namespaces")
        let (ir, _) = try XQueryReader.read("declare namespace eg = \"urn:eg\"; 1", mode: .xquery)
        XCTAssertFalse(ir.isForm("prolog-namespaces"))
    }

    func testReferencesAndConstructors() throws {
        let (ir, bindings) = try XQueryReader.read(
            "declare namespace p = \"urn:p\"; <p:a b=\"{1}&amp;x\">&#65;{2}</p:a>", mode: .xquery)
        XCTAssertEqual(bindings.map { "\($0.0)=\($0.1)" }, ["p=urn:p"])
        let json = try Statics(namespaces: bindings + implicitNamespaces, defaultElementNamespace: "").moduleJSON(ir)
        XCTAssertEqual(json.body?.text, #"{"h":"element","a":[{"h":"name","a":[]},{"h":"literal","a":["p:a"]},{"h":"attrs","a":[]},[{"h":"attribute","a":[{"h":"name","a":[]},{"h":"literal","a":["b"]},{"h":"value","a":[]},{"h":"string-concat","a":[{"h":"call","ns":"","uri":"http://www.w3.org/2005/xpath-functions","name":"string-join","a":[{"h":"integer","a":[1]},{"h":"literal","a":[" "]}]},{"h":"literal","a":["&x"]}]}]}],{"h":"content","a":[]},[{"h":"literal","a":["A"]},{"h":"integer","a":[2]}]]}"#)
        XCTAssertThrowsError(try XQueryReader.read("<a></b>", mode: .xquery)) {
            XCTAssertEqual(($0 as? ReadError)?.code, "XQST0118")
        }
    }

    func testLineBreaksAreNormalizedForXQueryOnly() throws {
        XCTAssertEqual(XQueryReader.normalizeLineBreaks("a\r\nb\rc\u{85}d", xml11: false), "a\nb\nc\u{85}d")
        XCTAssertEqual(XQueryReader.normalizeLineBreaks("a\r\u{85}b\u{2028}c", xml11: true), "a\nb\nc")
        let (xq, _) = try XQueryReader.read("'a\r\nb'", mode: .xquery)
        XCTAssertEqual(xq, .form("literal", [.str("a\nb")]))
        let (xp, _) = try XQueryReader.read("'a\r\nb'", mode: .xpath)
        XCTAssertEqual(xp, .form("literal", [.str("a\r\nb")]))
    }
}
