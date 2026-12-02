import XCTest
import XPath

/// README.md's list of what the XSLT compiler does not implement is the
/// declared table's (cl plan-0655): `tools/readme-sections.py refused`
/// writes it from `XSLTElements.defined`, and this holds the two together —
/// a row the table marks not implemented that the README leaves out, or one
/// the README names that the table implements, fails here.
final class ReadmeSectionsTests: XCTestCase {
    func testTheRefusedListIsTheDeclaredTable() throws {
        let readme = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let text = try String(contentsOf: readme, encoding: .utf8)
        let begin = try XCTUnwrap(text.range(of: "<!-- refused -->"))
        let end = try XCTUnwrap(text.range(of: "<!-- /refused -->"))
        let section = String(text[begin.upperBound..<end.lowerBound])
        var named = Set<String>()
        var rest = Substring(section)
        while let r = rest.range(of: "`xsl:") {
            let tail = rest[r.upperBound...]
            guard let close = tail.firstIndex(of: "`") else { break }
            named.insert(String(tail[..<close]))
            rest = tail[close...].dropFirst()
        }
        let notImplemented = Set(XSLTElements.defined.compactMap { $0.value == nil ? $0.key : nil })
        XCTAssertEqual(named, notImplemented, "python3 -I tools/readme-sections.py refused")
    }
}
