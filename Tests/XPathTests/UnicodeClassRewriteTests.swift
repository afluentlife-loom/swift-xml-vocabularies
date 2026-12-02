import XCTest
@testable import XPath
@testable import XDM

/// `\p{…}`, `\P{…}`, `\d` and `\w` answer from the environment's
/// `UnicodeDatabase` (UnicodeClassRewrite), in every place an escape can
/// stand, at two versions.
final class UnicodeClassRewriteTests: XCTestCase {
    let older = try! UnicodeDatabase.forVersion("9.0.0")

    private func matches(_ input: String, _ pattern: String, _ flags: String = "",
                         _ unicode: UnicodeDatabase = .shipped) throws -> Bool {
        var env = XPathEnvironment()
        env.unicode = unicode
        env.variables = ["in": [.atomic(.string(input))], "re": [.atomic(.string(pattern))],
                         "fl": [.atomic(.string(flags))]]
        let result = try XPathEvaluator.eval(try XPathParser.parse("matches($in, $re, $fl)"), env)
        return try result.effectiveBooleanValue()
    }

    private func code(_ body: () throws -> Bool) -> String? {
        do { _ = try body(); return nil } catch { return (error as? XDMError)?.code.value }
    }

    /// U+11A00 ZANABAZAR SQUARE LETTER A, assigned in 10.0: a letter at
    /// 15.1.0, Cn at 9.0.0 — in each place an escape can stand.
    func testACategoryIsTheDatabasesInEveryPosition() throws {
        let zanabazar = "\u{11A00}"
        for (pattern, atFifteen) in [("^\\p{L}$", true), ("^\\P{L}$", false),
                                     ("^[\\p{L}]$", true), ("^[^\\p{L}]$", false),
                                     ("^[\\P{L}]$", false), ("^[x\\p{Lo}y]$", true),
                                     ("^\\p{Cn}$", false), ("^\\w$", true), ("^\\W$", false),
                                     ("^[\\p{L}-[\\p{Lu}]]$", true), ("^\\p{L}{1}$", true)] {
            XCTAssertEqual(try matches(zanabazar, pattern), atFifteen, "\(pattern) at 15.1.0")
            XCTAssertEqual(try matches(zanabazar, pattern, "", older), !atFifteen, "\(pattern) at 9.0.0")
        }
        // Latin agrees at both
        for database in [UnicodeDatabase.shipped, older] {
            XCTAssertTrue(try matches("Ab9", "^\\p{Lu}\\p{Ll}\\d$", "", database))
            XCTAssertFalse(try matches("_", "\\w", "", database))      // Pc is not a word character
            XCTAssertTrue(try matches("\u{301}", "^\\p{Mn}$", "", database))
        }
    }

    /// The class metacharacters a category holds, written back as escapes.
    func testMetacharactersInsideABodyStayLiteral() throws {
        XCTAssertTrue(try matches("-", "^\\p{Pd}$"))
        XCTAssertTrue(try matches("[", "^\\p{Ps}$"))
        XCTAssertTrue(try matches("]", "^[\\p{Pe}]$"))
        XCTAssertTrue(try matches("\\", "^\\p{Po}$"))
        XCTAssertTrue(try matches("^", "^\\p{Sk}$"))
        XCTAssertTrue(try matches("\t", "^\\p{Cc}$"))
        XCTAssertTrue(try matches(" ", "^\\p{Zs}$"))
        XCTAssertFalse(try matches("a", "^\\p{Zs}$"))
    }

    /// x strips whitespace before the rewrite, so a space the rewrite
    /// writes into a body (Zs) survives.
    func testTheXFlag() throws {
        XCTAssertTrue(try matches(" ", "^ \\p{Zs} $", "x"))
        XCTAssertTrue(try matches("a b", "^a [ ] b$", "x"))
        XCTAssertTrue(try matches("a", "^\\p{ L l }$", "x"))         // the name's spaces go too
        XCTAssertFalse(try matches("\u{11A00}", "^\\p{ L }$", "x", older))
    }

    /// A block is the database's: one added after 9.0.0 is refused there.
    func testBlocksAreTheDatabases() throws {
        XCTAssertTrue(try matches("\u{11A00}", "^\\p{IsZanabazarSquare}$"))
        XCTAssertEqual(code { try self.matches("\u{11A00}", "\\p{IsZanabazarSquare}", "", self.older) }, "FORX0002")
        // XSD 1.0's names for renamed blocks, at either version
        for database in [UnicodeDatabase.shipped, older] {
            XCTAssertTrue(try matches("\u{3B1}", "^\\p{IsGreek}$", "", database))
            XCTAssertTrue(try matches("\u{F0000}", "^\\p{IsPrivateUse}$", "", database))
            XCTAssertTrue(try matches("\u{20D0}", "^\\p{IsCombiningMarksforSymbols}$", "", database))
            XCTAssertTrue(try matches("é", "^\\p{IsLatin-1Supplement}$", "", database))
        }
        XCTAssertEqual(code { try self.matches("a", "\\p{IsNoSuchBlock}") }, "FORX0002")
        XCTAssertEqual(code { try self.matches("a", "\\p{Lx}") }, "FORX0002")
    }

    /// What is left to heddle: a range end inside a class is still refused,
    /// and the q and i flags see the pattern as written.
    func testWhatIsLeftToHeddle() throws {
        XCTAssertEqual(code { try self.matches("a", "[a-\\p{L}]") }, "FORX0002")
        // heddle reads `[\p{L}-z]` as the escape, `-` and `z`; left as
        // written, the escape answers at heddle's own version (booked)
        XCTAssertTrue(try matches("\u{11A00}", "^[\\p{L}-z]$", "", older))
        XCTAssertTrue(try matches("\\p{L}", "\\p{L}", "q"))
        XCTAssertTrue(try matches("A", "^\\p{Lu}$", "i"))
    }
}
