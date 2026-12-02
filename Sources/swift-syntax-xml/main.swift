// swift-syntax-xml — the canonical XML of Swift source, on stdout.
//
//     swift-syntax-xml [--path P] [FILE]
//
// Reads FILE (or stdin), parses it with swift-syntax, and writes
// SwiftDocument.xml. --path sets the file element's @path / @name (by
// default FILE as given, none for stdin). The CL side's swift-dom runs this
// to read Swift source, and again after every edit, to re-read it.
// Exit 0 on a clean parse, 3 when the parse recovered (the XML is written
// either way, with its @missing / @unexpected counts), 2 on a usage error.

import Foundation
import SwiftSyntaxDOM

var arguments = Array(CommandLine.arguments.dropFirst())
var path: String?
if let i = arguments.firstIndex(of: "--path"), i + 1 < arguments.count {
    path = arguments[i + 1]
    arguments.removeSubrange(i...(i + 1))
}
guard arguments.count <= 1 else {
    FileHandle.standardError.write(Data("usage: swift-syntax-xml [--path P] [FILE]\n".utf8))
    exit(2)
}
let data: Data
if let file = arguments.first {
    guard let d = FileManager.default.contents(atPath: file) else {
        FileHandle.standardError.write(Data("swift-syntax-xml: cannot read \(file)\n".utf8))
        exit(2)
    }
    data = d
    if path == nil { path = file }
} else {
    data = FileHandle.standardInput.readDataToEndOfFile()
}
guard let text = String(data: data, encoding: .utf8) else {
    FileHandle.standardError.write(Data("swift-syntax-xml: input is not UTF-8\n".utf8))
    exit(2)
}
let code = SwiftDocument.read(swift: text, path: path)
FileHandle.standardOutput.write(Data(code.xml.utf8))
exit(code.parsesCleanly ? 0 : 3)
