// LAW-STATUS: live
import XCTest

/// The catalogue of laws, and three checks ON the suite itself.
///
/// A suite that is mostly skipped is a suite that can rot silently: a
/// law can be deleted, or quietly stop skipping, or drift out of the
/// spec's API table, and nothing goes red because nothing ran. These
/// three tests are the part that always runs.
///
/// The law numbering is the spec's own (`docs/function-space-spec.md`
/// §7), which restates brief §6.1. Where this suite adds a law the
/// spec does not list, its id carries a `+` and the finding that
/// motivated it.
enum Laws {
    struct Law {
        let id: String
        let title: String
        /// The section of the spec the law reads from.
        let spec: String
        let file: String
        let status: Status
        enum Status { case pending, live }
    }

    static let all: [Law] = [
        .init(id: "L1", title: "equivalence — values and codes survive, phases may only move eval→parse",
              spec: "§7.1", file: "Equivalence.swift", status: .live),
        .init(id: "L2", title: "static errors — code AND span for every row of §6.6",
              spec: "§6.6", file: "StaticErrors.swift", status: .pending),
        .init(id: "L3", title: "nothing at eval — no evaluated IR raises XPST0017",
              spec: "§6.6", file: "NothingAtEval.swift", status: .pending),
        .init(id: "L4", title: "resolution — forward refs, later includes, import precedence, reserved names",
              spec: "§6.4", file: "Resolution.swift", status: .pending),
        .init(id: "L5", title: "host functions — register, signature coercion, collisions",
              spec: "§6.5", file: "HostFunctions.swift", status: .pending),
        .init(id: "L6", title: "dynamic — function-lookup, function-available, the xsl:evaluate mechanism",
              spec: "§6.7", file: "DynamicPaths.swift", status: .pending),
        .init(id: "L7", title: "property-list discipline — sparse columns, conventions default, start-up guard",
              spec: "§3.2, §5.2", file: "PropertyList.swift", status: .pending),
        .init(id: "L8", title: "identity — is/deep-equal, function-name, typed function tests by id",
              spec: "§4.6, §6.7", file: "Identity.swift", status: .pending),
        .init(id: "L9", title: "space invariants — prefix, extends, tier ranges, resolve≡lookup",
              spec: "§3.2–3.4", file: "SpaceInvariants.swift", status: .pending),
        .init(id: "L10", title: "tier-0 table — sorted rows, every FunctionEntry joins, declared-not-implemented",
              spec: "§5", file: "TierZeroTable.swift", status: .pending),
        .init(id: "L11", title: "function body focus — `.` is XPDY0002; per-module base URI",
              spec: "§6.8", file: "BodyFocus.swift", status: .pending),
        .init(id: "L12", title: "benchmark protocol — MODE=functions, eight workloads, median and spread",
              spec: "§6.10", file: "BenchmarkProtocol.swift", status: .live),
    ]

    static var directory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    }

    static func text(of file: String) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
    }

    /// Source files that are law files (everything but the support).
    static let support: Set<String> = ["Pending.swift", "Manifest.swift", "Corpus.swift"]
}

final class ManifestTests: XCTestCase {

    /// Every law in the catalogue has a file, and that file names the
    /// law. Deleting a law now fails here rather than passing silently
    /// because nothing was left to run.
    func testEveryLawHasAFileThatNamesIt() throws {
        #if os(iOS)
        try SourceTree.require(Laws.directory, "the law files' own source text (a source check)")
        #endif
        for law in Laws.all {
            let path = Laws.directory.appendingPathComponent(law.file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path.path),
                          "\(law.id) (\(law.title)) has no file \(law.file)")
            guard let text = try? Laws.text(of: law.file) else { continue }
            XCTAssertTrue(text.contains("LAW \(law.id)"),
                          "\(law.file) does not carry the marker `LAW \(law.id)` — "
                          + "the law and its file have drifted apart")
        }
    }

    /// The gate posture, enforced rather than promised (brief §6.2).
    ///
    /// A file declaring `// LAW-STATUS: pending` must skip in EVERY
    /// test it declares; a `live` file must skip in none. That is what
    /// keeps "red-for-now" out of a green suite in one direction, and
    /// keeps D from "finishing" a law by leaving the skip in place in
    /// the other — when D deletes a `pendingUntilD()` call, this test
    /// demands the file's status line change with it.
    func testPendingFilesSkipAndLiveFilesDoNot() throws {
        #if os(iOS)
        try SourceTree.require(Laws.directory, "the law files' own source text (a source check)")
        #endif
        let files = try FileManager.default
            .contentsOfDirectory(atPath: Laws.directory.path)
            .filter { $0.hasSuffix(".swift") && !Laws.support.contains($0) }
            .sorted()
        XCTAssertFalse(files.isEmpty, "no law files found in \(Laws.directory.path)")

        for file in files {
            let text = try Laws.text(of: file)
            guard let status = text.split(separator: "\n").first(where: {
                $0.hasPrefix("// LAW-STATUS:")
            })?.replacingOccurrences(of: "// LAW-STATUS:", with: "")
                .trimmingCharacters(in: .whitespaces) else {
                return XCTFail("\(file) has no `// LAW-STATUS: pending|live` line")
            }
            for body in testFunctionBodies(in: text) {
                let skips = body.text.contains("pendingUntilD()")
                switch status {
                case "pending":
                    XCTAssertTrue(skips, "\(file): \(body.name) does not skip, but the file "
                                  + "is LAW-STATUS: pending — a red test in a green suite")
                case "live":
                    XCTAssertFalse(skips, "\(file): \(body.name) skips, but the file is "
                                   + "LAW-STATUS: live")
                default:
                    XCTFail("\(file): unknown LAW-STATUS `\(status)`")
                }
            }
        }
    }

    /// The laws that cannot compile yet (behind `#if FUNCTION_SPACE`)
    /// still have to be ABOUT the spec's API. Every type and member
    /// they name is checked against the §9 table of
    /// `docs/function-space-spec.md`, so a suite written against an API
    /// the spec does not offer is caught by reading, not by building.
    ///
    /// Skipped rather than failed when the spec is not in the tree: a
    /// consumer who vendors the package has the tests and not the docs.
    func testGuardedLawsNameOnlyAPITheSpecDeclares() throws {
        let spec = Laws.directory
            .deletingLastPathComponent()      // Tests/
            .deletingLastPathComponent()      // repo root
            .appendingPathComponent("docs/function-space-spec.md")
        guard let specText = try? String(contentsOf: spec, encoding: .utf8) else {
            throw XCTSkip("docs/function-space-spec.md is not in this checkout")
        }
        // The API surface this suite depends on, spelled as the spec
        // spells it. Kept as an explicit list rather than scraped from
        // the test sources: the point is that a HUMAN wrote down what
        // the suite assumes, and the machine checks the spec still says
        // it.
        let assumed = [
            "FunctionID", "FunctionSpace", "FunctionSpace.Builder", "FunctionSpaceError",
            "ArgumentPolicy", "FunctionTable", "FunctionImplementation",
            "Stylesheet.functionSpace", "XPathEnvironment.functions",
            "XPathEnvironment.stylesheetFunctions", "XDMFunction.id",
            "SequenceType.matches(_:in:)", "XPathParser.parseSequenceType",
        ]
        for name in assumed {
            XCTAssertTrue(specText.contains("`\(name)`"),
                          "the suite assumes `\(name)`, which the spec's §9 table does not name")
        }
    }

    // MARK: -

    private func testFunctionBodies(in text: String) -> [(name: String, text: String)] {
        var result: [(String, String)] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var current: (name: String, lines: [String])?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("func test") {
                if let open = current { result.append((open.name, open.lines.joined(separator: "\n"))) }
                let name = trimmed.dropFirst("func ".count).prefix { $0 != "(" }
                current = (String(name), [])
            } else if trimmed.hasPrefix("func ") || trimmed.hasPrefix("private func ") {
                if let open = current { result.append((open.name, open.lines.joined(separator: "\n"))) }
                current = nil
            } else {
                current?.lines.append(String(line))
            }
        }
        if let open = current { result.append((open.name, open.lines.joined(separator: "\n"))) }
        return result
    }
}

#if os(iOS)
/// cl plan-0238: a test that reads the package's source tree by #filePath
/// runs on iPadOS only where the tree is reachable — an iPad SIMULATOR,
/// whose test process reads the Mac's disk — and skips, with what it reads
/// and why, on a device, which cannot. `ios/test-on-ipad.sh model` is the
/// simulator run with the tree moved away, so the skips are seen there.
/// Here, in a support file, rather than in a file of its own: every other
/// .swift file in this target is a law file (`testPendingFilesSkipAndLiveFilesDoNot`).
enum SourceTree {
    static func require(_ url: URL, _ what: String) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("iPadOS: \(what) — read from the package's source tree, which a device cannot reach")
        }
    }
}
#endif
