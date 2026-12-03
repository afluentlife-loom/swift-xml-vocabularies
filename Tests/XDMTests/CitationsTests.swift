import Foundation
import XCTest

/// tools/citations.sh when CL_XML_VOCABULARIES names a checkout of the engine
/// (cl plan-0716, decision 1226): every section of a specification the sources
/// cite is there, by the engine's own judge at the commit tools/citations.tsv
/// pins, and docs/citations.tsv is what they cite. Development time only: with
/// no checkout named it is skipped, and nothing here needs Lisp.
final class CitationsTests: XCTestCase {
    func testEveryCitationResolves() throws {
        #if os(iOS)
        throw XCTSkip("iPadOS: tools/citations.sh is a host process over the source tree")
        #else
        guard let engine = ProcessInfo.processInfo.environment["CL_XML_VOCABULARIES"], !engine.isEmpty else {
            throw XCTSkip("CL_XML_VOCABULARIES names no engine checkout: tools/citations.sh not run")
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [root.appendingPathComponent("tools/citations.sh").path, "check", engine]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
        #endif
    }
}
