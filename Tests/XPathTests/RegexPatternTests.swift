import XCTest
import XDM
@testable import XPath

/// The rules this suite checks were each earned by a conformance
/// failure in the CL engine. They are here so the port starts from the
/// answer rather than rediscovering it — and so the DIALECT bugs, which
/// the language does not protect against, cannot recur silently.
final class RegexPatternTests: XCTestCase {

    private func matches(_ input: String, _ pattern: String,
                         flags: String? = nil,
                         dialect: XPathRegex.Dialect = .maximal) throws -> Bool {
        let compiled = try XPathRegex.compile(pattern: pattern,
                                              flags: try XPathRegex.Flags(parsing: flags),
                                              dialect: dialect)
        return try compiled.isMatch(in: input)
    }

    private func refuses(_ pattern: String, _ code: ErrorCode = .FORX0002,
                         dialect: XPathRegex.Dialect = .maximal) -> Bool {
        do {
            _ = try XPathRegex.compile(pattern: pattern, dialect: dialect)
            return false
        } catch let error as XDMError {
            return error.code == code
        } catch { return false }
    }

    /// THE DIALECT TESTS. ICU answers all four of these differently
    /// from XPath, so passing them proves the translation happened.
    func testXSDSemanticsNotICUs() throws {
        XCTAssertFalse(try matches("_", "^\\w$"), "XSD \\w excludes _ (it is \\p{Pc}); ICU includes it")
        XCTAssertTrue(try matches("a", "^\\w$"))
        XCTAssertTrue(try matches("_", "^\\W$"))
        XCTAssertFalse(try matches("\u{00A0}", "^\\s$"), "XSD \\s is exactly [ \\t\\n\\r]; ICU's is wider")
        XCTAssertTrue(try matches(" ", "^\\s$"))
        // The idiom that made this matter: an identifier class.
        XCTAssertFalse(try matches("first_last@x.cz", "^[\\w\\-\\.]+@.*$"))
        XCTAssertTrue(try matches("first.last@x.cz", "^[\\w\\-\\.]+@.*$"))
    }

    /// A complement escape inside a class cannot be inlined; the class
    /// is rewritten as an alternation because a class matches exactly
    /// one character.
    func testComplementEscapesInsideClasses() throws {
        XCTAssertTrue(try matches("a", "^[\\w]$"))
        XCTAssertFalse(try matches("_", "^[\\w]$"))
        XCTAssertFalse(try matches("x", "^[^\\w]$"))
        XCTAssertTrue(try matches(".", "^[^\\w]$"))
        XCTAssertTrue(try matches("5", "^[a-z\\d]$"))
    }

    /// \i and \c are the XML NameStartChar / NameChar productions, not
    /// \p{L}.
    func testXMLNameClasses() throws {
        XCTAssertTrue(try matches("A", "^[\\i]$"))
        XCTAssertTrue(try matches("_", "^[\\i]$"))
        XCTAssertFalse(try matches("1", "^[\\i]$"))
        XCTAssertTrue(try matches("1", "^[\\c]$"))
    }

    /// Escapes XPath does not have must be REFUSED, not read as the
    /// bare character. A whitelist refuses the ones nobody thought of.
    func testForeignEscapesRefused() {
        for pattern in ["\\u0041", "\\x41", "\\o", "a\\Z", "\\Ab", "\\bx", "\\By", "\\"] {
            XCTAssertTrue(refuses(pattern), "\(pattern) must be FORX0002")
        }
    }

    /// One rule covering forward references, self references and every
    /// octal escape.
    func testBackreferencesMustNameAClosedGroup() throws {
        XCTAssertTrue(refuses("\\1(abc)"), "forward reference")
        XCTAssertTrue(refuses("(a\\1?)"), "self reference")
        XCTAssertTrue(refuses("(foo)(\\077)"), "octal is not an escape XPath has")
        XCTAssertTrue(try matches("aa", "^(a)\\1$"))
        // \176 with two groups is backref 1 then the literals "76".
        XCTAssertTrue(try matches("foofoo76", "^(foo)(\\176)$"))
    }

    func testMalformedPatternsRefused() {
        for pattern in ["?a", "+a", "*a", "{1}a", "a{2,1}", "(ab){2,0}", "((a)", "(a))",
                        "[", "a[]b", "[a-f-[]]", "[>-=]", "[a-;]", "a[b-a]",
                        "[a-\\d]", "[f-\\p{Lu}]", "[a[:xyz:]", "(?r:foo)", "(?+i:foo)",
                        "\\p{Is}", "\\p{klsak}"] {
            XCTAssertTrue(refuses(pattern), "\(pattern) must be FORX0002")
        }
    }

    /// Things that LOOK malformed and are not.
    func testValidPatternsAccepted() throws {
        XCTAssertTrue(try matches("a-", "^[a-]*$"), "a trailing hyphen is a literal")
        XCTAssertTrue(try matches("abc", "^(?:a)(b)(c)$"))
        XCTAssertTrue(try matches("]", "^[\\]]$"))
        XCTAssertTrue(try matches("ab", "^a{1,2}b?$"))
        XCTAssertTrue(try matches("aab", "^a{2,}b$"))
    }

    /// The dialect tier: (?:…) is XPath 3.0. Default is the maximum.
    func testDialectTier() throws {
        XCTAssertTrue(try matches("ab", "^(?:a)b$"), "allowed by default")
        XCTAssertTrue(refuses("^(?:a)b$", .FORX0002, dialect: .xpath20),
                      "(?: does not exist in XPath 2.0")
        XCTAssertTrue(try matches("ab", "^ab$", dialect: .xpath20),
                      "the restriction is only the one feature")
    }

    /// x mode removes whitespace BEFORE parsing, including after a
    /// backslash — XPath has no `\ ` escape for it to have been.
    func testExtendedFlagBindsAcrossRemovedWhitespace() throws {
        XCTAssertTrue(try matches("hello world", "hello\\ sworld", flags: "x"))
    }

    func testUnknownFlagIsFORX0001() {
        XCTAssertThrowsError(try XPathRegex.Flags(parsing: "z")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORX0001)
        }
    }
}
