import XCTest
import XDM
import XPath
import SwiftSyntaxDOM   // NOT @testable: the public doors must be enough

enum Sample {
    static let root = Bundle.module.url(forResource: "swift-dom-sample", withExtension: nil)!
    static let text: String = try! String(contentsOf: root.appendingPathComponent("sample.swift"),
                                          encoding: .utf8)

    /// Every .swift file under this package's Sources/, by path — the
    /// round-trip corpus. Read from the source tree, as #filePath finds it.
    static func packageSources() throws -> [URL] {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = package.appendingPathComponent("Sources")
        #if os(iOS)
        try SourceTree.require(sources, "Sources/, the reader's round-trip corpus")
        #endif
        let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
    }
}

/// Every element: its string value is the text over its @start..@end, the
/// lossless law at every node, not only the root.
func checkElements(_ code: SwiftDocument, file: StaticString = #filePath, line: UInt = #line) {
    let scalars = Array(code.text.unicodeScalars)
    func walk(_ n: any XDMNode) {
        if n.nodeKind == .element {
            let attrs = Dictionary(uniqueKeysWithValues: n.attributes.map { ($0.nodeName!.localName, $0.stringValue) })
            let s = Int(attrs["start"]!)!, e = Int(attrs["end"]!)!
            var want = ""
            want.unicodeScalars.append(contentsOf: scalars[s..<e])
            if n !== code.root {
                XCTAssertEqual(n.stringValue, want, "\(n.nodeName!.localName) at \(s)", file: file, line: line)
            }
        }
        n.children.forEach(walk)
    }
    walk(code.root)
}

final class SwiftSyntaxReaderTests: XCTestCase {
    /// 1. ROUND TRIP: every Swift file of this package reads cleanly, its
    /// file element's string value is the file, the canonical XML re-read
    /// is the file again, and every element is the text over its range.
    func testRoundTripOverPackageSources() throws {
        let files = try Sample.packageSources()
        XCTAssertGreaterThan(files.count, 50, "enumerate before quantifying")
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            let code = try SwiftDocument.read(contentsOf: url)
            XCTAssertTrue(code.parsesCleanly, url.lastPathComponent)
            XCTAssertEqual(code.root.stringValue, text, url.lastPathComponent)
            let reread = try XPathDocument(string: code.xml)
            XCTAssertEqual(try reread.query("string(/)").first?.string, text, url.lastPathComponent)
            checkElements(code)
        }
    }

    /// CR LF and characters beyond the BMP survive the XML and keep their
    /// scalar offsets.
    func testCRLFAndAstralRoundTrip() throws {
        let text = "let a = \"𝄞\"\r\n// é\r\nfunc f() {}\r\n"
        let code = SwiftDocument.read(swift: text)
        XCTAssertEqual(code.root.stringValue, text)
        XCTAssertEqual(try XPathDocument(string: code.xml).query("string(/)").first?.string, text)
        XCTAssertEqual(try code.document.query("//func/@start").first?.string, "19")
        checkElements(code)
    }

    /// 2. QUERY: XPath over the navigator, in either vocabulary.
    func testQueries() throws {
        let code = SwiftDocument.read(swift: Sample.text, path: "Tests/sample.swift")
        let d = code.document
        XCTAssertEqual(try d.query("//func/@name").map(\.string), ["increment", "describe", "main"])
        XCTAssertEqual(try d.query("//*[@kind='functionDecl']/@name").map(\.string),
                       ["increment", "describe", "main"])
        XCTAssertEqual(try d.query("//struct/@name").map(\.string), ["Counter"])
        XCTAssertEqual(try d.query("//func[@name='increment']/signature//param/@name").map(\.string), ["n"])
        XCTAssertEqual(try d.query("//func[@name='increment']/signature//param/@label").map(\.string), ["by"])
        XCTAssertEqual(try d.query("count(//call[@callee='c.increment'])").first?.string, "2")
        XCTAssertEqual(try d.query("//var/@name").map(\.string), ["count", "name", "area", "c"])
        XCTAssertEqual(try d.query("//case-element/@name").map(\.string), ["circle", "square"])
        XCTAssertEqual(try d.query("/file/@name").first?.string, "sample.swift")
        // a doc comment stands BEFORE its declaration's statement, not inside it
        XCTAssertEqual(try d.query("//comment[@kind='docLineComment'][following-sibling::*[1]/func[@name='increment']]")
                        .map(\.string), ["/// Add N (default 1)."])
        // and a trailing comment after the outermost node it follows — here the
        // statement list, which that statement ends — never inside the expression
        XCTAssertEqual(try d.query("//comment[.='// never negative']/parent::*/@kind").map(\.string), ["codeBlock"])
        XCTAssertEqual(try d.query("count(//sequence//comment)").first?.string, "0")
        XCTAssertEqual(try d.query("string(//func[@name='describe'])").first?.string,
                       "func describe() -> String {\n        \"\\(name): \\(count) — ✓\"\n    }")
    }

    func testRecoveredParseIsCounted() {
        let code = SwiftDocument.read(swift: "func f( {")
        XCTAssertFalse(code.parsesCleanly)
        XCTAssertGreaterThan(code.missingTokens + code.unexpectedNodes, 0)
        XCTAssertEqual(code.root.stringValue, "func f( {")
    }
}
