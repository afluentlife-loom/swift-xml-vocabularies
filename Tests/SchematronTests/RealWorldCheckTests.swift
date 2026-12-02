import XCTest
import Schematron

/// A real schema over real files, development time only: Selvedge Studio's
/// ib-oracle/emitter-rules.sch (queryBinding xslt3, 2025 edition) over the
/// .xib files under that directory.
///
///     SCHEMATRON_IB_ORACLE=/path/to/ib-oracle SCHEMATRON_IB_REPORT=/tmp/swift.tsv \
///       swift test --filter RealWorldCheckTests
///
/// writes one row per finding — FILE KIND ID LOCATION — and a row
/// `FILE error STAGE` for a file that does not load; the same table from
/// the CL Schematron is the comparison (REPORT.md of the port).
final class RealWorldCheckTests: XCTestCase {
    func testEmitterRulesOverTheIBOracleFiles() throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["SCHEMATRON_IB_ORACLE"] else {
            throw XCTSkip("set SCHEMATRON_IB_ORACLE to run emitter-rules.sch over its .xib files")
        }
        let dir = URL(fileURLWithPath: root)
        let schema = try Schematron.compile(contentsOf: dir.appendingPathComponent("emitter-rules.sch"))
        let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        var files: [String] = []
        while let url = walker?.nextObject() as? URL {
            if url.pathExtension == "xib" { files.append(String(url.path.dropFirst(dir.path.count + 1))) }
        }
        var table = ""
        for file in files.sorted() {
            do {
                let report = try schema.validate(contentsOf: dir.appendingPathComponent(file)).report
                for f in report.findings {
                    table += "\(file)\t\(f.kind == .failedAssert ? "failed-assert" : "successful-report")"
                        + "\t\(f.id ?? "")\t\(f.location)\n"
                }
            } catch let error as SchematronError {
                table += "\(file)\terror\t\(error.stage.rawValue)\t\n"
            }
        }
        if let out = env["SCHEMATRON_IB_REPORT"] { try Data(table.utf8).write(to: URL(fileURLWithPath: out)) }
        print(table)
    }
}
