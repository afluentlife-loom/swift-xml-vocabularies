import Foundation
import XCTest
@testable import XPath

/// TIER 2, OCCASIONAL (David, 2026-10-22: "If testing were expensive for
/// full support I'd only want to run it occasionally"): never part of the
/// default `swift test`. Run it with
///
///     UNICODE_TIER2=1 swift test --filter UnicodeTier2
///
/// after `zsh tools/unicode-tables.sh` and `zsh tools/unicode-tier2-fetch.sh`
/// have filled the cache. For every shipped version: every code point
/// against the files it was generated from, read here by a parser of this
/// test's own (not the generator), and the version's own
/// NormalizationTest.txt at that version. Also the W3C suite's
/// NormalizationTest (4.1.0's) at 4.1.0. The W3C cases at their declared
/// versions are `UnicodeTier2SurveyTests` (XSLTTests).
final class UnicodeTier2Tests: XCTestCase {
    static let cache = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"]
                           ?? NSHomeDirectory() + "/.cache").appendingPathComponent("cl-xml-vocabularies")

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["UNICODE_TIER2"] != nil else {
            throw XCTSkip("tier 2 (occasional): set UNICODE_TIER2=1 — docs/UNICODE.md")
        }
    }

    static func source(_ name: String, _ version: String) throws -> String {
        #if os(iOS)
        // cl plan-0238: the Unicode data files are the Mac's download cache.
        throw XCTSkip("iPadOS: \(name)-\(version).txt is the host's download cache (~/.cache/cl-xml-vocabularies), not in the bundle")
        #else
        let url = cache.appendingPathComponent("sources/\(name)-\(version).txt")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("\(url.lastPathComponent) not cached: zsh tools/unicode-tables.sh / unicode-tier2-fetch.sh")
        }
        return try String(contentsOf: url, encoding: .utf8)
        #endif
    }

    static var versions: [String] { UnicodeDatabase.availableVersions.map(\.description) }

    /// Every code point's general category, combining class, decomposition
    /// and block, at every version, against that version's UnicodeData.txt
    /// and Blocks.txt.
    func testEveryCodePointAgainstItsFiles() throws {
        for version in Self.versions {
            let wrong = try Self.codePointsDiffering(version)
            XCTAssertEqual(wrong.count, 0, "\(version): \(wrong.prefix(10))")
            print("UNICODE-TIER2 \(version): 1114112 code points against UnicodeData and Blocks, \(wrong.count) differ")
        }
    }

    /// The code points whose category, combining class, decomposition or
    /// block at VERSION is not what its UnicodeData.txt and Blocks.txt say,
    /// read by this parser (not the generator's).
    static func codePointsDiffering(_ version: String) throws -> [String] {
        let unicode = try UnicodeDatabase.forVersion(version)
        var category = [String](repeating: "Cn", count: 0x110000)
        var ccc = [UInt8](repeating: 0, count: 0x110000)
        var decomposition: [UInt32: (Bool, [UInt32])] = [:]
        var first: Int?
        for line in try source("UnicodeData", version).split(separator: "\n") {
            let f = line.split(separator: ";", omittingEmptySubsequences: false)
            let code = Int(f[0], radix: 16)!
            if f[1].hasSuffix(", First>") { first = code; continue }
            if f[1].hasSuffix(", Last>") {
                for c in first!...code { category[c] = String(f[2]) }
                continue
            }
            category[code] = String(f[2])
            ccc[code] = UInt8(f[3])!
            if !f[5].isEmpty {
                var parts = f[5].split(separator: " ")
                let compat = parts[0].hasPrefix("<")
                if compat { parts.removeFirst() }
                decomposition[UInt32(code)] = (compat, parts.map { UInt32($0, radix: 16)! })
            }
        }
        var block = [String?](repeating: nil, count: 0x110000)
        for line in try source("Blocks", version).split(separator: "\n") {
            let body = line.split(separator: "#", omittingEmptySubsequences: false)[0]
                .trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            let parts = body.split(separator: ";")
            let span = parts[0].components(separatedBy: "..")
            for c in Int(span[0], radix: 16)!...Int(span[1], radix: 16)! {
                block[c] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        var wrong: [String] = []
        for c in 0..<0x110000 {
            let code = UInt32(c)
            if unicode.generalCategory(code) != category[c] { wrong.append("gc U+\(String(c, radix: 16))") }
            if unicode.combiningClass(code) != ccc[c] { wrong.append("ccc U+\(String(c, radix: 16))") }
            let got = unicode.decomposition(code).map { ($0.compatibility, Array($0.scalars)) }
            if got?.0 != decomposition[code]?.0 || got?.1 != decomposition[code]?.1 {
                wrong.append("dm U+\(String(c, radix: 16))")
            }
            if unicode.block(containing: code) != block[c] { wrong.append("blk U+\(String(c, radix: 16))") }
        }
        return wrong
    }

    /// Lines of a version's own NormalizationTest.txt that are wrong IN THE
    /// FILE, by their source column. NormalizationTest-3.1.0.txt's NFC and
    /// NFKC columns for these nine repeat the supplementary mark where
    /// U+0315 belongs (`00E0 05AE 1D185 1D185 0062`), which no normalization
    /// can give, since none adds a character; NormalizationTest-4.1.0.txt
    /// has the same nine lines with U+0315 in place. Every form fails on
    /// them, because the check normalizes every column.
    static let wrongInTheFile: [String: Set<String>] = [
        "3.1.0": Set(["1D185", "1D186", "1D187", "1D188", "1D189", "1D1AA", "1D1AB", "1D1AC", "1D1AD"]
            .map { "0061 0315 0300 05AE \($0) 0062" }),
    ]

    /// Each version's own NormalizationTest.txt at that version.
    func testEachVersionsOwnNormalizationTest() throws {
        for version in Self.versions {
            let run = UnicodeNormalizationTests.normalizationTest(try Self.source("NormalizationTest", version),
                                                                  try UnicodeDatabase.forVersion(version))
            report("NormalizationTest-\(version) at \(version)", run)
            XCTAssertGreaterThan(run.lines, 15000, version)
            let failing = Set(run.failures.values.joined().map { String($0.prefix { $0 != ";" }) })
            XCTAssertEqual(failing, Self.wrongInTheFile[version] ?? [], version)
        }
    }

    /// The W3C suite's copy (fn/normalize-unicode/NormalizationTest.txt,
    /// Unicode 4.1.0, its non-XML lines commented out) at 4.1.0.
    func testTheSuitesNormalizationTestAtItsVersion() throws {
        let corpora = Self.cache.appendingPathComponent("corpora")
        guard let suite = (try? FileManager.default.contentsOfDirectory(atPath: corpora.path))?
            .first(where: { $0.hasPrefix("xslt30-test-") }) else { throw XCTSkip("no xslt30-test corpus cached") }
        let text = try String(contentsOf: corpora.appendingPathComponent(
            "\(suite)/tests/fn/normalize-unicode/NormalizationTest.txt"), encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# NormalizationTest-4.1.0.txt"))
        // The copy comments out two lines as `#NON-XML` (U+1D5B5, U+1D6CB).
        // Restored, so Part 1's rule (an unlisted code point is invariant)
        // still holds for the file, and the copy is all of 4.1.0's lines.
        let restored = text.replacingOccurrences(of: "\n#NON-XML ", with: "\n")
        XCTAssertEqual(restored.components(separatedBy: "\n").count, text.components(separatedBy: "\n").count)
        let run = UnicodeNormalizationTests.normalizationTest(restored, try UnicodeDatabase.forVersion("4.1.0"))
        report("the suite's NormalizationTest at 4.1.0", run)
        XCTAssertEqual(run.lines, 17507)
        XCTAssertEqual(run.failures.values.map(\.count).reduce(0, +), 0, "\(run.failures.mapValues { Array($0.prefix(3)) })")
    }

    func report(_ what: String, _ run: (lines: Int, unlisted: Int, failures: [String: [String]])) {
        print("UNICODE-TIER2 \(what): \(run.lines) lines, \(run.unlisted) unlisted code points, "
              + "\(run.failures.values.map(\.count).reduce(0, +)) differ")
        for (form, lines) in run.failures.sorted(by: { $0.key < $1.key }) {
            print("UNICODE-TIER2   \(form): \(lines.count): \(lines.prefix(5))")
        }
    }
}

/// TIER 1's share of the full checks: the DEFAULT version, every run. Every
/// code point against 15.1.0's files (under a second), and every line of
/// NormalizationTest-15.1.0.txt; the sweep of the code points that file
/// does not list is tier 2's. Skips when the cache lacks the files.
final class UnicodeDefaultVersionTests: XCTestCase {
    func testEveryCodePointOfTheDefault() throws {
        let wrong = try UnicodeTier2Tests.codePointsDiffering(UnicodeDatabase.shipped.version.description)
        XCTAssertEqual(wrong.count, 0, "\(wrong.prefix(10))")
    }

    func testTheDefaultsNormalizationTestLines() throws {
        let version = UnicodeDatabase.shipped.version.description
        let run = UnicodeNormalizationTests.normalizationTest(
            try UnicodeTier2Tests.source("NormalizationTest", version), .shipped, sweep: false)
        XCTAssertGreaterThan(run.lines, 19000)
        XCTAssertEqual(run.failures.values.map(\.count).reduce(0, +), 0, "\(run.failures.mapValues { Array($0.prefix(3)) })")
    }
}
