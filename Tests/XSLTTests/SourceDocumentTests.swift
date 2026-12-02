import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `xsl:source-document` (XSLT 3.0 §18.1): load a document by URI and
/// evaluate a sequence constructor with it as the context item.
/// `streamable="yes"` runs as ordinary evaluation, as §18.1 permits. The
/// CL engine's `exec-source-document` is the reference; the W3C
/// streaming families (si-, sf-, sx-, su-) are the measure, where it
/// was 1048 of the survey's refusals.
final class SourceDocumentTests: XCTestCase {

    static let base = "/suite/tests/main.xsl"

    static let documents: [String: String] = [
        "/suite/tests/books.xml": "<r><b>one</b><b>two</b></r>",
        "/suite/tests/sub/d.xml": "<d>sub</d>",
        "/suite/tests/lib/x.xml": "<x>beside the module</x>",
        "/suite/tests/spaced.xml": "<r>\n  <b>one</b>\n  <b>two</b>\n</r>",
    ]

    private func run(_ body: String, declarations: String = "",
                     modules: [String: String] = [:],
                     resolver: Bool = true) throws -> String {
        let source = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
              <xsl:output method="text"/>
              \(declarations)
              <xsl:template match="/">\(body)</xsl:template>
            </xsl:stylesheet>
            """
        let compiled = try StylesheetCompiler.compile(
            source: source, baseURI: Self.base,
            resolve: { href in
                guard let text = modules[href] else {
                    throw XSLTError.unsupportedInstruction("no module \(href)")
                }
                return text
            })
        var transformer = Transformer(compiled)
        if resolver {
            transformer.documents = { uri in
                guard let text = Self.documents[uri] else {
                    throw XDMError(.FODC0002, "no document \(uri)")
                }
                return text
            }
        }
        let result = try transformer.run(on: try XMLLoader.load(string: "<principal/>"))
        return Serializer.serialize(result, method: compiled.outputMethod,
                                    characterMap: compiled.characterMap)
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value
            ?? { if case .staticError(let code, _)? = error as? XSLTError { return code.value }; return nil }()
    }

    private func assertFails(_ expected: String, _ body: String, declarations: String = "",
                             resolver: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try run(body, declarations: declarations, resolver: resolver),
                             file: file, line: line) { error in
            XCTAssertEqual(code(error), expected, "\(error)", file: file, line: line)
        }
    }

    func testTheLoadedDocumentIsTheContextItem() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml"><xsl:value-of select="count(//b), name(/*), position(), last()"/></xsl:source-document>
            """), "2 r 1 1")
    }

    func testTheHrefIsAnAVTResolvedAgainstTheStaticBase() throws {
        XCTAssertEqual(try run("""
            <xsl:variable name="dir" select="'sub'"/><xsl:source-document href="{$dir}/d.xml"><xsl:value-of select="/d"/></xsl:source-document>
            """), "sub")
    }

    func testAnIncludedModuleResolvesAgainstItsOwnBase() throws {
        let library = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
              <xsl:template name="beside"><xsl:source-document href="x.xml"><xsl:value-of select="/x"/></xsl:source-document></xsl:template>
            </xsl:stylesheet>
            """
        XCTAssertEqual(try run("<xsl:call-template name=\"beside\"/>",
                               declarations: "<xsl:include href=\"lib/inc.xsl\"/>",
                               modules: ["/suite/tests/lib/inc.xsl": library]),
                       "beside the module")
    }

    func testTheDocumentURIIsTheResolvedHref() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="sub/d.xml"><xsl:value-of select="document-uri(/)"/></xsl:source-document>
            """), "/suite/tests/sub/d.xml")
    }

    func testTheFocusOutsideIsRestored() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml"><xsl:value-of select="count(//b)"/></xsl:source-document>|<xsl:value-of select="name(/*)"/>
            """), "2|principal")
    }

    func testStreamableYesRunsAsOrdinaryEvaluation() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml" streamable="yes"><xsl:value-of select="count(r/b)"/></xsl:source-document>
            """), "2")
    }

    func testXslStripSpaceAppliesToTheLoadedDocument() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="spaced.xml"><xsl:value-of select="count(/r/node())"/></xsl:source-document>
            """, declarations: "<xsl:strip-space elements=\"*\"/>"), "2")
        XCTAssertEqual(try run("""
            <xsl:source-document href="spaced.xml"><xsl:value-of select="count(/r/node())"/></xsl:source-document>
            """), "5")
    }

    // MARK: - accumulators (§18.2.2)

    static let counter = """
        <xsl:accumulator name="n" initial-value="0"><xsl:accumulator-rule match="b" select="$value + 1"/></xsl:accumulator>
        """

    func testNamedAccumulatorsAreApplicable() throws {
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml" use-accumulators="n"><xsl:value-of select="accumulator-after('n')"/></xsl:source-document>
            """, declarations: Self.counter), "2")
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml" use-accumulators="#all"><xsl:value-of select="accumulator-after('n')"/></xsl:source-document>
            """, declarations: Self.counter), "2")
    }

    func testTheDefaultIsTheEmptyListNotAll() {
        // "the default value is an empty list": with no use-accumulators,
        // no accumulator applies to the loaded tree.
        assertFails("XTDE3362", """
            <xsl:source-document href="books.xml"><xsl:value-of select="accumulator-after('n')"/></xsl:source-document>
            """, declarations: Self.counter)
    }

    func testAnUndeclaredAccumulatorIsXTSE3300() {
        assertFails("XTSE3300", """
            <xsl:source-document href="books.xml" use-accumulators="nope"><xsl:value-of select="1"/></xsl:source-document>
            """, declarations: Self.counter)
        assertFails("XTSE3300", """
            <xsl:source-document href="books.xml" use-accumulators="#all n"><xsl:value-of select="1"/></xsl:source-document>
            """, declarations: Self.counter)
    }

    func testAnAccumulatorDeclaredAfterTheInstructionIsVisible() throws {
        // The check runs once every declaration is read.
        XCTAssertEqual(try run("""
            <xsl:source-document href="books.xml" use-accumulators="n"><xsl:value-of select="accumulator-after('n')"/></xsl:source-document>
            """, declarations: "<xsl:variable name='unused' select='0'/>" + Self.counter), "2")
    }

    // MARK: - refusals

    func testThereIsNoCurrentTemplateInside() {
        assertFails("XTDE0560", """
            <xsl:source-document href="books.xml"><xsl:next-match/></xsl:source-document>
            """)
    }

    func testAStreamableValueOutsideTheBooleanLexicalSpaceIsXTSE0020() {
        assertFails("XTSE0020", """
            <xsl:source-document href="books.xml" streamable="maybe"><xsl:value-of select="1"/></xsl:source-document>
            """)
    }

    func testValidationAndTypeTogetherAreXTSE1505() {
        assertFails("XTSE1505", """
            <xsl:source-document href="books.xml" validation="strip" type="xs:untyped"><xsl:value-of select="1"/></xsl:source-document>
            """)
    }

    func testAMissingDocumentIsFODC0002() {
        assertFails("FODC0002", """
            <xsl:source-document href="absent.xml"><xsl:value-of select="1"/></xsl:source-document>
            """)
    }

    func testNoResolverIsFODC0002NotAnEmptyDocument() {
        assertFails("FODC0002", """
            <xsl:source-document href="books.xml"><xsl:value-of select="1"/></xsl:source-document>
            """, resolver: false)
    }

    func testAnHrefWithASchemeIsNotResolvedAgainstTheBase() {
        // stream-006's shape: `c:\my\doc\books.xml` names scheme `c`, so
        // it is taken as absolute and is not found.
        assertFails("FODC0002", #"""
            <xsl:source-document href="c:\my\doc\books.xml"><xsl:value-of select="1"/></xsl:source-document>
            """#)
    }
}
