import XCTest
@testable import XDM

/// The QName identity law, which is the reason `Hashable` is written
/// by hand rather than synthesized. If someone deletes the manual
/// conformance and lets Swift synthesize it, these fail.
final class QNameTests: XCTestCase {

    func testPrefixIsNotPartOfIdentity() {
        let a = QName(namespaceURI: "http://example.org/", localName: "title", prefix: "ex")
        let b = QName(namespaceURI: "http://example.org/", localName: "title", prefix: "other")
        XCTAssertEqual(a, b)
    }

    func testPrefixIsNotPartOfTheHash() {
        // The subtler half: synthesized `==` and synthesized
        // `hash(into:)` fail independently, and a type that is equal
        // but hashes differently corrupts every Set and Dictionary it
        // touches without ever comparing unequal.
        let a = QName(namespaceURI: "http://example.org/", localName: "title", prefix: "ex")
        let b = QName(namespaceURI: "http://example.org/", localName: "title", prefix: "other")
        XCTAssertEqual(Set([a, b]).count, 1)
    }

    func testLexicalFormPreservesPrefix() {
        // Identity ignores the prefix; the lexical form does not.
        // This is exactly the gap-46d bug: casting a QName to a string
        // returned "local-name" because the prefix had been dropped
        // at construction.
        let q = QName(namespaceURI: "http://www.w3.org/2005/xpath-functions",
                      localName: "local-name",
                      prefix: "fn")
        XCTAssertEqual(q.lexicalForm, "fn:local-name")
    }

    func testLexicalFormWithoutPrefix() {
        let q = QName(localName: "title")
        XCTAssertEqual(q.lexicalForm, "title")
    }

    func testDifferentNamespacesAreNotEqual() {
        let a = QName(namespaceURI: "http://example.org/", localName: "title", prefix: "x")
        let b = QName(namespaceURI: "http://other.example/", localName: "title", prefix: "x")
        XCTAssertNotEqual(a, b)
    }

    func testNoNamespaceIsItsOwnNamespace() {
        let none = QName(localName: "title")
        let some = QName(namespaceURI: "http://example.org/", localName: "title")
        XCTAssertNotEqual(none, some)
    }
}
