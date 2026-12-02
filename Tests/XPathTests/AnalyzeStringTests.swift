import XCTest
import XDM
@testable import XPath
import XSLT

/// plan-0019 S3: fn:analyze-string (F&O 3.1 §5.6.6), declared and not
/// implemented until then (35 QT3 cases).
final class AnalyzeStringTests: XCTestCase {

    private func xml(_ source: String) throws -> String {
        var env = XPathEnvironment()
        env.serializer = Serializer.xpathSerializer
        return try XPathEvaluator.eval(try XPathParser.parse("serialize(\(source))"), env)
            .map(\.stringValue).joined()
    }

    func testMatchesAndGapsWithNestedGroups() throws {
        let ns = "xmlns:fn=\"http://www.w3.org/2005/xpath-functions\""
        XCTAssertEqual(try xml("analyze-string('a1b22', '([a-z])((\\d)\\d?)')"),
                       "<fn:analyze-string-result \(ns)><fn:match><fn:group nr=\"1\">a</fn:group>"
                       + "<fn:group nr=\"2\"><fn:group nr=\"3\">1</fn:group></fn:group></fn:match>"
                       + "<fn:match><fn:group nr=\"1\">b</fn:group><fn:group nr=\"2\"><fn:group nr=\"3\">2</fn:group>2</fn:group></fn:match>"
                       + "</fn:analyze-string-result>")
        XCTAssertEqual(try xml("analyze-string('xay', 'a')"),
                       "<fn:analyze-string-result \(ns)><fn:non-match>x</fn:non-match><fn:match>a</fn:match>"
                       + "<fn:non-match>y</fn:non-match></fn:analyze-string-result>")
    }

    func testTheGroupStructureIsThePatterns() {
        XCTAssertEqual(AnalyzeString.groupParents("(a)(?:(b)(c))[(]\\((d(e))", literal: false, extended: false),
                       [0, 0, 0, 0, 0, 4])
        XCTAssertEqual(AnalyzeString.groupParents("(a)", literal: true, extended: false), [0])
    }

    func testAnEmptyMatchingPatternIsFORX0003() {
        XCTAssertThrowsError(try xml("analyze-string('abc', 'x*')")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORX0003)
        }
    }
}
