import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `xsl:function/@name` is an EQName, not a lexical QName —
/// `Q{uri}local` names a namespace without a prefix and without a
/// colon (XSLT 3.0; XTSE0740 is "a stylesheet function has a name that
/// is in no namespace").
///
/// THE BUG THIS FIXES WAS AN OVER-REFUSAL, and that shape is why the
/// [C] rows outnumber the [LB] ones. Both doors that read the
/// attribute — StylesheetCompiler and FunctionPrePass — decided "in no
/// namespace" by scanning for a `:`. `Q{f}text` has none and is
/// nonetheless in namespace `f`, so the port refused to COMPILE every
/// stylesheet the XSLT30TS writes that way: 181 of the survey's
/// refusals, its second-largest bucket.
///
/// A fix that merely stopped refusing would move the same floor and be
/// WRONG. XTSE0740 is a real rule with real instances, and the oracle
/// agrees on them: XSLT30TS `function-0122` declares
/// `Q{}count-elements` and the CL engine raises XTSE0740 for it too —
/// which is how the [C] rows below are known to be right rather than
/// merely conservative.
final class FunctionNameEQNameTests: XCTestCase {

    /// Compile a stylesheet whose only declaration is one xsl:function,
    /// and call it. Returns the serialized result.
    private func run(name: String, call: String,
                     namespaces: String = "xmlns:f=\"urn:f\"") throws -> String {
        let source = """
            <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                            xmlns:xs="http://www.w3.org/2001/XMLSchema" \(namespaces)>
              <xsl:output method="text"/>
              <xsl:function name="\(name)" as="xs:string">
                <xsl:param name="v" as="xs:string"/>
                <xsl:sequence select="concat('[', $v, ']')"/>
              </xsl:function>
              <xsl:template match="/"><xsl:value-of select="\(call)"/></xsl:template>
            </xsl:stylesheet>
            """
        let compiled = try StylesheetCompiler.compile(source: source, baseURI: "/t/main.xsl")
        let transformer = Transformer(compiled)
        let result = try transformer.run(on: try XMLLoader.load(string: "<principal/>"))
        return Serializer.serialize(result, method: compiled.outputMethod,
                                    characterMap: compiled.characterMap)
    }

    private func code(_ error: Error) -> String? {
        (error as? XDMError)?.code.value
            ?? { if case .staticError(let code, _)? = error as? XSLTError { return code.value }
                 return nil }()
    }

    private func assertRefused(_ expected: String, name: String, call: String,
                               namespaces: String = "xmlns:f=\"urn:f\"",
                               _ message: String, line: UInt = #line) {
        XCTAssertThrowsError(try run(name: name, call: call, namespaces: namespaces),
                             message, line: line) { error in
            XCTAssertEqual(self.code(error), expected, message, line: line)
        }
    }

    // MARK: - [LB] the URIQualifiedName forms, refused before the fix

    func testURIQualifiedNameDeclaresAndCalls() throws {
        // The XSLT30TS's own spelling — `Q{f}text` and friends appear in
        // the suite 25 times across the function sets.
        XCTAssertEqual(try run(name: "Q{urn:f}text", call: "Q{urn:f}text('a')"), "[a]")
    }

    func testURIQualifiedDeclarationCalledByPrefix() throws {
        // TWO SPELLINGS OF ONE NAME MUST MEET — the sentence EXPANDNAME's
        // docstring already made about modes and accumulators. Declared
        // written-out, called by prefix.
        XCTAssertEqual(try run(name: "Q{urn:f}text", call: "f:text('a')"), "[a]")
    }

    func testPrefixedDeclarationCalledByURIQualifiedName() throws {
        // And the same meeting from the other side.
        XCTAssertEqual(try run(name: "f:text", call: "Q{urn:f}text('a')"), "[a]")
    }

    func testURIQualifiedNameWithAColonInTheURI() throws {
        // The URI usually CONTAINS a colon, which is exactly why
        // scanning for one is the wrong test: `Q{http://x/}text` has
        // three, none of them a prefix separator.
        XCTAssertEqual(
            try run(name: "Q{http://x/}text", call: "Q{http://x/}text('a')",
                    namespaces: "xmlns:h=\"http://x/\""),
            "[a]")
    }

    // MARK: - [C] XTSE0740 still fires where the spec says it must

    func testBareNameIsStillInNoNamespace() {
        // The original rule, and it stays. A component name takes no
        // default namespace, so an unprefixed `text` is in none.
        assertRefused("XTSE0740", name: "text", call: "text('a')",
                      "a bare function name is in no namespace")
    }

    func testEmptyURIQualifiedNameIsStillInNoNamespace() {
        // `Q{}local` is the spec's OWN way of writing "no namespace",
        // so it must refuse even though it is an EQName and parses
        // cleanly. XSLT30TS function-0122 is this case and the CL
        // oracle raises XTSE0740 for it — the [C] row with an oracle
        // behind it.
        assertRefused("XTSE0740", name: "Q{}count-elements", call: "Q{}count-elements('a')",
                      "Q{} is the empty namespace, which XTSE0740 forbids")
    }

    func testPrefixBoundToTheEmptyURIDoesNotBind() {
        // A THIRD ROUTE INTO "no namespace" THAT TURNS OUT NOT TO
        // EXIST, and the cell is kept for that finding rather than
        // deleted. I wrote it expecting XTSE0740 — a prefix that
        // resolves to "" would name no namespace — and it answers
        // XTSE0280 instead.
        //
        // It is right and the expectation was wrong: XML 1.0
        // Namespaces forbids an empty value in a declaration for a
        // PREFIX (undeclaring is XML 1.1 only), so `xmlns:e=""` binds
        // nothing at all and `e` is simply undeclared. There is no
        // legal way to reach EXPANDNAME's `uri.isEmpty` branch through
        // a prefix; `Q{}local` above is the only door to the empty
        // namespace, which is why the spec gives it that spelling.
        assertRefused("XTSE0280", name: "e:text", call: "e:text('a')",
                      namespaces: "xmlns:e=\"\"",
                      "xmlns:e=\"\" is not a binding in XML 1.0, so the prefix is undeclared")
    }

    func testUndeclaredPrefixIsXTSE0280NotXTSE0740() {
        // A DIFFERENT sentence: the name may be perfectly well in a
        // namespace, we just cannot tell which. Conflating the two was
        // part of what the shared helper fixed.
        assertRefused("XTSE0280", name: "nope:text", call: "nope:text('a')",
                      "an undeclared prefix is XTSE0280, not XTSE0740")
    }

    // MARK: - [C] the refusal is a STATIC ERROR, not an unsupported feature

    func testRefusalIsAStaticErrorNotUnsupportedInstruction() {
        // The compiler-proper copy used to throw
        // `unsupportedInstruction`, which says "this engine has not
        // implemented that" about a stylesheet the SPEC calls invalid.
        // The survey counts those differently and a reader believes
        // them, so the distinction is worth a cell of its own.
        XCTAssertThrowsError(try run(name: "text", call: "text('a')")) { error in
            guard case .staticError? = error as? XSLTError else {
                return XCTFail("expected a static error, got \(error)")
            }
        }
    }
}
