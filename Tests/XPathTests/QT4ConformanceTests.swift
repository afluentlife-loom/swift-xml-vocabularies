import XCTest
import Foundation
import XQueryParser
import XPath
@testable import XQuery

/// plan-0046 S6: XPath 4.0 evaluation over the qt4tests XPath route. The
/// cases are the qt4tests universe — every applicable case the CL engine
/// passes on the XPath route under 4.0 and that needs no schema — written
/// in the export's shape by the exporter's own EXPORT-CASES inside the QT4
/// gate's switches: since cl plan-0054 S6, EXPORT-ALL writes it
/// (qt4-universe.json, listed in export-manifest.json), and since plan-0065
/// S2 it is COMMITTED and its pin in Tests/frozen-exports.json required, so
/// a tree without it fails here rather than skipping.
/// Every body and assertion operand is read from its TEXT by the generated
/// XPath 4.0 parser (Mode.xpath40), as plan-0036 H3(a) read the 3.1
/// universe; the judge is the 3.1 universe's.
extension QT3ConformanceTests {
    static let qt4Universe = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("qt4-universe.json")

    func testAgainstQT4Universe() throws {
        let url = ProcessInfo.processInfo.environment["QT4_UNIVERSE"].map(URL.init(fileURLWithPath:)) ?? Self.qt4Universe
        #if os(iOS)
        try SourceTree.require(url, "Tests/qt4-universe.json, 23 MB")
        #endif
        guard FileManager.default.fileExists(atPath: url.path) else {
            return XCTFail("no qt4tests universe at \(url.path): it is committed (plan-0065 S2)")
        }
        // the one language value (plan-0051): the 4.0 grammar, F&O 4.0's
        // function space and the 4.0 regex dialect, together
        language = .xpath40
        let export = try QT3Export.load(url: url, resource: "qt4-universe")
        // 28,780 of 30,376 until the c5cd2e62 export (plan-0082 S1) left out
        // the nine cases cl plan-0080 books against the 28 October draft,
        // all nine passing here; 28,771 of 30,367 until the 750c870b export
        // (plan-0094 S1) left out the 22 cl plans 0085 and 0089 book, all 22
        // passing here; 28,757 since a function test reads F&O 4.0's declared
        // types under 4.0 (Functions40.declared40), eight cases more; 28,753
        // of 30,341 since the 9ab8fc91 export (plan-0100 S1) left out the
        // four cl plan-0091 books against the 28 October record model, all
        // four passing here; 28,750 of 30,338 since the 90033b82 export
        // (plan-0115 S1) left out the three cl plan-0107 books against the
        // draft (fn:replace's choice-typed $replacement read at the door),
        // all three passing here until the door read it too; 28,755 since
        // plan-0122 (fo-test-fn-replace-013 by a map as fn:replace's
        // replacement, S1; fn-apply-40, fn-apply-41, d1e48709a and
        // fn-partial-apply-10 by fn:apply's excess arguments under 4.0, S4);
        // 28,765 since plan-0128 (array-fold-left-403, -404,
        // array-fold-right-403, -404, array-for-each-pair-308a, -401, -402,
        // -410, -411 and fo-test-array-for-each-pair-003 by the kept array:
        // folds' and for-each-pair's 4.0 bodies); 28,795 since plan-0130
        // (built-in-record-type-002, -003, -006, -103, -104, -106, -202,
        // -203, -204, -206, -302, -303, -304, -306, and 16 whose expected
        // result is of a record type — divide-decimals-001, -019, fn-regex-001,
        // -003 and twelve fn-parts-of-dateTime — by F&O 4.0's built-in
        // labeled record types)
        try runCorpus("qt4-universe", export: export, minimumPassed: 28_795, irFromText: true, mode: language.mode)
    }

    /// plan-0051 D3: the same universe with each case BODY read by the
    /// product route — XPathExpression.compile in XPath 4.0, WireDecoder —
    /// rather than this bridge's decoder; the assertions are judged as
    /// above. A measurement, not a floor: QT4_PRODUCT_ROUTE=1 runs it.
    func testAgainstQT4UniverseByTheProductRoute() throws {
        guard ProcessInfo.processInfo.environment["QT4_PRODUCT_ROUTE"] != nil else {
            throw XCTSkip("QT4_PRODUCT_ROUTE=1 runs it")
        }
        let url = ProcessInfo.processInfo.environment["QT4_UNIVERSE"].map(URL.init(fileURLWithPath:)) ?? Self.qt4Universe
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no qt4tests universe at \(url.path)")
        }
        language = .xpath40
        productRoute = true
        let export = try QT3Export.load(url: url, resource: "qt4-universe")
        try runCorpus("qt4-universe", export: export, minimumPassed: 0, irFromText: true, mode: language.mode)
    }

    /// A case body by the product route, in the case's static context (its
    /// environment's namespaces); a form the product route does not build is
    /// unsupported, by name.
    func productIR(_ testCase: [String: Any], _ export: QT3Export) throws -> XPathIR {
        guard let text = testCase["expr"] as? String else { throw Unsupported.head("product: no text") }
        let namespaces = ((testCase["env"] as? String).flatMap { export.environments[$0] }?["namespaces"] as? [[String]]) ?? []
        let xml11 = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String == "1.1"
        do {
            return try XPathExpression.compile(
                text, language: language,
                namespaces: namespaces.filter { $0.count == 2 && !$0[0].isEmpty }.map { ($0[0], $0[1]) },
                defaultElementNamespace: namespaces.first { $0.count == 2 && $0[0].isEmpty }?[1] ?? "",
                xml11: xml11).body
        } catch let e as XQueryNotSupported {
            throw Unsupported.head("product: " + e.what)
        }
    }
}
