import XCTest
import XDM
@testable import XPath

/// A host language's bare-named library (plan-0011 S2): XForms calls
/// instance() unprefixed, which XPath alone resolves to fn: and refuses.
final class UnprefixedFunctionNamespaceTests: XCTestCase {
    let host = "urn:test:host-library"

    func space() throws -> FunctionSpace {
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: host, localName: "instance", arity: 0) { _, _ in
            [.atomic(.string("the host's instance"))]
        }
        try builder.register(namespace: host, localName: "avg", arity: 1) { _, _ in
            [.atomic(.string("the host's avg"))]
        }
        return builder.build()
    }

    func value(_ expression: String, _ context: XPathStaticContext) throws -> String {
        try XPathQuery.compile(expression, in: context).evaluate(contextItem: nil)
            .map(\.stringValue).joined(separator: " ")
    }

    func testABareNameIsLookedUpInTheHostNamespaceFirst() throws {
        let context = XPathStaticContext(functions: try space(), unprefixedFunctionNamespaces: [host])
        XCTAssertEqual(try value("instance()", context), "the host's instance")
        // Ahead of fn:, as the CL FormModel's provider claims a bare avg.
        XCTAssertEqual(try value("avg((1, 2))", context), "the host's avg")
        // A name the host lacks is still fn:'s.
        XCTAssertEqual(try value("concat('a', 'b')", context), "ab")
    }

    func testAPrefixedNameIsNeverRedirected() throws {
        let context = XPathStaticContext(functions: try space(), unprefixedFunctionNamespaces: [host])
        XCTAssertEqual(try value("fn:avg((1, 2))", context), "1.5")
        XCTAssertEqual(try value("Q{http://www.w3.org/2005/xpath-functions}avg((1, 2))", context), "1.5")
    }

    func testWithoutTheNamespaceABareNameIsXPathsRule() throws {
        let context = XPathStaticContext(functions: try space())
        XCTAssertEqual(try value("avg((1, 2))", context), "1.5")
        XCTAssertThrowsError(try XPathQuery.compile("instance()", in: context)) { error in
            XCTAssertEqual((error as? XPathStaticError)?.code, "XPST0017")
        }
    }

    func testTheNamespacesArePartOfTheQueryIdentity() throws {
        let functions = try space()
        let plain = try XPathQuery.compile("1", in: XPathStaticContext(functions: functions))
        let hosted = try XPathQuery.compile("1", in: XPathStaticContext(
            functions: functions, unprefixedFunctionNamespaces: [host]))
        XCTAssertNotEqual(plain.id, hosted.id)
    }
}
