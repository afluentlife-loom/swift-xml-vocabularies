import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// A step with no axis takes the attribute axis for an attribute() test and
/// the namespace axis for namespace-node() (XPath 3.1 §3.3.5); a typed kind
/// test checks the annotation; and doc() of the source's own URI is the
/// source (F&O 3.1 §14.6.1). plan-0028 S3.
final class ImplicitAxisTests: XCTestCase {

    private func eval(_ expression: String) throws -> String {
        let document = try XMLLoader.load(string: "<doc a='1' b='2' xmlns:p='urn:p'><e/></doc>")
        var env = XPathEnvironment(contextItem: .node(document.children[0]))
        env.staticNamespaces = ["xs": "http://www.w3.org/2001/XMLSchema"]
        let ir = try XPathParser.parse(expression, namespaces: env.staticNamespaces)
        return try XPathEvaluator.eval(ir, env).map(\.stringValue).joined(separator: " ")
    }

    func testTheNodeTestChoosesTheAxis() throws {
        XCTAssertEqual(try eval("count(attribute())"), "2")
        XCTAssertEqual(try eval("string(attribute(b))"), "2")
        XCTAssertEqual(try eval("namespace-node()[name() = 'p'] => string()"), "urn:p")
        XCTAssertEqual(try eval("count(element())"), "1")
    }

    func testATypedKindTestChecksTheAnnotation() throws {
        XCTAssertEqual(try eval("count(attribute(*, xs:untypedAtomic))"), "2")
        XCTAssertEqual(try eval("count(attribute(*, xs:ID))"), "0")
        XCTAssertEqual(try eval("count(element(*, xs:untyped))"), "1")
    }

    func testDocOfTheSourceURIIsTheSource() throws {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/"><out><xsl:value-of select="doc(document-uri(/)) is /"/></out></xsl:template>
            </xsl:stylesheet>
            """)
        var transformer = Transformer(compiled)
        transformer.documents = { _ in "<d/>" }
        let source = try XMLLoader.load(string: "<d/>")
        source.documentURI = "file:///s/d.xml"
        XCTAssertTrue(Serializer.serialize(try transformer.run(on: source), method: .xml)
            .hasSuffix("<out>true</out>"))
    }
}
