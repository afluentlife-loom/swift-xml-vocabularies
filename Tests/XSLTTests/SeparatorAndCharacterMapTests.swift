import XCTest
import XDM
import XPath
@testable import XSLT

/// `@separator` and `xsl:character-map` — joining a sequence, and
/// controlling what the serialiser writes.
final class SeparatorAndCharacterMapTests: XCTestCase {

    private let items = "<d><item>a</item><item>b</item><item>c</item></d>"

    private func run(_ body: String, on xml: String? = nil) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(body)
        </xsl:stylesheet>
        """, document: xml ?? items)
            .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
    }

    func testValueOfJoinsWithASpaceByDefault() throws {
        XCTAssertEqual(try run("""
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="//item"/></xsl:template>
        """), "a b c")
    }

    func testSeparatorReplacesTheDefault() throws {
        XCTAssertEqual(try run("""
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="//item" separator=", "/></xsl:template>
        """), "a, b, c")
    }

    func testSeparatorIsAnAttributeValueTemplate() throws {
        XCTAssertEqual(try run("""
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="//item"
            separator="{count(//item)}"/></xsl:template>
        """), "a3b3c")
    }

    func testAttributeTakesSelectAndSeparator() throws {
        XCTAssertEqual(try run("""
          <xsl:template match="/"><out><xsl:attribute name="v" select="//item"
            separator="|"/></out></xsl:template>
        """), "<out v=\"a|b|c\"/>")
    }

    // MARK: Character maps

    func testAMappedCharacterIsWrittenInsteadOfEscaped() throws {
        // The point of the feature: the replacement is NOT escaped, so
        // a character can become `&nbsp;` rather than `&amp;nbsp;`.
        XCTAssertEqual(try run("""
          <xsl:character-map name="m">
            <xsl:output-character character="a" string="&amp;alpha;"/>
          </xsl:character-map>
          <xsl:output method="xml" use-character-maps="m"/>
          <xsl:template match="/"><out><xsl:value-of select="//item[1]"/></out></xsl:template>
        """), "<out>&alpha;</out>")
    }

    func testMarkupIsNotMapped() throws {
        // The first draft mapped the finished string and turned
        // `encoding` into `en[C]oding` and `<doc>` into `<do[C]>`. A
        // map maps the DOCUMENT's characters, not the serialiser's.
        let out = try run("""
          <xsl:character-map name="m"><xsl:output-character character="c" string="[C]"/></xsl:character-map>
          <xsl:output method="xml" use-character-maps="m"/>
          <xsl:template match="/"><doc><xsl:value-of select="//item[3]"/></doc></xsl:template>
        """)
        XCTAssertEqual(out, "<doc>[C]</doc>")
    }

    func testAttributeValuesAreMapped() throws {
        XCTAssertEqual(try run("""
          <xsl:character-map name="m"><xsl:output-character character="b" string="[B]"/></xsl:character-map>
          <xsl:output method="xml" use-character-maps="m"/>
          <xsl:template match="/"><out v="{//item[2]}"/></xsl:template>
        """), "<out v=\"[B]\"/>")
    }

    func testAMapMayUseMapsDECLAREDBELOWIT() throws {
        // A stylesheet is a set of declarations, not a sequence of
        // statements. Merging as the module was read produced an empty
        // map here — the same forward-reference shape as global
        // variables.
        XCTAssertEqual(try run("""
          <xsl:character-map name="m1" use-character-maps="m2 m3"/>
          <xsl:character-map name="m2"><xsl:output-character character="a" string="[A]"/></xsl:character-map>
          <xsl:character-map name="m3"><xsl:output-character character="c" string="[C]"/></xsl:character-map>
          <xsl:output method="xml" use-character-maps="m1"/>
          <xsl:template match="/"><out><xsl:value-of select="//item"/></out></xsl:template>
        """), "<out>[A] b [C]</out>")
    }

    func testAMapsOwnEntriesWinOverTheOnesItUses() throws {
        XCTAssertEqual(try run("""
          <xsl:character-map name="m1" use-character-maps="m2">
            <xsl:output-character character="a" string="[MINE]"/></xsl:character-map>
          <xsl:character-map name="m2"><xsl:output-character character="a" string="[THEIRS]"/></xsl:character-map>
          <xsl:output method="xml" use-character-maps="m1"/>
          <xsl:template match="/"><out><xsl:value-of select="//item[1]"/></out></xsl:template>
        """), "<out>[MINE]</out>")
    }

    // MARK: Character maps across modules (§26.1) — issue #19 L3

    private func run(_ body: String, modules: [String: String]) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(body)
          <xsl:template match="/"><out><xsl:value-of select="//item"/></out></xsl:template>
        </xsl:stylesheet>
        """, document: items, resolve: { href in
            guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return text
        }).replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
    }

    private func module(_ body: String) -> String {
        """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">\(body)</xsl:stylesheet>
        """
    }

    private func code(_ attempt: () throws -> String) -> String? {
        do { _ = try attempt(); return nil } catch XSLTError.staticError(let code, _) {
            return code.value
        } catch { return "other: \(error)" }
    }

    func testAnImportedModulesOutputUsesItsOwnMap() throws {
        // Both the xsl:output and the map are in the imported module: the
        // module's own resolution never reached the principal stylesheet.
        XCTAssertEqual(try run("<xsl:import href='lib.xsl'/>", modules: ["lib.xsl": module("""
          <xsl:character-map name="m"><xsl:output-character character="a" string="[A]"/></xsl:character-map>
          <xsl:output use-character-maps="m"/>
        """)]), "<out>[A] b c</out>")
    }

    func testThePrincipalOutputUsesAnIncludedMap() throws {
        XCTAssertEqual(try run("""
          <xsl:include href="lib.xsl"/>
          <xsl:output use-character-maps="m"/>
        """, modules: ["lib.xsl": module("""
          <xsl:character-map name="m"><xsl:output-character character="b" string="[B]"/></xsl:character-map>
        """)]), "<out>a [B] c</out>")
    }

    func testTheHighestPrecedenceMapOfANameIsUsed() throws {
        XCTAssertEqual(try run("""
          <xsl:import href="lib.xsl"/>
          <xsl:character-map name="m"><xsl:output-character character="a" string="[MINE]"/></xsl:character-map>
          <xsl:output use-character-maps="m"/>
        """, modules: ["lib.xsl": module("""
          <xsl:character-map name="m"><xsl:output-character character="a" string="[IMPORTED]"/><xsl:output-character character="c" string="[C]"/></xsl:character-map>
        """)]), "<out>[MINE] b c</out>")
    }

    func testUseCharacterMapsConcatenatesInIncreasingPrecedence() throws {
        // The imported output's list comes first, so the principal
        // module's map, later in the list, wins the shared character.
        XCTAssertEqual(try run("""
          <xsl:import href="lib.xsl"/>
          <xsl:character-map name="hi"><xsl:output-character character="a" string="[HI]"/></xsl:character-map>
          <xsl:output use-character-maps="hi"/>
        """, modules: ["lib.xsl": module("""
          <xsl:character-map name="lo"><xsl:output-character character="a" string="[LO]"/><xsl:output-character character="c" string="[C]"/></xsl:character-map>
          <xsl:output use-character-maps="lo"/>
        """)]), "<out>[HI] b [C]</out>")
    }

    func testMapNamesAreExpandedQNames() throws {
        // character-map-008's shape: three prefixes, one namespace.
        XCTAssertEqual(try run("""
          <xsl:output use-character-maps="z:m" xmlns:z="http://charmap/"/>
          <xsl:character-map name="y:m" xmlns:y="http://charmap/" use-character-maps="y:n">
            <xsl:output-character character="a" string="[A]"/></xsl:character-map>
          <xsl:character-map name="x:n" xmlns:x="http://charmap/"><xsl:output-character character="b" string="[B]"/></xsl:character-map>
        """, modules: [:]), "<out>[A] [B] c</out>")
    }

    func testTwoMapsOfOneNameAtOnePrecedenceIsXTSE1580() {
        XCTAssertEqual(code { try run("""
          <xsl:include href="lib.xsl"/>
          <xsl:character-map name="m"><xsl:output-character character="a" string="1"/></xsl:character-map>
        """, modules: ["lib.xsl": module("""
          <xsl:character-map name="m"><xsl:output-character character="a" string="2"/></xsl:character-map>
        """)]) }, "XTSE1580")
    }

    func testAnUnknownMapNameIsXTSE1590() {
        XCTAssertEqual(code { try run("<xsl:output use-character-maps='nope'/>", modules: [:]) },
                       "XTSE1590")
    }

    func testAMapThatUsesItselfIsXTSE1600() {
        XCTAssertEqual(code { try run("""
          <xsl:character-map name="m" use-character-maps="n"/>
          <xsl:character-map name="n" use-character-maps="m"/>
        """, modules: [:]) }, "XTSE1600")
    }
}

/// §11.1 — a literal result element carries its namespaces into the
/// result.
final class LiteralElementNamespaceTests: XCTestCase {

    private func run(_ stylesheetAttributes: String, _ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0" \(stylesheetAttributes)>
          \(body)
        </xsl:stylesheet>
        """, document: "<d/>")
            .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
    }

    func testTheStylesheetsNamespacesReachTheOutput() throws {
        // How a stylesheet producing XHTML gets its xmlns onto the
        // output without writing it as an attribute.
        XCTAssertEqual(
            try run("xmlns:m=\"urn:meta\"", "<xsl:template match=\"/\"><out/></xsl:template>"),
            "<out xmlns:m=\"urn:meta\"/>")
    }

    func testTheXSLTNamespaceIsNeverCopied() throws {
        XCTAssertFalse(try run("", "<xsl:template match=\"/\"><out/></xsl:template>")
            .contains("XSL/Transform"))
    }

    func testExcludeResultPrefixesIsInherited() throws {
        // Nearly every stylesheet writes it once on xsl:stylesheet and
        // expects it to hold everywhere. Reading it only on the element
        // declared the prefix on every output element — the trees
        // stayed right and every serialisation changed.
        XCTAssertEqual(
            try run("xmlns:m=\"urn:meta\" exclude-result-prefixes=\"m\"",
                    "<xsl:template match=\"/\"><out><in/></out></xsl:template>"),
            "<out><in/></out>")
    }

    func testADeclarationIsNotRepeatedOnDescendants() throws {
        XCTAssertEqual(
            try run("xmlns:m=\"urn:meta\"",
                    "<xsl:template match=\"/\"><out><in/></out></xsl:template>"),
            "<out xmlns:m=\"urn:meta\"><in/></out>")
    }
}

/// `xsl:namespace-alias` and the `xsl:namespace` instruction.
final class NamespaceAliasTests: XCTestCase {

    private func run(_ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:axsl="urn:alias" version="3.0">
          \(body)
        </xsl:stylesheet>
        """, document: "<d/>")
            .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
    }

    func testAnAliasedElementIsWrittenInTheResultNamespace() throws {
        // The reason the declaration exists: writing a stylesheet that
        // OUTPUTS a stylesheet, where the output's xsl: elements must
        // not be executed by the one producing them.
        let out = try run("""
          <xsl:namespace-alias stylesheet-prefix="axsl" result-prefix="xsl"/>
          <xsl:template match="/"><axsl:template match="x"/></xsl:template>
        """)
        XCTAssertTrue(out.contains("xsl:template"), "got \(out)")
        XCTAssertTrue(out.contains("http://www.w3.org/1999/XSL/Transform"), "got \(out)")
        XCTAssertFalse(out.contains("urn:alias"), "the alias source leaked: \(out)")
    }

    func testXSLNamespaceDeclaresANamespaceNode() throws {
        // `xmlns:axsl` is on the output too, because §11.1 copies the
        // stylesheet's namespaces — correct, and the reason this
        // asserts a containment rather than the whole string.
        XCTAssertTrue(try run("""
          <xsl:template match="/"><out><xsl:namespace name="p">urn:made-up</xsl:namespace></out></xsl:template>
        """).contains("xmlns:p=\"urn:made-up\""))
    }

    func testTheNamespaceURIMayBeComputed() throws {
        XCTAssertTrue(try run("""
          <xsl:template match="/"><out><xsl:namespace name="p"
            select="concat('urn:','made-up')"/></out></xsl:template>
        """).contains("xmlns:p=\"urn:made-up\""))
    }
}

/// Namespaces on the way OUT — measured against a real OOXML document
/// where the difference was 338KB.
final class CopiedNamespaceTests: XCTestCase {

    private func run(_ body: String, on xml: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          \(body)
        </xsl:stylesheet>
        """, document: xml)
            .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
    }

    private let identity = """
      <xsl:template match="@*|node()"><xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy></xsl:template>
    """

    func testCopyCarriesNamespaceNodes() throws {
        // §11.9.2. Without this each element declared what its own name
        // needed, where it needed it: a real Word document came out
        // with 4,683 copies of `xmlns:w14` against Saxon's handful, for
        // trees that were otherwise identical.
        let xml = "<w:doc xmlns:w=\"urn:w\" xmlns:x=\"urn:x\"><w:p x:id=\"1\"/><w:p x:id=\"2\"/></w:doc>"
        let out = try run(identity, on: xml)
        XCTAssertEqual(out.components(separatedBy: "xmlns:x=").count - 1, 1,
                       "declared more than once: \(out)")
    }

    func testTheXMLPrefixIsNeverDeclared() throws {
        // XML Names §3: `xml` is bound everywhere without a
        // declaration, and declaring it is noise at best. Every other
        // `w:t` in a Word document carries xml:space, which is how 381
        // of them appeared.
        let xml = "<d><t xml:space=\"preserve\">  keep  </t></d>"
        let out = try run(identity, on: xml)
        XCTAssertFalse(out.contains("xmlns:xml"), out)
        XCTAssertTrue(out.contains("xml:space=\"preserve\""), out)
    }
}
