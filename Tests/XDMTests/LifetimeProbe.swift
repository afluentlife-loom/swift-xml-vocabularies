import XCTest
@testable import XDM

final class LifetimeProbe: XCTestCase {
    func testScaffoldDocumentIsFreedAfterUse() throws {
        weak var observed: ScaffoldDocument?
        do {
            let document = try ScaffoldLoader.load(string: "<a><b>t</b><c/></a>")
            observed = document
            _ = document.root.children.map { $0.stringValue }  // force wrappers
            XCTAssertNotNil(observed)
        }
        XCTAssertNil(observed, "scaffold document outlived its last reference")
    }

    func testTreeDocumentIsFreedAfterUse() throws {
        weak var observed: TreeNode?
        do {
            let root = try XMLLoader.load(string: "<a><b>t</b><c/></a>")
            observed = root
            _ = root.children.map { $0.stringValue }
            XCTAssertNotNil(observed)
        }
        XCTAssertNil(observed, "tree document outlived its last reference")
    }
}

extension LifetimeProbe {
    func testPieceDocumentIsFreedAfterUse() throws {
        // Red ON PURPOSE since 27c4e59: PieceNode holds its document
        // strongly and the wrapper cache holds the nodes — the cycle
        // the scaffold shed there. Piece nodes escape into sequences
        // with no natural owner, so the fix is a design decision, not
        // an `unowned`. Declared rather than left as a bare red so
        // `swift test` exiting 0 means something (B-4 in
        // docs/function-space-test-findings.md); STRICT, so the day
        // the cycle is fixed this marker fails and gets removed.
        //
        // swift-corelibs-xctest (Linux) has no XCTExpectFailure, so there
        // the known red is declared as a skip naming the same finding;
        // only Darwin carries the strict marker.
        #if canImport(ObjectiveC)
        XCTExpectFailure("PieceDocument retain cycle (27c4e59, B-4)",
                         options: { let o = XCTExpectedFailure.Options(); o.isStrict = true; return o }())
        #else
        try XCTSkipIf(true, "PieceDocument retain cycle (27c4e59, B-4): expected failure, no XCTExpectFailure here")
        #endif
        weak var observed: PieceDocument?
        do {
            let builder = PieceBuilder()
            builder.startElement(QName(namespaceURI: "", localName: "a", prefix: ""))
            builder.appendText("t")
            builder.endElement()
            let root = builder.rootNode
            observed = root.document
            _ = root.children.map { $0.stringValue }
            XCTAssertNotNil(observed)
        }
        XCTAssertNil(observed, "piece document outlived its last reference")
    }
}
