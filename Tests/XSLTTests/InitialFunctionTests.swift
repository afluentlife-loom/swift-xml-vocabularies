import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// An initial FUNCTION as the entry point (XSLT 3.0 §2.3.4): the call,
/// its result as the principal result, and XTDE0041 at the door.
final class InitialFunctionTests: XCTestCase {

    static let sheet = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0"
                    xmlns:xs="http://www.w3.org/2001/XMLSchema"
                    xmlns:my="urn:my" exclude-result-prefixes="my xs">
      <xsl:function name="my:element" visibility="public">
        <xsl:param name="a"/><xsl:param name="b"/>
        <data><xsl:value-of select="$b"/>-<xsl:value-of select="$a"/></data>
      </xsl:function>
      <xsl:function name="my:pair" as="item()*" visibility="final">
        <xsl:param name="a"/><xsl:param name="b"/>
        <xsl:sequence select="$a, $b"/>
      </xsl:function>
      <xsl:function name="my:square" as="xs:integer" visibility="public">
        <xsl:param name="n" as="xs:integer"/>
        <xsl:sequence select="$n * $n"/>
      </xsl:function>
      <xsl:function name="my:kind" visibility="public">
        <xsl:param name="n" as="xs:integer"/>
        <xsl:sequence select="$n instance of xs:integer, string($n)"/>
      </xsl:function>
      <xsl:function name="my:hidden">
        <xsl:param name="a"/>
        <xsl:sequence select="$a"/>
      </xsl:function>
      <xsl:template match="/"><implicit/></xsl:template>
    </xsl:stylesheet>
    """

    /// Computed, not a stored static: a Stylesheet is not Sendable, and a
    /// compile per call costs less than an unchecked global (cl plan-0301).
    static var compiled: Result<Stylesheet, any Error> { Result { try StylesheetCompiler.compile(source: sheet) } }

    private func call(_ name: String, _ arguments: [XDMSequence]) throws -> String {
        var transformer = Transformer(try Self.compiled.get())
        transformer.initialFunction = (name, arguments)
        let result = try transformer.run(on: try XPathDocument(string: "<d/>").root)
        // the declaration, and its newline where it has one (none before
        // a result that starts with text: plan-0028 S3)
        return Serializer.serialize(result, method: .xml)
            .replacingOccurrences(of: #"^<\?xml version="1.0" encoding="UTF-8"\?>\n?"#, with: "",
                                  options: .regularExpression)
    }

    private func int(_ n: Int) -> XDMSequence { [.atomic(.number(.integer(BigInt(n))))] }

    private func code(_ error: Error) -> String? { (error as? XDMError)?.code.value }

    func testTheFunctionsResultIsThePrincipalResult() throws {
        XCTAssertEqual(try call("my:element", [int(1), int(2)]), "<data>2-1</data>")
        XCTAssertEqual(try call("Q{urn:my}pair", [int(1), int(2)]), "1 2")
        XCTAssertEqual(try call("my:square", [int(12)]), "144")
    }

    /// The arguments take the function conversion rules: an untyped
    /// value is cast to xs:integer, a string is XPTY0004.
    func testArgumentsAreConvertedToTheParameterTypes() throws {
        XCTAssertEqual(try call("my:kind", [[.atomic(.untypedAtomic("3"))]]), "true 3")
        XCTAssertThrowsError(try call("my:kind", [[.atomic(.string("3"))]])) {
            XCTAssertEqual(self.code($0), "XPTY0004", "\($0)")
        }
    }

    /// XTDE0041: no such name, the wrong arity, or not public or final
    /// (an xsl:stylesheet exposes only modes and templates, §3.5).
    func testNoPublicFunctionWithThatNameAndArityIsXTDE0041() {
        for (name, arguments) in [("my:none", [int(1)]), ("my:square", [int(1), int(2)]),
                                  ("my:hidden", [int(1)]), ("square", [int(1)])] {
            XCTAssertThrowsError(try call(name, arguments), name) {
                XCTAssertEqual(self.code($0), "XTDE0041", "\(name): \($0)")
            }
        }
    }

    /// A Clark-notation name is not an EQName: XTSE0020 when the
    /// stylesheet is read (initial-function-102i / -102j).
    func testAClarkNameIsNotAnEQName() {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
          <xsl:function name="{urn:f}g"><xsl:sequence select="1"/></xsl:function>
        </xsl:stylesheet>
        """
        XCTAssertThrowsError(try StylesheetCompiler.compile(source: sheet)) {
            guard case XSLTError.staticError(let code, _)? = $0 as? XSLTError else {
                return XCTFail("\($0)")
            }
            XCTAssertEqual(code.value, "XTSE0020")
        }
    }
}
