import XCTest
import Foundation

/// plan-0153 (cl plan-0374, David's decision 620): the cases OUTSIDE each
/// universe — every applicable case the CL engine judges on the XPath route
/// and does not pass, needing no schema — exported beside the universes by
/// cl's EXPORT-ALL (qt3-outside-universe.json, qt4-outside-universe.json),
/// each with CL's verdict as "cl". The judge is the universe's: the W3C
/// expectation against this port, CL's verdict beside it; no frozen Saxon
/// answer exists in either corpus. A case this port passes is one where it
/// is right and CL is wrong, and each is named below. A ratchet on those
/// cases, not a target: the count may not fall.
///
/// QT3_OUTCOMES=<file with {}> writes one row per case, as for the universes.
extension QT3ConformanceTests {
    static let outsideRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    /// cl 9069d3a3's export: 2 cases (app/Walmsley d1e74610, CL fail;
    /// fn/transform fn-transform-43, CL skip). The 2,379 others the CL XPath
    /// route never judges are XQuery bodies, each in qt3-xquery-cases.json
    /// and passed by CL there; the export counts them and does not write them.
    /// This port beats CL on: none.
    func testAgainstQT3OutsideUniverse() throws {
        let url = Self.outsideRoot.appendingPathComponent("qt3-outside-universe.json")
        #if os(iOS)
        try SourceTree.require(url, "Tests/qt3-outside-universe.json")
        #endif
        let export = try QT3Export.load(url: url, resource: "qt3-outside-universe")
        XCTAssertEqual(export.cases.count, 2)
        try runCorpus("qt3-outside-universe", export: export, minimumPassed: Self.qt3OutsideBeats)
    }

    /// cl 9069d3a3's export: 157 cases, every one CL fail. Read from text by
    /// the XPath 4.0 mode, as the qt4tests universe is. This port beat CL on
    /// 7: fn/collation fn-collation-UCA-002, -011, -018 and fn-collation-802;
    /// fn/serialize serialize-html-009; prod/CastableExpr.composite
    /// castable-record-906; prod/CastExpr.composite cast-record-906.
    /// cl 515dc3fd's export (cl plan-0675): 138 cases. The 19 that left are
    /// cases CL passes now, each in qt4-universe.json: the 7 above (cl
    /// plan-0429), so CL and this port agree on them, and 12 this port fails
    /// (caselessmatch16, -18, -19 and both caselessmatch20, cl plans 0503 and
    /// 0468; fn-matches-71 and matches-40-010, cl plan-0421;
    /// serialize-html-008 and trim-space-038, -039, -040, cl plan-0429;
    /// fn-system-properties-supports-xinclude, cl plan-0542), failing in the
    /// universe now (cl plan-0675 F3). This port beats CL on none of the 138;
    /// every row of them is as it was.
    func testAgainstQT4OutsideUniverse() throws {
        let url = Self.outsideRoot.appendingPathComponent("qt4-outside-universe.json")
        #if os(iOS)
        try SourceTree.require(url, "Tests/qt4-outside-universe.json")
        #endif
        language = .xpath40
        let export = try QT3Export.load(url: url, resource: "qt4-outside-universe")
        XCTAssertEqual(export.cases.count, 138)
        try runCorpus("qt4-outside-universe", export: export, minimumPassed: Self.qt4OutsideBeats,
                      irFromText: true, mode: language.mode)
    }

    static let qt3OutsideBeats = 0
    static let qt4OutsideBeats = 0
}
