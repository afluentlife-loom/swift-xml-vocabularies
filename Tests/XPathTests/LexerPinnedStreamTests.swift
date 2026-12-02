import XCTest
import Foundation
@testable import XPath

/// The CL engine's XPath lexer, pinned as 24 token streams on
/// 2026-09-15 (cl-xml-vocabularies test/discipline-guards.lisp, guard 50:
/// every rule, `*` after each kind of neighbour, comments, XML S, the
/// numeric spellings, two lexical failures, the Q-form near-misses),
/// run through THIS lexer.
///
/// `Lexer.swift` is hand-written — it is not CL's opinion in Swift
/// syntax — so a disagreement here is evidence about one of the two
/// lexers, not shared code agreeing with itself. What is compared is
/// what lexing decides: the token CLASS and its SPAN. Values are not
/// compared (CL interns some as symbols; this side keeps text), and
/// three differences of vocabulary are DESIGN, applied in `stream`
/// below rather than reported:
///
///   - this lexer returns `prefix:local` as ONE `.name`; CL emits
///     name, `:`, name. The normaliser splits at the colon.
///   - comments are trivia here and `:comment` tokens there; lifted.
///   - `tokenize()` throws at the first lexical error and the tokens
///     scanned before it are lost; for a failing expression only the
///     error POSITION is compared.
///
/// Spans: CL offsets are characters, this lexer's are UTF-16; every
/// pinned expression is BMP, so they coincide.
final class LexerPinnedStreamTests: XCTestCase {

    struct Cell: Equatable, CustomStringConvertible {
        let cls: String
        let start: Int
        let end: Int
        init(_ cls: String, _ start: Int, _ end: Int) {
            self.cls = cls; self.start = start; self.end = end
        }
        var description: String { "\(cls) \(start)-\(end)" }
    }

    /// This lexer's stream in the shared vocabulary.
    func stream(_ source: String) -> [Cell] {
        var lexer = XPathLexer(source)
        var cells: [Cell] = []
        do {
            for token in try lexer.tokenize() {
                for trivia in token.leadingTrivia where trivia.kind == .comment {
                    cells.append(Cell("comment", trivia.span.start, trivia.span.end))
                }
                let s = token.span.start, e = token.span.end
                switch token.kind {
                case .endOfInput:
                    break
                case .name(let name) where name.hasPrefix("Q{"):
                    cells.append(Cell("uriname", s, e))
                case .name(let name):
                    // CL: name, `:`, name — split the fused QName.
                    let parts = name.split(separator: ":", omittingEmptySubsequences: false)
                    var at = s
                    for (i, part) in parts.enumerated() {
                        if i > 0 { cells.append(Cell("punct", at, at + 1)); at += 1 }
                        cells.append(Cell("name", at, at + part.count)); at += part.count
                    }
                case .variable:
                    cells.append(Cell("variable", s, e))
                case .integerLiteral, .decimalLiteral, .doubleLiteral:
                    cells.append(Cell("number", s, e))
                case .stringLiteral:
                    cells.append(Cell("string", s, e))
                case .punctuation(let p):
                    cells.append(Cell(p == "." ? "dot" : "punct", s, e))
                }
            }
        } catch let diagnostic as ParseDiagnostic {
            return [Cell("error", diagnostic.span.start, diagnostic.span.start)]
        } catch {
            return [Cell("error", -1, -1)]
        }
        return cells
    }

    /// CL's streams, guard 50's pins (class, start, end). An expression
    /// CL fails on is pinned as the error position alone.
    static let pinned: [(String, [Cell])] = [
        ("( ) [ ] { } .. @ , ? # := :: :",
         [Cell("punct", 0, 1), Cell("punct", 2, 3), Cell("punct", 4, 5), Cell("punct", 6, 7),
          Cell("punct", 8, 9), Cell("punct", 10, 11), Cell("punct", 12, 14), Cell("punct", 15, 16),
          Cell("punct", 17, 18), Cell("punct", 19, 20), Cell("punct", 21, 22), Cell("punct", 23, 25),
          Cell("punct", 26, 28), Cell("punct", 29, 30)]),
        ("$Q{ urn:x }a $p:b $c",
         [Cell("variable", 0, 12), Cell("variable", 13, 17), Cell("variable", 18, 20)]),
        ("Q{ urn:x }* Q{urn:y}local élan ns:élan _a-b.c9",
         [Cell("uriname", 0, 11), Cell("uriname", 12, 25), Cell("name", 26, 30), Cell("name", 31, 33),
          Cell("punct", 33, 34), Cell("name", 34, 38), Cell("name", 39, 46)]),
        ("\"a\"\"b\" 'It''s' '' \"\"",
         [Cell("string", 0, 6), Cell("string", 7, 14), Cell("string", 15, 17), Cell("string", 18, 20)]),
        ("1.5e3 .5E-2 1.e5 42 1.25 1. . .5 007",
         [Cell("number", 0, 5), Cell("number", 6, 11), Cell("number", 12, 16), Cell("number", 17, 19),
          Cell("number", 20, 24), Cell("number", 25, 27), Cell("dot", 28, 29), Cell("number", 30, 32),
          Cell("number", 33, 36)]),
        ("// / || | => != ! << >> <= < >= > + - = *",
         [Cell("punct", 0, 2), Cell("punct", 3, 4), Cell("punct", 5, 7), Cell("punct", 8, 9),
          Cell("punct", 10, 12), Cell("punct", 13, 15), Cell("punct", 16, 17), Cell("punct", 18, 20),
          Cell("punct", 21, 23), Cell("punct", 24, 26), Cell("punct", 27, 28), Cell("punct", 29, 31),
          Cell("punct", 32, 33), Cell("punct", 34, 35), Cell("punct", 36, 37), Cell("punct", 38, 39),
          Cell("punct", 40, 41)]),
        ("a/* /* a * b (*) [*] $m?* xs:integer? * 2 a,* 1 to * div *",
         [Cell("name", 0, 1), Cell("punct", 1, 2), Cell("punct", 2, 3), Cell("punct", 4, 5),
          Cell("punct", 5, 6), Cell("name", 7, 8), Cell("punct", 9, 10), Cell("name", 11, 12),
          Cell("punct", 13, 14), Cell("punct", 14, 15), Cell("punct", 15, 16), Cell("punct", 17, 18),
          Cell("punct", 18, 19), Cell("punct", 19, 20), Cell("variable", 21, 23), Cell("punct", 23, 24),
          Cell("punct", 24, 25), Cell("name", 26, 28), Cell("punct", 28, 29), Cell("name", 29, 36),
          Cell("punct", 36, 37), Cell("punct", 38, 39), Cell("number", 40, 41), Cell("name", 42, 43),
          Cell("punct", 43, 44), Cell("punct", 44, 45), Cell("number", 46, 47), Cell("name", 48, 50),
          Cell("punct", 51, 52), Cell("name", 53, 56), Cell("punct", 57, 58)]),
        ("(: c :) 1", [Cell("comment", 0, 7), Cell("number", 8, 9)]),
        (" (: c :) 1", [Cell("comment", 1, 8), Cell("number", 9, 10)]),
        ("a (: outer (: inner :) still :) b",
         [Cell("name", 0, 1), Cell("comment", 2, 31), Cell("name", 32, 33)]),
        ("a\tb\nc\r d", [Cell("name", 0, 1), Cell("name", 2, 3), Cell("name", 4, 5), Cell("name", 7, 8)]),
        // A form feed is not XML S (XPath A.2.4.1 → XML [3]).
        ("a\u{0C}b", [Cell("error", 1, 1)]),
        // U+0661 ARABIC-INDIC DIGIT ONE is an NCName: XML [4] reaches
        // #x37F-#x1FFF. XPath's Digits are [0-9].
        ("١", [Cell("name", 0, 1)]),
        ("1١", [Cell("number", 0, 1), Cell("name", 1, 2)]),
        ("foo#3 map{'a':1} array{1,2} a[.=1] @x/..//y",
         [Cell("name", 0, 3), Cell("punct", 3, 4), Cell("number", 4, 5), Cell("name", 6, 9),
          Cell("punct", 9, 10), Cell("string", 10, 13), Cell("punct", 13, 14), Cell("number", 14, 15),
          Cell("punct", 15, 16), Cell("name", 17, 22), Cell("punct", 22, 23), Cell("number", 23, 24),
          Cell("punct", 24, 25), Cell("number", 25, 26), Cell("punct", 26, 27), Cell("name", 28, 29),
          Cell("punct", 29, 30), Cell("dot", 30, 31), Cell("punct", 31, 32), Cell("number", 32, 33),
          Cell("punct", 33, 34), Cell("punct", 35, 36), Cell("name", 36, 37), Cell("punct", 37, 38),
          Cell("punct", 38, 40), Cell("punct", 40, 42), Cell("name", 42, 43)]),
        ("'abc", [Cell("error", 0, 0)]),
        ("a`b", [Cell("error", 1, 1)]),
        ("", []),
        ("   ", []),
        ("1.5.3 1..2 a..b",
         [Cell("number", 0, 3), Cell("number", 3, 5), Cell("number", 6, 8), Cell("number", 8, 10),
          Cell("name", 11, 15)]),
        ("(: unterminated", [Cell("error", 0, 0)]),
        ("$Q{urn:x}",
         [Cell("variable", 0, 2), Cell("punct", 2, 3), Cell("name", 3, 6), Cell("punct", 6, 7),
          Cell("name", 7, 8), Cell("punct", 8, 9)]),
        ("Q{urn:x}",
         [Cell("name", 0, 1), Cell("punct", 1, 2), Cell("name", 2, 5), Cell("punct", 5, 6),
          Cell("name", 6, 7), Cell("punct", 7, 8)]),
        ("Q{u{v}x",
         [Cell("name", 0, 1), Cell("punct", 1, 2), Cell("name", 2, 3), Cell("punct", 3, 4),
          Cell("name", 4, 5), Cell("punct", 5, 6), Cell("name", 6, 7)]),
    ]

    func testPinnedStreamsAgree() {
        var disagreements: [String] = []
        for (source, expected) in Self.pinned {
            let got = stream(source)
            if got != expected {
                disagreements.append("\(source.debugDescription)\n    CL:    \(expected)\n    Swift: \(got)")
            }
        }
        XCTAssertTrue(disagreements.isEmpty,
                      "\(disagreements.count) of \(Self.pinned.count) pinned streams differ:\n"
                      + disagreements.joined(separator: "\n"))
    }
}
