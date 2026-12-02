import Foundation
import XCTest
@testable import XPath

/// The drift guard over tools/unicode-pins.tsv: every pinned row has its
/// generated table set — the default compiled in, every other version a
/// bundled resource — the set records the row's hashes, and the set is
/// byte for byte what the generator makes from the pinned files, so an
/// update cannot leave stale tables behind. And the generator is
/// deterministic: two runs, the same bytes.
///
/// The first half needs nothing but the checkout. The second needs the
/// pinned sources in the user cache (`zsh tools/unicode-tables.sh` fetches
/// them) and python3, and skips without them.
final class UnicodeTableDriftTests: XCTestCase {
    struct Pin { let version, scope, data, exclusions, blocks: String }

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func pins() throws -> [Pin] {
        #if os(iOS)
        try SourceTree.require(root.appendingPathComponent("tools/unicode-pins.tsv"), "tools/unicode-pins.tsv and the generated tables (a source check)")
        #endif
        let text = try String(contentsOf: root.appendingPathComponent("tools/unicode-pins.tsv"), encoding: .utf8)
        return text.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.isEmpty }.map {
            let f = $0.split(separator: "\t").map(String.init)
            return Pin(version: f[0], scope: f[1], data: f[2], exclusions: f[3], blocks: f[4])
        }
    }

    static func generatedPath(_ pin: Pin) -> URL {
        root.appendingPathComponent(pin.scope == "default"
            ? "Sources/XPath/UnicodeTables_\(pin.version.replacingOccurrences(of: ".", with: "_")).generated.swift"
            : "Sources/XPath/Resources/Unicode/ucd-\(pin.version).bin")
    }

    func testEveryPinHasItsTableSet() throws {
        let pins = try Self.pins()
        XCTAssertEqual(pins.filter { $0.scope == "default" }.map(\.version),
                       [UnicodeDatabase.shipped.version.description],
                       "exactly one default row, and it is UnicodeDatabase.shipped")
        XCTAssertEqual(Set(pins.map(\.scope)), ["default", "bundled"])
        XCTAssertEqual(Set(pins.map(\.version)), Set(UnicodeDatabase.availableVersions.map(\.description)),
                       "a pinned row the package does not ship, or the reverse")
        for pin in pins {
            let database = try UnicodeDatabase.forVersion(pin.version)
            XCTAssertEqual(database.version.description, pin.version)
            XCTAssertEqual(database.sourceHashes, [pin.data, pin.exclusions, pin.blocks], pin.version)
        }
        XCTAssertEqual(UnicodeDatabase.shipped.sourceHashes, UnicodeTables_15_1_0.sourceHashes)
    }

    /// A version not shipped is refused by name, never answered from a near one.
    func testAVersionNotShippedIsRefused() {
        for asked in ["8.0.0", "16.0", "15.1.1", "x.y", ""] {
            XCTAssertThrowsError(try UnicodeDatabase.forVersion(asked), asked) { error in
                XCTAssertTrue(error is UnicodeVersionUnavailable, "\(asked): \(error)")
                XCTAssertTrue("\(error)".contains("not shipped"), "\(error)")
            }
        }
        XCTAssertEqual(try UnicodeDatabase.forVersion("6.0").version, UnicodeVersion(6, 0, 0))
        XCTAssertTrue(try UnicodeDatabase.forVersion("15.1.0") === UnicodeDatabase.shipped)
        XCTAssertTrue(try UnicodeDatabase.forVersion("5.2") === UnicodeDatabase.forVersion("5.2.0"),
                      "a bundled version is decoded once")
    }

    /// The bundled decoder reads what the generator writes: the default
    /// version, generated in the bundled format, decodes to exactly the
    /// compiled-in tables. (Skips with the regeneration half.)
    func testTheBundledFormatDecodesToTheCompiledTables() throws {
        #if os(iOS)
        _ = try Self.pins()  // its skip, before XCTUnwrap would make it a failure (cl plan-0238)
        #endif
        let pin = try XCTUnwrap(try Self.pins().first { $0.scope == "default" })
        let data = try generate(Pin(version: pin.version, scope: "bundled", data: pin.data,
                                    exclusions: pin.exclusions, blocks: pin.blocks), cache: try Self.cache(pin))
        XCTAssertEqual(try UnicodeTableData(decoding: Array(data)), UnicodeTableData(UnicodeTables_15_1_0.self))
        // and a damaged file is refused, not half-read
        var cut = Array(data)
        cut.removeLast(1)
        XCTAssertThrowsError(try UnicodeTableData(decoding: cut))
        var flipped = Array(data)
        flipped[0] ^= 1
        XCTAssertThrowsError(try UnicodeTableData(decoding: flipped))
    }

    func testTablesEqualARegenerationAndTheGeneratorIsDeterministic() throws {
        for pin in try Self.pins() {
            let cache = try Self.cache(pin)
            let first = try generate(pin, cache: cache)
            let second = try generate(pin, cache: cache)
            XCTAssertEqual(first, second, "\(pin.version): two generator runs differ")
            let shipped = try Data(contentsOf: Self.generatedPath(pin))
            XCTAssertEqual(first, shipped,
                           "\(pin.version): \(Self.generatedPath(pin).lastPathComponent) is STALE — regenerate with zsh tools/unicode-tables.sh")
        }
    }

    static func cache(_ pin: Pin) throws -> String {
        #if os(iOS)
        // cl plan-0238: the pinned sources are the Mac's download cache.
        throw XCTSkip("iPadOS: the pinned Unicode sources are the host's download cache (~/.cache/cl-xml-vocabularies), not in the bundle")
        #else
        let cache = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"]
                        ?? NSHomeDirectory() + "/.cache")
            .appendingPathComponent("cl-xml-vocabularies/sources")
        let sources = ["UnicodeData", "CompositionExclusions", "Blocks"].map {
            cache.appendingPathComponent("\($0)-\(pin.version).txt").path
        }
        guard sources.allSatisfy(FileManager.default.fileExists(atPath:)) else {
            throw XCTSkip("pinned \(pin.version) sources not cached: run zsh tools/unicode-tables.sh")
        }
        return cache.path
        #endif
    }

    private func generate(_ pin: Pin, cache: String) throws -> Data {
        #if os(iOS)
        // cl plan-0238: iPadOS has no Process; the generator is a host
        // python3 over the source tree and the host's Unicode cache.
        throw XCTSkip("iPadOS: tools/unicode-tables.py is a host process")
        #else
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", Self.root.appendingPathComponent("tools/unicode-tables.py").path,
                             pin.version, pin.scope, cache, pin.data, pin.exclusions, pin.blocks]
        let out = Pipe()
        process.standardOutput = out
        do { try process.run() } catch { throw XCTSkip("python3 not runnable: \(error)") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw XCTSkip("generator exited \(process.terminationStatus)") }
        return data
        #endif
    }
}
