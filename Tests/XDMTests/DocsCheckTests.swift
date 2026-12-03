import Foundation
import XCTest

/// tools/docs-check.py on every test run where there is a python3 (cl
/// plan-0716): the README's sections, every link and index of docs/, and every
/// file, identifier and citation docs/techniques/ names. The script's own
/// `selftest' plants a fault for each of its judges, so one that has quietly
/// stopped finding anything cannot pass the first test.
final class DocsCheckTests: XCTestCase {
    private func check(_ arguments: [String]) throws -> (status: Int32, output: String) {
        #if os(iOS)
        throw XCTSkip("iPadOS: tools/docs-check.py is a host process over the source tree")
        #else
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", root.appendingPathComponent("tools/docs-check.py").path] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // env's answer for a program that is not there
        if process.terminationStatus == 127 { throw XCTSkip("no python3 on PATH: tools/docs-check.py not run") }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        #endif
    }

    func testTheDocumentsHoldTogether() throws {
        let (status, output) = try check([])
        XCTAssertEqual(status, 0, output)
        XCTAssertTrue(output.contains("clean"), output)
    }

    func testEachJudgeFindsItsPlantedFault() throws {
        let (status, output) = try check(["selftest"])
        XCTAssertEqual(status, 0, output)
    }
}
