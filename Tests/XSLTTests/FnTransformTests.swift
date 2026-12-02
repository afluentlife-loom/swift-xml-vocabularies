import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// fn:transform (F&O 3.1 §16.3.2) on this package's XSLT processor, through
/// `XPathEnvironment.transformer` (plan-0028 S2): the option map, each
/// invocation, the delivery formats, and the errors §16.3.2 names. The
/// cases are the QT3 fn-transform set's shapes, written small.
final class FnTransformTests: XCTestCase {

    /// EXPRESSION evaluated as XPath with the processor installed, and the
    /// given variables.
    private func eval(_ expression: String, _ variables: [String: XDMSequence] = [:],
                      transformer: Bool = true) throws -> XDMSequence {
        var env = XPathEnvironment(variables: variables)
        env.staticNamespaces = ["xs": "http://www.w3.org/2001/XMLSchema",
                                "map": "http://www.w3.org/2005/xpath-functions/map"]
        env.serializer = Serializer.xpathSerializer
        if transformer { env.transformer = FnTransform.transform }
        return try XPathEvaluator.eval(try XPathParser.parse(expression), env)
    }

    private func string(_ expression: String, _ variables: [String: XDMSequence] = [:]) throws -> String {
        try eval(expression, variables).map(\.stringValue).joined(separator: " ")
    }

    private func code(_ expression: String, _ variables: [String: XDMSequence] = [:],
                      transformer: Bool = true) -> String? {
        do {
            _ = try eval(expression, variables, transformer: transformer)
            return nil
        } catch {
            return ShadowAttributeTests.code(of: error)
        }
    }

    static let params = """
        <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
          <xsl:template name='main'>
            <xsl:param name='param1' select='"old1"' tunnel='yes'/>
            <xsl:param name='param2' select='"old2"'/>
            <xsl:param name='param3' select='"old3"'/>
            <out><xsl:value-of select='$param1'/><xsl:value-of select='$param2'/><xsl:value-of select='$param3'/></out>
          </xsl:template>
          <xsl:template match='.[. instance of xs:integer]' xmlns:xs='http://www.w3.org/2001/XMLSchema'>
            <in><xsl:value-of select='17 + .'/></in>
          </xsl:template>
          <xsl:template match='/'><doc><xsl:value-of select='.'/></doc></xsl:template>
          <xsl:function name='f:double' xmlns:f='urn:f' visibility='public'>
            <xsl:param name='n'/>
            <xsl:sequence select='$n * 2'/>
          </xsl:function>
        </xsl:stylesheet>
        """

    func testApplyTemplatesToTheSourceNodeIsADocumentByDefault() throws {
        let result = try eval("transform(map{'stylesheet-text': $s, 'source-node': parse-xml('<a>x</a>')})",
                              ["s": [.atomic(.string(Self.params))]])
        guard case .map(let map)? = result.first, case .node(let output)? = map.get(.string("output"))?.first
        else { return XCTFail("\(result)") }
        XCTAssertEqual(output.nodeKind, .document)
        XCTAssertEqual(output.stringValue, "x")
    }

    /// QT3 fn-transform-54 and -57: template-params reach the initial
    /// template's parameters, tunnel-params its tunnel parameters; a
    /// parameter not declared (param4) is ignored.
    func testTemplateAndTunnelParameters() throws {
        let s: [String: XDMSequence] = ["s": [.atomic(.string(Self.params))]]
        XCTAssertEqual(try string("""
            transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main'),
              'template-params': map{QName('','param2'): 'new2', QName('','param4'): 'new4'}})?output//out
            """, s), "old1new2old3")
        XCTAssertEqual(try string("""
            transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main'),
              'tunnel-params': map{QName('','param1'): 'tunnel1', QName('','param2'): 'tunnel2'}})?output//out
            """, s), "tunnel1old2old3")
        // ...as ONE text node: the three xsl:value-of results are adjacent
        // text nodes, merged in the result tree (XSLT 3.0 §5.7.1), as the
        // QT3 cases' `//out/text() = 'new1new2old3'` reads them
        XCTAssertEqual(try string("""
            transform(map{'stylesheet-text': $s, 'source-node': parse-xml('<doc>this</doc>'),
              'initial-template': QName('', 'main')})?output//out/text() = 'old1old2old3'
            """, s), "true")
    }

    /// The XSLT suite's transform-002: an atomic initial match selection.
    func testAnAtomicInitialMatchSelection() throws {
        XCTAssertEqual(try string("""
            transform(map{'stylesheet-text': $s, 'initial-match-selection': 25})?output
            """, ["s": [.atomic(.string(Self.params))]]), "42")
    }

    /// Call-function invocation, delivered raw: the function's own result.
    func testRawDeliveryOfAnInitialFunction() throws {
        let result = try eval("""
            transform(map{'stylesheet-text': $s, 'initial-function': QName('urn:f', 'double'),
              'function-params': [21], 'delivery-format': 'raw'})?output
            """, ["s": [.atomic(.string(Self.params))]])
        guard case .atomic(let value)? = result.first, result.count == 1 else { return XCTFail("\(result)") }
        XCTAssertEqual(Item.atomic(value).stringValue, "42")
    }

    func testSerializedDeliveryIsAString() throws {
        let result = try eval("""
            transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main'),
              'delivery-format': 'serialized'})?output
            """, ["s": [.atomic(.string(Self.params))]])
        guard case .atomic(.string(let text))? = result.first else { return XCTFail("\(result)") }
        XCTAssertTrue(text.hasSuffix("<out>old1old2old3</out>"), text)
    }

    /// QT3 fn-transform-65: cdata-section-elements in serialization-params
    /// AUGMENT the stylesheet's (§16.3.2: "overrides or augments ... as when
    /// one xsl:output declaration overrides another"; XSLT 3.0 §26.1: the
    /// lists are merged).
    func testCDATASectionElementsAugmentTheStylesheets() throws {
        let sheet = """
            <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
              <xsl:output cdata-section-elements='b'/>
              <xsl:template name='main'><a><b>green</b><c>blue</c><d>red</d></a></xsl:template>
            </xsl:stylesheet>
            """
        let text = try string("""
            transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main'),
              'delivery-format': 'serialized',
              'serialization-params': map{'cdata-section-elements': QName('', 'c')}})?output
            """, ["s": [.atomic(.string(sheet))]])
        XCTAssertTrue(text.contains("<b><![CDATA[green]]></b><c><![CDATA[blue]]></c><d>red</d>"), text)
    }

    /// fn-transform-err-1: no invocation and no xsl:initial-template.
    func testNoInitialTemplateIsXTDE0040() {
        let sheet = "<xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'/>"
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s})", ["s": [.atomic(.string(sheet))]]),
                       "XTDE0040")
    }

    /// fn-transform-err-9: stylesheet-text has no base URI unless given
    /// one, so a relative xsl:include cannot be resolved (XTSE0165).
    func testARelativeIncludeWithNoBaseIsXTSE0165() {
        let sheet = """
            <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
              <xsl:include href='lib.xsl'/>
            </xsl:stylesheet>
            """
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main')})",
                            ["s": [.atomic(.string(sheet))]]), "XTSE0165")
    }

    /// The errors of the option map itself (QT3 fn-transform-err-*).
    func testTheOptionMapsErrors() {
        let s: [String: XDMSequence] = ["s": [.atomic(.string(Self.params))]]
        // no stylesheet, or two
        XCTAssertEqual(code("transform(map{})"), "FOXT0002")
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'stylesheet-node': parse-xml($s)})", s),
                       "FOXT0002")
        // mutually exclusive invocations
        XCTAssertEqual(code("""
            transform(map{'stylesheet-text': $s, 'initial-template': QName('', 'main'),
              'initial-mode': QName('', 'm')})
            """, s), "FOXT0002")
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'initial-function': QName('urn:f', 'double')})",
                            s), "FOXT0002")
        // a delivery format that is not one of the three
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'delivery-format': 'zip'})", s), "FOXT0002")
        // a parameter name that is not a QName, and an option of the wrong type
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'stylesheet-params': map{'debug': true()}})",
                            s), "FOXT0002")
        XCTAssertEqual(code("transform(map{'stylesheet-text': $s, 'stylesheet-params': 'v'})", s), "XPTY0004")
        // a property this processor does not have
        XCTAssertEqual(code("""
            transform(map{'stylesheet-text': $s, 'requested-properties':
              map{QName('http://www.w3.org/1999/XSL/Transform', 'is-schema-aware'): true()}})
            """, s), "FOXT0001")
    }

    /// plan-0046 S4 (plan-0042 Q1; David, 2026-10-29: "lenient + warn,
    /// strict flag rejects"): XSLT 3.0 §27.2's XTSE1650 for xsl:import-schema
    /// at a processor that is not schema-aware. By default the declaration
    /// is read past and a warning naming XTSE1650 and the sections goes
    /// through the transformer's one diagnostic channel; strict conformance
    /// raises it; fn:transform's requested is-schema-aware false raises it.
    func testImportSchemaWarnsOrIsRefused() throws {
        let stylesheet = """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:import-schema namespace="urn:s"/>
              <xsl:template match="/"><ok/></xsl:template>
            </xsl:stylesheet>
            """
        final class Lines: @unchecked Sendable {
            let lock = NSLock()
            var all: [String] = []
            func add(_ s: String) { lock.lock(); all.append(s); lock.unlock() }
        }
        // lenient: read past, one warning
        let lines = Lines()
        let result = try XSLTDiagnostics.$sink.withValue({ lines.add($0) }) {
            try Transformer.transform(stylesheet: stylesheet, document: "<d/>")
        }
        XCTAssertTrue(result.hasSuffix("<ok/>"), result)
        XCTAssertEqual(lines.all.count, 1, "\(lines.all)")
        XCTAssertTrue(lines.all.first?.hasPrefix("warning XTSE1650: xsl:import-schema read past") ?? false, "\(lines.all)")
        XCTAssertTrue(lines.all.first?.contains("XSLT 3.0 §27.2") ?? false)
        XCTAssertTrue(lines.all.first?.contains("§3.15") ?? false)
        // strict: the REC's answer
        XCTAssertThrowsError(try StylesheetCompiler.$conformance.withValue(.strict) {
            try StylesheetCompiler.compile(source: stylesheet)
        }) { error in
            guard case XSLTError.staticError(let code, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(code.value, "XTSE1650")
        }
        // fn:transform asking for a processor that is not schema-aware (QT3
        // fn-transform-71)
        let s: [String: XDMSequence] = ["s": [.atomic(.string(stylesheet))]]
        XCTAssertEqual(code("""
            transform(map{'stylesheet-text': $s, 'requested-properties':
              map{QName('http://www.w3.org/1999/XSL/Transform', 'is-schema-aware'): false()}})
            """, s), "XTSE1650")
    }

    /// With no processor installed, fn:transform is FOXT0001.
    func testNoProcessorIsFOXT0001() {
        XCTAssertEqual(code("transform(map{'stylesheet-text': ''})", transformer: false), "FOXT0001")
    }

    /// The XSLT suite's transform-002..009: a stylesheet calls fn:transform
    /// itself, relative to its own base, and reads a secondary result.
    func testAStylesheetCallsTransform() throws {
        let inner = """
            <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
              <xsl:template name='xsl:initial-template'>
                <primary/>
                <xsl:result-document href='second.xml'><secondary/></xsl:result-document>
              </xsl:template>
            </xsl:stylesheet>
            """
        let outer = """
            <xsl:stylesheet xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'>
              <xsl:template name='main'>
                <xsl:variable name='r' select="transform(map{'stylesheet-location': 'inner.xsl',
                  'base-output-uri': 'http://example.com/out.xml'})"/>
                <out><xsl:copy-of select="$r?('http://example.com/out.xml'), $r?('http://example.com/second.xml')"/></out>
              </xsl:template>
            </xsl:stylesheet>
            """
        let compiled = try StylesheetCompiler.compile(source: outer, baseURI: "file:///suite/outer.xsl")
        var transformer = Transformer(compiled)
        transformer.initialTemplate = "main"
        transformer.textResources = { uri in
            uri == "file:///suite/inner.xsl" ? TextResource(bytes: Array(inner.utf8)) : nil
        }
        let result = try transformer.run(on: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(Serializer.serialize(result, method: .xml),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<out><primary/><secondary/></out>")
    }
}
