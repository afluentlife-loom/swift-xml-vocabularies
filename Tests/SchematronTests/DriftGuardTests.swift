import XCTest
@testable import Schematron

/// The package's stylesheets ARE the CL engine's: byte for byte, whenever
/// an engine checkout can be found — `SCHEMATRON_ENGINE_ROOT`, else the
/// nearest directory above this package holding `src/schematron/` (the
/// package nested in the engine's checkout). With neither, the guard skips:
/// the package must build and test without the engine.
final class DriftGuardTests: XCTestCase {

    static func engineRoot() -> URL? {
        let fm = FileManager.default
        func holds(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent("src/schematron/compile.xsl").path)
        }
        if let root = ProcessInfo.processInfo.environment["SCHEMATRON_ENGINE_ROOT"] {
            let url = URL(fileURLWithPath: root)
            return holds(url) ? url : nil
        }
        // Tests/SchematronTests/ → the package root, then upward
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        while url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
            if holds(url) { return url }
        }
        return nil
    }

    func testTheCarriedStylesheetsAreTheEnginesBytes() throws {
        guard let root = Self.engineRoot() else {
            throw XCTSkip("no CL engine checkout found (set SCHEMATRON_ENGINE_ROOT to check the copies)")
        }
        for stage in SchematronStage.carried {
            let name = try XCTUnwrap(stage.fileName)
            let engine = try Data(contentsOf: root.appendingPathComponent("src/schematron/\(name)"))
            XCTAssertEqual(try SchematronStage.source(of: stage), engine,
                           "\(name) differs from \(root.path)/src/schematron/\(name): copy it again and update PROVENANCE.md")
        }
        let deltas = try XCTUnwrap(SchematronStage.deltasURL)
        XCTAssertEqual(try Data(contentsOf: deltas),
                       try Data(contentsOf: root.appendingPathComponent("src/schematron/deltas.xml")),
                       "deltas.xml differs from the engine's")
    }

    func testEveryCarriedStageHasItsResource() throws {
        for stage in SchematronStage.carried {
            XCTAssertNotNil(SchematronStage.url(of: stage), stage.rawValue)
        }
    }
}
