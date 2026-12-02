import Foundation
import XCTest
@testable import XQueryParser

/// plan-0036 S2: the generated grammar is the grammar JSON, whole, and
/// stays so. The JSON files are read from the source tree
/// (tools/xquery-grammar), which is where the generator reads them.
final class GrammarTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let grammarDirectory = root.appendingPathComponent("tools/xquery-grammar")

    static func grammarJSON(_ file: String) throws -> JSON {
        #if os(iOS)
        try SourceTree.require(grammarDirectory, "tools/xquery-grammar (a source check of the generated grammar)")
        #endif
        // the grammar as the generator reads it: with its extension merged
        // (GrammarGenerator.extensions; cl plan-0490)
        return try GrammarGenerator.grammarJSON(file, from: grammarDirectory)
    }

    /// Production by production, the table read back as JSON against the
    /// file: every production's number, name, id, notes, ws:explicit flag,
    /// right-hand side and term.
    func differences(_ g: Grammar, _ json: JSON) -> [String] {
        let productions = json["productions"]?.array ?? []
        var out: [String] = []
        if productions.count != g.count { out.append("\(g.key): \(g.count) productions, the file \(productions.count)") }
        for (i, p) in productions.enumerated() where i < g.count {
            if let d = JSON.firstDifference(p["name"]?.string ?? "?", g.productionJSON(i), p) { out.append(d) }
        }
        return out
    }

    func testTheTablesAreTheGrammarFilesRoundTrip() throws {
        for (file, grammar) in [("xquery-grammar-31.json", Grammar.xquery31), ("xquery-grammar-xpath-31.json", Grammar.xpath31)] {
            let json = try Self.grammarJSON(file)
            XCTAssertEqual(differences(grammar, json), [], file)
            XCTAssertEqual(grammar.key, json["grammar"]?.string)
            XCTAssertEqual(grammar.reservedFunctionNames, (json["reserved-function-names"]?.array ?? []).map { $0.string! })
            XCTAssertEqual(grammar.overrides, (json["overrides"]?.array ?? []).map { $0.string! })
        }
        // 239 of the REC's, and since cl plan-0490 the update facility's
        // twelve and its level TransformWithExpr
        XCTAssertEqual(Grammar.xquery31.count, 252)
        XCTAssertEqual(Grammar.xpath31.count, 126)
    }

    /// The round trip cannot pass vacuously: one character changed in one
    /// production's term, its right-hand side, or one production dropped,
    /// and it names the difference.
    func testTheRoundTripSeesAChange() throws {
        let json = try Self.grammarJSON("xquery-grammar-31.json")
        let text = json.text
        let changedTerm = try JSON.parse(text.replacingOccurrences(of: #"["lit","idiv"]"#, with: #"["lit","idiw"]"#))
        XCTAssertEqual(differences(.xquery31, changedTerm).count, 1)
        let changedRHS = try JSON.parse(text.replacingOccurrences(of: #""rhs":"\"(\" Expr? \")\"""#, with: #""rhs":"\"(\" Expr \")\"""#))
        XCTAssertEqual(differences(.xquery31, changedRHS).count, 1)
        guard case .object(var members) = json, let i = members.firstIndex(where: { $0.0 == "productions" }),
              case .array(var ps) = members[i].1 else { return XCTFail("no productions") }
        ps.removeLast()
        members[i].1 = .array(ps)
        XCTAssertFalse(differences(.xquery31, .object(members)).isEmpty)
    }

    /// The committed generated files are what the generator writes from
    /// the committed JSON: regenerate with `swift run xquery-grammar-gen`.
    /// Compared WITHOUT the engine revision the JSON names (cl plan-0218,
    /// David's decision 333): every export names the CL commit it was made
    /// at, so a re-export with no grammar change moves that one value, which
    /// is not staleness; any other byte still is.
    func testTheGeneratedFilesAreNotStale() throws {
        #if os(iOS)
        try SourceTree.require(Self.grammarDirectory, "tools/xquery-grammar (a source check of the generated grammar)")
        #endif
        let sources = Self.root.appendingPathComponent("Sources/XQueryParser")
        for (name, text) in try GrammarGenerator.generateAll(from: Self.grammarDirectory) {
            let committed = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(Self.withoutRevision(committed) == Self.withoutRevision(text),
                          "\(name) is stale: run swift run xquery-grammar-gen")
        }
    }

    /// TEXT with the generated `engineRevision: "…"' value set apart.
    static func withoutRevision(_ text: String) -> String {
        text.replacingOccurrences(of: #"engineRevision: "[^"]*""#, with: #"engineRevision: """#,
                                  options: .regularExpression)
    }

    /// The comparison is blind to the revision alone: a generated text with
    /// another revision is not stale, one with a production changed is
    /// (cl plan-0218, decision 333).
    func testOnlyTheRevisionIsSetApart() throws {
        #if os(iOS)
        try SourceTree.require(Self.grammarDirectory, "tools/xquery-grammar (a source check of the generated grammar)")
        #endif
        let (name, text) = try XCTUnwrap(try GrammarGenerator.generateAll(from: Self.grammarDirectory)
            .first { $0.0.hasPrefix("Grammar") })
        let revised = text.replacingOccurrences(of: #"engineRevision: "[^"]*""#, with: #"engineRevision: "not a revision""#,
                                                options: .regularExpression)
        XCTAssertNotEqual(revised, text, "\(name) names no engine revision")
        XCTAssertEqual(Self.withoutRevision(revised), Self.withoutRevision(text))
        let changed = text.replacingOccurrences(of: #""idiv""#, with: #""idiw""#)
        XCTAssertNotEqual(changed, text, "\(name) has no idiv to change")
        XCTAssertNotEqual(Self.withoutRevision(changed), Self.withoutRevision(text))
    }

    /// Each note's `governs' is the set of productions the REC attaches the
    /// note to (the XQuery grammar's own attachments), and every note the
    /// REC catalogues is implemented.
    func testTheNotesGovernWhatTheJSONSays() throws {
        let g = Grammar.xquery31
        for (anchor, governs) in g.noteCatalogue {
            guard let note = Notes.notes.first(where: { $0.anchor == anchor }) else {
                XCTFail("the REC's note \(anchor) has no implementation")
                continue
            }
            let attached = (0..<g.count).filter { g.notes[$0].contains(anchor) }.map { g.names[$0].text }
            XCTAssertEqual(Set(note.governs), Set(attached), anchor)
            XCTAssertEqual(attached.count, governs, anchor)
        }
        // the JSON's own implementations of the notes, anchor for anchor
        let json = try Self.grammarJSON("xquery-grammar-31.json")
        let implemented = Set((json["note-implementations"]?.array ?? []).compactMap { $0["anchor"]?.string })
        XCTAssertEqual(implemented, Set(Notes.notes.map(\.anchor)))
        // the xml-version note's six are the six matched by hand
        let xml = Notes.notes.first { $0.anchor == "parse-note-xml-version" }!
        XCTAssertEqual(Set(xml.governs), Set(Grammar.XMLProduction.allCases.map(\.name)))
    }

    /// Every override the JSON lists has a disposition here, and only those.
    func testEveryOverrideTheJSONListsIsDisposed() {
        XCTAssertEqual(Set(Notes.overrideDispositions.map(\.0)), Set(Grammar.xquery31.overrides))
        XCTAssertEqual(Set(Grammar.xpath31.overrides), Set(Grammar.xquery31.overrides))
    }

    /// notes.lisp's NOTE-SELF-TEST: the REC's own discriminating examples,
    /// each against the production that makes it a claim.
    func testTheRECsOwnExamples() {
        let cases: [(String, String, ProductionName, Bool)] = [
            ("parse-note-parens", "address (: this may be empty :)", .FunctionCall, false),
            ("parse-note-parens", "address (: this may be empty :)", .Expr, true),
            ("parse-note-parens", "for (: whom the bell :) $tolls in 3 return $tolls", .Expr, true),
            ("parse-note-comments", "(: commenting out a (: comment :) may be confusing, but often helpful :) 1", .Expr, true),
            ("parse-note-comments", "\"this is just a string :)\"", .Expr, true),
            ("parse-note-comments", "(: \"this is just a string :)\" :)", .Expr, false),
            ("parse-note-comments", "for (: set up loop :) $i in (1,2) return $i", .Expr, true),
            ("DefaultWhitespaceHandling", "foo- foo", .Expr, false),
            ("DefaultWhitespaceHandling", "foo -foo", .Expr, true),
            ("id-terminal-delimitation", "x instance of item()", .Expr, true),
            ("id-terminal-delimitation", "x instanceof item()", .Expr, false),
            ("id-terminal-delimitation", "1 to 2", .Expr, true),
            ("id-terminal-delimitation", "1 to2", .Expr, false),
            ("id-terminal-delimitation", "10 div 3", .Expr, true),
            ("id-terminal-delimitation", "10div 3", .Expr, false),
            ("parse-note-occurrence-indicators", "4 treat as item() + - 5", .Expr, true),
            ("parse-note-occurrence-indicators", "4 treat as item() + 5", .Expr, false),
            ("parse-note-reserved-function-names", "element(foo)", .FunctionCall, false),
            ("parse-note-reserved-function-names", "element(foo)", .Expr, true),
            ("parse-note-reserved-function-names", "library:if(foo)", .FunctionCall, true),
            ("parse-note-leading-lone-slash", "5 * /", .Expr, true),
            ("parse-note-leading-lone-slash", "//a/b", .Expr, true),
            ("parse-note-leading-lone-slash", "(/) * 5", .Expr, true),
            ("parse-note-xml-version", "prefix : localname", .Expr, false),
            ("parse-note-xml-version", "prefix:localname", .Expr, true),
            ("parse-note-xml-version", "<?foo?>", .Expr, true),
            ("parse-note-xml-version", "<?xml?>", .Expr, false),
            ("parse-note-xml-version", "\"&#65;\"", .Expr, true),
            ("parse-note-xml-version", "\"&#65\"", .Expr, false),
            ("ws-explicit", "xquery version \"3.1\"; 1", .Module, true),
        ]
        for (note, text, start, parses) in cases {
            let got = (try? recognize(text, start: start, mode: .xquery)) != nil
            XCTAssertEqual(got, parses, "\(note): \(text) against \(start.text)")
        }
    }

    /// The same examples where the XPath 3.1 grammar has the production,
    /// and the two places it reads differently from XQuery's.
    func testTheXPathGrammarReadsAsTheXPathREC() throws {
        for (text, parses) in [("1 to2", false), ("10div 3", false), ("x instance of item()", true),
                               ("4 treat as item() + - 5", true), ("element(foo)", true), ("//a/b", true),
                               ("\"&\"", true), ("<a/>", false), ("for $x at $i in 1 return $x", false),
                               ("some $x as xs:integer in 1 satisfies $x", false), ("let $x := 1 return $x", true)] {
            let got = (try? recognize(text, start: .XPath, mode: .xpath)) != nil
            XCTAssertEqual(got, parses, text)
        }
        XCTAssertNil(try recognize("1", start: .Module, mode: .xpath))
    }

    func testCharacterClassesCompileAsTheRECWritesThem() {
        let c = CharClass(source: "^\"&")
        XCTAssertTrue(c.negate)
        XCTAssertFalse(c.matches(0x22))
        XCTAssertTrue(c.matches(0x41))
        let r = CharClass(source: "#x20-#xD7FF")
        XCTAssertTrue(r.matches(0x20) && r.matches(0xD7FF))
        XCTAssertFalse(r.matches(0x1F) || r.matches(0xD800))
        let a = CharClass(source: "a-zA-Z")
        XCTAssertTrue(a.matches(0x71) && a.matches(0x51))
        XCTAssertFalse(a.matches(0x30))
    }
}
