import XCTest
import XDM
@testable import XPath
import XSLT

/// plan-0026 S4: Serialization 3.1's undeclare-prefixes — "no", the
/// default, writes no prefix undeclaration; "yes" with XML 1.1 does.
final class UndeclarePrefixesTests: XCTestCase {

    private func serialize(_ undeclare: Bool) throws -> String {
        let doc = try XMLLoader.load(string: "<?xml version='1.1'?><p:a xmlns:p='urn:p'><b xmlns:p=''/></p:a>")
        var env = XPathEnvironment(contextItem: .node(doc))
        env.serializer = Serializer.xpathSerializer
        let source = "serialize(., map{'method': 'xml', 'version': '1.1', 'undeclare-prefixes': \(undeclare)()})"
        return try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue).joined()
    }

    func testNoUndeclarationByDefault() throws {
        XCTAssertFalse(try serialize(false).contains("xmlns:p=\"\""))
    }

    func testUndeclarationWhenAsked() throws {
        XCTAssertTrue(try serialize(true).contains("xmlns:p=\"\""))
    }

    /// plan-0033: indent (plan-0028) and undeclare-prefixes (plan-0026)
    /// met in one writeXML signature at the merge; both hold together.
    /// Through the tree serializer's own door: fn:serialize does not read
    /// indent and xsl:output does not read undeclare-prefixes (yet).
    func testUndeclarationAndIndentTogether() throws {
        let doc = try XMLLoader.load(string: "<?xml version='1.1'?><p:a xmlns:p='urn:p'><b xmlns:p=''/></p:a>")
        func serialize(_ undeclare: Bool) throws -> String {
            var parameters = SerializationParameters(omitXMLDeclaration: true, version: "1.1")
            parameters.indent = true
            parameters.undeclarePrefixes = undeclare
            return try Serializer.serialize(doc, parameters: parameters)
        }
        XCTAssertEqual(try serialize(true), "<p:a xmlns:p=\"urn:p\">\n  <b xmlns:p=\"\"/>\n</p:a>")
        XCTAssertEqual(try serialize(false), "<p:a xmlns:p=\"urn:p\">\n  <b/>\n</p:a>")
    }
}
