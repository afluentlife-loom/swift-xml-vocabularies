import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The end-to-end proof that a non-default Unicode version works: the
/// W3C XSLT 3.0 suite's unicode-90 set (misc/unicode-90, Abel Braaksma,
/// 2016), whose counts are Unicode 9.0.0's, run through the transformer
/// with `Transformer.unicode` set to the bundled 9.0.0 tables. The
/// cases' static `regex` parameters and `/count` assertions are the
/// catalogue's.
///
/// unicode90-100..107 run as written. unicode90-001..008 do not: their
/// catalogue counts total 63,454, the figure the stylesheet's own comment
/// gives, which is the BMP range 32-55295 and 57344-65533 alone (55,264 +
/// 8,190) — the stylesheet as written counts 1,112,032 characters
/// (tab, newline, return and the supplementary planes too), and no
/// processor answers 370 for `\d` over that. So they run here over the
/// window the catalogue counted. The counts for the window as written are
/// pinned beside them, as UnicodeData-9.0.0.txt and -15.1.0.txt give them
/// (computed from the files directly, not by this engine).
///
/// The same cases at the shipped 15.1.0 are pinned too: they must differ
/// wherever a character in the window was assigned after 9.0.0.
final class UnicodeVersionTests: XCTestCase {

    /// unicode90-001.xsl, its window a parameter.
    static func allCharacters(_ window: String) -> String { """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
        <xsl:param name="regex" static="true" select="'\\w'" />
        <xsl:template name="xsl:initial-template" match="/">
            <count>
                <xsl:value-of select="count(
                    ((\(window)) ! codepoints-to-string(.))
                    [matches(., $regex)])" separator="" />
            </count>
        </xsl:template>
    </xsl:stylesheet>
    """ }

    /// The window unicode90-001.xsl counts, and the one its catalogue counted.
    static let asWritten = "9, 10, 13, 32 to 55295, 57344 to 65533, 65537 to 1114111"
    static let catalogued = "32 to 55295, 57344 to 65533"

    /// unicode90-002.xsl: a window over the blocks 9.0.0 added (Adlam,
    /// Bhaiksuki, Marchen, Tangut).
    static let newBlocks = """
    <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="3.0">
        <xsl:param name="regex" static="true" select="'\\p{IsBhaiksuki}'" />
        <xsl:template name="xsl:initial-template">
            <count>
                <xsl:value-of select="count(
                    ((70001 to 74000, 125001 to 127000, 93001 to 102000)
                    ! codepoints-to-string(.))
                    [matches(., $regex)])" separator="" />
            </count>
        </xsl:template>
    </xsl:stylesheet>
    """

    /// (case, regex, the catalogue's count, 9.0.0's over the catalogued
    /// window, 15.1.0's over it). The catalogue and 9.0.0 agree but for
    /// \p{L} and \P{L}, one character apart: UnicodeData-9.0.0.txt has
    /// 48,738 letters in the window (8.0.0 has 48,718, 10.0.0 48,772), so
    /// the catalogue's 48,739 is no version's.
    static let categoryCases: [(String, String, Int, Int, Int)] = [
        ("unicode90-001", "\\d", 370, 370, 370),
        ("unicode90-002", "\\D", 63084, 63084, 63084),
        ("unicode90-003", "\\w", 54516, 54516, 54887),
        ("unicode90-004", "\\W", 8938, 8938, 8567),
        ("unicode90-005", "\\p{N}", 735, 735, 735),
        ("unicode90-006", "\\P{N}", 62719, 62719, 62719),
        ("unicode90-007", "\\p{L}", 48739, 48738, 48965),
        ("unicode90-008", "\\P{L}", 14715, 14716, 14489),
    ]

    /// (case, regex, the catalogue's count = 9.0.0's = 15.1.0's: these
    /// blocks have not moved).
    static let blockCases: [(String, String, Int)] = [
        ("unicode90-100", "\\p{IsAdlam}", 96),
        ("unicode90-101", "\\P{IsAdlam}", 14904),
        ("unicode90-102", "\\p{IsBhaiksuki}", 112),
        ("unicode90-103", "\\P{IsBhaiksuki}", 14888),
        ("unicode90-104", "\\p{IsMarchen}", 80),
        ("unicode90-105", "\\P{IsMarchen}", 14920),
        ("unicode90-106", "\\p{IsTangut}", 6144),
        ("unicode90-107", "\\P{IsTangut}", 8856),
    ]

    let older = try! UnicodeDatabase.forVersion("9.0.0")

    func testNewBlocksAsWrittenAtNine() throws {
        for (name, regex, expected) in Self.blockCases {
            XCTAssertEqual(try Self.count(Self.newBlocks, regex, older), expected, "\(name) \(regex) at 9.0.0")
        }
    }

    func testCategoriesOverTheCataloguedWindow() throws {
        let sheet = Self.allCharacters(Self.catalogued)
        for (name, regex, catalogue, nine, fifteen) in Self.categoryCases {
            let atNine = try Self.count(sheet, regex, older)
            XCTAssertEqual(atNine, nine, "\(name) \(regex) at 9.0.0")
            if catalogue == nine { XCTAssertEqual(atNine, catalogue, name) }
            XCTAssertEqual(try Self.count(sheet, regex, .shipped), fifteen, "\(name) \(regex) at 15.1.0")
        }
    }

    /// The window as written, once, at the shipped version — the answer
    /// the survey compares (UnicodeData-15.1.0.txt: 680 digits; -9.0.0.txt
    /// would give 580). One run is 1.1 million fn:matches calls.
    func testTheWindowAsWritten() throws {
        XCTAssertEqual(try Self.count(Self.allCharacters(Self.asWritten), "\\d", .shipped), 680)
    }

    static func count(_ sheet: String, _ regex: String, _ unicode: UnicodeDatabase) throws -> Int {
        let compiled = try StylesheetCompiler.compile(
            source: sheet, staticParameters: ["regex": [.atomic(.string(regex))]])
        var transformer = Transformer(compiled)
        transformer.unicode = unicode
        transformer.initialTemplate = "xsl:initial-template"
        let result = try transformer.run(on: try XPathDocument(string: "<d/>").root)
        let text = Serializer.serialize(result, method: .xml)
        guard let open = text.range(of: "<count>"), let close = text.range(of: "</count>"),
              let n = Int(text[open.upperBound..<close.lowerBound]) else {
            throw XDMError(.FOER0000, "no count in \(text)")
        }
        return n
    }

}
