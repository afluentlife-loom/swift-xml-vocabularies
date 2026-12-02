import Foundation
import XDM
import XPath

/// The workload stylesheet's own expressions (Benchmarks/workload/
/// outline.xsl), timed one at a time against the workload document. A
/// profile says where the machine is; this says which CONSTRUCT put it
/// there. The document has exactly 4,648 paragraphs under w:body, so
/// the positions below sit near its end.
func runExpressions() throws {
    let sourcePath = ProcessInfo.processInfo.environment["SOURCE"]!
    let xml = try String(contentsOfFile: sourcePath, encoding: .utf8)
    let document = try XMLLoader.load(string: xml)
    let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    var env = XPathEnvironment(contextItem: .node(document))
    env.variables = [:]

    func time(_ label: String, _ expression: String, iterations: Int = 3) {
        do {
            let ir = try XPathParser.parse(expression, namespaces: ["w": w])
            _ = try XPathEvaluator.eval(ir, env)
            let start = ProcessInfo.processInfo.systemUptime
            var count = 0
            for _ in 0..<iterations { count = try XPathEvaluator.eval(ir, env).count }
            let each = (ProcessInfo.processInfo.systemUptime - start) * 1000 / Double(iterations)
            print(String(format: "  %-44@ %9.2f ms  -> %d items", label as NSString, each, count))
        } catch {
            print("  \(label)  ERROR \(error)")
        }
    }

    print("\n===== the stylesheet's constructs, one at a time =====")
    time("count of paragraphs", "count(//w:body/w:p)")
    time("the whole sibling list", "//w:body/w:p")
    time("POSITIONAL predicate  w:p[4642]", "//w:body/w:p[4642]")
    time("positional near the front  w:p[3]", "//w:body/w:p[3]")
    time("union of four positionals",
         "//w:body/(w:p[4642] | w:p[4643] | w:p[4645] | w:p[4646])")
    time("except over a big set", "//w:body/w:p except //w:body/w:p[1]")
    time("string() over every paragraph", "count(//w:body/w:p[string(.) != ''])")
    time("matches() over every paragraph",
         "count(//w:body/w:p/w:r[matches(string(.), '^Schedule')])")
    // The predicate the workload stylesheet writes INSIDE a match pattern.
    // `../w:p[4646]` rebuilds a 4,648-node sibling list per paragraph,
    // so the expression is quadratic before any engine touches it —
    // the question is only what a node step costs.
    time("the stylesheet's own quadratic predicate",
         "count(//w:body/w:p[not(. = ../w:p[4646])])", iterations: 1)
    // The SAME question with the sibling bound once. Any engine
    // evaluates `../w:p[4646]` per paragraph in the form above; here
    // it is evaluated once, and the quadratic disappears from the
    // stylesheet rather than from the engine.
    time("...with the node bound to a variable",
         "let $last := //w:body/w:p[4646] return count(//w:body/w:p[not(. = $last)])",
         iterations: 1)
}
