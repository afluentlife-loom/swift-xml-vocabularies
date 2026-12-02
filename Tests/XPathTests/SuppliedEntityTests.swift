import XCTest
import os
import XDM
@testable import XPath

/// plan-0026 S4: parse-xml reads a DTD's external general entities through
/// the host's text resources, and only through them.
final class SuppliedEntityTests: XCTestCase {

    private let text = "<!DOCTYPE a [<!ENTITY foo SYSTEM 'e/foo.ent'>]><a>&foo;<!-- &foo; --><![CDATA[&foo;]]></a>"

    private func parse(_ resources: TextResource.Loader?) throws -> XDMSequence {
        var env = XPathEnvironment()
        env.staticBaseURI = "http://h/d/x.xml"
        env.textResources = resources
        env.variables["t"] = [.atomic(.string(text))]
        return try XPathEvaluator.eval(try XPathParser.parse("parse-xml($t)/a"), env)
    }

    func testTheHostSuppliesTheEntity() throws {
        // a TextResource.Loader is @Sendable: the engine may call it from
        // any thread, so what it records is behind a lock, not in a captured
        // var two calls could race on (cl plan-0301)
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let a = try parse { uri in asked.withLock { $0.append(uri) }; return TextResource(bytes: Array("<bar>baz</bar>".utf8)) }
        XCTAssertEqual(asked.withLock { $0 }, ["http://h/d/e/foo.ent"])
        guard case .node(let element)? = a.first else { return XCTFail("no a") }
        XCTAssertEqual(element.children.first?.nodeName?.localName, "bar")
        XCTAssertEqual(element.children.first?.stringValue, "baz")
        // a reference inside a comment or CDATA section is not one
        XCTAssertEqual(element.children.last?.stringValue, "&foo;")
    }

    func testWithoutAHostNothingIsRead() throws {
        guard case .node(let element)? = try parse(nil).first else { return XCTFail("no a") }
        XCTAssertNil(element.children.first { $0.nodeName?.localName == "bar" })
    }
}
