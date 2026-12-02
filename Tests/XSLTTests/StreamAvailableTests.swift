import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// fn:stream-available (XSLT 3.0 §18.1.3): plan-0028 S3.
final class StreamAvailableTests: XCTestCase {

    func testWellFormedAsFarAsTheFirstStartTag() throws {
        let files = ["file:///s/ok.xml": "<?xml version='1.0'?><!-- c --><doc a='1'><unclosed>",
                     "file:///s/none.xml": "<?xml version='1.0'?><!-- no element -->",
                     "file:///s/bad.xml": "<doc a=1>"]
        var env = XPathEnvironment()
        env.staticBaseURI = "file:///s/main.xsl"
        env.textResources = { uri in files[uri].map { TextResource(bytes: Array($0.utf8)) } }
        func available(_ uri: String) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse("stream-available(\(uri))"), env)
                .map(\.stringValue).joined()
        }
        XCTAssertEqual(try available("'ok.xml'"), "true")
        XCTAssertEqual(try available("'none.xml'"), "false")
        XCTAssertEqual(try available("'bad.xml'"), "false")
        XCTAssertEqual(try available("'missing.xml'"), "false")
        XCTAssertEqual(try available("()"), "false")
    }
}
