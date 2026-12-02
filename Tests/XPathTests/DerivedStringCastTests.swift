import XCTest
@testable import XPath
@testable import XDM

/// Casting to the string-derived built-in types (XSD 1.1 Part 2 §3.4):
/// the type's whiteSpace facet, then its lexical space. Until 2026-10-18
/// every string cast to every one of them — `'' castable as xs:NCName` was
/// true — which the RELAX NG port's XSD library, asking castable, met as
/// spectest case 383.
final class DerivedStringCastTests: XCTestCase {

    private func eval(_ expression: String) throws -> String {
        let ir = try XPathParser.parse(expression)
        return try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: nil)).map(\.stringValue).joined(separator: "|")
    }

    func testTheLexicalSpaceIsEnforced() throws {
        for (expression, expected) in [
            ("'' castable as xs:NCName", "false"),
            ("'#any' castable as xs:NCName", "false"),
            ("'a:b' castable as xs:NCName", "false"),
            ("'a:b' castable as xs:Name", "true"),
            ("'1a' castable as xs:Name", "false"),
            ("'1a' castable as xs:NMTOKEN", "true"),
            ("'a b' castable as xs:NMTOKEN", "false"),
            ("'x' castable as xs:ID", "true"),
            ("'en-GB' castable as xs:language", "true"),
            ("'english-x' castable as xs:language", "true"),
            ("'toolonglanguage' castable as xs:language", "false"),
            ("'a b' castable as xs:token", "true"),
            // XPath 3.1 §3.14.2: a list type is a cast target
            ("'a #b' castable as xs:NMTOKENS", "false"),
            ("' a  b ' castable as xs:NMTOKENS", "true"),
            ("count(' a  b ' cast as xs:IDREFS)", "2"),
        ] {
            XCTAssertEqual(try eval(expression), expected, expression)
        }
    }

    func testTheWhitespaceFacetNormalizesTheValue() throws {
        XCTAssertEqual(try eval("string(xs:NCName('  abc  '))"), "abc")
        XCTAssertEqual(try eval("string(xs:token('  a \t b  '))"), "a b")
        XCTAssertEqual(try eval("string(xs:normalizedString('a\tb'))"), "a b")
    }
}
