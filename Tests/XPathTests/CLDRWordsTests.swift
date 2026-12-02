import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: fn:format-integer's words from CLDR's rules for every
/// language CLDR has them for but English (the CL engine's
/// INT-WORDS-IN-LANGUAGE), the variant chosen by the modifier's detail.
final class CLDRWordsTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testDetailChoosesTheVariant() throws {
        XCTAssertEqual(try string("format-integer(1, 'Ww;o(-er)', 'de')"), "Erster")
        XCTAssertEqual(try string("format-integer(5, 'Ww;o(-o)', 'it') || ';' || format-integer(5, 'Ww;o(-a)', 'it')"), "Quinto;Quinta")
        XCTAssertEqual(try string("format-integer(5, 'Ww;o(%spellout-ordinal-feminine)', 'it')"), "Quinta")
    }

    func testOtherLanguagesUseCLDR() throws {
        XCTAssertEqual(try string("format-integer(2, 'Ww;o', 'fr')"), "Deuxième")
        XCTAssertEqual(try string("format-integer(21, 'w', 'fr')"), "vingt-et-un")
        XCTAssertEqual(try string("format-integer(-3, 'W', 'es')"), "-TRES")
    }

    func testEnglishKeepsItsOwnTableUnlessACodeAsks() throws {
        XCTAssertEqual(try string("format-integer(101, 'w', 'en')"), "one hundred and one")
        XCTAssertEqual(try string("format-integer(101, 'w', 'en-x-sc')"), "one hundred one")
    }

    func testAScalarParseKeepsCombiningSuffixes() {
        XCTAssertEqual(CLDRRBNF.format(6, locale: "gu", ruleSet: "digits-ordinal-masculine"), "6\u{0ACD}\u{0AA0}\u{0ABE}")
    }
}
