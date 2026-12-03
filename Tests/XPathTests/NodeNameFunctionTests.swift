import XCTest
@testable import XPath
@testable import XDM

/// The node accessors, the QName family and fn:dateTime — 114 of the
/// W3C survey's "declared and not implemented" refusals.
///
/// Every expectation is the CL engine's measured answer, EXCEPT the
/// three rows marked [SPEC]: there the CL deviates from the REC and
/// this side follows the REC (filed as CL findings).
final class NodeNameFunctionTests: XCTestCase {

    static let xml = "<r xmlns:p='urn:p'><a x='1'>t</a><c/><?pi go?><!--cm--></r>"

    private func eval(_ source: String, on document: String? = nil) throws -> String {
        let tree = try XMLLoader.load(string: document ?? Self.xml)
        let env = XPathEnvironment(contextItem: .node(tree))
        return try XPathEvaluator.eval(try XPathParser.parse(source), env)
            .map(\.stringValue).joined(separator: " ")
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value ?? (error as? ParseDiagnostic)?.code.value
    }

    private func assertFails(_ expected: String, _ source: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try eval(source), file: file, line: line) { error in
            XCTAssertEqual(code(error), expected, "\(error)", file: file, line: line)
        }
    }

    // MARK: - fn:outermost / fn:innermost (F&O §13.8, §13.9)

    func testBothReturnDocumentOrderWhateverTheInputOrder() throws {
        XCTAssertEqual(try eval("string-join(outermost((/r/c, /r/a))!name(), ',')"), "a,c")
        XCTAssertEqual(try eval("string-join(innermost((/r/c, /r/a))!name(), ',')"), "a,c")
    }

    func testAnAncestorInTheInputWinsForOutermostAndLosesForInnermost() throws {
        XCTAssertEqual(try eval("string-join(outermost((/r/a, /r))!name(), ',')"), "r")
        XCTAssertEqual(try eval("string-join(innermost((/r, /r/a))!name(), ',')"), "a")
    }

    func testDuplicatesAreEliminated() throws {
        XCTAssertEqual(try eval("count(outermost((/r/c, /r/a, /r/c)))"), "2")
        XCTAssertEqual(try eval("count(innermost((/r/a, /r/a)))"), "1")
    }

    func testAnElementIsItsAttributesAncestor() throws {
        // F&O 3.1 §13.9's note: an attribute is not a DESCENDANT of its element,
        // which is why both functions walk the ancestor axis.
        XCTAssertEqual(try eval("string-join(outermost((/r/a/@x, /r))!name(), ',')"), "r")
        XCTAssertEqual(try eval("string-join(innermost((/r/a/@x, /r))!name(), ',')"), "x")
    }

    func testTheEmptySequence() throws {
        XCTAssertEqual(try eval("count(outermost(()))"), "0")
        XCTAssertEqual(try eval("count(innermost(()))"), "0")
    }

    // MARK: - node accessors

    func testHasChildren() throws {
        XCTAssertEqual(try eval("string-join((has-children(/r), has-children(/r/c), has-children(/r/a), has-children(/r/a/@x), has-children(/))!string(), ' ')"),
                       "true false true false true")
    }

    func testNodeNameIsTheNameOfANodeThatHasOne() throws {
        XCTAssertEqual(try eval("local-name-from-QName(node-name(/r/a/@x))"), "x")
        XCTAssertEqual(try eval("local-name-from-QName(node-name(/r/processing-instruction()))"), "pi")
        XCTAssertEqual(try eval("count(node-name(/r/comment()))"), "0")
        XCTAssertEqual(try eval("count(node-name(/))"), "0")
    }

    func testNilledIsFalseForAnElementAndEmptyOtherwise() throws {
        // Not schema-aware, so no element is nilled — the CL answers
        // false for `<e xsi:nil="true"/>` as well.
        XCTAssertEqual(try eval("string(nilled(/r))"), "false")
        XCTAssertEqual(try eval("count(nilled(/r/a/@x))"), "0")
        XCTAssertEqual(try eval("count(nilled(/))"), "0")
        XCTAssertEqual(try eval("string(nilled(/r/a))"),
                       "false", "an xsi:nil attribute does not make an unvalidated element nilled")
    }

    // MARK: - namespaces

    func testInScopePrefixesIncludesXmlAndTheDefault() throws {
        XCTAssertEqual(try eval("string-join(sort(in-scope-prefixes(/r)), ',')"), "p,xml")
        // The default namespace is the zero-length prefix.
        // `/*`, not `/r`: with a default namespace the element is in
        // urn:d and an unprefixed name test matches nothing.
        XCTAssertEqual(try eval("string-join(sort(in-scope-prefixes(/*)), ',')",
                                on: "<r xmlns='urn:d' xmlns:p='urn:p'/>"), ",p,xml")
    }

    func testNamespaceURIForPrefix() throws {
        XCTAssertEqual(try eval("namespace-uri-for-prefix('p', /r)"), "urn:p")
        XCTAssertEqual(try eval("count(namespace-uri-for-prefix('zz', /r))"), "0")
        XCTAssertEqual(try eval("namespace-uri-for-prefix('xml', /r)"),
                       "http://www.w3.org/XML/1998/namespace")
    }

    // MARK: - the QName family

    func testQNameKeepsThePrefixAndTakesTheURI() throws {
        XCTAssertEqual(try eval("prefix-from-QName(QName('urn:p','p:b'))"), "p")
        XCTAssertEqual(try eval("local-name-from-QName(QName('urn:p','p:b'))"), "b")
        XCTAssertEqual(try eval("namespace-uri-from-QName(QName('urn:p','p:b'))"), "urn:p")
        XCTAssertEqual(try eval("count(prefix-from-QName(QName('urn:p','b')))"), "0",
                       "no prefix is the empty sequence, not a zero-length string")
        XCTAssertEqual(try eval("string(namespace-uri-from-QName(QName('','plain')))"), "")
    }

    func testQNameRefusesAPrefixWithNoNamespace() {
        // Both engines agree here.
        assertFails("FOCA0002", "QName('', 'p:b')")
    }

    func testQNameRefusesSomethingThatIsNotALexicalQName() {
        // [SPEC] F&O 3.1 §10.1.2 raises FOCA0002 for a form that is not a
        // QName. The CL accepts 'p:b:c' and makes a name whose local
        // part is "b:c" — a CL finding, not copied.
        assertFails("FOCA0002", "QName('urn:p', 'p:b:c')")
        assertFails("FOCA0002", "QName('urn:p', '1bad')")
    }

    func testResolveQNameUsesTheElementsBindings() throws {
        XCTAssertEqual(try eval("namespace-uri-from-QName(resolve-QName('p:b', /r))"), "urn:p")
        // No default namespace is declared here, so an unprefixed name
        // resolves to no namespace.
        XCTAssertEqual(try eval("string(namespace-uri-from-QName(resolve-QName('plain', /r)))"), "")
        // With one declared, it takes it.
        XCTAssertEqual(try eval("namespace-uri-from-QName(resolve-QName('plain', /*))",
                                on: "<r xmlns='urn:d'/>"), "urn:d")
        XCTAssertEqual(try eval("count(resolve-QName((), /r))"), "0")
    }

    func testResolveQNameRefusesAnUnboundPrefix() {
        // [SPEC] F&O 3.1 §10.1.1 raises FONS0004. The CL returns a QName in no
        // namespace — a CL finding, not copied.
        assertFails("FONS0004", "resolve-QName('zz:b', /r)")
    }

    // MARK: - fn:dateTime (F&O 3.1 §9.3.1)

    func testDateTimeCombinesTheTwo() throws {
        XCTAssertEqual(try eval("string(dateTime(xs:date('2026-01-01'), xs:time('12:30:00')))"),
                       "2026-01-01T12:30:00")
        XCTAssertEqual(try eval("string(dateTime(xs:date('2026-01-01Z'), xs:time('12:30:00Z')))"),
                       "2026-01-01T12:30:00Z")
        // "If exactly one of the arguments has a timezone … the result
        // has this timezone."
        XCTAssertEqual(try eval("string(dateTime(xs:date('2026-01-01'), xs:time('12:30:00+05:00')))"),
                       "2026-01-01T12:30:00+05:00")
        XCTAssertEqual(try eval("count(dateTime((), xs:time('12:30:00')))"), "0")
        XCTAssertEqual(try eval("count(dateTime(xs:date('2026-01-01'), ()))"), "0")
    }

    func testDateTimeRefusesTwoDifferentTimezones() {
        // [SPEC] F&O 3.1 §9.3.1 raises FORG0008. The CL returns a value with the
        // date's timezone — a CL finding, not copied.
        assertFails("FORG0008", "dateTime(xs:date('2026-01-01Z'), xs:time('12:00:00+05:00'))")
    }
}
