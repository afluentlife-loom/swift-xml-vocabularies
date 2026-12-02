import XCTest
import XDM
@testable import XPath

/// `fn:base-uri`, `fn:resolve-uri`, `fn:static-base-uri`, `fn:lang` —
/// and the implicit `xml` namespace they all needed first.
final class BaseURITests: XCTestCase {

    private let xml = """
    <d xml:base="http://example.com/a/" xml:lang="en">
      <p xml:base="b/"><q/></p><r/>
    </d>
    """

    private func string(_ source: String, on document: String? = nil) throws -> String {
        let tree = try XMLLoader.load(string: document ?? xml)
        var env = XPathEnvironment(contextItem: .node(tree))
        env.staticBaseURI = "http://static.example/sheet.xsl"
        return try XPathEvaluator.eval(try XPathParser.parse(source), env)
            .map(\.stringValue).joined(separator: ",")
    }

    func testTheXMLPrefixIsBoundWithoutBeingDeclared() throws {
        // XML Names §3. The parser reports no mapping for `xml` because
        // there is no declaration to report, so xml:base and xml:lang
        // arrived in NO namespace — and a query for `@xml:lang`, which
        // the XPath side resolves to the real URI, matched nothing.
        // Silently.
        XCTAssertEqual(try string("//d/@xml:lang"), "en")
    }

    func testBaseURIResolvesTheXMLBaseChain() throws {
        // `b/` is relative to the `xml:base` above it, so the values
        // are resolved from the TOP down; resolving while walking up
        // would apply them backwards.
        XCTAssertEqual(try string("base-uri(//q)"), "http://example.com/a/b/")
        XCTAssertEqual(try string("base-uri(//r)"), "http://example.com/a/")
    }

    func testADocumentFromAStringHasNoBaseURI() throws {
        // The empty SEQUENCE, not an empty URI — which would compare
        // equal to another empty URI and read as agreement.
        XCTAssertEqual(try string("base-uri(/)", on: "<d/>"), "")
        XCTAssertEqual(try string("count(base-uri(/))", on: "<d/>"), "0")
    }

    func testResolveURI() throws {
        XCTAssertEqual(try string("resolve-uri('x.html','http://e.com/dir/page')"),
                       "http://e.com/dir/x.html")
        XCTAssertEqual(try string("resolve-uri('../up','http://e.com/a/b/c')"),
                       "http://e.com/a/up")
        // Already absolute: the base is irrelevant rather than required.
        XCTAssertEqual(try string("resolve-uri('http://other/x','http://e.com/')"),
                       "http://other/x")
    }

    func testResolveURIDefaultsToTheStaticBaseURI() throws {
        XCTAssertEqual(try string("resolve-uri('x.html')"), "http://static.example/x.html")
        XCTAssertEqual(try string("static-base-uri()"), "http://static.example/sheet.xsl")
    }

    func testLangMatchesASubtag() throws {
        // `lang("en")` is true for `en-AU`: that prefix rule is the
        // whole point of the function and what an equality test gets
        // wrong.
        XCTAssertEqual(try string("lang('en', //q)"), "true")
        XCTAssertEqual(try string("lang('EN', //q)"), "true")
        XCTAssertEqual(try string("lang('fr', //q)"), "false")
        XCTAssertEqual(
            try string("lang('en', //q)",
                       on: "<d xml:lang='en-AU'><p><q/></p></d>"), "true")
        XCTAssertEqual(try string("lang('en', //q)", on: "<d><p><q/></p></d>"), "false")
    }
}
