import Foundation
import XCTest

/// tools/coupling-check.sh on every test run: no library file imports a
/// framework or uses an API that would tie the package to one OS release
/// (Observation, Synchronization, RegexBuilder, Swift Regex) or to a UI
/// (SwiftUI, AppKit, UIKit, Combine). The compiler cannot see these — an
/// import compiles at any deployment target the framework exists for — so
/// this is the source half of the headroom guard; the compiler half,
/// tools/headroom-build.sh, is a nested build and runs at landing.
///
/// The second test plants each coupling in a scratch tree and watches the
/// check name it by file and line, so a check that has quietly stopped
/// matching cannot pass the first.
final class CouplingCheckTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func check(_ tree: URL) throws -> (status: Int32, output: String) {
        #if os(iOS)
        // cl plan-0238: iPadOS has no Process, and the check is a host
        // shell script over the source tree; a source check, the same on
        // every platform, so macOS's run is the one that counts.
        throw XCTSkip("iPadOS: tools/coupling-check.sh is a host process over the source tree")
        #else
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [Self.root.appendingPathComponent("tools/coupling-check.sh").path, tree.path]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        #endif
    }

    func testLibrarySourcesAreUncoupled() throws {
        let (status, output) = try check(Self.root)
        XCTAssertEqual(status, 0, output)
        XCTAssertTrue(output.contains("clean"), output)
    }

    func testAPlantedCouplingIsNamedByFileAndLine() throws {
        let tree = FileManager.default.temporaryDirectory
            .appendingPathComponent("coupling-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tree) }
        let lib = tree.appendingPathComponent("Sources/Lib")
        let generated = tree.appendingPathComponent("Sources/XDMGenerated")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        try """
            import Foundation
            import Observation
            @preconcurrency import SwiftUI
            // import AppKit — a comment, not a coupling
            let pattern = #/a+/#
            let typed = try Regex("b+")
            @Observable final class Model {}
            let words = "NSRegularExpression is fine; so is HeddleRegex(x)"
            """.write(to: lib.appendingPathComponent("Planted.swift"), atomically: true, encoding: .utf8)
        // Emitter output is excluded, by suffix and by target.
        try "import Combine\n".write(to: lib.appendingPathComponent("Table.generated.swift"),
                                     atomically: true, encoding: .utf8)
        try "import UIKit\n".write(to: generated.appendingPathComponent("Emitted.swift"),
                                   atomically: true, encoding: .utf8)

        let (status, output) = try check(tree)
        XCTAssertEqual(status, 1, output)
        for expected in ["Sources/Lib/Planted.swift:2: import-Observation:",
                         "Sources/Lib/Planted.swift:3: import-SwiftUI:",
                         "Sources/Lib/Planted.swift:5: regex-literal:",
                         "Sources/Lib/Planted.swift:6: regex-type:",
                         "Sources/Lib/Planted.swift:7: observable:"] {
            XCTAssertTrue(output.contains(expected), "missing \(expected) in:\n\(output)")
        }
        for absent in ["Planted.swift:4:", "Planted.swift:8:", "Table.generated.swift", "Emitted.swift"] {
            XCTAssertFalse(output.contains(absent), "\(absent) should not be a hit:\n\(output)")
        }
    }
}
