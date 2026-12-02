import XCTest
import XDM
@testable import XPath

/// plan-0026 S4: processing-instruction(N) tests the target, and nodes
/// of two trees are in a stable, consistent order.
final class NodeOrderAndPITargetTests: XCTestCase {

    func testAProcessingInstructionTestNamesItsTarget() throws {
        let doc = try XMLLoader.load(string: "<?PI1 one?><?PI2 two?><r/>")
        let env = XPathEnvironment(contextItem: .node(doc))
        for source in ["/processing-instruction(PI1)/name()", "/processing-instruction('PI1')/name()"] {
            XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse(source), env).map(\.stringValue), ["PI1"], source)
        }
        let node = try JSONSerialization.jsonObject(with: #"""
            {"h": "child", "a": [{"h": "kind-test", "a": [{"h": "processing-instruction", "a": []}], "target": "PI2"}]}
            """#.data(using: .utf8)!)
        let ir = XPathIR.path([.root, try QT3ConformanceTests().decode(node)])
        XCTAssertEqual(try XPathEvaluator.eval(ir, env).map(\.stringValue), ["two"])
    }

    func testTwoTreesAreOrderedOneWay() throws {
        let a = try XMLLoader.load(string: "<a/>"), b = try XMLLoader.load(string: "<b/>")
        var env = XPathEnvironment()
        env.variables = ["a": [.node(a)], "b": [.node(b)]]
        let answer = try XPathEvaluator.eval(try XPathParser.parse("($a << $b, $a >> $b, $b << $a)"), env).map(\.stringValue)
        XCTAssertEqual(answer.filter { $0 == "true" }.count, 1, "\(answer)")
        XCTAssertEqual(answer[0], answer[1] == "true" ? "false" : "true")
    }
}
