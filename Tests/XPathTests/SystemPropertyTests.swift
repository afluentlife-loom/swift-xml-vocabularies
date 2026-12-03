import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `fn:system-property` — XSLT 3.0 §20.4.4, and the capability question behind it.
///
/// The table this reads is deliberately NOT generated from the CL
/// engine: the two processors differ (schema-awareness and dynamic
/// evaluation are CL-side), and a port must not inherit a capability
/// CLAIM. These tests pin both halves — the mechanism, and the
/// honesty.
final class SystemPropertyTests: XCTestCase {

    func value(_ property: String, prefixes: String = "") throws -> String {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" \(prefixes)
                        version="3.0">
          <xsl:template match="/"><o><xsl:value-of
            select="system-property('\(property)')"/></o></xsl:template>
        </xsl:stylesheet>
        """
        let out = try Transformer.transform(stylesheet: sheet, document: "<d/>")
        // An empty property serialises as <o/> — no closing tag to
        // find, which is what the first draft of this helper assumed
        // and why it reported the whole document as the value.
        guard let open = out.range(of: "<o"), let close = out.range(of: "</o>") else {
            return ""
        }
        let inner = out[open.upperBound..<close.lowerBound]
        return String(inner.drop(while: { $0 != ">" }).dropFirst())
    }

    func testVersionAndVendor() throws {
        XCTAssertEqual(try value("xsl:version"), "3.0")
        XCTAssertEqual(try value("xsl:vendor"), "swift-xml-vocabularies")
        XCTAssertEqual(try value("xsl:xpath-version"), "3.1")
    }

    func testAnyPrefixBoundToTheXSLTNamespaceWorks() throws {
        // 17 suite cases spell it `xslt:` — the prefix is the
        // stylesheet's choice, and the property belongs to the
        // NAMESPACE. This is why the static namespace context had to
        // reach the function at all.
        XCTAssertEqual(
            try value("xslt:version",
                      prefixes: "xmlns:xslt=\"http://www.w3.org/1999/XSL/Transform\""),
            "3.0")
    }

    func testUnknownPropertyIsTheEmptyString() throws {
        XCTAssertEqual(try value("xsl:nonesuch"), "")
        // A vendor-private property in someone else's namespace: not
        // an error, just not ours.
        XCTAssertEqual(try value("Q{http://saxon.sf.net/}platform"), "")
    }

    func testCapabilityClaimsAreThisEngineNotTheOracle() throws {
        // The CL engine answers `yes` to both since 2026-08-14. This
        // one must not, and a green here is the port refusing to
        // inherit a claim it cannot honour.
        XCTAssertEqual(try value("xsl:is-schema-aware"), "no")
        // ...and xsl:evaluate exists since plan-0028 S3
        XCTAssertEqual(try value("xsl:supports-dynamic-evaluation"), "yes")
        // ...and claims what it now has: inline function expressions are
        // parsed since plan-0028 S3, the last of the feature's parts
        XCTAssertEqual(try value("xsl:supports-higher-order-functions"), "yes")
    }

    // MARK: - XSLT 3.0 §20.4.5, and each `no` tied to what is missing (N2)

    /// The fourteen properties XSLT 3.0 §20.4.4 says implementations "must
    /// provide", every one in the XSLT namespace.
    static let required: Set<String> = [
        "version", "vendor", "vendor-url", "product-name", "product-version",
        "is-schema-aware", "supports-serialization", "supports-backwards-compatibility",
        "supports-namespace-axis", "supports-streaming", "supports-dynamic-evaluation",
        "supports-higher-order-functions", "xpath-version", "xsd-version",
    ]

    func testAvailableSystemPropertiesIsTheTable() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><o><xsl:value-of separator=" " select="
            for $p in available-system-properties()
            return namespace-uri-from-QName($p) || '#' || local-name-from-QName($p)
                   || '=' || system-property('Q{' || namespace-uri-from-QName($p) || '}'
                                             || local-name-from-QName($p))"/></o></xsl:template>
        </xsl:stylesheet>
        """
        let out = try Transformer.transform(stylesheet: sheet, document: "<d/>")
        let open = try XCTUnwrap(out.range(of: "<o>"), out)
        let close = try XCTUnwrap(out.range(of: "</o>"), out)
        let inner = out[open.upperBound..<close.lowerBound]
        var answered: [String: String] = [:]
        for row in inner.split(separator: " ") {
            let parts = row.split(separator: "=", maxSplits: 1).map(String.init)
            XCTAssertTrue(parts[0].hasPrefix("http://www.w3.org/1999/XSL/Transform#"), row.description)
            answered[String(parts[0].split(separator: "#")[1])] = parts.count > 1 ? parts[1] : ""
        }
        XCTAssertEqual(Set(answered.keys), Self.required)
        XCTAssertEqual(answered, SystemProperties.xslt)
        XCTAssertFalse(answered.values.contains(""), "every listed property answers")
    }

    /// A claim is a capability: these go red when the capability lands
    /// and its row is not flipped, as well as the other way round.
    func testEachNoIsWhatThePortLacks() throws {
        // XSLT 3.0 §27.3: all four output methods, and every xsl:output
        // attribute respected — `encoding` (UTF-16 is required) the first
        // one the serializer's parameters do not carry.
        let methods = ["xml", "xhtml", "html", "text"]
            .allSatisfy { Stylesheet.OutputMethod(rawValue: $0) != nil }
        let encoding = Mirror(reflecting: SerializationParameters()).children
            .contains { $0.label == "encoding" }
        XCTAssertEqual(try value("xsl:supports-serialization"), methods && encoding ? "yes" : "no")
        // XPath 3.1's higher-order function feature: inline functions.
        let inline = (try? XPathParser.parse("function($x) { $x }(1)")) != nil
        XCTAssertEqual(try value("xsl:supports-higher-order-functions"), inline ? "yes" : "no")
        // XSLT 1.0 behaviour, since plan-0028 S3
        XCTAssertEqual(try value("xsl:supports-backwards-compatibility"), "yes")
        XCTAssertEqual(try value("xsl:supports-streaming"), "no")
    }

    func testUnboundPrefixIsXTDE1390() throws {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:template match="/"><o><xsl:value-of
            select="system-property('nope:version')"/></o></xsl:template>
        </xsl:stylesheet>
        """
        XCTAssertThrowsError(try Transformer.transform(stylesheet: sheet,
                                                       document: "<d/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "XTDE1390")
        }
    }
}
