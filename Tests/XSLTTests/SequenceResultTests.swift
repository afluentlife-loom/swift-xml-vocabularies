import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// A sequence constructor's result is a SEQUENCE unless its container is
/// on XSLT 3.0 §5.7's closed list of containers whose content becomes a
/// tree.
///
/// The list, anchor `sequence-constructors`: "This happens when the
/// sequence constructor appears as the content of a literal result
/// element, or of one of the instructions xsl:copy, xsl:element,
/// xsl:document, xsl:result-document, xsl:assert, or xsl:message. It also
/// happens when the sequence constructor is contained in one of the
/// elements xsl:variable, xsl:param, or xsl:with-param, when this
/// instruction has no as attribute."
///
/// Off the list: xsl:function ("The result of the function is the result
/// of evaluating the contained sequence constructor", `function-result`),
/// xsl:accumulator-rule, and a variable-binding element WITH `as`.
///
/// THE PORT INVERTED THE TABLE. It built a tree by default and recognised
/// a sequence for one body shape, `xsl:variable* xsl:sequence`, so
/// `count(f:attribute('x','y'))` was 1 where the REC owes 2.
///
/// ▶ THE CL ORACLE IS WRONG ON FOUR OF THESE, and they are marked [SPEC].
/// It keeps attributes and atomics as items and reads `as` on variables,
/// but it still wraps an ELEMENT-ONLY function body in a document node
/// (F3, F3b, F4, F6). This side follows the REC and the divergence is
/// filed, not copied.
///
/// Falsified by partition, one variant per part of the fix, each on a
/// fresh copy: disabling the item passthrough in `append` reddens F1, V2
/// and F2b; returning a tree from the function reddens the F-cells;
/// ignoring `asSequence` or not reading `as` reddens the V-cells and the
/// accumulator cell. Two cells were added BECAUSE the partition showed a
/// part with no cell of its own: F2b (F2's count cannot tell the integer
/// 25 from the text "25") and A1 (no cell reached the accumulator door).
/// C0-C3, F5 and F7 were green before the fix: they are regression
/// guards, not evidence.
final class SequenceResultTests: XCTestCase {

    private func run(_ declarations: String = "", template: String = "",
                     _ expression: String, source: String = "<r/>") throws -> String {
        let sheet = """
        <xsl:stylesheet version='3.0' xmlns:xsl='http://www.w3.org/1999/XSL/Transform' \
        xmlns:xs='http://www.w3.org/2001/XMLSchema' xmlns:f='urn:f'>\
        <xsl:output method='text'/>\(declarations)\
        <xsl:template match='/'>\(template)<xsl:value-of select="\(expression)"/></xsl:template>\
        </xsl:stylesheet>
        """
        let compiled = try StylesheetCompiler.compile(source: sheet, baseURI: "/t.xsl")
        let transformer = Transformer(compiled)
        let out = try transformer.run(on: try XMLLoader.load(string: source))
        return Serializer.serialize(out, method: compiled.outputMethod,
                                    characterMap: compiled.characterMap)
    }

    // MARK: - controls — each must be able to express FAILURE

    func testControlsCanExpressFailure() throws {
        XCTAssertEqual(try run("", "count((1,2))"), "2", "C0: the probe counts")
        XCTAssertEqual(try run("", "1 instance of xs:string"), "false", "C1: the probe sees a non-match")
    }

    func testVariableWithoutAsIsStillADocument() throws {
        // C2/C3 — ON the list. If the fix over-reached, these go red.
        let v = "<xsl:variable name='v'><a/><b/></xsl:variable>"
        XCTAssertEqual(try run(template: v, "$v instance of document-node()"), "true")
        XCTAssertEqual(try run(template: v, "count($v)"), "1")
    }

    // MARK: - xsl:function — off the list

    func testFunctionSequenceOnlyBody() throws {
        XCTAssertEqual(try run("<xsl:function name='f:f'><xsl:sequence select='(1,2)'/></xsl:function>",
                               "count(f:f())"), "2", "F1")
    }

    func testFunctionAttributePlusAtomicIsTwoItems() throws {
        // F2 — the reported case.
        let f = "<xsl:function name='f:f'><xsl:attribute name='x' select=\"'y'\"/><xsl:sequence select='25'/></xsl:function>"
        XCTAssertEqual(try run(f, "count(f:f())"), "2", "F2")
        // F2b — the ITEM KINDS, which F2's count cannot see: the first is
        // an attribute node, the second the integer 25 and not text.
        XCTAssertEqual(try run(f, "f:f()[1] instance of attribute(x)"), "true", "F2b attribute")
        XCTAssertEqual(try run(f, "f:f()[2] instance of xs:integer"), "true", "F2b integer")
    }

    func testFunctionElementIsAnElementNotADocument() throws {
        // [SPEC] F3/F3b — the CL answers false / true.
        let f = "<xsl:function name='f:f'><e/></xsl:function>"
        XCTAssertEqual(try run(f, "f:f() instance of element()"), "true", "F3")
        XCTAssertEqual(try run(f, "f:f() instance of document-node()"), "false", "F3b")
    }

    func testChildAxisStartsAtTheReturnedElement() throws {
        // [SPEC] F4 — the CL answers "e": the wrapper's child is the element.
        XCTAssertEqual(try run("<xsl:function name='f:f'><e><c/></e></xsl:function>",
                               "name(f:f()/*)"), "c", "F4")
    }

    func testTwoElementsAreTwoItems() throws {
        // [SPEC] F6 — the CL answers 1.
        XCTAssertEqual(try run("<xsl:function name='f:f'><a/><b/></xsl:function>",
                               "count(f:f())"), "2", "F6")
    }

    func testTextBodyStillDoesArithmetic() throws {
        // F5 — THE WRAPPER'S OWN DEFENCE. It existed because collapsing a
        // text-only result to xs:string broke recursive arithmetic; a
        // parentless text node atomizes to xs:untypedAtomic just as the
        // document did. Green before and after: a guard on that claim.
        XCTAssertEqual(try run("<xsl:function name='f:f'><xsl:value-of select=\"'5'\"/></xsl:function>",
                               "f:f() * 2"), "10", "F5")
    }

    func testRecognisedShapeStillWorks() throws {
        XCTAssertEqual(try run("<xsl:function name='f:f'><xsl:variable name='t' select='3'/><xsl:sequence select='$t'/></xsl:function>",
                               "f:f() + 1"), "4", "F7")
    }

    // MARK: - variable-binding elements WITH `as` — off the list

    func testVariableWithAsIsItsContent() throws {
        XCTAssertEqual(try run(template: "<xsl:variable name='v' as='element()'><e/></xsl:variable>",
                               "$v instance of element()"), "true", "V1")
        XCTAssertEqual(try run(template: "<xsl:variable name='v' as='xs:integer'><xsl:sequence select='3'/></xsl:variable>",
                               "$v instance of xs:integer"), "true", "V2")
        XCTAssertEqual(try run(template: "<xsl:variable name='v' as='item()*'><a/><b/></xsl:variable>",
                               "count($v)"), "2", "V3")
    }

    func testParamWithAsDefaultIsItsContent() throws {
        XCTAssertEqual(try run(template: "<xsl:param name='p' as='element()'><e/></xsl:param>",
                               "$p instance of element()"), "true", "V4")
    }

    // MARK: - §5.7.2 simple content — what the sequence result EXPOSED

    /// Three text nodes, which a function can return now that its result
    /// is a sequence and could not while it was one document node.
    static let threeTexts = """
    <xsl:function name='f:t' as='text()*'>\
    <xsl:text>'</xsl:text><xsl:value-of select="'test'"/><xsl:text>'</xsl:text>\
    </xsl:function>
    """

    func testAdjacentTextNodesMergeBeforeTheSeparator() throws {
        // [LB] XSLT30TS whitespace-025's shape, asserting
        // `/out = "'test''test'"`. The doors joined every item with a
        // space, giving `' test '`; §5.7.2's step 2 merges adjacent text
        // nodes into one BEFORE the separator is inserted.
        XCTAssertEqual(try run(Self.threeTexts, "f:t()"), "'test'", "value-of select")
    }

    func testTheMergeReachesEveryDoorItGoverns() throws {
        // [LB] §5.7.2 names value templates and xsl:attribute as well as
        // xsl:value-of. Each builds its node inside a no-`as` variable (a
        // document, on the list) and reads the attribute back.
        // The value-template door is reached through an `as`-typed
        // VARIABLE holding the three text nodes, which exercises the
        // variable door and the merge in one cell. (Written when an AVT
        // could not call a stylesheet function at all; it can now —
        // StaticContextDoorTests — and `{f:t()}` is pinned below.)
        let texts = "<xsl:variable name='t' as='text()*'><xsl:text>'</xsl:text><xsl:value-of select=\"'test'\"/><xsl:text>'</xsl:text></xsl:variable>"
        XCTAssertEqual(try run(template: texts + "<xsl:variable name='x'><out a='{$t}'/></xsl:variable>",
                               "string($x/out/@a)"), "'test'", "value template")
        XCTAssertEqual(try run(Self.threeTexts,
                               template: "<xsl:variable name='x'><out a='{f:t()}'/></xsl:variable>",
                               "string($x/out/@a)"), "'test'", "value template calling f:t()")
        XCTAssertEqual(try run(Self.threeTexts,
                               template: "<xsl:variable name='x'><out><xsl:attribute name='b' select='f:t()'/></out></xsl:variable>",
                               "string($x/out/@b)"), "'test'", "xsl:attribute select")
    }

    func testAtomicsAreStillSeparated() throws {
        // [C] The merge is between TEXT NODES only. Atomics keep the
        // separator — a careless merge of every item would break this.
        XCTAssertEqual(try run("", "(1, 2)"), "1 2")
        XCTAssertEqual(try run(Self.threeTexts, "(f:t(), 3)"), "'test' 3",
                       "a text run then an atomic: merged, then separated")
    }

    // MARK: - xsl:accumulator-rule — off the list

    func testAccumulatorRuleBodyIsItsContent() throws {
        // A1 — added because the partition showed a part (asSequence in
        // value(of:)) that governs this door with no cell reaching it.
        let decl = """
        <xsl:accumulator name='a' initial-value='()' as='element()*'>\
        <xsl:accumulator-rule match='r'><e/></xsl:accumulator-rule></xsl:accumulator>\
        <xsl:mode use-accumulators='a'/>
        """
        XCTAssertEqual(try run(decl, "accumulator-after('a') instance of element()"), "true", "A1")
    }
}
