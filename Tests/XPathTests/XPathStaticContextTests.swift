import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: an XPath host's static context is what F&O 3.1 declares
/// (DeclaredSignatures, from the CL engine's spec-derived table): XSLT's own
/// functions and arities F&O does not declare are XPST0017 there.
final class XPathStaticContextTests: XCTestCase {

    private func decode(_ json: String) throws -> XPathIR {
        try QT3ConformanceTests().decode(try JSONSerialization.jsonObject(with: json.data(using: .utf8)!))
    }

    private func call(_ local: String, arity: Int) -> String {
        let args = Array(repeating: #"{"h": "literal", "a": ["x"]}"#, count: arity).joined(separator: ", ")
        return #"{"h": "call", "ns": "fn", "uri": "http://www.w3.org/2005/xpath-functions", "name": "\#(local)", "a": [\#(args)]}"#
    }

    func testTheTableIsF_O31s() {
        XCTAssertEqual(DeclaredSignatures.rows.count, 276)
        XCTAssertTrue(DeclaredSignatures.declares(fnNamespace, "format-date", arity: 2))
        XCTAssertTrue(DeclaredSignatures.declares(fnNamespace, "format-date", arity: 5))
        XCTAssertFalse(DeclaredSignatures.declares(fnNamespace, "format-date", arity: 3))
        XCTAssertTrue(DeclaredSignatures.declares(fnNamespace, "concat", arity: 9))
        XCTAssertTrue(DeclaredSignatures.declares(MapArrayLibrary.mapNamespace, "merge", arity: 2))
        XCTAssertFalse(DeclaredSignatures.declares(fnNamespace, "current", arity: 0))
        XCTAssertTrue(DeclaredSignatures.inXPathStaticContext("http://www.w3.org/2001/XMLSchema", "integer", arity: 1))
    }

    func testTheBridgeRefusesWhatF_O31DoesNotDeclare() throws {
        for (local, arity) in [("format-date", 3), ("current", 0), ("current-grouping-key", 0),
                               ("system-property", 1), ("document", 1)] {
            XCTAssertThrowsError(try decode(call(local, arity: arity)), "\(local)#\(arity)") {
                XCTAssertEqual(($0 as? XDMError)?.code, .XPST0017)
            }
        }
        XCTAssertNoThrow(try decode(call("format-date", arity: 2)))
        XCTAssertNoThrow(try decode(call("generate-id", arity: 1)))
    }
}
