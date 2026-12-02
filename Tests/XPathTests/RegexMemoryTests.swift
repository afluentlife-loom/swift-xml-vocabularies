import XCTest
import Foundation
import XDM
@testable import XPath

/// A regex call leaves nothing behind.
///
/// NSRegularExpression autoreleases its temporaries — the bridged input,
/// the match results — and a thread with no autorelease pool (a command
/// line tool, a caller's worker thread) never drains them. Before every
/// call was drained (`XPathRegex.Compiled.drained`) each `matches()` over
/// a large string leaked a copy of it until exit: the pattern benchmark
/// reached 11 GB that way.
final class RegexMemoryTests: XCTestCase {

    /// Physical footprint of this process, in bytes.
    ///
    /// Mach's phys_footprint on Darwin; elsewhere (Linux) the resident
    /// set from /proc/self/statm, its second field, in pages.
    private func footprint() -> Int {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size
                                           / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
        #else
        guard let statm = try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8)
        else { return 0 }
        let fields = statm.split(separator: " ")
        guard fields.count > 1, let pages = Int(fields[1]) else { return 0 }
        return pages * Int(sysconf(Int32(_SC_PAGESIZE)))
        #endif
    }

    func testRepeatedMatchesDoNotAccumulate() throws {
        // The workload's shape: one call per paragraph, each on its own
        // short string. Undrained, each call left ~3 KB behind. Measured
        // against a CONTROL of the same shape with contains() in place of
        // matches(), so what the evaluation itself keeps (the sequence,
        // the strings) cancels out and only the regex calls' residue is
        // left.
        func grown(_ call: String) throws -> Int {
            let ir = try XPathParser.parse(
                "count((1 to 20000)[\(call)('Schedule ' || string(.) || ' of the part', 'Schedule 4')])")
            let env = XPathEnvironment()
            _ = try XPathEvaluator.eval(ir, env)
            let before = footprint()
            let counted = try XPathEvaluator.eval(ir, env)
            XCTAssertEqual(counted.count, 1)
            return footprint() - before
        }
        let control = try grown("contains")
        let regex = try grown("matches")
        print("footprint growth: contains \(control >> 10) KB, matches \(regex >> 10) KB")
        XCTAssertLessThan(regex - control, 8 << 20,
                          "20,000 matches() calls kept \((regex - control) >> 20) MB more than contains()")
    }
}
