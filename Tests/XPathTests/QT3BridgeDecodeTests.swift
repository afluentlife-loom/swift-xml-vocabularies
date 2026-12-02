import XCTest
import XDM
@testable import XPath

/// The QT3 bridge's decoding of exported shapes (plan-0019).
final class QT3BridgeDecodeTests: XCTestCase {

    /// `function() as T`: the exporter writes the empty parameter list as
    /// the empty-sequence head, which the bridge refused as an
    /// unsupported function test (4 cases).
    func testAFunctionTestWithNoParametersDecodes() throws {
        let node = try JSONSerialization.jsonObject(with: #"""
            {"h": "seq-type", "a": [{"h": "function-test", "a": [{"h": "empty-sequence", "a": []},
             {"h": "seq-type", "a": [{"h": "kind-test", "a": [{"h": "item", "a": []}]}]}]}]}
            """#.data(using: .utf8)!) as! [String: Any]
        let type = try QT3ConformanceTests().wireSequenceType(node)
        guard case .function(.typed(let parameters, _)) = type.itemType else {
            return XCTFail("not a typed function test: \(type)")
        }
        XCTAssertEqual(parameters.count, 0)
    }

    /// A variable whose prefix the exporter could not resolve arrives as
    /// its lexical `prefix:local`: XPST0081, not an unbound variable.
    func testAnUnresolvedVariablePrefixIsXPST0081() throws {
        let node = try JSONSerialization.jsonObject(with: #"{"h": "variable", "a": ["p:n"]}"#.data(using: .utf8)!)
        XCTAssertThrowsError(try QT3ConformanceTests().decode(node)) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPST0081)
        }
        let resolved = try JSONSerialization.jsonObject(with: #"{"h": "variable", "a": ["Q{urn:x}n"]}"#.data(using: .utf8)!)
        XCTAssertNoThrow(try QT3ConformanceTests().decode(resolved))
    }
}
