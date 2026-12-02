// xquery-grammar-gen (plan-0036 S2, D1): regenerate the XQueryParser
// target's grammar tables from the grammar JSON the CL engine exports.
//
//   swift run xquery-grammar-gen [GRAMMAR-DIR [OUTPUT-DIR]]
//
// GRAMMAR-DIR defaults to tools/xquery-grammar (the committed copies of
// cl-xml-vocabularies' xquery-grammar-31.json and
// xquery-grammar-xpath-31.json), OUTPUT-DIR to Sources/XQueryParser.
import Foundation
import XQueryParser

let arguments = CommandLine.arguments.dropFirst()
let input = URL(fileURLWithPath: arguments.first ?? "tools/xquery-grammar")
let output = URL(fileURLWithPath: arguments.dropFirst().first ?? "Sources/XQueryParser")
do {
    for (name, text) in try GrammarGenerator.generateAll(from: input) {
        let url = output.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        print("wrote \(url.path) (\(text.utf8.count) bytes)")
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
