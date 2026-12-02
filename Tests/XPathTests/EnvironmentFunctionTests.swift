import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: fn:environment-variable, fn:available-environment-variables
/// and fn:default-language, declared and not implemented until then (23
/// QT3 cases).
final class EnvironmentFunctionTests: XCTestCase {

    private func string(_ source: String, _ env: XPathEnvironment = XPathEnvironment()) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined(separator: " ")
    }

    func testTheHostChoosesTheVariables() throws {
        XCTAssertEqual(try string("count(available-environment-variables())"), "0")
        XCTAssertEqual(try string("empty(environment-variable('PATH'))"), "true")
        var env = XPathEnvironment()
        env.environmentVariables = ["B": "2", "A": "1"]
        XCTAssertEqual(try string("available-environment-variables()", env), "A B")
        XCTAssertEqual(try string("environment-variable('B')", env), "2")
        XCTAssertThrowsError(try string("environment-variable(())")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testTheDefaultLanguageIsALanguage() throws {
        XCTAssertEqual(try string("default-language()"), "en")
        XCTAssertEqual(try string("default-language() instance of xs:language"), "true")
    }
}
