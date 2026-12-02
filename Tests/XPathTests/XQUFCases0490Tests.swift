import XCTest
import Foundation
@testable import XPath
@testable import XDM
import XQueryParser

/// cl plan-0490 (decision 791): the XQuery harness reads the update export
/// under its own header (format "xquf-cases" version 1, cl plan-0443) and
/// runs EVERY step of a row before its `expr' — each its own query; a step
/// refused decides the row by its name, a step's error is the row's, as
/// the CL driver's EVAL-QT3-XQUERY-CASE runs them — and a row is refused by
/// what its text holds, fn:put by `xquf-put-ungranted'. Until then the
/// loader refused the header and the harness read `expr' alone over
/// sources no step had touched: 13 false passes (cl plan-0477 F2). Rust's
/// crates/xpath-ir tests/xquf_runner_0490.rs holds the same cells.
extension QT3ConformanceTests {
    /// One row of the update export's form.
    static func xqufRow(_ name: String, steps: [String] = [], _ expr: String, _ expect: [String: Any]) -> [String: Any] {
        var row: [String: Any] = ["name": name, "set": "upd/X", "expr": expr, "env": NSNull(),
                                  "base": "file:///qt4tests/upd/pin.xml", "xpath10": false,
                                  "default-collation": NSNull(), "ir": NSNull(), "expect": expect, "verdict": "pass"]
        if !steps.isEmpty { row["steps"] = steps }
        return row
    }

    /// ROWS under the update export's header, written to a file and loaded
    /// as the harness loads an export.
    static func xqufExport(_ rows: [[String: Any]], version: Int = 1) throws -> QT3Export {
        let header: [String: Any] = ["format": "xquf-cases", "version": version, "subset": "xquf",
                                     "pul-format": ["format": "xquf-pul", "version": 2],
                                     "corpus": "qt4tests-pin", "virtual-root": "file:///qt4tests/",
                                     "documents": [String: Any](), "environments": [String: Any](),
                                     "cases": rows, "pin-cells": [Any]()]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("xquf-cases-0490-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: header).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try QT3Export.load(url: url, resource: "xquf-cases")
    }

    /// cl plan-0548 (decisions 906, 907): version 3 — a row's settings
    /// stating its main module's default revalidation mode, a library's own
    /// settings — read as the XQuery form's version 4, as 1 and 2 are.
    func testTheUpdateExportAtVersionThreeIsRead() throws {
        for v in 1...3 {
            XCTAssertEqual(try Self.xqufExport([Self.xqufRow("plain", "1 eq 1", ["kind": "true"])], version: v).version, 4, "version \(v)")
        }
    }

    func testTheUpdateExportIsReadAndEveryStepRuns() throws {
        let export = try Self.xqufExport([
            // the false pass plan-0477 found: an updating step, a read-back
            // that holds over the untouched source — now refused by the
            // step's name
            Self.xqufRow("updating-step", steps: ["insert node <new/> into <r/>"], "1 eq 1", ["kind": "true"]),
            // a second step refused, the first having run
            Self.xqufRow("second-step", steps: ["1", "delete node <a/>"], "1 eq 1", ["kind": "true"]),
            // a step's error is the row's, judged against its expectation
            Self.xqufRow("step-error", steps: ["error(xs:QName('err:FOER0000'))"], "1 eq 1",
                         ["kind": "error", "value": "FOER0000"]),
            Self.xqufRow("step-error-unwanted", steps: ["error(xs:QName('err:FOER0000'))"], "1 eq 1", ["kind": "true"]),
            // a step that runs, then the judged query
            Self.xqufRow("plain-step", steps: ["1 + 1"], "1 eq 1", ["kind": "true"]),
            // no step: judged by what the text holds, not by the set
            Self.xqufRow("plain", "1 eq 1", ["kind": "true"]),
            // cl plan-0516: copy modify is read; the insert its modify holds is not
            Self.xqufRow("copy", "copy $c := <a/> modify insert node <b/> into $c return $c", ["kind": "true"]),
            Self.xqufRow("put", "fn:put(<a/>, 'x.xml')", ["kind": "true"]),
        ])
        XCTAssertEqual(export.version, 4, "its rows are the XQuery form's version 4")
        let documents = QT3Documents(export)
        let got = export.cases.map { row in
            XQueryReader.onParserStack { self.runXQueryRow(row, documents, RegexCache()) }
        }
        func check(_ i: Int, _ outcome: String, _ detail: String) {
            XCTAssertEqual(got[i].outcome, outcome, got[i].name)
            XCTAssertTrue(got[i].detail.hasPrefix(detail), "\(got[i].name): \(got[i].detail)")
        }
        check(0, "unsupported", "xquf-eval: insert")
        check(1, "unsupported", "xquf-eval: delete")
        check(2, "pass", "")
        check(3, "fail", "raised FOER0000")
        check(4, "pass", "")
        check(5, "pass", "")
        check(6, "unsupported", "xquf-eval: insert")
        check(7, "unsupported", "xquf-put-ungranted")
    }
}
