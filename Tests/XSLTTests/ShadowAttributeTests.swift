import XCTest
import XDM
import XPath
@testable import XSLT

/// Static parameters and variables (XSLT 3.0 §9.5, §9.7), SHADOW
/// ATTRIBUTES (§3.13.2) read at the compiler's one attribute door, and
/// INHERIT-NAMESPACES on xsl:copy, xsl:element and literal result
/// elements (§11.9.1, §11.2, §11.1.2).
final class ShadowAttributeTests: XCTestCase {

    // MARK: - The W3C cases (W3CPinnedCases.generated.swift)

    /// The cases this package does not pass, each with its reason. Every
    /// other pinned case must pass, and each of these must still fail —
    /// so a fix shows up here as well as a regression.
    static let knownFailures: [String: String] = {
        let byReason: [String: [String]] = [
            "fn:unparsed-entity-uri / -public-id are not implemented": ["use-when-0407a"],
            "XPST0051 (an unknown atomic type in `instance of`) is not raised by the parser":
                ["use-when-0125"],
            "external parsed entities in the stylesheet are not expanded": ["use-when-0136"],
            // static-029/030 left with fn:json-to-xml (M2, 2026-10-21),
            // static-028 with fn:parse-xml (N1, 2026-10-21)
            // the survey residue (swift-l4), each a regression with its fix to come
        ]
        var table: [String: String] = [:]
        for (reason, names) in byReason { for name in names { table[name] = reason } }
        return table
    }()

    /// ARBITRATED disagreements: cases where the catalog's expected code and
    /// the spec's text disagree, and this engine follows the text. Each
    /// names the code it raises, which the table pins exactly (a case here
    /// that started passing, or raised anything else, fails), and the
    /// sentence it raises it by — as the CL engine books its XSLT 3.0
    /// residue (the queue's decision, 2026-10-17: keep the spec text's code).
    static let arbitrated: [String: (catalog: String, ours: String, sentence: String)] = [
        // §9.2.2 makes an `as` that rejects () with no default implicitly
        // mandatory; the case expects a TEMPLATE parameter's code, and its
        // own note says "this error seems to have disappeared from the spec".
        "static-012": (catalog: "XTDE0700", ours: "XTDE0050", sentence:
            "[ERR XTDE0050] It is a dynamic error if a stylesheet declares a visible stylesheet "
            + "parameter that is explicitly or implicitly mandatory, and no value for this "
            + "parameter is supplied when the stylesheet is primed. ... If the parameter is a "
            + "static parameter then the value must be supplied prior to the static analysis phase."),
        // The select's value does not convert to the `as`; the catalog's
        // change note: "Bug 28355 resolution ended up using XTDE0050".
        "static-013": (catalog: "XTDE0050", ours: "XTTE0570", sentence:
            "[ERR XTTE0570] It is a type error if the supplied value of a variable cannot be "
            + "converted to the required type."),
    ]

    func testThePinnedW3CCases() throws {
        var outcomes: [String: String] = [:]
        for testCase in W3CPinnedCases.cases {
            outcomes[testCase.name] = Self.outcome(of: testCase)
        }
        for (name, outcome) in outcomes.sorted(by: { $0.key < $1.key }) {
            if ProcessInfo.processInfo.environment["W3C_PIN_TRACE"] != nil {
                print("PIN \(name): \(outcome)")
            }
            if let arbitrated = Self.arbitrated[name] {
                XCTAssertTrue(outcome.hasPrefix("error \(arbitrated.ours):"),
                              "\(name) (arbitrated: \(arbitrated.ours) by the spec's text, "
                              + "the catalog says \(arbitrated.catalog)): \(outcome)")
            } else if let reason = Self.knownFailures[name] {
                XCTAssertNotEqual(outcome, "pass", "\(name) now passes — drop it from knownFailures (\(reason))")
            } else {
                XCTAssertEqual(outcome, "pass", name)
            }
        }
        XCTAssertEqual(outcomes.count, 182)
    }

    static func outcome(of testCase: W3CPinnedCases.Case) -> String {
        do {
            var staticParameters: [String: XDMSequence] = [:]
            var parameters: [String: XDMSequence] = [:]
            for (name, select, isStatic) in testCase.params {
                let value = try XPathEvaluator.eval(try XPathParser.parse(select), XPathEnvironment())
                parameters[name] = value
                if isStatic { staticParameters[name] = value }
            }
            guard let sheet = W3CPinnedCases.stylesheets[testCase.stylesheet] else {
                return "no stylesheet"
            }
            let compiled = try StylesheetCompiler.compile(
                source: sheet, baseURI: testCase.stylesheet,
                resolve: { href in
                    guard let text = W3CPinnedCases.stylesheets[href] else {
                        throw XSLTError.notAStylesheet("module \(href)")
                    }
                    return text
                },
                staticParameters: staticParameters)
            var transformer = Transformer(compiled)
            // as W3CSuiteTests: a source-less case whose stylesheet
            // declares xsl:initial-template is invoked by it (§2.3.2)
            transformer.initialTemplate = testCase.initialTemplate
                ?? (testCase.source == nil && compiled.namedTemplate("xsl:initial-template") != nil
                    ? "xsl:initial-template" : nil)
            let result = try transformer.run(on: try XMLLoader.load(string: testCase.source ?? "<d/>"),
                                             parameters: parameters)
            // any-of: the assertions pass the case without an error
            if !testCase.errors.isEmpty && !testCase.anyOf {
                return "no error (expected \(testCase.errors.joined(separator: " | ")))"
            }
            for assertion in testCase.asserts {
                let value = try XPathEvaluator.eval(try XPathParser.parse(assertion),
                                                    XPathEnvironment(contextItem: .node(result)))
                guard try value.effectiveBooleanValue() else {
                    return "assert failed: \(assertion) on \(Serializer.fragment(result))"
                }
            }
            if let expected = testCase.assertXML,
               !XSLTCorpusTests.sameTree(Serializer.fragment(result), expected) {
                return "assert-xml failed: \(Serializer.fragment(result))"
            }
            // The catalog's string values are compared with surrounding
            // whitespace trimmed: the cases write the expected value bare
            // where the stylesheet's text node carries its indentation.
            if let expected = testCase.assertStringValue,
               result.stringValue != expected,
               result.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) != expected {
                return "assert-string-value failed: \(result.stringValue.debugDescription)"
            }
            if testCase.anyOf && testCase.asserts.isEmpty && testCase.assertXML == nil
                && testCase.assertStringValue == nil {
                return "no error (expected \(testCase.errors.joined(separator: " | ")))"
            }
            return "pass"
        } catch {
            if let code = code(of: error), testCase.errors.contains(code) { return "pass" }
            return "error \(code(of: error) ?? "?"): \(error)"
        }
    }

    static func code(of error: Error) -> String? {
        switch error {
        case let error as XDMError: return error.code.value
        case let error as ParseDiagnostic: return error.code.value
        case XSLTError.staticError(let code, _): return code.value
        default: return nil
        }
    }

    // MARK: - Shadow attributes

    private func transform(_ body: String, staticParameters: [String: XDMSequence] = [:],
                           parameters: [String: XDMSequence] = [:],
                           on xml: String = "<d><p>x</p></d>") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:f="urn:f" exclude-result-prefixes="xs f">
          \(body)
        </xsl:stylesheet>
        """, staticParameters: staticParameters)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: xml),
                                                   parameters: parameters)
        return try Serializer.serialize(result, parameters: compiled.serialization)
    }

    /// A shadow on a DECLARATION: xsl:output's method, from a static
    /// parameter supplied at compile time — and its default.
    func testAShadowMethodOnXslOutput() throws {
        let body = """
          <xsl:param name="M" static="yes" select="'xml'"/>
          <xsl:output method="xml" _method="{$M}"/>
          <xsl:template match="/"><o>t</o></xsl:template>
        """
        XCTAssertEqual(try transform(body, staticParameters: ["M": [.atomic(.string("text"))]]), "t")
        XCTAssertEqual(try transform(body), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<o>t</o>")
    }

    /// A shadow on an expression attribute: `_select` replaces `select`,
    /// whose own (invalid) value is then ignored — "it is not an error if
    /// the non-shadow attribute has an invalid value".
    func testAShadowSelectReplacesTheAttribute() throws {
        XCTAssertEqual(try transform("""
          <xsl:variable name="E" static="yes" select="'count(//p)'"/>
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="))invalid((" _select="{$E}"/></xsl:template>
        """), "1")
    }

    /// The control: an underscored attribute on a LITERAL RESULT ELEMENT
    /// is an ordinary attribute (shadow-007), and `xsl:`-namespaced
    /// attributes are not shadowed.
    func testAnUnderscoreOnALiteralResultElementIsAnAttribute() throws {
        XCTAssertEqual(try transform("""
          <xsl:template match="/"><o _a="{1+1}"/></xsl:template>
        """), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<o _a=\"2\"/>")
    }

    /// §5.6.1: an enclosed expression is optional — empty, whitespace or
    /// comments only — and its value is a zero-length string. Any value
    /// template, not only a shadow's (shadow-001 needs it).
    func testAnAbsentEnclosedExpressionIsAZeroLengthString() throws {
        XCTAssertEqual(try transform("""
          <xsl:template match="/"><o a="x{}y{  }z{ (: c (: nested :) :) }!"/></xsl:template>
        """), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<o a=\"xyz!\"/>")
        XCTAssertThrowsError(try transform("""
          <xsl:template match="/"><o a="{ (: unclosed }"/></xsl:template>
        """))
    }

    /// §9.7: a static expression sees only STATIC variables declared
    /// before it. A non-static global is not in scope — XPST0008, the
    /// XPath static error for an undeclared variable.
    func testAShadowNamingANonStaticVariableIsXPST0008() throws {
        XCTAssertThrowsError(try transform("""
          <xsl:variable name="v" select="'count(//p)'"/>
          <xsl:template match="/"><xsl:value-of _select="{$v}"/></xsl:template>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XPST0008", "\(error)") }
        // A local variable is not static either.
        XCTAssertThrowsError(try transform("""
          <xsl:template match="/"><xsl:variable name="w" select="'.'"/>
            <xsl:value-of _select="{$w}"/></xsl:template>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XPST0008", "\(error)") }
    }

    /// "…whose declarations occur prior to the element containing the
    /// static expression in stylesheet tree order": a LATER static
    /// variable is not in scope, nor a static variable in its own select.
    func testAStaticVariableIsInScopeOnlyAfterItsDeclaration() throws {
        XCTAssertThrowsError(try transform("""
          <xsl:template match="/"><xsl:value-of _select="{$LATER}"/></xsl:template>
          <xsl:variable name="LATER" static="yes" select="'1'"/>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XPST0008", "\(error)") }
        XCTAssertThrowsError(try transform("""
          <xsl:variable name="S" static="yes" select="$S"/>
          <xsl:template match="/"/>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XPST0008", "\(error)") }
        // The control: declared before, in scope — and a static
        // variable may read an earlier one.
        XCTAssertEqual(try transform("""
          <xsl:variable name="A" static="yes" select="'cou'"/>
          <xsl:variable name="B" static="yes" select="$A || 'nt(//p)'"/>
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of _select="{$B}"/></xsl:template>
        """), "1")
    }

    /// "Stylesheet functions are not included in the context."
    func testAStylesheetFunctionIsNotInAStaticContext() throws {
        XCTAssertThrowsError(try transform("""
          <xsl:function name="f:one" as="xs:string"><xsl:sequence select="'1'"/></xsl:function>
          <xsl:template match="/"><xsl:value-of _select="{f:one()}"/></xsl:template>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XPST0017", "\(error)") }
    }

    /// A static parameter is fixed at COMPILE time: a run-time value is
    /// ignored; a required one not supplied is XTDE0050.
    func testAStaticParameterIsFixedAtCompileTime() throws {
        let body = """
          <xsl:param name="P" static="yes" select="'default'"/>
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="$P"/></xsl:template>
        """
        XCTAssertEqual(try transform(body), "default")
        XCTAssertEqual(try transform(body, staticParameters: ["P": [.atomic(.string("given"))]]), "given")
        XCTAssertEqual(try transform(body, parameters: ["P": [.atomic(.string("run time"))]]), "default")
        XCTAssertThrowsError(try transform("""
          <xsl:param name="R" static="yes" required="yes"/>
          <xsl:template match="/"/>
        """)) { error in XCTAssertEqual(Self.code(of: error), "XTDE0050", "\(error)") }
    }

    // MARK: - A static declaration's `as` (StaticScope.typed)

    private func staticValue(_ declaration: String,
                             supplied: [String: XDMSequence] = [:]) throws -> String {
        try transform("""
          \(declaration)
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="$P instance of xs:integer, $P" separator="|"/></xsl:template>
        """, staticParameters: supplied)
    }

    /// The function conversion rules: an untypedAtomic supplied value is
    /// CAST to the declared atomic type, a decimal-valued select is
    /// PROMOTED where that is allowed, and the converted value is what
    /// every later reader sees.
    func testTheDeclaredTypeConvertsASuppliedValue() throws {
        XCTAssertEqual(try staticValue(#"<xsl:param name="P" static="yes" as="xs:integer"/>"#,
                                       supplied: ["P": [.atomic(.untypedAtomic("42"))]]), "true|42")
        // no `as`: the value as given
        XCTAssertEqual(try staticValue(#"<xsl:param name="P" static="yes"/>"#,
                                       supplied: ["P": [.atomic(.untypedAtomic("42"))]]), "false|42")
        // a computed value too, and a use-when reads the converted one
        XCTAssertEqual(try transform("""
          <xsl:variable name="D" static="yes" as="xs:double" select="1"/>
          <xsl:output method="text"/>
          <xsl:template match="/" use-when="$D instance of xs:double">double</xsl:template>
          <xsl:template match="/" priority="-9">not</xsl:template>
        """), "double")
    }

    /// A value that does not convert: XTTE0590 when the caller supplied it,
    /// XTTE0570 when the declaration computed it (each error's own text).
    func testAValueThatDoesNotConvert() throws {
        XCTAssertThrowsError(try staticValue(#"<xsl:param name="P" static="yes" as="xs:integer"/>"#,
                                             supplied: ["P": [.atomic(.string("42"))]])) { error in
            XCTAssertEqual(Self.code(of: error), "XTTE0590", "\(error)")
        }
        XCTAssertThrowsError(try staticValue(#"<xsl:param name="P" static="yes" as="xs:integer" select="'x'"/>"#)) { error in
            XCTAssertEqual(Self.code(of: error), "XTTE0570", "\(error)")
        }
        XCTAssertThrowsError(try staticValue(#"<xsl:variable name="P" static="yes" as="xs:integer" select="1, 2"/>"#)) { error in
            XCTAssertEqual(Self.code(of: error), "XTTE0570", "\(error)")
        }
    }

    /// §9.2.2: with no default, the implicit default is () when there is an
    /// `as` (else ""); an `as` that rejects () makes the parameter
    /// implicitly mandatory, XTDE0050 when it is not supplied.
    func testTheImplicitDefault() throws {
        XCTAssertEqual(try transform("""
          <xsl:param name="P" static="yes" as="xs:integer?"/>
          <xsl:param name="Q" static="yes"/>
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="count($P), string-length($Q), $Q instance of xs:string"/></xsl:template>
        """), "0 0 true")
        XCTAssertThrowsError(try staticValue(#"<xsl:param name="P" static="yes" as="xs:integer"/>"#)) { error in
            XCTAssertEqual(Self.code(of: error), "XTDE0050", "\(error)")
        }
    }

    /// §9.6: a static declaration has empty content (XTSE0010), a static
    /// xsl:variable has a select (XTSE0010), a required one none (XTSE0010),
    /// and select with content is XTSE0620; content use-when excludes is
    /// not content.
    func testAStaticDeclarationsContent() throws {
        for (declaration, expected) in [
            (#"<xsl:param name="P" static="yes">1</xsl:param>"#, "XTSE0010"),
            (#"<xsl:variable name="P" static="yes"/>"#, "XTSE0010"),
            (#"<xsl:param name="P" static="yes" required="yes" select="1"/>"#, "XTSE0010"),
            (#"<xsl:variable name="P" static="yes" select="1"><x/></xsl:variable>"#, "XTSE0620"),
        ] {
            XCTAssertThrowsError(try staticValue(declaration), declaration) { error in
                XCTAssertEqual(Self.code(of: error), expected, declaration)
            }
        }
        XCTAssertEqual(try staticValue("""
          <xsl:variable name="P" static="yes" select="7"><x xsl:use-when="false()"/>
          </xsl:variable>
        """), "true|7")
    }

    /// A static variable declared in an IMPORTED module is in scope after
    /// the import, and a shadow `_href` reads a static variable (shadow-004).
    func testAStaticVariableCrossesAnImport() throws {
        let modules = [
            "lib.xsl": """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:variable name="WHICH" static="yes" select="'two'"/>
            </xsl:stylesheet>
            """,
            "two.xsl": """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:template match="/">[two]</xsl:template>
            </xsl:stylesheet>
            """,
        ]
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:import href="lib.xsl"/>
          <xsl:include _href="{$WHICH}.xsl"/>
          <xsl:output method="text"/>
        </xsl:stylesheet>
        """, resolve: { href in
            guard let text = modules[href] else { throw XSLTError.notAStylesheet(href) }
            return text
        })
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(try Serializer.serialize(result, parameters: compiled.serialization), "[two]")
    }

    // MARK: - inherit-namespaces

    /// The in-scope prefixes of the inner element `i` of a result built
    /// in a variable, so the TREE is asked rather than a serialization
    /// (which cannot express non-inheritance in XML 1.0).
    private func innerPrefixes(_ construct: String) throws -> String {
        try transform("""
          <xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:variable name="v">\(construct)</xsl:variable>
            <xsl:value-of select="sort(in-scope-prefixes($v//*:i)[. != 'xml'])" separator=","/>
          </xsl:template>
        """, on: "<d xmlns:src='urn:src'/>")
    }

    /// The inner element is COMPUTED: a literal result element `i` would
    /// copy its own in-scope stylesheet namespaces, `a` among them
    /// (§11.1.3), whatever its parent passed down.
    func testInheritNamespacesOnALiteralResultElement() throws {
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a" xsl:inherit-namespaces="no"><xsl:element name="i"/></o>
        """), "")
        // The control: yes, and absent.
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a" xsl:inherit-namespaces="yes"><xsl:element name="i"/></o>
        """), "a")
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a"><xsl:element name="i"/></o>
        """), "a")
        // A literal inner element declares what it has in scope itself.
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a" xsl:inherit-namespaces="no"><i xmlns:b="urn:b"/></o>
        """), "a,b")
    }

    func testInheritNamespacesOnXslCopy() throws {
        // xsl:copy of the source's d (in scope: src) around a computed i.
        XCTAssertEqual(try innerPrefixes("""
          <xsl:for-each select="/d"><xsl:copy inherit-namespaces="no"><xsl:element name="i"/></xsl:copy></xsl:for-each>
        """), "")
        XCTAssertEqual(try innerPrefixes("""
          <xsl:for-each select="/d"><xsl:copy><xsl:element name="i"/></xsl:copy></xsl:for-each>
        """), "src")
        // The shadow form copy-0612 uses.
        XCTAssertEqual(try transform("""
          <xsl:param name="INHERIT" static="yes" select="'no'"/>
          <xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:variable name="v"><xsl:for-each select="/d"><xsl:copy _inherit-namespaces="{$INHERIT}"><xsl:element name="i"/></xsl:copy></xsl:for-each></xsl:variable>
            <xsl:value-of select="sort(in-scope-prefixes($v//i)[. != 'xml'])" separator=","/>
          </xsl:template>
        """, on: "<d xmlns:src='urn:src'/>"), "")
    }

    func testInheritNamespacesOnXslElement() throws {
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a"><xsl:element name="m" inherit-namespaces="no"><i/></xsl:element></o>
        """), "a")   // i is a literal result element: it declares a itself
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a"><xsl:element name="m" inherit-namespaces="no"><xsl:element name="i"/></xsl:element></o>
        """), "")
        XCTAssertEqual(try innerPrefixes("""
          <o xmlns:a="urn:a"><xsl:element name="m"><xsl:element name="i"/></xsl:element></o>
        """), "a")
    }

    /// A deep copy keeps the original's namespace nodes at every level,
    /// non-inheritance included; and the pieces sink agrees with the tree.
    func testACopyAndThePiecesSinkKeepNonInheritance() throws {
        XCTAssertEqual(try innerPrefixes("""
          <xsl:variable name="w"><o xmlns:a="urn:a" xsl:inherit-namespaces="no"><xsl:element name="i"/></o></xsl:variable>
          <xsl:copy-of select="$w"/>
        """), "")
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><o xmlns:a="urn:a" xsl:inherit-namespaces="no"><xsl:element name="i"/></o></xsl:template>
        </xsl:stylesheet>
        """)
        let source = try XMLLoader.load(string: "<d/>")
        let tree = try Transformer(compiled).run(on: source)
        let pieces = try Transformer(compiled).runPieces(on: source)
        func prefixes(_ root: any XDMNode) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse("sort(in-scope-prefixes(//i)[. != 'xml'])"),
                                    XPathEnvironment(contextItem: .node(root)))
                .map(\.stringValue).joined(separator: ",")
        }
        XCTAssertEqual(try prefixes(tree), "")
        XCTAssertEqual(try prefixes(pieces), "")
        XCTAssertEqual(try prefixes(TreeNode.deepCopy(of: pieces)), "")
    }
}
