import XCTest
import Foundation
import XQueryParser
@testable import XPath

/// cl plan-0320 (David's decision 513; cl plan-0307's R4): the version-4
/// XQuery export (qt3-xquery-cases.json) carries the header's
/// "environment-variables" since cl plan-0307 (decision 475: the constant
/// the CL driver binds as FN::*ENVIRONMENT-VARIABLES* for every case, by the
/// one writer the version-3 files use). QT3Export reads a version-4 header
/// member it does not know as it reads a version-3 one — passed by (cl
/// plan-0234) — and the XQuery run reads the variables through the bridge's
/// environment (cl plan-0249), in a row's main module, a declared
/// function's body and a global variable's initializer.
/// fn-available-environment-variables-009, the file's one row calling either
/// function, is written to pass with no variable, so these cells are the
/// read's only witness.
final class XQueryEnvironmentVariablesTests: XCTestCase {
    static let variables = #""environment-variables":{"QTTEST":"42","QTTEST2":"other","QTTESTEMPTY":""},"# + "\n"
    static let planted = #""plan-0320-planted":{"a":[1,null]},"# + "\n"

    static let cells: [(String, String, String)] = [
        ("string-join(available-environment-variables(), ' ')", "QTTEST QTTEST2 QTTESTEMPTY", ""),
        ("concat('[', environment-variable('QTTEST'), ']')", "[42]", "[]"),
        ("concat('[', environment-variable('QTTESTEMPTY'), ']', exists(environment-variable('QTTESTEMPTY')))", "[]true", "[]false"),
        ("concat('[', function-lookup(QName('http://www.w3.org/2005/xpath-functions', 'environment-variable'), 1)('QTTEST2'), ']')", "[other]", "[]"),
        // the XQuery-only places a call is evaluated: a declared function's
        // body and a global variable's initializer
        ("declare function local:f() as xs:string? { environment-variable('QTTEST') }; concat('[', local:f(), ']')", "[42]", "[]"),
        ("declare variable $v := environment-variable('QTTEST2'); concat('[', $v, ']')", "[other]", "[]"),
    ]

    /// A version-4 XQuery export as EXPORT-XQUERY-CASES writes its header,
    /// with HEADER after "grammars", and one row.
    func load(_ header: String) throws -> QT3Export {
        let text = """
            {"format":"qt3-xquery-cases",
            "version":4,
            "subset":"xquery",
            "corpus":"qt3tests-pin",
            "virtual-root":"file:///qt3tests/",
            "grammars":["xquery-grammar-31.json","xquery-grammar-40.json"],
            \(header)"documents":{},
            "environments":{},
            "cases":[{"name":"xquery-environment-variable-pin","set":"fn/environment-variable","expr":"1","env":null,"base":"file:///qt3tests/fn/environment-variable.xml","xpath10":false,"default-collation":null,"ir":null,"expect":{"kind":"true"}}]}
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan-0320-\(UUID().uuidString).json")
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try QT3Export.load(url: url, resource: "pin")
    }

    /// QUERY run by the XQuery harness (runXQueryRow) as the export's one
    /// row, on the parser's stack, judged against the string WANT.
    func outcome(_ export: QT3Export, _ query: String, _ want: String) -> String {
        var row = export.cases[0]
        row["expr"] = query
        row["expect"] = ["kind": "string-value", "value": want] as [String: Any]
        nonisolated(unsafe) var result = ""
        nonisolated(unsafe) let shared = (export: export, row: row)
        let done = DispatchSemaphore(value: 0)
        let worker = Thread {
            let r = QT3ConformanceTests().runXQueryRow(shared.row, QT3Documents(shared.export), RegexCache())
            result = r.outcome == "pass" ? "pass" : "\(r.outcome): \(r.detail)"
            done.signal()
        }
        worker.stackSize = XQueryReader.stackSize
        worker.start()
        done.wait()
        return result
    }

    func testAnUnknownMemberOfTheVersionFourHeaderIsPassedBy() throws {
        let planted = try load(Self.variables + Self.planted)
        let plain = try load(Self.variables)
        XCTAssertEqual(planted.version, 4)
        XCTAssertEqual(planted.cases.count, plain.cases.count)
        XCTAssertEqual(planted.cases[0]["name"] as? String, plain.cases[0]["name"] as? String)
        XCTAssertEqual(planted.documents, plain.documents)
        XCTAssertEqual(planted.environments.count, plain.environments.count)
        XCTAssertEqual(planted.virtualRoot, plain.virtualRoot)
        XCTAssertEqual(planted.environmentVariables, plain.environmentVariables)
        XCTAssertEqual(outcome(planted, Self.cells[1].0, Self.cells[1].1), "pass")
    }

    func testTheXQueryHeadersVariablesAreEveryRowsEnvironment() throws {
        let read = try load(Self.variables)
        XCTAssertEqual(read.environmentVariables, ["QTTEST": "42", "QTTEST2": "other", "QTTESTEMPTY": ""])
        let none = try load("")
        XCTAssertEqual(none.environmentVariables, [:])
        for (query, right, empty) in Self.cells {
            XCTAssertEqual(outcome(read, query, right), "pass", query)
            XCTAssertEqual(outcome(none, query, empty), "pass", query)
        }
    }

    /// The committed XQuery export's header carries cl plan-0307's line.
    func testTheCommittedXQueryExportCarriesTheRunsVariables() throws {
        #if os(iOS)
        try SourceTree.require(Self.committedXQueryCases, "the QT3 XQuery export, 21 MB")
        #endif
        let handle = try FileHandle(forReadingFrom: Self.committedXQueryCases)
        defer { try? handle.close() }
        let head = String(decoding: try handle.read(upToCount: 4096) ?? Data(), as: UTF8.self)
        XCTAssertTrue(head.contains("\n\"grammars\":[\"xquery-grammar-31.json\",\"xquery-grammar-40.json\"],\n" + Self.variables + "\"documents\":{\n"))
    }

    static let committedXQueryCases = QT3ConformanceTests.committedXQueryCases
}
