import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// `xsl:try` / `xsl:catch` — XSLT 3.0 §8.3.
///
/// A PORT, not a first implementation: the CL engine has had this
/// since 2026-05, so every expectation below was checked against it
/// rather than derived from reading. The one that mattered is
/// `testOpenElementClosesOnUnwind` — the two engines disagreed until
/// this side closed elements on unwind the way the oracle's
/// unwind-protect does.
final class TryCatchTests: XCTestCase {

    func transform(_ body: String, source: String = "<d/>") throws -> String {
        let sheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:xs="http://www.w3.org/2001/XMLSchema"
                        exclude-result-prefixes="xs" version="3.0">
          <xsl:template match="/"><o>\(body)</o></xsl:template>
        </xsl:stylesheet>
        """
        return try Transformer.transform(stylesheet: sheet, document: source)
    }

    func testSuccessfulBodyIsTheResult() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"2+3\"><xsl:catch select=\"'no'\"/></xsl:try>")
            .contains("<o>5</o>"))
    }

    func testCatchReplacesTheFailedBody() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"1 idiv 0\"><xsl:catch select=\"'caught'\"/></xsl:try>")
            .contains("<o>caught</o>"))
    }

    func testErrCodeIsBoundInThePrefixedSpelling() throws {
        // The prefixed form is the oracle's — its own gap-24 work
        // settled it, and every corpus expectation was recorded from
        // that binding.
        XCTAssertTrue(try transform(
            "<xsl:try select=\"xs:integer('x')\"><xsl:catch select=\"$err:code\"/></xsl:try>")
            .contains("<o>err:FORG0001</o>"))
    }

    func testErrorsListSelectsTheClause() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"xs:integer('x')\">"
            + "<xsl:catch errors=\"err:FOAR0001\" select=\"'wrong'\"/>"
            + "<xsl:catch errors=\"err:FORG0001\" select=\"'right'\"/></xsl:try>")
            .contains("<o>right</o>"))
    }

    func testWildcardsMatchInEitherPosition() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"1 idiv 0\"><xsl:catch errors=\"err:*\" select=\"'p'\"/></xsl:try>")
            .contains("<o>p</o>"))
        XCTAssertTrue(try transform(
            "<xsl:try select=\"1 idiv 0\"><xsl:catch errors=\"*:FOAR0001\" select=\"'l'\"/></xsl:try>")
            .contains("<o>l</o>"))
    }

    /// §8.3: "The default value is errors="*"" — for an ABSENT attribute.
    /// A present, empty list names no NameTest, so the clause catches
    /// nothing and the next one is tried (`ErrorPattern.emptyList`).
    func testAbsentErrorsCatchesAllAndAnEmptyListNothing() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"1 idiv 0\"><xsl:catch select=\"'all'\"/></xsl:try>")
            .contains("<o>all</o>"))
        for empty in ["", "  "] {
            XCTAssertThrowsError(try transform(
                "<xsl:try select=\"1 idiv 0\"><xsl:catch errors=\"\(empty)\" select=\"'no'\"/></xsl:try>"),
                "errors=\"\(empty)\"")
            XCTAssertTrue(try transform(
                "<xsl:try select=\"1 idiv 0\"><xsl:catch errors=\"\(empty)\" select=\"'no'\"/>"
                + "<xsl:catch select=\"'next'\"/></xsl:try>").contains("<o>next</o>"))
        }
    }

    func testUnmatchedErrorPropagates() throws {
        XCTAssertThrowsError(try transform(
            "<xsl:try select=\"xs:integer('x')\">"
            + "<xsl:catch errors=\"err:FOAR0001\" select=\"'no'\"/></xsl:try>"))
    }

    func testOpenElementClosesOnUnwind() throws {
        // The divergence this port found: an element left open by the
        // failing body swallowed the catch's output. The oracle pops
        // in an unwind-protect and answers <bad/><ok/> as SIBLINGS —
        // when the output is not rolled back. By default it is (§8.3,
        // rollback-output="yes"; the oracle now does, W3C assert-005 and
        // -010, plan-0042 S4) and only the catch's <ok/> is left.
        let kept = try transform(
            "<xsl:try rollback-output=\"no\"><bad><xsl:value-of select=\"1 idiv 0\"/></bad>"
            + "<xsl:catch><ok/></xsl:catch></xsl:try>")
        XCTAssertTrue(kept.contains("<o><bad/><ok/></o>"), kept)
        let rolledBack = try transform(
            "<xsl:try><bad><xsl:value-of select=\"1 idiv 0\"/></bad>"
            + "<xsl:catch><ok/></xsl:catch></xsl:try>")
        XCTAssertTrue(rolledBack.contains("<o><ok/></o>"), rolledBack)
    }

    // MARK: Error codes are QNames (§8.3) — issue #19 L5

    func testACodeIsMatchedByNamespaceNotPrefix() throws {
        // The same URI under another prefix is the same code.
        XCTAssertTrue(try transform(
            "<xsl:try select=\"error(QName('http://my/', 'x:E'))\">"
            + "<xsl:catch errors=\"my:E\" xmlns:my=\"http://my/\" select=\"'caught'\"/></xsl:try>")
            .contains("<o>caught</o>"))
        // The err PREFIX on another namespace is not err:E — prefix
        // matching caught this.
        XCTAssertThrowsError(try transform(
            "<xsl:try select=\"error(QName('http://other/', 'err:E'))\">"
            + "<xsl:catch errors=\"err:E\" select=\"'wrong'\"/></xsl:try>"))
    }

    func testURIQualifiedNameTests() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"1 idiv 0\">"
            + "<xsl:catch errors=\"Q{http://www.w3.org/2005/xqt-errors}FOAR0001\" select=\"'eq'\"/></xsl:try>")
            .contains("<o>eq</o>"))
        XCTAssertTrue(try transform(
            "<xsl:try select=\"error(QName('http://my/', 'E'))\">"
            + "<xsl:catch errors=\"Q{http://elsewhere/}* Q{http://my/}*\" select=\"'ns'\"/></xsl:try>")
            .contains("<o>ns</o>"))
    }

    func testAnUnprefixedNameIsInNoNamespace() throws {
        XCTAssertThrowsError(try transform(
            "<xsl:try select=\"1 idiv 0\"><xsl:catch errors=\"FOAR0001\" select=\"'wrong'\"/></xsl:try>"))
        XCTAssertTrue(try transform(
            "<xsl:try select=\"error(QName('', 'E'))\"><xsl:catch errors=\"E\" select=\"'none'\"/></xsl:try>")
            .contains("<o>none</o>"))
    }

    func testErrCodeIsAnXSQName() throws {
        XCTAssertTrue(try transform(
            "<xsl:try select=\"error(QName('http://my/', 'x:E'))\"><xsl:catch select=\""
            + "$err:code instance of xs:QName, local-name-from-QName($err:code), "
            + "namespace-uri-from-QName($err:code), string($err:code)\"/></xsl:try>")
            .contains("<o>true E http://my/ x:E</o>"))
    }

    func testAnUndeclaredPrefixInErrorsIsXTSE0280() {
        XCTAssertThrowsError(try transform(
            "<xsl:try select=\"1\"><xsl:catch errors=\"nope:E\" select=\"0\"/></xsl:try>")) { error in
            XCTAssertEqual(Transformer.errorCode(of: error), .XTSE0280, "\(error)")
        }
    }

    func testBodyFormWithLiteralContent() throws {
        XCTAssertTrue(try transform(
            "<xsl:try><good/><xsl:catch><no/></xsl:catch></xsl:try>")
            .contains("<o><good/></o>"))
    }
}
