import Foundation
import XCTest
@testable import XQueryParser

/// cl plan-0490 (decision 791): the XQuery Update Facility 3.0's grammar
/// (cl plan-0489's xquery-update-grammar.json) merged into the 3.1 table by
/// GrammarGenerator.merge, and every updating form the reader then reads
/// refused BY ITS NAME (`xqufEval'), where each was the grammar's generic
/// XPST0003 (cl plan-0477 S1). What is not an updating form reads as it did.
/// Rust's crates/xquery-parser tests/xquf_grammar_0490.rs holds the same
/// cells.
final class XQUFGrammar0490Tests: XCTestCase {
    static func file(_ name: String) throws -> JSON {
        #if os(iOS)
        try SourceTree.require(GrammarTests.grammarDirectory, "tools/xquery-grammar (a source check of the merge)")
        #endif
        return try JSON.parse(Data(contentsOf: GrammarTests.grammarDirectory.appendingPathComponent(name)))
    }

    /// The base's productions with the derived ones in place (by id), the
    /// extension's level and its twelve appended; the table is the merge's.
    func testTheUpdateGrammarMergesIntoTheBase() throws {
        let ext = try Self.file("xquery-update-grammar.json")
        let base = try Self.file("xquery-grammar-31.json")
        let merged = try GrammarGenerator.merge(base, extension: ext, productions: true)
        let ps = merged["productions"]?.array ?? []
        XCTAssertEqual(ps.count, (base["productions"]?.array ?? []).count + 13)
        func named(_ n: String) -> [JSON] { ps.filter { $0["name"]?.string == n } }
        for d in ext["derived-xquery-31"]?.array ?? [] {
            let n = d["name"]?.string ?? "?"
            XCTAssertEqual(named(n).count, 1, n)
            XCTAssertEqual(named(n).first?["term"], d["term"], n)
        }
        for p in ext["productions"]?.array ?? [] {
            XCTAssertEqual(named(p["name"]?.string ?? "?"), [p])
        }
        XCTAssertEqual(Grammar.xquery31.count, ps.count)
        XCTAssertNotNil(Grammar.xquery31.index(of: .CopyModifyExpr))
    }

    /// A derived production the merge cannot place, and a file that is not
    /// an extension, are refused, never merged half-read.
    func testTheMergeRefusesWhatItCannotPlace() throws {
        let base = try Self.file("xquery-grammar-31.json")
        let ext = try Self.file("xquery-update-grammar.json")
        let bad = try JSON.parse(Data(ext.text.replacingOccurrences(of: #""id":"prod-xquery31-Setter""#,
                                                                     with: #""id":"prod-xquery31-Settler""#).utf8))
        XCTAssertThrowsError(try GrammarGenerator.merge(base, extension: bad, productions: true)) {
            XCTAssertTrue("\($0)".contains("prod-xquery31-Settler"), "\($0)")
        }
        XCTAssertThrowsError(try GrammarGenerator.merge(base, extension: base, productions: true)) {
            XCTAssertTrue("\($0)".contains("not an xquery-grammar-extension"), "\($0)")
        }
    }

    /// TEXT read as XQuery: nil, or the reader's (code, message).
    static func reading(_ text: String) -> (String, String)? {
        do {
            _ = try XQueryReader.read(text, mode: .xquery)
            return nil
        } catch let e as ReadError {
            return (e.code, e.message)
        } catch {
            return ("?", "\(error)")
        }
    }

    func testEveryUpdatingFormIsRefusedByItsName() {
        let cells: [(String, String)] = [
            ("insert node <a/> into <b/>", "insert"),
            ("insert nodes (<a/>, <c/>) as first into <b/>", "insert"),
            ("delete node /a", "delete"),
            ("replace node /a with <b/>", "replace node"),
            (#"rename node /a as "b""#, "rename"),
            // cl plan-0516: copy modify and transform with are read; the
            // forms they hold are refused by name
            ("copy $c := <a/> modify insert node <b/> into $c return $c", "insert"),
            ("<a/> transform with { delete node b }", "delete"),
            ("invoke updating $f(1)", "invoke updating"),
            ("invoke updating local:f#0()", "invoke updating"),
            ("declare updating function local:f() {()}; 1", "declare updating"),
            ("declare %updating function local:f() {()}; 1", "%updating"),
            ("declare %simple function local:f() {()}; 1", "%simple"),
            ("%updating function () {()}", "%updating"),
            // cl plan-0520 (decision 851): every mode by its name
            ("declare revalidation skip; 1", "declare revalidation skip"),
            ("declare revalidation strict; 1", "declare revalidation strict"),
            ("declare revalidation lax; 1", "declare revalidation lax"),
        ]
        for (q, name) in cells {
            guard let (code, message) = Self.reading(q) else { XCTFail("\(q) read"); continue }
            XCTAssertEqual(code, xqufEval, "\(q): \(message)")
            XCTAssertTrue(message.hasPrefix(name), "\(q): \(message)")
        }
        // cl plan-0491: `replace value of node' is read, the Selvedge slice,
        // as the CL reader writes it
        let (ir, _) = try! XQueryReader.readHere("replace value of node /a with 1", mode: .xquery)
        XCTAssertEqual(ir.head, "xquf-replace-value")
        // cl plan-0516: copy modify and transform with, as the CL reader
        // writes them — a FLWOR returning (:xquf-modify …)
        for q in ["copy $c := <a/> modify () return $c", "<a/> transform with {}"] {
            let (ir, _) = try! XQueryReader.readHere(q, mode: .xquery)
            XCTAssertEqual(ir.head, "flwor", q)
            XCTAssertEqual(ir.items.last?.items.last?.head, "xquf-modify", q)
        }
    }

    /// XQUF 3.0 §4.1, as the CL reader asks it: two revalidation
    /// declarations XUST0003 before either's mode; a mode never XUST0026
    /// (cl plan-0520, decision 851: the CL reader retired it at cl
    /// plan-0480), each refused by its name.
    func testARevalidationDeclarationIsAskedAsTheCLReaderAsks() {
        for mode in ["skip", "strict", "lax"] {
            let got = Self.reading("declare revalidation \(mode); 1")
            XCTAssertEqual(got?.0, xqufEval, mode)
            XCTAssertEqual(got?.1, "declare revalidation \(mode) (XQUF 3.0 §4.1)")
        }
        XCTAssertEqual(Self.reading("declare revalidation skip; declare revalidation skip; 1")?.0, "XUST0003")
        XCTAssertEqual(Self.reading("declare revalidation strict; declare revalidation strict; 1")?.0, "XUST0003")
    }

    /// What is not an updating form reads as before: the facility's
    /// keywords as names, CastExpr through its new level, a syntax error
    /// still XPST0003.
    func testWhatIsNotAnUpdatingFormReadsAsBefore() {
        for q in ["let $insert := 1 return $insert", "insert/node", "copy, modify, rename, transform",
                  "<a/> cast as xs:string", "1 cast as xs:double castable as xs:double",
                  "declare function local:updating() {()}; local:updating()",
                  "declare %private function local:f() {()}; 1"] {
            XCTAssertNil(Self.reading(q).map { "\($0.0): \($0.1)" }, q)
        }
        for q in ["insert node", "copy $c := <a/> modify ()", "<a/> transform with"] {
            XCTAssertEqual(Self.reading(q)?.0, "XPST0003", q)
        }
    }
}
