import XCTest
import XDM
@testable import XSLT

/// `ComputedName` — §11.2 / §11.3, the one reading of an `xsl:element` or
/// `xsl:attribute` name: a prefix resolves at the instruction, `namespace`
/// overrides it, and the two rules that differ between the instructions.
final class ComputedNameTests: XCTestCase {

    private func run(_ body: String) throws -> String {
        try Transformer.transform(stylesheet: """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0" \
        xmlns:q="urn:q" exclude-result-prefixes="q"><xsl:output method="xml" omit-xml-declaration="yes"/>\
        <xsl:template match="/">\(body)</xsl:template></xsl:stylesheet>
        """, document: "<r/>")
    }

    func testAPrefixResolvesAtTheInstruction() throws {
        XCTAssertEqual(try run("<xsl:element name='q:e'><xsl:attribute name='q:a' select='1'/></xsl:element>"),
                       "<q:e xmlns:q=\"urn:q\" q:a=\"1\"/>")
    }

    func testTheNamespaceAttributeOverridesThePrefixBinding() throws {
        XCTAssertEqual(try run("<xsl:element name='q:e' namespace='urn:other'/>"),
                       "<q:e xmlns:q=\"urn:other\"/>")
    }

    func testAnEmptyNamespaceDropsThePrefix() throws {
        XCTAssertEqual(try run("<xsl:element name='q:e' namespace=''/>"), "<e/>")
    }

    func testAnUnprefixedElementTakesTheDefaultNamespaceAndAnAttributeDoesNot() throws {
        XCTAssertEqual(try run("<xsl:element name='e' xmlns='urn:d'><xsl:attribute name='a' select='1'/></xsl:element>"),
                       "<e xmlns=\"urn:d\" a=\"1\"/>")
    }

    func testAnUnprefixedAttributeInANamespaceGetsAnInventedPrefix() throws {
        XCTAssertEqual(try run("<o><xsl:attribute name='a' namespace='urn:n' select='1'/></o>"),
                       "<o xmlns:ns0=\"urn:n\" ns0:a=\"1\"/>")
    }

    func testRefusals() throws {
        for (body, code) in [("<xsl:element name='{\"1x\"}'/>", "XTDE0820"),
                             ("<xsl:element name='{\"z:e\"}'/>", "XTDE0830"),
                             ("<o><xsl:attribute name='{\"a b\"}'/></o>", "XTDE0850"),
                             ("<o><xsl:attribute name='xmlns'/></o>", "XTDE0855"),
                             ("<o><xsl:attribute name='{\"z:a\"}'/></o>", "XTDE0860")] {
            XCTAssertThrowsError(try run(body), body) { error in
                XCTAssertTrue(String(describing: error).contains(code), "\(body): \(error)")
            }
        }
    }
}
