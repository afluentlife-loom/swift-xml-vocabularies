import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// Serialization 3.1 §5: TAB, NL and CR in an attribute value are written
/// as character references, so a reparse keeps them (attribute-value
/// normalization would make them spaces) — by both writers, byte for byte.
/// The W3C suite's normalize-unicode-001..005 assert `@att` round-trips.
final class AttributeWhitespaceTests: XCTestCase {
    static let sheet = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:template match="/"><a att="{'x&#9;y&#10;z&#13;&#13;&#10;w'}">t&#9;u</a></xsl:template>
    </xsl:stylesheet>
    """

    func testTabNewlineAndReturnAreReferencesInAttributesOnly() throws {
        let compiled = try StylesheetCompiler.compile(source: Self.sheet)
        let input = try XMLLoader.load(string: "<d/>")
        let tree = Serializer.serialize(try Transformer(compiled).run(on: input), method: .xml)
        let pieces = Serializer.serialize(try Transformer(compiled).runPieces(on: input), method: .xml)
        XCTAssertTrue(tree.hasSuffix(#"<a att="x&#9;y&#10;z&#13;&#13;&#10;w">t"# + "\t" + "u</a>"), tree)
        XCTAssertEqual(pieces, tree)
        // and the value survives a reparse
        let reparsed = try XMLLoader.load(string: tree)
        let value = try XPathEvaluator.eval(try XPathParser.parse("string(/a/@att)"),
                                            XPathEnvironment(contextItem: .node(reparsed)))
        XCTAssertEqual(value.first?.stringValue.unicodeScalars.map(\.value),
                       "x\ty\nz\r\r\nw".unicodeScalars.map(\.value))
    }
}
