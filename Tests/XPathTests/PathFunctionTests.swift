import XCTest
import XDM
@testable import XPath

/// fn:path (F&O 3.1 §14.5.2), the steps the spec's own examples give,
/// over a document and over a parentless element.
final class PathFunctionTests: XCTestCase {

    private func path(_ expression: String, in source: String) throws -> String {
        let document = try XMLLoader.load(string: source)
        return try XPathEvaluator.eval(try XPathParser.parse(expression),
                                       XPathEnvironment(contextItem: .node(document)))
            .map(\.stringValue).joined(separator: " ")
    }

    func testTheSpecExamples() throws {
        let source = """
        <?xml-stylesheet x?><employee xml:id="ID21256" xmlns:p="urn:p"><empnr>E21256</empnr>\
        <first>John</first><p:last>Brown</p:last><!--c-->t</employee>
        """
        XCTAssertEqual(try path("path(/)", in: source), "/")
        XCTAssertEqual(try path("path(/processing-instruction())", in: source),
                       "/processing-instruction(xml-stylesheet)[1]")
        XCTAssertEqual(try path("path(/employee)", in: source), "/Q{}employee[1]")
        XCTAssertEqual(try path("path(/employee/@xml:id)", in: source),
                       "/Q{}employee[1]/@Q{http://www.w3.org/XML/1998/namespace}id")
        XCTAssertEqual(try path("path(//*:last)", in: source), "/Q{}employee[1]/Q{urn:p}last[1]")
        XCTAssertEqual(try path("path(/employee/text())", in: source), "/Q{}employee[1]/text()[1]")
        XCTAssertEqual(try path("path(/employee/comment())", in: source), "/Q{}employee[1]/comment()[1]")
        XCTAssertEqual(try path("path(/employee/namespace::p)", in: source), "/Q{}employee[1]/namespace::p")
        XCTAssertEqual(try path("path(())", in: source), "")
    }

    func testARootThatIsNotADocument() throws {
        let e = TreeNode(kind: .element, name: QName(localName: "e"))
        e.appendChild(TreeNode(kind: .element, name: QName(localName: "f")))
        let f = TreeNode(kind: .element, name: QName(localName: "f"))
        f.addAttribute(TreeNode(kind: .attribute, name: QName(localName: "a"), content: "1"))
        e.appendChild(f)
        let root = "Q{http://www.w3.org/2005/xpath-functions}root()"
        XCTAssertEqual(FunctionLibrary.nodePath(e), root)
        XCTAssertEqual(FunctionLibrary.nodePath(f.attributeNodes[0]), root + "/Q{}f[2]/@a")
    }
}
