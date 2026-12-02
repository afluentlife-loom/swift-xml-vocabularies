import Foundation
import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// TIER 2, OCCASIONAL (see `UnicodeTier2Tests`): every W3C case whose
/// catalogue declares a Unicode version, run at that version through the
/// runner's own selection (`UnicodeDependencies`). Never part of the
/// default `swift test`:
///
///     UNICODE_TIER2=1 swift test --filter UnicodeTier2
///
/// The QT3/QT4 cases are read from their catalogues in the corpus cache.
/// The XSLT 3.0 cases come from the survey's export (`XSLT30_CORPUS`, or
/// the default path), run as the survey runs them. unicode90-C-001..014 read a
/// 53 MB source each and run only with UNICODE_TIER2_HEAVY=1.
final class UnicodeTier2SurveyTests: XCTestCase {
    static let corpora = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"]
                             ?? NSHomeDirectory() + "/.cache").appendingPathComponent("cl-xml-vocabularies/corpora")

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["UNICODE_TIER2"] != nil else {
            throw XCTSkip("tier 2 (occasional): set UNICODE_TIER2=1 — docs/UNICODE.md")
        }
    }

    static func suiteRoot(_ suite: String) throws -> URL {
        guard let name = (try? FileManager.default.contentsOfDirectory(atPath: corpora.path))?
            .first(where: { $0.hasPrefix(suite + "-") }) else { throw XCTSkip("no \(suite) corpus cached") }
        return corpora.appendingPathComponent(name)
    }

    /// Booked, by suite and case: answers at the declared version that the
    /// catalogue does not accept, each for a measured reason.
    static let booked: [String: String] = [
        // QT3's expectation is the pre-7.0 mapping: UnicodeData-7.0.0.txt gives
        // U+03F3 the uppercase U+037F, which QT4's copy of the case expects.
        "qt3tests fn-upper-case-19": "QT3 expects U+03F3 unmapped; 7.0.0 maps it to U+037F (QT4 agrees)",
        "qt3tests fn-lower-case-19": "QT3 expects U+037F unmapped; 7.0.0 maps it to U+03F3 (QT4 agrees)",
        // the suite's 6.0 references leave the 66 noncharacters (gc=Cn) out of C and Cn
        "xslt30-test regex-classes-001": "the 6.0 reference leaves the noncharacters out of C",
        "xslt30-test regex-classes-004": "the 6.0 reference leaves the noncharacters out of Cn",
        "xslt30-test regex-classes-024": "the 6.0 reference leaves the noncharacters out of C",
    ].merging((1...8).map { ("xslt30-test unicode90-00\($0)",
                             "the catalogue counts the BMP window, the stylesheet counts all planes (swift-l10)") },
              uniquingKeysWith: { a, _ in a })

    /// fn-normalize-unicode-11 at 5.2, -11-6-0 at 6.0, -11-6-2 at 6.2: the
    /// code points unassigned at that version are left alone by NFC and NFD.
    /// The query's own predicate, over its own ranges, in XPath at the
    /// declared version; and the same ranges at the default, where the
    /// characters assigned since with a canonical decomposition do move.
    func testNormalizeUnicode11AtItsDeclaredVersion() throws {
        for suite in ["qt3tests", "qt4tests"] {
            let root = try Self.suiteRoot(suite)
            for row in UnicodeDependencies.rows where row.suite == suite && row.set == "fn-normalize-unicode" {
                let query = try String(contentsOf: root.appendingPathComponent(
                    "fn/normalize-unicode/\(row.testCase).xq"), encoding: .utf8)
                let ranges = try NSRegularExpression(pattern: #"from="(\d+)" to="(\d+)""#)
                    .matches(in: query, range: NSRange(query.startIndex..., in: query)).map { match in
                        (Int(query[Range(match.range(at: 1), in: query)!])!, Int(query[Range(match.range(at: 2), in: query)!])!)
                    }
                XCTAssertGreaterThan(ranges.count, 400, row.testCase)
                let codes = ranges.map { "\($0.0) to \($0.1)" }.joined(separator: ", ")
                let expression = try XPathParser.parse("""
                    (\(codes))[let $c := codepoints-to-string(.) return
                        not(codepoint-equal(normalize-unicode($c, 'NFC'), $c))
                        or not(codepoint-equal(normalize-unicode($c, 'NFD'), $c))]
                    """)
                var env = XPathEnvironment()
                env.unicode = try UnicodeDependencies.database(for: row)
                let moved = try XPathEvaluator.eval(expression, env)
                XCTAssertEqual(moved.count, 0, "\(suite) \(row.testCase) at \(env.unicode.version): \(moved.prefix(5))")
                let atDefault = ranges.flatMap { $0.0...$0.1 }.filter { code in
                    let c = String(Character(Unicode.Scalar(UInt32(code))!))
                    return [UnicodeNormalizer.Form.nfc, .nfd].contains {
                        Array(UnicodeNormalizer.normalize(c, $0, .shipped).unicodeScalars) != Array(c.unicodeScalars)
                    }
                }
                print("UNICODE-TIER2 \(suite) \(row.testCase): at \(env.unicode.version) \(moved.count) of "
                      + "\(ranges.reduce(0) { $0 + $1.1 - $1.0 + 1 }) move; at \(UnicodeDatabase.shipped.version) \(atDefault.count) do "
                      + "(first U+\(String(atDefault.first ?? 0, radix: 16, uppercase: true)))")
            }
        }
    }

    /// fn-upper-case-19 and fn-lower-case-19 at 7.0. Case mapping is NOT
    /// read from the Unicode seam: fn:upper-case and fn:lower-case are
    /// Swift's own (`String.uppercased()`), at the toolchain's Unicode.
    /// Measured, not claimed: each answer is compared with its catalogue.
    func testCaseMappingCasesAtTheirDeclaredVersion() throws {
        for suite in ["qt3tests", "qt4tests"] {
            let root = try Self.suiteRoot(suite)
            for row in UnicodeDependencies.rows where row.suite == suite && row.testCase.hasSuffix("-case-19") {
                let file = row.set.replacingOccurrences(of: "fn-", with: "")
                let catalogue = try String(contentsOf: root.appendingPathComponent("fn/\(file).xml"), encoding: .utf8)
                let block = try XCTUnwrap(catalogue.components(separatedBy: "<test-case name=\"\(row.testCase)\"").dropFirst().first?
                    .components(separatedBy: "</test-case>").first)
                func between(_ open: String, _ close: String) -> String? {
                    block.components(separatedBy: open).dropFirst().first?.components(separatedBy: close).first
                }
                let test = try XCTUnwrap(between("<test>", "</test>"))
                let expected = try XCTUnwrap(between("<assert-deep-eq>", "</assert-deep-eq>"))
                    .split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { Int($0)! }
                var env = XPathEnvironment()
                env.unicode = try UnicodeDependencies.database(for: row)
                let got = try XPathEvaluator.eval(try XPathParser.parse(test), env).map { Int($0.stringValue)! }
                let key = "\(suite) \(row.testCase)"
                // by position in the result: U+0390 and U+03B0 upper-case to three
                // code points each, so a position is not an input code point
                let differ = zip(got, expected).enumerated().filter { $0.element.0 != $0.element.1 }
                    .map { "result[\($0.offset)]: \($0.element.0) not \($0.element.1)" }
                print("UNICODE-TIER2 \(key) at \(env.unicode.version): \(got == expected ? "holds" : "differs \(differ)")"
                      + (Self.booked[key].map { " — booked: \($0)" } ?? ""))
                XCTAssertEqual(got == expected, Self.booked[key] == nil, "\(key): \(differ)")
            }
        }
    }

    /// The XSLT 3.0 cases of the export whose test-set declares a version,
    /// each at that version, as the survey runs it.
    func testXSLTCasesAtTheirDeclaredVersion() throws {
        guard let corpus = try W3CSuiteTests.loadCorpus() else {
            throw XCTSkip("no export: set XSLT30_CORPUS")
        }
        let heavy = ProcessInfo.processInfo.environment["UNICODE_TIER2_HEAVY"] != nil
        var holding: [String] = [], notHolding: [String] = [], skipped = 0
        for testCase in corpus.cases {
            guard UnicodeDependencies.row(suite: "xslt30-test", set: testCase.set, testCase: testCase.name) != nil
            else { continue }
            if testCase.name.hasPrefix("unicode90-C-"), !heavy { skipped += 1; continue }
            guard let stylesheet = corpus.stylesheets[testCase.stylesheet] else { continue }
            let label = "xslt30-test \(testCase.name)"
            let holds: Bool
            if let arbitration = W3CSuiteTests.arbitrated["\(testCase.set)/\(testCase.name)"] {
                holds = W3CSuiteTests.satisfies(arbitration.verdict, testCase, stylesheet: stylesheet, in: corpus)
            } else if let expected = testCase.expected,
                      let actual = try? W3CSuiteTests.run(testCase, stylesheet: stylesheet, in: corpus) {
                holds = actual == expected || XSLTCorpusTests.sameTree(actual, expected)
            } else {
                holds = false
            }
            if holds { holding.append(label) } else { notHolding.append(label) }
        }
        print("UNICODE-TIER2 xslt30-test at declared versions: \(holding.count) hold, "
              + "\(notHolding.count) do not (\(notHolding.joined(separator: ", "))), \(skipped) heavy skipped")
        XCTAssertGreaterThan(holding.count + notHolding.count, 0)
        XCTAssertEqual(Set(notHolding).subtracting(Self.booked.keys), [], "not holding and not booked")
        XCTAssertEqual(Set(Self.booked.keys.filter { $0.hasPrefix("xslt30-test") }).intersection(holding), [],
                       "booked but holding: unbook")
    }
}
