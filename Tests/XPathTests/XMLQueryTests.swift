import XCTest
import XDM
@testable import XPath

/// The façade, tested the way a caller uses it — and the path-step
/// rule underneath it, tested the way the spec states it.
///
/// These exist because the package built, passed 3,382 differential
/// cases, and could not answer `//book/title/string()`. Nothing in a
/// conformance corpus asked the question a first user asks in the
/// first minute, so nothing failed.
final class XMLQueryTests: XCTestCase {

    private let xml = """
    <catalog>
      <book id="1" price="9.99"><title>Dune</title><author>Herbert</author></book>
      <book id="2" price="12.50"><title>Emma</title><author>Austen</author></book>
    </catalog>
    """

    private func doc(preserveWhitespace: Bool = false) throws -> XPathDocument {
        try XPathDocument(string: xml, preserveWhitespace: preserveWhitespace)
    }

    // MARK: The façade

    func testQueryReturnsStrings() throws {
        let titles = try doc().query("//book/title/string()").map(\.string)
        XCTAssertEqual(titles, ["Dune", "Emma"])
    }

    func testStringConvenience() throws {
        XCTAssertEqual(try doc().string("//book[1]/title"), "Dune")
        XCTAssertNil(try doc().string("//nothing"))
    }

    func testNumericResult() throws {
        XCTAssertEqual(try doc().first("count(//book)")?.double, 2)
        XCTAssertEqual(try doc().first("sum(//book/@price)")?.double ?? 0,
                       22.49, accuracy: 0.001)
    }

    func testVariableBinding() throws {
        let expensive = try doc().query(
            "//book[@price > $limit]/title/string()",
            variables: ["limit": XPathValue(item: .atomic(.number(.double(10))))])
        XCTAssertEqual(expensive.map(\.string), ["Emma"])
    }

    func testNodeResultsExposeTheirNode() throws {
        let books = try doc().query("//book")
        XCTAssertEqual(books.count, 2)
        XCTAssertTrue(books[0].isNode)
        XCTAssertEqual(books[0].name, "book")
        XCTAssertEqual(books[0].node?.displayName, "book")
    }

    func testQueryRelativeToAnEarlierResult() throws {
        let firstBook = try XCTUnwrap(try doc().first("//book")?.node)
        let nested = XPathDocument(root: firstBook)
        XCTAssertEqual(try nested.string("title"), "Dune")
    }

    // MARK: Display helpers

    func testDisplayNameCoversUnnamedKinds() throws {
        XCTAssertEqual(try doc().root.displayName, "#document")
        let title = try XCTUnwrap(try doc().first("//title")?.node)
        XCTAssertEqual(title.displayName, "title")
        XCTAssertEqual(title.children.first?.displayName, "#text")
    }

    func testDisplayChildrenDropIndentationButKeepRealText() throws {
        // Parsed WITH whitespace: the model has indentation text nodes
        // and a tree view should not show a row per indent.
        let d = try doc(preserveWhitespace: true)
        let catalog = try XCTUnwrap(try d.first("//catalog")?.node)
        XCTAssertTrue(catalog.children.count > catalog.displayChildren.count)
        XCTAssertEqual(catalog.displayChildren.count, 2)

        // But text that is not only whitespace stays.
        let title = try XCTUnwrap(try d.first("//title")?.node)
        XCTAssertEqual(title.displayChildren.count, 1)
    }

    // MARK: A function call as a path step (XPath 3.1 §3.3.1)

    func testFunctionCallAsFinalStep() throws {
        let d = try doc()
        XCTAssertEqual(try d.query("//title/string()").map(\.string), ["Dune", "Emma"])
        XCTAssertEqual(try d.query("//author/upper-case(.)").map(\.string),
                       ["HERBERT", "AUSTEN"])
        // Through a predicate, and through a for-expression: the same
        // rule reached by two different routes.
        XCTAssertEqual(try d.query("//book[@price > 10]/title/string()").map(\.string),
                       ["Emma"])
        XCTAssertEqual(
            try d.query("for $b in //book return $b/title/string()").map(\.string),
            ["Dune", "Emma"])
    }

    func testFunctionStepSeesPositionAndSize() throws {
        // The step is evaluated once per context item WITH the focus
        // set — if it were evaluated once, position() would be 1.
        let positions = try doc().query("//book/position()").map(\.double)
        XCTAssertEqual(positions, [1, 2])
        XCTAssertEqual(try doc().query("//book/last()").map(\.double), [2, 2])
    }

    func testNonFinalStepMustYieldNodes() throws {
        // `string()` in the middle has nothing for the next step to
        // stand on: XPTY0019, not a crash and not an empty result.
        XCTAssertThrowsError(try doc().query("//book/string()/title")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0019)
        }
    }

    func testMixedFinalStepIsAnError() throws {
        // A last step yielding nodes AND non-nodes has no document
        // order to impose — XPTY0018.
        XCTAssertThrowsError(
            try doc().query("//book/(title, string(@id))")
        ) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0018)
        }
    }
}

/// Loading text whose declaration describes bytes that no longer
/// exist.
final class StringEncodingTests: XCTestCase {

    func testADeclaredEncodingIsIgnoredWhenLoadingAString() throws {
        // A Swift String is already decoded. `encoding="iso-8859-1"`
        // describes the bytes it CAME from, and the loader is about to
        // write UTF-8 — the parser believes the declaration over the
        // bytes and rejected the whole document for a mismatch that is
        // an artifact of having a string at all.
        let text = "<?xml version=\"1.0\" encoding=\"iso-8859-1\"?><d><e>Straße</e></d>"
        XCTAssertEqual(try XPathDocument(string: text).string("//e"), "Straße")
    }

    func testTheDataPathKeepsItsDeclaration() throws {
        // Real bytes: there the declaration is the truth about them.
        let data = "<?xml version=\"1.0\" encoding=\"iso-8859-1\"?><d><e>Stra\u{00DF}e</e></d>"
            .data(using: .isoLatin1)!
        XCTAssertEqual(try XPathDocument(data: data).string("//e"), "Straße")
    }

    func testUTF8AndUndeclaredStillLoad() throws {
        XCTAssertEqual(
            try XPathDocument(string: "<?xml version='1.0' encoding='UTF-8'?><d>ok</d>")
                .string("/d"), "ok")
        XCTAssertEqual(try XPathDocument(string: "<d>plain</d>").string("/d"), "plain")
    }
}
