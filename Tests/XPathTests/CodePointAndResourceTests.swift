import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: string-length counts code points, normalize-space only
/// XML's whitespace, and a text resource's external encoding decides it
/// (utf-16 by its mark), with an unknown $encoding still FOUT1190.
final class CodePointAndResourceTests: XCTestCase {

    private func string(_ source: String, _ env: XPathEnvironment = XPathEnvironment()) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined(separator: " ")
    }

    func testStringLengthCountsCodePoints() throws {
        XCTAssertEqual(try string("string-length(codepoints-to-string((13, 10)))"), "2")
        XCTAssertEqual(try string("string-length('e' || codepoints-to-string(769))"), "2")
    }

    func testNormalizeSpaceTakesOnlyXMLWhitespace() throws {
        XCTAssertEqual(try string("string-to-codepoints(normalize-space(codepoints-to-string((160, 97, 8232))))"), "160 97 8232")
        XCTAssertEqual(try string("normalize-space(codepoints-to-string((9, 97, 13, 10, 98, 32)))"), "a b")
    }

    func testExternalEncodingDecides() throws {
        var env = XPathEnvironment()
        env.staticBaseURI = "http://x/"
        env.textResources = { uri in
            switch uri {
            case "http://x/latin1": return TextResource(bytes: [0x68, 0xA0, 0x69], encoding: "iso-8859-1")
            case "http://x/le": return TextResource(bytes: [0xFF, 0xFE, 0x68, 0, 0x69, 0], encoding: "utf-16")
            default: return nil
            }
        }
        XCTAssertEqual(try string("string-to-codepoints(unparsed-text('latin1'))", env), "104 160 105")
        XCTAssertEqual(try string("unparsed-text('le')", env), "hi")
        XCTAssertThrowsError(try string("unparsed-text('latin1', '123')", env)) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FOUT1190)
        }
    }
}
