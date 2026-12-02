import Foundation
@testable import XPath

/// The Unicode version a W3C case runs at, chosen PER CASE from what its
/// catalogue declares — tools/unicode-dependencies.tsv, extracted from the
/// catalogues by tools/unicode-dependencies.py, since the exports carry no
/// dependencies. A case row wins over its test-set's `*` row; a case the
/// table does not name runs at the default.
///
/// THE SEAM for the runner's choice: the survey (`W3CSuiteTests.run`) and
/// the tier-2 runs read the version here and nowhere else, and the engine
/// is handed it through its one setting (`Transformer.unicode`,
/// `XPathEnvironment.unicode`), which refuses a version not shipped.
enum UnicodeDependencies {
    struct Row: Equatable {
        let suite, set, testCase, version: String
        let satisfied: Bool
    }

    struct Unsatisfiable: Error, CustomStringConvertible {
        let row: Row
        var description: String {
            "\(row.suite) \(row.set)/\(row.testCase) runs only WITHOUT Unicode \(row.version) (satisfied=false)"
        }
    }

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    #if os(iOS)
    // cl plan-0238: the survey reads this table on every case, so a device
    // needs it; bundled by a symlink to tools/'s, never a second copy.
    static let path = Bundle.module.url(forResource: "unicode-dependencies", withExtension: "tsv")!
    #else
    static let path = root.appendingPathComponent("tools/unicode-dependencies.tsv")
    #endif

    static let rows: [Row] = {
        // In-tree and checked in: its absence is a broken checkout, not a skip.
        let text = try! String(contentsOf: path, encoding: .utf8)
        return text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map {
            let f = $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return Row(suite: f[0], set: f[1], testCase: f[2], version: f[3], satisfied: f[4] != "false")
        }
    }()

    /// The declared row for a case, if any (its own, else its set's).
    static func row(suite: String, set: String, testCase: String) -> Row? {
        rows.first { $0.suite == suite && $0.set == set && $0.testCase == testCase }
            ?? rows.first { $0.suite == suite && $0.set == set && $0.testCase == "*" }
    }

    /// The database the case runs at.
    static func database(suite: String, set: String, testCase: String) throws -> UnicodeDatabase {
        try database(for: row(suite: suite, set: set, testCase: testCase))
    }

    static func database(for row: Row?) throws -> UnicodeDatabase {
        guard let row else { return .shipped }
        guard row.satisfied else { throw Unsatisfiable(row: row) }
        return try UnicodeDatabase.forVersion(row.version)
    }
}
