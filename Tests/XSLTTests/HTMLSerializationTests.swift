import XCTest
import XDM
import XPath
@testable import XSLT

/// The html and xhtml output methods (XSLT and XQuery Serialization 3.1
/// §7 and Serialization 3.1 §6) through `HTMLWriter`, on both sinks; cdata-section-elements
/// (Serialization 3.1 §5.1.5); and xsl:result-document's use-character-maps and
/// cdata-section-elements (XSLT 3.0 §25.1).
final class HTMLSerializationTests: XCTestCase {

    /// The principal result of TEMPLATE (the body of match="/"), under
    /// TOP's declarations, serialized through the parameters door — by
    /// the tree sink, checked equal to the piece sink.
    private func serialize(_ template: String, top: String = "") throws -> String {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">\(top)
              <xsl:template match="/">\(template)</xsl:template>
            </xsl:stylesheet>
            """)
        let source = try XMLLoader.load(string: "<d/>")
        let result = try Transformer(compiled).resultDocuments(from: source)
        let tree = try Serializer.serialize(result.principal, parameters: result.serialization)
        if result.serialization.method == compiled.serialization.method {
            let pieces = try Serializer.serialize(try Transformer(compiled).runPieces(on: source),
                                                  parameters: compiled.serialization)
            XCTAssertEqual(pieces, tree, "the piece sink writes the tree sink's bytes")
        }
        return tree
    }

    // MARK: html (Serialization 3.1 §7)

    func testHTMLMarkup() throws {
        let out = try serialize("""
            <html><head><title>t</title></head><body><br/><p/><img src="a.png"/>\
            <script>if (a &lt; b &amp;&amp; c) x()</script>\
            <input type="checkbox" checked="checked" class="checked"/>\
            <a href="x?a=1&amp;b=2" title="a&lt;b">l</a><xsl:processing-instruction name="pi">data</xsl:processing-instruction></body></html>
            """, top: "<xsl:output method='html'/>")
        XCTAssertEqual(out, """
            <!DOCTYPE html>
            <html><head><meta http-equiv="Content-Type" content="text/html; charset=UTF-8">\
            <title>t</title></head><body><br><p></p><img src="a.png">\
            <script>if (a < b && c) x()</script>\
            <input checked class="checked" type="checkbox">\
            <a href="x?a=1&amp;b=2" title="a<b">l</a><?pi data></body></html>
            """)
    }

    func testHTMLParameters() throws {
        // version 4.0: no HTML5 doctype, HTML 4's empty elements; the
        // parameters' doctype; include-content-type and escape-uri-attributes
        // off; an existing Content-Type meta is replaced, not doubled.
        XCTAssertEqual(try serialize("""
            <html><head><meta http-equiv=" content-TYPE " content="x"/></head>\
            <body><wbr/><a href="é"/></body></html>
            """, top: "<xsl:output method='html' version='4.0' doctype-public='-//W3C//DTD HTML 4.01//EN'/>"),
            """
            <!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN">
            <html><head><meta http-equiv="Content-Type" content="text/html; charset=UTF-8"></head>\
            <body><wbr></wbr><a href="%C3%A9"></a></body></html>
            """)
        XCTAssertEqual(try serialize("<html><head/><body><a href='é'/></body></html>",
            top: "<xsl:output method='html' include-content-type='no' escape-uri-attributes='no'/>"),
            "<!DOCTYPE html>\n<html><head></head><body><a href=\"é\"></a></body></html>")
        XCTAssertEqual(try serialize("<html><head/></html>",
            top: "<xsl:output method='html' media-type='text/x-test'/>"),
            "<!DOCTYPE html>\n<html><head><meta http-equiv=\"Content-Type\" "
            + "content=\"text/x-test; charset=UTF-8\"></head></html>")
    }

    func testAnElementInANamespaceIsAnXMLIsland() throws {
        XCTAssertEqual(try serialize("<html><x:e xmlns:x='urn:x'/><br/></html>",
                                     top: "<xsl:output method='html'/>"),
                       "<!DOCTYPE html>\n<html><x:e xmlns:x=\"urn:x\"/><br></html>")
    }

    // MARK: xhtml (Serialization 3.1 §6)

    func testXHTMLMarkup() throws {
        let out = try serialize("""
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title/></head>\
            <body><br/><p/><xsl:processing-instruction name="pi">data</xsl:processing-instruction><script>a &lt; b</script></body></html>
            """, top: "<xsl:output method='xhtml'/>")
        XCTAssertEqual(out, """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head>\
            <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" /><title></title></head>\
            <body><br /><p></p><?pi data?><script>a &lt; b</script></body></html>
            """)
        // html-version 5.0: the HTML5 doctype, named as the element is.
        XCTAssertEqual(try serialize("<html xmlns='http://www.w3.org/1999/xhtml'/>",
                                     top: "<xsl:output method='xhtml' html-version='5.0'/>"),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE html>\n"
                       + "<html xmlns=\"http://www.w3.org/1999/xhtml\"></html>")
    }

    // MARK: cdata-section-elements (Serialization 3.1 §5.1.5)

    func testCDATASectionElements() throws {
        let top = """
            <xsl:output cdata-section-elements="a q:b" xmlns:q="urn:q"/>\
            <xsl:character-map name="m"><xsl:output-character character="x" string="X"/></xsl:character-map>
            """
        XCTAssertEqual(try serialize("""
            <out><a>1 &lt; 2 ]]&gt; x</a><b xmlns="urn:q">&amp;</b><c>x</c></out>
            """, top: top + "<xsl:output use-character-maps='m'/>"),
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<out><a><![CDATA[1 < 2 ]]]]><![CDATA[> x]]></a>"
            + "<b xmlns=\"urn:q\"><![CDATA[&]]></b><c>X</c></out>")
        // An unprefixed name takes the default namespace in scope (§26.1).
        XCTAssertEqual(try serialize("<e xmlns='urn:d'>&lt;</e>",
            top: "<xsl:output cdata-section-elements='e' xmlns='urn:d'/>"),
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<e xmlns=\"urn:d\"><![CDATA[<]]></e>")
    }

    // MARK: xsl:result-document (XSLT 3.0 §25.1)

    func testResultDocumentCharacterMapsAndCDATA() throws {
        let compiled = try StylesheetCompiler.compile(source: """
            <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
              <xsl:character-map name="one"><xsl:output-character character="1" string="[one]"/>\
            <xsl:output-character character="2" string="[two]"/></xsl:character-map>
              <xsl:character-map name="two"><xsl:output-character character="2" string="[TWO]"/></xsl:character-map>
              <xsl:output name="f" use-character-maps="one" cdata-section-elements="a"/>
              <xsl:template match="/">
                <xsl:result-document format="f" use-character-maps="two"
                    cdata-section-elements="{'b'}" doctype-system=""><out><a>&lt;</a><b>&lt;</b>\
            <c>12</c></out></xsl:result-document>
              </xsl:template>
            </xsl:stylesheet>
            """)
        let result = try Transformer(compiled).resultDocuments(from: try XMLLoader.load(string: "<d/>"))
        XCTAssertEqual(result.serialization.cdataSectionElements, ["a", "b"])
        XCTAssertNil(result.serialization.doctypeSystem)
        XCTAssertEqual(try Serializer.serialize(result.principal, parameters: result.serialization),
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                       + "<out><a><![CDATA[<]]></a><b><![CDATA[<]]></b><c>[one][TWO]</c></out>")
    }
}
