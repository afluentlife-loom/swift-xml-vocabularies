import XCTest
import XDM
import XPath
@testable import XSLT

/// xsl:apply-templates over ITEMS, not only nodes (XSLT 3.0 §6.3): an
/// atomic value, a map or an array is matched by predicate patterns
/// (§5.5.2, §5.5.3; priority per §6.5), takes its mode's built-in rule
/// otherwise (§6.7), and is re-matched by xsl:next-match. Before, the
/// selection was filtered down to nodes and each of these produced
/// nothing, with no error. With them, three doors met on the way: XTTE0510
/// (§6.3), XPTY0019 for `./x` from an atomic (XPath 3.1 §3.3.2), the unary
/// lookup `?K` (XPath 3.1 §3.11.3.2), and arrays in simple and complex
/// content (XPath 3.1 §2.4.2; XSLT 3.0 §5.7.1, XTDE0450).
final class ApplyTemplatesItemTests: XCTestCase {

    private func run(_ templates: String, mode: String = "") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs">
              \(mode)
              \(templates)
            </xsl:stylesheet>
            """)
        var transformer = Transformer(compiled)
        transformer.initialTemplate = "main"
        let out = Serializer.serialize(try transformer.run(on: try XMLLoader.load(string: "<doc/>")),
                                       method: compiled.outputMethod)
        guard let end = out.range(of: "?>"), out.hasPrefix("<?xml") else { return out }
        return String(out[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func code(_ body: () throws -> String) -> String? {
        do { _ = try body(); return nil } catch { return Transformer.errorCode(of: error).value }
    }

    private func main(_ select: String) -> String {
        "<xsl:template name=\"main\"><out><xsl:apply-templates select=\"\(select)\"/></out></xsl:template>"
    }

    // MARK: Predicate patterns match items (the backlog's three cells)

    func testAnIntegerIsMatchedByAPredicatePattern() throws {
        XCTAssertEqual(try run("""
            <xsl:template match=".[. instance of xs:integer]"><i v="{.}"/></xsl:template>\(main("5"))
            """), "<out><i v=\"5\"/></out>")
    }

    func testAMapIsMatchedByAPredicatePatternAndByDot() throws {
        XCTAssertEqual(try run("""
            <xsl:template match=".[. instance of map(*)]"><m n="{count(?*)}"/></xsl:template>\(main("map{1:2}"))
            """), "<out><m n=\"1\"/></out>")
        XCTAssertEqual(try run("""
            <xsl:template match="."><m v="{?1}"/></xsl:template>\(main("map{1:2}"))
            """), "<out><m v=\"2\"/></out>")
    }

    func testASelectionPatternNeverMatchesAnAtomic() throws {
        // node() is a selection pattern: the integer falls to the built-in
        // rule, which writes it as text.
        XCTAssertEqual(try run("""
            <xsl:template match="node()"><n/></xsl:template>\(main("7"))
            """), "<out>7</out>")
    }

    func testPredicatePatternPriorities() throws {
        // §6.5: `.` is −1, below node() (−0.5); `.[p]` is +1, above a name (0).
        XCTAssertEqual(try run("""
            <xsl:template match="."><dot/></xsl:template>\
            <xsl:template match="node()"><node/></xsl:template>\
            <xsl:template match="doc"><name/></xsl:template>\
            <xsl:template match=".[true()]"><pred/></xsl:template>\
            <xsl:template name="main"><out><xsl:apply-templates select="/doc, 1"/></out>\
            </xsl:template>
            """), "<out><pred/><pred/></out>")
        XCTAssertEqual(try run("""
            <xsl:template match="."><dot/></xsl:template>\
            <xsl:template match="node()"><node/></xsl:template>\(main("/doc"))
            """), "<out><node/></out>")
    }

    func testDotMatchesAnAttribute() throws {
        XCTAssertEqual(try run("""
            <xsl:template match="."><hit/></xsl:template>\
            <xsl:template name="main"><xsl:variable name="e"><e a="1"/></xsl:variable>\
            <out><xsl:apply-templates select="$e/e/@a"/></out></xsl:template>
            """), "<out><hit/></out>")
    }

    // MARK: next-match re-matches the item

    func testNextMatchWalksDownThePredicatePatternsToTheBuiltInRule() throws {
        XCTAssertEqual(try run("""
            <xsl:template match=".[. ge 2]" priority="2">B<xsl:next-match/></xsl:template>\
            <xsl:template match=".[. ge 1]" priority="1">A<xsl:next-match/></xsl:template>\
            \(main("2"))
            """), "<out>BA2</out>")
    }

    // MARK: Built-in rules for non-node items (§6.7)

    func testBuiltInRulesForAtomicsMapsAndArrays() throws {
        let select = "(1, map{'k':'v'}, [2, [3]])"
        let body = """
            <xsl:template match=".[. instance of xs:integer][. gt 1]"><n v="{.}"/></xsl:template>\
            \(main(select))
            """
        // text-only-copy: an atomic is text, a map nothing, an array's
        // members are applied (and so reach the template).
        XCTAssertEqual(try run(body), "<out>1<n v=\"2\"/><n v=\"3\"/></out>")
        XCTAssertEqual(try run(body, mode: "<xsl:mode on-no-match=\"shallow-skip\"/>"),
                       "<out><n v=\"2\"/><n v=\"3\"/></out>")
        XCTAssertEqual(try run(body, mode: "<xsl:mode on-no-match=\"deep-skip\"/>"), "<out/>")
        XCTAssertEqual(code { try self.run(body, mode: "<xsl:mode on-no-match=\"fail\"/>") },
                       "XTDE0555")
        // deep-copy returns each item as it is: the integer is text, the
        // map cannot go into a tree.
        XCTAssertEqual(try run("<xsl:template name=\"main\"><out><xsl:apply-templates select=\"1, 2\"/></out></xsl:template>",
                               mode: "<xsl:mode on-no-match=\"deep-copy\"/>"), "<out>1 2</out>")
        XCTAssertEqual(code { try self.run(body, mode: "<xsl:mode on-no-match=\"shallow-copy\"/>") },
                       "XTDE0450")
    }

    // MARK: The errors met on the way

    func testApplyTemplatesWithNoSelectFromAnAtomicIsXTTE0510() {
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="."><xsl:apply-templates/></xsl:template>\(main("1"))
            """) }, "XTTE0510")
    }

    func testAPathFromADotThatIsAnAtomicIsXPTY0019() {
        // context-item-911's shape: `.` is the E1 of `E1/E2`, not an axis step.
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="."><xsl:sequence select="./child"/></xsl:template>\(main("1"))
            """) }, "XPTY0019")
        XCTAssertEqual(code { try self.run("""
            <xsl:template match="."><xsl:sequence select="child"/></xsl:template>\(main("1"))
            """) }, "XPTY0020")
    }

    func testTheUnaryLookup() throws {
        XCTAssertEqual(try run("""
            <xsl:template name="main"><out><xsl:for-each select="[10, 20, 30]">\
            <xsl:value-of select="?2, ?(1 + 2), count(?*)"/></xsl:for-each></out></xsl:template>
            """), "<out>20 30 3</out>")
    }

    func testAnArrayInContentIsItsFlattenedMembers() throws {
        XCTAssertEqual(try run("""
            <xsl:template name="main"><out><xsl:value-of select="[1, [2, 3]]"/>|\
            <xsl:copy-of select="[/doc, 'x']"/></out></xsl:template>
            """), "<out>1 2 3|<doc/>x</out>")
        XCTAssertEqual(code { try self.run("""
            <xsl:template name="main"><out><xsl:copy-of select="map{1:2}"/></out></xsl:template>
            """) }, "XTDE0450")
    }
    /// XSLT 3.0 §5.5.3: `node()` is a step on the child-or-top axis and
    /// does not match a document node, so `/` takes its built-in rule
    /// (conflict-resolution-0101; plan-0028 S3).
    func testNodeDoesNotMatchTheDocumentNode() throws {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="doc"><out><xsl:apply-templates/></out></xsl:template>
              <xsl:template match="node()">node</xsl:template>
            </xsl:stylesheet>
            """)
        let out = Serializer.serialize(
            try Transformer(compiled).run(on: try XMLLoader.load(string: "<doc><a/></doc>")),
            method: .xml)
        XCTAssertTrue(out.hasSuffix("<out>node</out>"), out)
        // document-node() does match it
        let byKind = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="document-node()"><out>document</out></xsl:template>
            </xsl:stylesheet>
            """)
        XCTAssertTrue(Serializer.serialize(
            try Transformer(byKind).run(on: try XMLLoader.load(string: "<doc/>")), method: .xml)
            .hasSuffix("<out>document</out>"))
        // ...while a parentless element (a top node) still matches it
        XCTAssertTrue(try run("""
            <xsl:template name="main"><xsl:variable name="e" as="element()"><e/></xsl:variable>
              <out><xsl:apply-templates select="$e"/></out></xsl:template>
            <xsl:template match="node()">top</xsl:template>
            """).hasSuffix("<out>top</out>"))
    }
}
