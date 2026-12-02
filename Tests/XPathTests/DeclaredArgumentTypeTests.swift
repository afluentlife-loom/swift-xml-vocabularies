import XCTest
import XDM
@testable import XPath
import XDMGenerated

/// plan-0026 S4: a built-in fn: row with no emitted signature converts its
/// arguments by F&O 3.1's declared one (DeclaredSignatures, the CL engine's
/// spec-derived table) — the rows with two arities plan-0019 left (Q8).
final class DeclaredArgumentTypeTests: XCTestCase {

    private func code(_ source: String) -> String? {
        do { _ = try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()); return nil }
        catch { return (error as? XDMError)?.code.value ?? "\(error)" }
    }

    func testEveryFixedArityFnRowHasASignature() {
        var unsigned: [String] = []
        for row in FunctionTable.rows where row.namespaceURI == fnNamespace && row.maxArity != nil
            && DeclaredSignatures.declares(fnNamespace, row.localName, arity: row.minArity) {
            let emitted = FunctionSignatures.signature("fn:" + row.localName, arity: row.minArity)
            if emitted == nil, DeclaredSignatures.parsedArguments(fnNamespace, row.localName, arity: row.minArity) == nil {
                unsigned.append("\(row.localName)#\(row.minArity)")
            }
        }
        XCTAssertEqual(unsigned, [], "declared by F&O 3.1 and not parsed here")
        // plan-0109 S1: the export's key is the QName's since the 61e3b4b6
        // export (cl plan-0105), `fn:abs#1'. The old spelling finds nothing,
        // and the loop above would still pass on parsedArguments alone.
        XCTAssertNotNil(FunctionSignatures.signature("fn:abs", arity: 1))
        XCTAssertNil(FunctionSignatures.signature("abs", arity: 1))
        XCTAssertNotNil(FunctionSignatures.signature("fn:concat", arity: 5))
    }

    func testWrongTypedArgumentsAreXPTY0004() {
        XCTAssertEqual(code("unparsed-text(1)"), "XPTY0004")
        XCTAssertEqual(code("unparsed-text('a.txt', 1)"), "XPTY0004")
        XCTAssertEqual(code("unparsed-text-available('a.txt', ())"), "XPTY0004")
        XCTAssertEqual(code("normalize-unicode(12)"), "XPTY0004")
        XCTAssertEqual(code("normalize-unicode('', ())"), "XPTY0004")
        XCTAssertEqual(code("QName('urn:x', 100)"), "XPTY0004")
        XCTAssertEqual(code("index-of((1, 2), 1, ())"), "XPTY0004")
        XCTAssertEqual(code("matches('a', 'a', ())"), "XPTY0004")
        XCTAssertEqual(code("iri-to-uri(('a', 'b'))"), "XPTY0004")
        XCTAssertEqual(code("fn:error('not a QName')"), "XPTY0004")
        XCTAssertEqual(code("doc-available(2)"), "XPTY0004")
    }

    func testWellTypedArgumentsStillWork() throws {
        let value = try XPathEvaluator.eval(try XPathParser.parse(
            "(normalize-unicode('a', 'NFC'), string(QName('urn:x', 'p:n')), index-of((1, 2), 2, 'http://www.w3.org/2005/xpath-functions/collation/codepoint'))"),
            XPathEnvironment()).map(\.stringValue)
        XCTAssertEqual(value, ["a", "p:n", "2"])
    }
}
