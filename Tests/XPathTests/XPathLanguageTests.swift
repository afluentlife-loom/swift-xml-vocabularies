import XCTest
import XDM
import XPath
import XQuery
import XQueryParser

/// plan-0051 S1: the public XPath 4.0 entry point. One value, XPathLanguage,
/// selects the grammar, the static context's functions and the regex
/// dialect together; 3.1 is the default and a 3.1 host keeps what it had.
final class XPathLanguageTests: XCTestCase {

    private func strings(_ s: XDMSequence) -> [String] { s.map(\.stringValue) }

    private func code(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// A 3.1 host sets nothing: the environment is 3.1's, its functions F&O
    /// 3.1's, its regexes 3.1's — as before plan-0051.
    func testA31HostIsUnchanged() throws {
        let env = XPathEnvironment()
        XCTAssertEqual(env.language, .xpath31)
        XCTAssertTrue(env.functions === FunctionSpace.builtins)
        XCTAssertEqual(env.regexDialect, .maximal)
        XCTAssertEqual(XPathLanguage.xpath31.mode, .xpath)

        // the 3.1 route through the hand-written parser is untouched
        let q = try XPathQuery.compile("string-join(for $i in 1 to 3 return string($i), '-')")
        XCTAssertEqual(strings(try q.evaluate(contextItem: nil)), ["1-2-3"])

        // text compiled as 3.1 (the default) is 3.1: 4.0's syntax is a
        // syntax error, 4.0's functions are not in its static context, its
        // regexes have no word boundary
        XCTAssertEqual(code { try XPathExpression.compile("(1, 2) -> count(.)") }, "XPST0003")
        XCTAssertEqual(code { try XPathExpression.compile("graphemes('ab')") }, "XPST0017")
        let e = try XPathExpression.compile("matches('a b', '\\ba')")
        XCTAssertEqual(e.language, .xpath31)
        XCTAssertNotNil(code { try e.evaluate(XPathEnvironment()) }, "\\b is no 3.1 escape")
        XCTAssertEqual(strings(try XPathExpression.compile("sum((1 to 4)[. mod 2 = 0])").evaluate(XPathEnvironment())), ["6"])
    }

    /// The 4.0 value selects all three parts together, on the environment
    /// and on a compiled expression.
    func testThe40ValueSelectsAllThree() throws {
        XCTAssertTrue(XPathLanguage.xpath40.functions === FunctionSpace.builtins40)
        XCTAssertEqual(XPathLanguage.xpath40.regexDialect, .xpath40)
        XCTAssertEqual(XPathLanguage.xpath40.mode, .xpath40)

        var env = XPathEnvironment()
        env.language = .xpath40
        XCTAssertTrue(env.functions === FunctionSpace.builtins40)
        XCTAssertEqual(env.regexDialect, .xpath40)
        env.language = .xpath31
        XCTAssertTrue(env.functions === FunctionSpace.builtins)
        XCTAssertEqual(env.regexDialect, .maximal)
        let made = XPathEnvironment(language: .xpath40)
        XCTAssertTrue(made.functions === FunctionSpace.builtins40)
        XCTAssertEqual(made.regexDialect, .xpath40)

        // grammar: the pipeline and keyword arguments
        let pipe = try XPathExpression.compile("(1 to 5) -> sum(.)", language: .xpath40)
        XCTAssertEqual(strings(try pipe.evaluate(XPathEnvironment())), ["15"])
        // functions: F&O 4.0's, from a 3.1 environment, which the expression
        // runs in its own language
        let g = try XPathExpression.compile("count(graphemes('e\u{301}x'))", language: .xpath40)
        XCTAssertEqual(strings(try g.evaluate(XPathEnvironment())), ["2"])
        let kw = try XPathExpression.compile("round(2.5, mode := 'half-to-floor')", language: .xpath40)
        XCTAssertEqual(strings(try kw.evaluate(XPathEnvironment())), ["2"])
        // regexes: a word boundary
        let re = try XPathExpression.compile("matches('a b', '\\bb')", language: .xpath40)
        XCTAssertEqual(strings(try re.evaluate(XPathEnvironment())), ["true"])
        // 4.0 bindings and the node comparisons
        let fm = try XPathExpression.compile("string-join(for member $m in [1, (2, 3)] return string(count($m)), ',')",
                                             language: .xpath40)
        XCTAssertEqual(strings(try fm.evaluate(XPathEnvironment())), ["1,2"])
        // the host's namespaces
        let ns = try XPathExpression.compile("p:f", language: .xpath40, namespaces: [("p", "urn:p")])
        XCTAssertEqual(ns.language, .xpath40)
    }
}
