import XCTest
import XDM
@testable import XPath

/// fn:matches / replace / tokenize. The expectations here are the ones
/// the CL engine's conformance run settled today, including the two it
/// had wrong for years.
final class RegexFunctionTests: XCTestCase {

    private func eval(_ expression: String) throws -> [Item] {
        let ir = try XPathParser.parse(expression)
        return try XPathEvaluator.eval(ir, XPathEnvironment())
    }

    private func string(_ expression: String) throws -> String {
        try eval(expression).map { item -> String in
            if case .atomic(let value) = item { return value.lexicalForm }
            return ""
        }.joined(separator: "|")
    }

    private func code(_ expression: String) -> ErrorCode? {
        do { _ = try eval(expression); return nil }
        catch let error as XDMError { return error.code }
        catch { return nil }
    }

    func testMatches() throws {
        XCTAssertEqual(try string("matches('abracadabra', 'bra')"), "true")
        XCTAssertEqual(try string("matches('abracadabra', '^a.*a$')"), "true")
        XCTAssertEqual(try string("matches('abracadabra', '^bra')"), "false")
        XCTAssertEqual(try string("matches('ABC', 'abc', 'i')"), "true")
    }

    /// The dialect, through the function rather than the compiler.
    func testMatchesUsesXSDSemantics() throws {
        XCTAssertEqual(try string("matches('_', '^\\w$')"), "false")
        XCTAssertEqual(try string("matches('first_last@x.cz', '^[\\w\\-\\.]+@.*$')"), "false")
        XCTAssertEqual(try string("matches('first.last@x.cz', '^[\\w\\-\\.]+@.*$')"), "true")
    }

    func testReplace() throws {
        XCTAssertEqual(try string("replace('abracadabra', 'bra', '*')"), "a*cada*")
        XCTAssertEqual(try string("replace('abcabc', '(a)(b)', '[$2$1]')"), "[ba]c[ba]c")
    }

    /// A reference to a group that does not exist is a ZERO-LENGTH
    /// string, not the literal text. This is the `#$5#` -> `##` case.
    func testReplaceWithAbsentGroup() throws {
        XCTAssertEqual(try string("replace('abc', '(a)(b)', '[$1][$5]')"), "[a][]c")
    }

    /// The replacement string is checked input, not free text.
    func testReplacementStringIsValidated() {
        XCTAssertEqual(code("replace('abc', '(a)', '$x')"), .FORX0004)
        XCTAssertEqual(code("replace('abc', '(a)', 'ab$')"), .FORX0004)
        XCTAssertEqual(code("replace('abc', '(a)', 'a\\b')"), .FORX0004)
        XCTAssertEqual(code("replace('abc', '(a)', 'ab\\')"), .FORX0004)
        XCTAssertEqual(try string("replace('abc', '(a)', 'a\\$b')"), "a$bbc")
        XCTAssertEqual(try string("replace('abc', '(a)', 'a\\\\b')"), "a\\bbc")
    }

    func testTokenize() throws {
        XCTAssertEqual(try string("tokenize('a,b,c', ',')"), "a|b|c")
        XCTAssertEqual(try string("tokenize('a b  c')"), "a|b|c")
        // The trailing empty token is KEPT — dropping it is the classic
        // split() bug.
        XCTAssertEqual(try string("tokenize('a,', ',')"), "a|")
    }

    /// A pattern matching the empty string cannot partition anything.
    func testZeroLengthMatchIsFORX0003() {
        XCTAssertEqual(code("tokenize('abc', 'x*')"), .FORX0003)
        XCTAssertEqual(code("replace('abc', 'x*', 'y')"), .FORX0003)
    }

    func testBadFlagIsFORX0001() {
        XCTAssertEqual(code("matches('a', 'a', 'z')"), .FORX0001)
    }

    func testBadPatternIsFORX0002() {
        XCTAssertEqual(code("matches('a', '[')"), .FORX0002)
        XCTAssertEqual(code("matches('a', '\\u0041')"), .FORX0002)
    }
}
