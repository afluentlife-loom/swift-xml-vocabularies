import XCTest
@testable import XPath
@testable import XDMGenerated

/// The cross-language drift check.
///
/// The July 2026 port carried its own copy of the engine's IR
/// vocabulary and fell five weeks behind without anything noticing —
/// it compiled, and its own tests passed, the entire time. Nothing
/// connected the two artifacts. This is that connection.
final class IRCoverageTests: XCTestCase {

    func testEveryEngineHeadIsClassified() {
        let engineHeads = XPathIRVocabulary.names
        let classified = Set(XPathIRCoverage.table.keys)

        let unclassified = engineHeads.subtracting(classified)
        XCTAssertTrue(unclassified.isEmpty,
                      """
                      The engine has \(unclassified.count) IR head(s) this \
                      implementation has not classified: \
                      \(unclassified.sorted().joined(separator: ", ")).
                      Add each to XPathIRCoverage.table as .implemented or \
                      .deferred(reason). Deferring is a fine answer; leaving \
                      it unclassified is not.
                      """)
    }

    func testNoClassificationForAHeadTheEngineDoesNotHave() {
        // The other direction: a head removed from or renamed in the
        // engine leaves a stale row here, which would otherwise sit
        // unnoticed forever.
        let engineHeads = XPathIRVocabulary.names
        let classified = Set(XPathIRCoverage.table.keys)

        let stale = classified.subtracting(engineHeads)
        XCTAssertTrue(stale.isEmpty,
                      "Stale coverage rows for heads the engine no longer has: "
                      + stale.sorted().joined(separator: ", "))
    }

    func testDeferralsCarryAReason() {
        for (head, reason) in XPathIRCoverage.deferred {
            XCTAssertFalse(reason.isEmpty, "\(head) is deferred with no reason")
        }
    }

    func testImplementedHeadsCoverTheEvaluatorsOwnSurface() {
        // Spot-check that the table is not merely internally
        // consistent but agrees with what the evaluator actually does.
        for head in ["+", "if", "for", "let", "some", "every", "to", "eq", "="] {
            XCTAssertEqual(XPathIRCoverage.table[head], .implemented, head)
        }
        for head in ["path", "child", "union", "is", "inline-fn"] {
            XCTAssertEqual(XPathIRCoverage.table[head], .implemented, head)
        }
        // The rows plan-0014 R8 found stale, refreshed in plan-0019 S5:
        // each evaluates, and the QT3 universe proves it.
        for head in ["cast", "castable", "treat", "instance-of", "named-fn-ref",
                     "map-ctor", "square-array", "curly-array", "namespace"] {
            XCTAssertEqual(XPathIRCoverage.table[head], .implemented, head)
        }
        for head in ["in-scope-namespaces", "xpath-1.0-compat", "pipeline"] {
            guard case .deferred = XPathIRCoverage.table[head] else {
                return XCTFail("\(head) should be deferred")
            }
        }
    }

    func testCoverageRatioIsReported() {
        // Not an assertion about the number — an assertion that the
        // number is derivable, so "how far behind is Swift?" has an
        // answer instead of an impression.
        let total = XPathIRVocabulary.all.count
        let done = XPathIRCoverage.implemented.count
        XCTAssertGreaterThan(total, 0)
        XCTAssertGreaterThan(done, 0)
        print("IR coverage: \(done)/\(total) heads implemented, "
              + "\(XPathIRCoverage.deferred.count) deferred")
    }
}
