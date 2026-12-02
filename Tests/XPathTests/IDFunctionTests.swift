import XCTest
@testable import XPath
@testable import XDM

/// fn:id, fn:element-with-id and fn:idref (F&O 3.1 §14.5) over IDs and
/// IDREFs a DTD declares, through BOTH source loaders: the tree loader
/// (`XMLLoader`) and the scaffold (`ScaffoldLoader`), which marked nothing
/// before 2026-10-21 (#19 L4's leftover).
final class IDFunctionTests: XCTestCase {

    static let xml = """
        <?xml version="1.0"?>
        <!DOCTYPE doc [
          <!ATTLIST e id ID #IMPLIED ref IDREF #IMPLIED refs IDREFS #IMPLIED plain CDATA #IMPLIED>
          <!ATTLIST p:e p:key ID #IMPLIED>
        ]>
        <doc xmlns:p="urn:p">
          <e id="a" refs="b c"/>
          <e id="b" ref="a" plain="c"/>
          <e id="c" refs="a"/>
          <e id="a" ref="c"/>
          <p:e p:key="k"/>
          <f xml:id="x" id="notdeclared"/>
        </doc>
        """

    /// EXPRESSION against the document as each loader builds it — the two
    /// answers must agree, and the one returned.
    private func both(_ expression: String) throws -> String {
        let tree = try XMLLoader.load(string: Self.xml)
        let scaffold = try ScaffoldLoader.load(string: Self.xml)
        func eval(_ root: any XDMNode) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse(expression), XPathEnvironment(contextItem: .node(root)))
                .map(\.stringValue).joined(separator: " ")
        }
        let answers = (try eval(tree), try eval(scaffold.root))
        XCTAssertEqual(answers.0, answers.1, "tree vs scaffold: \(expression)")
        return answers.0
    }

    private func code(_ expression: String) -> String? {
        do { _ = try both(expression); return nil } catch {
            return (error as? XDMError)?.code.value ?? "\(error)"
        }
    }

    func testIDTokenisesAndKeepsDocumentOrder() throws {
        // "c a" is two IDREFs; the result is in document order, not $arg's
        XCTAssertEqual(try both("string-join(id(('c a', 'b'))/@id, ',')"), "a,b,c")
        // the FIRST element of a repeated ID
        XCTAssertEqual(try both("count(id('a')), id('a')/@refs/string()"), "1 b c")
        // tokens that are not NCNames are ignored, as is an unknown ID
        XCTAssertEqual(try both("count(id(('1x', 'zz', '')))"), "0")
    }

    func testWhatIsAnID() throws {
        XCTAssertEqual(try both("local-name(id('x'))"), "f")          // xml:id, no declaration
        XCTAssertEqual(try both("count(id('notdeclared'))"), "0")     // an undeclared @id
        XCTAssertEqual(try both("count(id('k'))"), "1")               // declared by its prefixed name
        XCTAssertEqual(try both("count(id('c', /doc/e[2]))"), "1")    // $node: any node of the document
        XCTAssertEqual(try both("string-join(element-with-id('b c')/@id, ',')"), "b,c")
    }

    func testIDREFFindsTheReferringAttributes() throws {
        XCTAssertEqual(try both("string-join(idref('a')/name(), ',')"), "ref,refs")
        XCTAssertEqual(try both("string-join(idref(('c', ' b '))/../@id, ',')"), "a,a")
        // a CDATA attribute is no IDREF, however it reads
        XCTAssertEqual(try both("count(idref('c')[name() = 'plain'])"), "0")
    }

    func testTheTargetMustBeADocument() throws {
        let element = TreeNode.element("e", attributes: [:], children: [])
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("id('a')"),
                                                    XPathEnvironment(contextItem: .node(element)))) {
            XCTAssertEqual(($0 as? XDMError)?.code.value, "FODC0001")
        }
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("id('a')"),
                                                    XPathEnvironment(contextItem: .atomic(.string("s"))))) {
            XCTAssertEqual(($0 as? XDMError)?.code.value, "XPTY0004")
        }
    }

    func testTheDTDReaderMarksIDsAndIDREFs() {
        let markings = DTDAttributeTypes.markings(in: Data(Self.xml.utf8))
        XCTAssertEqual(markings["e id"], .id)
        XCTAssertEqual(markings["e ref"], .idrefs)
        XCTAssertEqual(markings["e refs"], .idrefs)
        XCTAssertNil(markings["e plain"])
        XCTAssertEqual(markings["p:e p:key"], .id)
    }
}
