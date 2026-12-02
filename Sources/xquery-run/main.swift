// xquery-run (plan-0038): a query's text compiled and evaluated, its
// result serialized — a debugging aid, like xquery-parity (no product).
//
//   swift run xquery-run 'QUERY' [ADAPTIVE]
//
// Each item on a line of its own, nodes as XML; with a second argument,
// the whole result by the adaptive method.
import Foundation
import XDM
import XPath
import XQuery
import XQueryParser
import XSLT

let args = Array(CommandLine.arguments.dropFirst())
guard let text = args.first else {
    print("usage: xquery-run QUERY [ADAPTIVE]")
    exit(2)
}
let output: String = XQueryReader.onParserStack {
    do {
        let module = try XQueryModule.compile(text, XQueryStaticContext())
        var env = XPathEnvironment()
        env.serializer = Serializer.xpathSerializer
        env.nodeArena = NodeArena()
        let result = try module.evaluate(env)
        var request = SerializationRequest()
        if args.count > 1 { request.method = "adaptive" }
        if args.count > 1 { return try XPathSerialization.serialize(result, request, env) }
        return try result.map { item in try XPathSerialization.serialize([item], request, env) }
            .joined(separator: "\n")
    } catch {
        return "error: \(error)"
    }
}
print(output)
