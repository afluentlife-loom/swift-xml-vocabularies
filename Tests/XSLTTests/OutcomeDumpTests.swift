import XCTest
@testable import XSLT

/// The survey's per-case record (`OutcomeDump`): every line reaches the
/// harness's own file, and a change to the process's stdio is recorded
/// against the case before it.
final class OutcomeDumpTests: XCTestCase {

    private func path() -> String {
        NSTemporaryDirectory() + "outcome-dump-\(UUID().uuidString).txt"
    }

    func testAbsentSettingMeansNoDump() {
        XCTAssertNil(OutcomeDump(nil))
    }

    func testEveryLineReachesTheFile() throws {
        let file = path()
        defer { try? FileManager.default.removeItem(atPath: file) }
        do {
            let dump = try XCTUnwrap(OutcomeDump(file))
            for n in 0..<300 { dump.write("OUTCOME pass set/case-\(n)", after: "set/case-\(n)") }
        }
        let lines = try String(contentsOfFile: file, encoding: .utf8)
            .split(separator: "\n").filter { $0.hasPrefix("OUTCOME") }
        XCTAssertEqual(lines.count, 300)
        XCTAssertEqual(lines.last, "OUTCOME pass set/case-299")
    }

    /// A detail with a newline in it is still one row: cvt-013's CL error
    /// text split its row in two in the 08249c1 survey (plan-0028 S1).
    func testADetailWithANewlineIsOneRow() {
        XCTAssertEqual(OutcomeDump.oneLine("unterminated AVT in \"\n   The \"\tx"),
                       "unterminated AVT in \"    The \" x")
    }

    /// A process that died inside a case left a BEGIN with no OUTCOME; the
    /// resumed run records that case as aborted, knows what is recorded,
    /// and counts a case recorded twice.
    func testResumeRecordsTheCaseAProcessDiedIn() throws {
        let file = path()
        defer { try? FileManager.default.removeItem(atPath: file) }
        try """
            BEGIN s/one
            OUTCOME pass s/one
            BEGIN s/two
            OUTCOME fail s/two | at 3: mine "a" CL "b"
            BEGIN s/three

            """.write(toFile: file, atomically: true, encoding: .utf8)
        let dump = try XCTUnwrap(OutcomeDump(file, resume: true))
        XCTAssertEqual(dump.recorded, ["s/one", "s/two", "s/three"])
        XCTAssertEqual(dump.duplicates, [])
        dump.write("OUTCOME pass s/two", after: "s/two")
        XCTAssertEqual(dump.duplicates, ["s/two"])
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains("OUTCOME aborted s/three | the process ended inside this case"), text)
    }

    /// Without `resume` an existing file's rows are not read: the survey
    /// would otherwise skip every case a stale file names.
    func testWithoutResumeNothingIsRecorded() throws {
        let file = path()
        defer { try? FileManager.default.removeItem(atPath: file) }
        try "BEGIN s/one\nOUTCOME pass s/one\n".write(toFile: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try XCTUnwrap(OutcomeDump(file)).recorded, [])
    }

    /// Falsifies the watcher: change fd 1's status flags (O_APPEND, which
    /// is harmless on a pipe or a file) between two lines, and the change
    /// is recorded against the case that preceded it.
    func testAStdioChangeIsNamedAgainstTheCaseBeforeIt() throws {
        let file = path()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let before = fcntl(1, F_GETFL)
        defer { _ = fcntl(1, F_SETFL, before) }
        do {
            let dump = try XCTUnwrap(OutcomeDump(file))
            dump.write("OUTCOME pass s/one", after: "s/one")
            _ = fcntl(1, F_SETFL, before ^ O_APPEND)
            dump.write("OUTCOME pass s/two", after: "s/two")
        }
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains("STDIO-CHANGED after s/two"), text)
        XCTAssertFalse(text.contains("STDIO-CHANGED after s/one"), text)
    }
}
