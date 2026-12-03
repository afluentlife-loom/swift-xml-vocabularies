import XCTest
@testable import XPath
@testable import XDM

/// The constructor functions for the three built-in XSD LIST types
/// (F&O 3.1 §18.3): `xs:NMTOKENS($arg as xs:anyAtomicType?) as
/// xs:NMTOKEN*`, and the same for xs:IDREFS and xs:ENTITIES.
///
/// "The semantics are equivalent to casting to the corresponding types
/// from xs:string", and all three have minLength = 1. Every expectation
/// here is the CL engine's measured answer. The W3C streaming sets
/// reach them through `DIMENSIONS!xs:NMTOKENS(.)!xs:decimal(.)`, which
/// was 365 of the survey's refusals.
final class ListTypeConstructorTests: XCTestCase {

    private func eval(_ expression: String) throws -> String {
        let ir = try XPathParser.parse(expression)
        let value = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: nil))
        return value.map(\.stringValue).joined(separator: "|")
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value ?? (error as? ParseDiagnostic)?.code.value
    }

    private func assertFails(_ expected: String, _ expression: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try eval(expression), file: file, line: line) { error in
            XCTAssertEqual(code(error), expected, "\(error)", file: file, line: line)
        }
    }

    func testTheListIsSplitIntoItemsOfTheItemType() throws {
        XCTAssertEqual(try eval("xs:NMTOKENS('1.0 5.2 3')"), "1.0|5.2|3")
        XCTAssertEqual(try eval("count(xs:NMTOKENS('1.0 5.2 3'))"), "3")
        XCTAssertEqual(try eval("xs:NMTOKENS('1.0 5.2 3') instance of xs:NMTOKEN+"), "true")
        XCTAssertEqual(try eval("xs:NMTOKENS('solo') instance of xs:NMTOKEN"), "true")
    }

    func testTheSuitesIdiomMapsEachItem() throws {
        // The shape 365 survey cases use.
        XCTAssertEqual(try eval("xs:NMTOKENS('1.0 5.2')!xs:decimal(.)"), "1|5.2")
        XCTAssertEqual(try eval("sum(xs:NMTOKENS('1 2 3')!xs:decimal(.))"), "6")
    }

    func testIDREFSAndENTITIESCarryTheirOwnItemType() throws {
        XCTAssertEqual(try eval("xs:IDREFS('a b') instance of xs:IDREF+"), "true")
        XCTAssertEqual(try eval("xs:ENTITIES('e1 e2') instance of xs:ENTITY+"), "true")
        XCTAssertEqual(try eval("xs:IDREFS('a b')"), "a|b")
        XCTAssertEqual(try eval("xs:ENTITIES('e1 e2')"), "e1|e2")
        // An item is NOT the sibling item type.
        XCTAssertEqual(try eval("xs:IDREFS('a') instance of xs:NMTOKEN"), "false")
    }

    func testWhitespaceIsTheListSeparatorPerXSD() throws {
        XCTAssertEqual(try eval("xs:NMTOKENS('  a   b  ')"), "a|b")
        // Real control characters, not XML character references: an
        // XPath string literal does not expand those.
        XCTAssertEqual(try eval("count(xs:NMTOKENS('a\tb\rc\nd'))"), "4")
    }

    func testMinLengthOneMakesAnEmptyListAnError() {
        // "there must always be at least one item in the list".
        assertFails("FORG0001", "xs:NMTOKENS('')")
        assertFails("FORG0001", "xs:NMTOKENS('   ')")
        assertFails("FORG0001", "xs:IDREFS('')")
        assertFails("FORG0001", "xs:ENTITIES(' ')")
    }

    func testAnEmptySequenceArgumentIsTheEmptySequence() throws {
        // The return type allows it: `as xs:NMTOKEN*`.
        XCTAssertEqual(try eval("count(xs:NMTOKENS(()))"), "0")
    }

    func testAColonIsANameCharSoItStaysInsideOneToken() throws {
        // XML's Nmtoken is (NameChar)+, and NameChar includes ':'.
        XCTAssertEqual(try eval("xs:NMTOKENS('a:b: c')"), "a:b:|c")
    }

    func testTheTypesWithNoConstructorAreStillRefused() {
        // Controls: XPath 3.1 §3.14.4's exceptions, and a list type is not an
        // ItemType, so `instance of xs:NMTOKENS` stays XPST0051.
        assertFails("XPST0017", "xs:NOTATION('x')")
        assertFails("XPST0017", "xs:anyAtomicType('x')")
        assertFails("XPST0051", "'a' instance of xs:NMTOKENS")
    }
}
