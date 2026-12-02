import XCTest
import XDM
import XPath
@testable import XSLT

/// `xsl:include`, `xsl:import` and `xsl:apply-imports` — stylesheets
/// in more than one file, which is how they are written as soon as
/// there is a layer between the page and the row.
final class ModuleTests: XCTestCase {

    private let base = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
      <xsl:template match="p">[base <xsl:value-of select="."/>]</xsl:template>
      <xsl:template match="q">[q]</xsl:template>
      <xsl:variable name="v" select="'base-v'"/>
    </xsl:stylesheet>
    """

    private func run(_ body: String, on xml: String = "<d><p>x</p><q/></d>") throws -> String {
        let modules = ["base.xsl": base]
        return try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>\(body)
        </xsl:stylesheet>
        """, document: xml, resolve: { href in
            guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return text
        })
    }

    func testIncludeBringsInTemplates() throws {
        XCTAssertEqual(try run("""
          <xsl:include href="base.xsl"/>
          <xsl:template match="/"><xsl:apply-templates select="//p|//q"/></xsl:template>
        """), "[base x][q]")
    }

    func testIncludeBringsInOtherDeclarations() throws {
        XCTAssertEqual(try run("""
          <xsl:include href="base.xsl"/>
          <xsl:template match="/"><xsl:value-of select="$v"/></xsl:template>
        """), "base-v")
    }

    func testAnImportingModuleWinsWhateverThePriorities() throws {
        // Precedence is compared BEFORE priority — that is the whole
        // difference between import and include.
        XCTAssertEqual(try run("""
          <xsl:import href="base.xsl"/>
          <xsl:template match="p">[mine]</xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//p|//q"/></xsl:template>
        """), "[mine][q]")
    }

    func testApplyImportsReachesTheOverriddenTemplate() throws {
        XCTAssertEqual(try run("""
          <xsl:import href="base.xsl"/>
          <xsl:template match="p">(<xsl:apply-imports/>)</xsl:template>
          <xsl:template match="/"><xsl:apply-templates select="//p"/></xsl:template>
        """), "([base x])")
    }

    func testWithoutAResolverTheDeclarationIsREFUSED() throws {
        // Not ignored. Dropping a module drops every template in it,
        // and the transform would succeed with output that is missing
        // whatever the module was for.
        XCTAssertThrowsError(try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:include href="base.xsl"/><xsl:template match="/"/>
        </xsl:stylesheet>
        """, document: "<d/>"))
    }

    // MARK: - Where an href resolves (RFC 3986 §5.2, URIReference)

    /// The hrefs the resolver is ASKED for when MAIN (at BASE) imports
    /// or includes HREF, and that module includes `leaf.xsl`.
    private func requested(_ href: String, base: String,
                           declaration: String = "import") throws -> [String] {
        var asked: [String] = []
        let leaf = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="q">[leaf]</xsl:template>
        </xsl:stylesheet>
        """
        let lib = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:include href="leaf.xsl"/>
          <xsl:template match="p">[lib]</xsl:template>
        </xsl:stylesheet>
        """
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:\(declaration) href="\(href)"/>
          <xsl:template match="/"><xsl:apply-templates select="//p|//q"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: base, resolve: { uri in
            asked.append(uri)
            return uri.hasSuffix("leaf.xsl") ? leaf : lib
        })
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d><p/><q/></d>"))
        XCTAssertEqual(Serializer.serialize(result, method: compiled.outputMethod), "[lib][leaf]")
        return Array(Set(asked)).sorted()
    }

    /// The defect: `…/sico/file:///Users/…`.
    func testAnAbsoluteFileURIImportIsTakenAsIs() throws {
        XCTAssertEqual(try requested("file:///Users/x/lib.xsl", base: "/work/sico/main.xsl"),
                       ["file:///Users/x/leaf.xsl", "file:///Users/x/lib.xsl"])
        XCTAssertEqual(try requested("file:///Users/x/lib.xsl", base: "/work/sico/main.xsl",
                                     declaration: "include"),
                       ["file:///Users/x/leaf.xsl", "file:///Users/x/lib.xsl"])
    }

    /// The control: a relative href still resolves against the module.
    func testARelativeImportResolvesAgainstTheImportingModule() throws {
        XCTAssertEqual(try requested("../lib/lib.xsl", base: "/work/sico/main.xsl"),
                       ["/work/lib/leaf.xsl", "/work/lib/lib.xsl"])
        XCTAssertEqual(try requested("lib.xsl", base: "file:///work/sico/main.xsl"),
                       ["file:///work/sico/leaf.xsl", "file:///work/sico/lib.xsl"])
    }

    /// A "/" in the base's query or fragment is not a directory.
    func testTheBaseQueryAndFragmentTakeNoPart() throws {
        XCTAssertEqual(try requested("lib.xsl", base: "http://e.com/s/main.xsl?v=a/b#f/g"),
                       ["http://e.com/s/leaf.xsl", "http://e.com/s/lib.xsl"])
    }

    /// fn:doc and document() resolve through the same owner.
    func testDocAndDocumentResolveThroughTheSameOwner() throws {
        var asked: [String] = []
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="count((doc('file:///abs/a.xml'),
              doc('rel/b.xml'), document('../c.xml'))//x)"/></xsl:template>
        </xsl:stylesheet>
        """, baseURI: "file:///work/sico/main.xsl?q=1/2")
        var engine = Transformer(compiled)
        engine.documents = { uri in asked.append(uri); return "<x/>" }
        let result = try engine.run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(result.stringValue, "3")
        XCTAssertEqual(asked.sorted(), ["file:///abs/a.xml", "file:///work/c.xml",
                                        "file:///work/sico/rel/b.xml"])
    }
}
