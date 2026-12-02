import XCTest
import XDM
import XPath
@testable import XSLT

/// fn:element-available (XSLT 3.0 §24.2.2) answers from ONE declared
/// table, `XSLTElements`, which is also the door in front of the
/// compiler's instruction switch. These tests walk the table and compile
/// each name, so the switch and the table cannot drift apart.
final class ElementAvailableTests: XCTestCase {

    /// Every element XSLT 3.0 defines (its `element-NAME` anchors), as
    /// `tools/spec-queries.lisp`'s `:xslt-elements` answered for
    /// specs/xslt-30 on 2026-10-17 — the closed domain the table covers.
    static let specElements = """
        accept accumulator accumulator-rule analyze-string apply-imports apply-templates assert
        attribute attribute-set break call-template catch character-map choose comment
        context-item copy copy-of decimal-format document element evaluate expose fallback
        for-each for-each-group fork function global-context-item if import import-schema
        include iterate key map map-entry matching-substring merge merge-action merge-key
        merge-source message mode namespace namespace-alias next-iteration next-match
        non-matching-substring number on-completion on-empty on-non-empty otherwise output
        output-character override package param perform-sort preserve-space
        processing-instruction result-document sequence sort source-document strip-space
        stylesheet template text transform try use-package value-of variable when
        where-populated with-param
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// The spec's `Category: instruction` elements (`:instruction-elements`,
    /// the same date).
    static let specInstructions = """
        analyze-string apply-imports apply-templates assert attribute break call-template
        choose comment copy copy-of document element evaluate fallback for-each
        for-each-group fork if iterate map map-entry merge message namespace next-iteration
        next-match number on-empty on-non-empty perform-sort processing-instruction
        result-document sequence source-document text try value-of variable where-populated
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    func testTheTableCoversExactlyTheSpecsElements() {
        XCTAssertEqual(Set(XSLTElements.defined.keys), Set(Self.specElements))
        XCTAssertEqual(Self.specElements.count, XSLTElements.defined.count)
        // An instruction is implemented as one, or not at all (xsl:fallback,
        // read by compileBody, is the one instruction read by its parent).
        for name in Self.specInstructions where name != "fallback" {
            let role = XSLTElements.role(name)
            XCTAssertTrue(role == nil || role == .instruction, "\(name): \(String(describing: role))")
        }
        for (name, role) in XSLTElements.defined where role == .instruction {
            XCTAssertTrue(Self.specInstructions.contains(name), "\(name) is not an instruction")
        }
    }

    /// Why compiling NAME in a sequence constructor failed: true when it
    /// was refused as not implemented (any other error means understood).
    private func refusedAsUnimplemented(_ markup: String, topLevel: Bool = false) -> Bool {
        let body = topLevel ? markup
            : #"<xsl:template name="t" xmlns:xs="http://www.w3.org/2001/XMLSchema">\#(markup)</xsl:template>"#
        do {
            _ = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              \(body)
            </xsl:stylesheet>
            """)
            return false
        } catch XSLTError.unsupportedInstruction {
            return true
        } catch {
            return false
        }
    }

    /// THE drift guard: every instruction row compiles (its absence of
    /// attributes may be another static error, never "not implemented"),
    /// and every instruction the table does not claim is refused.
    func testEveryInstructionRowCompilesAndEveryOtherIsRefused() {
        for name in Self.specInstructions where name != "fallback" {
            let claimed = XSLTElements.role(name) == .instruction
            XCTAssertEqual(refusedAsUnimplemented("<xsl:\(name)/>"), !claimed,
                           "xsl:\(name): the table says \(claimed ? "implemented" : "not implemented")")
        }
        // A declaration or a part in a sequence constructor is not an
        // instruction, whatever its row.
        XCTAssertTrue(refusedAsUnimplemented("<xsl:template/>"))
        XCTAssertTrue(refusedAsUnimplemented("<xsl:when/>"))
    }

    /// Every top-level declaration row compiles at the top level.
    func testEveryDeclarationRowIsReadAtTheTopLevel() {
        let roots: Set<String> = ["stylesheet", "transform", "package"]
        for (name, role) in XSLTElements.defined where role == .declaration && !roots.contains(name) {
            XCTAssertFalse(refusedAsUnimplemented("<xsl:\(name)/>", topLevel: true), "xsl:\(name)")
        }
        // The control: a package-composition declaration is refused.
        XCTAssertTrue(refusedAsUnimplemented("<xsl:use-package/>", topLevel: true))
    }

    private func evaluate(_ expression: String, namespaces: String = "") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
            xmlns:t="http://www.w3.org/1999/XSL/Transform" xmlns:o="urn:other" \(namespaces)>
          <xsl:output method="text"/>
          <xsl:template match="/"><xsl:value-of select="\(expression)"/></xsl:template>
        </xsl:stylesheet>
        """)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        return try Serializer.serialize(result, parameters: compiled.serialization)
    }

    func testTheFunctionAnswersFromTheTable() throws {
        for (name, expected) in [("xsl:value-of", "true"), ("t:value-of", "true"),
                                 ("xsl:sort", "true"), ("xsl:template", "true"),
                                 ("xsl:stylesheet", "true"), ("xsl:fallback", "true"),
                                 ("xsl:evaluate", "true"), ("xsl:merge", "true"),
                                 ("xsl:fried-fish", "false"), ("t:values-of", "false"),
                                 ("Q{http://www.w3.org/1999/XSL/Transform}iterate", "true"),
                                 ("o:assign", "false"), ("value-of", "false")] {
            XCTAssertEqual(try evaluate("element-available('\(name)')"), expected, name)
        }
        // An unprefixed name takes the default namespace in scope.
        XCTAssertEqual(try evaluate("element-available('if')",
                                    namespaces: #"xmlns="http://www.w3.org/1999/XSL/Transform""#),
                       "true")
    }

    /// XTDE1440: "the argument does not evaluate to a string that is a
    /// valid EQName, or ... a lexical QName with a prefix for which no
    /// namespace declaration is present in the static context".
    func testXTDE1440() {
        for argument in ["'nope:if'", "'1 2'", "''"] {
            XCTAssertThrowsError(try evaluate("element-available(\(argument))"), argument) { error in
                XCTAssertEqual(ShadowAttributeTests.code(of: error), "XTDE1440", "\(error)")
            }
        }
    }

    /// In a use-when, where the use-when cases ask it.
    func testInAUseWhen() throws {
        let compiled = try StylesheetCompiler.compile(source: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:output method="text"/>
          <xsl:template match="/">
            <xsl:value-of select="'a'" use-when="element-available('xsl:value-of')"/>
            <xsl:evaluate xpath="&quot;'b'&quot;" use-when="element-available('xsl:evaluate')"/>
          </xsl:template>
        </xsl:stylesheet>
        """)
        let result = try Transformer(compiled).run(on: try XMLLoader.load(string: "<d/>"))
        // xsl:evaluate is available since plan-0028 S3
        XCTAssertEqual(try Serializer.serialize(result, parameters: compiled.serialization), "ab")
    }
}
