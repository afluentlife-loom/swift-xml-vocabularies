import Foundation
import XCTest
@testable import XQueryParser

/// cl plan-0548 (decisions 906, 907): the update export at version 3 — a
/// row's `settings' carrying the revalidation mode its main module declares
/// none of (the default, skip, XQUF 3.0 §5.6), and each library module its
/// own `settings' (the stamps on its declarations). The parity run states
/// the default where the export does, and compares a library's own
/// settings when its module carries them. Rust's crates/xpath-ir
/// tests/xquf_export_0548.rs holds the same cells.
final class XQUFExport0548Tests: XCTestCase {
    func doc(_ format: String, _ version: Int) throws -> JSON {
        try JSON.parse("{\"format\":\"\(format)\",\"version\":\(version),\"environments\":{}}")
    }

    func row(_ expr: String) -> JSON {
        .object([("name", .string("a")), ("set", .string("upd/X")), ("expr", .string(expr))])
    }

    func settings(_ d: JSON, _ expr: String) throws -> String? {
        let r = XQueryReader.onParserStack { Parity.xqueryMembers(d, self.row(expr)) }
        return try r.get().first { $0.0 == "settings" }?.1.text
    }

    func testTheDefaultIsStatedWhereTheUpdateExportStatesIt() throws {
        XCTAssertEqual(Parity.moduleDefaults(try doc("xquf-cases", 3)).map { "\($0.0)=\($0.1)" }, ["revalidation=skip"])
        XCTAssertTrue(Parity.moduleDefaults(try doc("xquf-cases", 2)).isEmpty)
        XCTAssertTrue(Parity.moduleDefaults(try doc("qt3-xquery-cases", 4)).isEmpty)
        XCTAssertEqual(try settings(try doc("xquf-cases", 3), "1"), #"{"revalidation":"skip"}"#)
        XCTAssertNil(try settings(try doc("xquf-cases", 2), "1"))
        // a setting the module declares stays, the default after it
        let s = try settings(try doc("xquf-cases", 3),
                             "declare default collation 'http://www.w3.org/2005/xpath-functions/collation/codepoint'; 1") ?? ""
        XCTAssertTrue(s.hasPrefix(#"{"default-collation":"#) && s.hasSuffix(#","revalidation":"skip"}"#), s)
    }

    /// A row importing one library module, its `modules' member CL's as
    /// this port writes it, the library's `settings' kept, dropped (an
    /// export from before cl plan-0548) or changed.
    func libraryRow(_ how: String) throws -> Parity.Outcome {
        let lib = "module namespace m = 'urn:m'; declare default collation 'http://www.w3.org/2005/xpath-functions/collation/codepoint'; declare function m:f() { 1 };"
        let expr = "import module namespace m = 'urn:m' at 'lib.xq'; m:f()"
        let ours = XQueryReader.onParserStack { Parity.libraryModuleMembers(lib, xml11: false, settings: true) }
        guard var module = ours.first(where: { $0.0 == "module" })?.1.members else { XCTFail("a module"); return .noOracle }
        XCTAssertTrue(module.contains { $0.0 == "settings" }, "the library's own settings")
        switch how {
        case "dropped": module.removeAll { $0.0 == "settings" }
        case "changed": module = module.map { $0.0 == "settings" ? ($0.0, .object([("default-collation", .string("urn:other"))])) : $0 }
        default: break
        }
        let d = try doc("qt3-xquery-cases", 4)
        let members = try XQueryReader.onParserStack { Parity.xqueryMembers(d, self.row(expr)) }.get()
        guard case .object(var r) = row(expr) else { return .noOracle }
        r += members
        r.append(("modules", .array([.object([("uri", .string("urn:m")), ("file", .string("lib.xq")), ("module", .object(module))])])))
        let text = "{\"format\":\"qt3-xquery-cases\",\"version\":4,\"environments\":{},\"documents\":{\"lib.xq\":{\"base64\":\"\(Data(lib.utf8).base64EncodedString())\"}},\"cases\":[\(JSON.object(r).text)]}"
        let export = try JSON.parse(text)
        return XQueryReader.onParserStack { Parity.xqueryRows(export) }[0].outcome
    }

    func testALibrarysOwnSettingsAreComparedWhenTheExportWritesThem() throws {
        let kept = try libraryRow("kept"), dropped = try libraryRow("dropped")
        XCTAssertEqual(kept.label, "same", kept.detail)
        XCTAssertEqual(dropped.label, "same", dropped.detail)
        let changed = try libraryRow("changed")
        XCTAssertEqual(changed.label, "differs")
        XCTAssertTrue(changed.detail.contains("settings"), changed.detail)
    }
}
