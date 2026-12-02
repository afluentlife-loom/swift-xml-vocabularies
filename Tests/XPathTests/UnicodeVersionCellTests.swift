import XCTest
@testable import XPath

/// TIER 1 for every shipped Unicode version (seconds, every run): the
/// cheap cells that pin each version to ITS UnicodeData and Blocks files.
/// Tier 2, every code point of every version against its file, is
/// `UnicodeTier2Tests` and runs only when asked.
///
/// The expectations were computed from the UCD files directly, not through
/// tools/unicode-tables.py (`cells.py` in the swift-l12 state directory):
/// for each adjacent pair of shipped versions, two code points first
/// assigned in the later one and one whose category changed between them,
/// and cells that no version changes.
final class UnicodeVersionCellTests: XCTestCase {
    static let versions = ["3.1.0", "4.1.0", "5.2.0", "6.0.0", "6.2.0", "7.0.0", "9.0.0", "15.1.0"]

    /// (code point, its general category at each of `versions`)
    static let differ: [(UInt32, [String])] = [
        (0x220, ["Cn", "Lu", "Lu", "Lu", "Lu", "Lu", "Lu", "Lu"]),      // 4.1.0 (3.2)
        (0x2CA3, ["Cn", "Ll", "Ll", "Ll", "Ll", "Ll", "Ll", "Ll"]),     // 4.1.0
        (0xAD, ["Pd", "Cf", "Cf", "Cf", "Cf", "Cf", "Cf", "Cf"]),       // SOFT HYPHEN, Pd until 4.0
        (0x242, ["Cn", "Cn", "Ll", "Ll", "Ll", "Ll", "Ll", "Ll"]),      // 5.2.0 (5.0)
        (0x1329F, ["Cn", "Cn", "Lo", "Lo", "Lo", "Lo", "Lo", "Lo"]),    // 5.2.0, Egyptian
        (0x294, ["Ll", "Ll", "Lo", "Lo", "Lo", "Lo", "Lo", "Lo"]),      // GLOTTAL STOP, Lo from 5.0
        (0x526, ["Cn", "Cn", "Cn", "Lu", "Lu", "Lu", "Lu", "Lu"]),      // 6.0.0
        (0x1F196, ["Cn", "Cn", "Cn", "So", "So", "So", "So", "So"]),    // 6.0.0
        (0x6DE, ["Me", "Me", "Me", "So", "So", "So", "So", "So"]),      // ARABIC START OF RUB EL HIZB
        (0x58F, ["Cn", "Cn", "Cn", "Cn", "Sc", "Sc", "Sc", "Sc"]),      // 6.2.0 (6.1)
        (0x111D4, ["Cn", "Cn", "Cn", "Cn", "Nd", "Nd", "Nd", "Nd"]),    // 6.2.0
        (0xA7, ["So", "So", "So", "So", "Po", "Po", "Po", "Po"]),       // SECTION SIGN, Po from 6.1
        (0x37F, ["Cn", "Cn", "Cn", "Cn", "Cn", "Lu", "Lu", "Lu"]),      // 7.0.0
        (0x115A5, ["Cn", "Cn", "Cn", "Cn", "Cn", "Lo", "Lo", "Lo"]),    // 7.0.0
        (0x180E, ["Cf", "Zs", "Zs", "Zs", "Zs", "Cf", "Cf", "Cf"]),     // MONGOLIAN VOWEL SEPARATOR
        (0x8B3, ["Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Lo", "Lo"]),      // 9.0.0 (8.0)
        (0x18759, ["Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Lo", "Lo"]),    // 9.0.0, Tangut
        (0x13A0, ["Lo", "Lo", "Lo", "Lo", "Lo", "Lo", "Lu", "Lu"]),     // CHEROKEE LETTER A, Lu from 8.0
        (0x560, ["Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Ll"]),      // 15.1.0 (11.0)
        (0x2E7B5, ["Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Cn", "Lo"]),    // 15.1.0
        (0x10D0, ["Lo", "Lo", "Lo", "Lo", "Lo", "Lo", "Lo", "Ll"]),     // GEORGIAN LETTER AN, Ll from 11.0
    ]

    static let agree: [(UInt32, String)] = [
        (0x41, "Lu"), (0x4E00, "Lo"), (0x301, "Mn"), (0x30, "Nd"), (0x20, "Zs"),
        (0xE000, "Co"), (0xD800, "Cs"), (0xFFFF, "Cn"), (0x10FFFF, "Cn"),
    ]

    /// (block, the first shipped version with it, its range)
    static let newBlocks: [(String, String, ClosedRange<UInt32>)] = [
        ("Cyrillic Supplement", "4.1.0", 0x500...0x52F),
        ("NKo", "5.2.0", 0x7C0...0x7FF),
        ("Mandaic", "6.0.0", 0x840...0x85F),
        ("Arabic Extended-A", "6.2.0", 0x8A0...0x8FF),
        ("Combining Diacritical Marks Extended", "7.0.0", 0x1AB0...0x1AFF),
        ("Cyrillic Extended-C", "9.0.0", 0x1C80...0x1C8F),
        ("Syriac Supplement", "15.1.0", 0x860...0x86F),
    ]

    func database(_ version: String) throws -> UnicodeDatabase { try UnicodeDatabase.forVersion(version) }

    func testShippedVersionsAreTheSuitesOwn() throws {
        XCTAssertEqual(UnicodeDatabase.availableVersions.map(\.description), Self.versions)
        for version in Self.versions {
            XCTAssertEqual(try database(version).version.description, version)
        }
    }

    func testCategoriesDifferWhereTheFilesDo() throws {
        for (index, version) in Self.versions.enumerated() {
            let unicode = try database(version)
            for (code, categories) in Self.differ {
                XCTAssertEqual(unicode.generalCategory(code), categories[index],
                               "U+\(String(code, radix: 16, uppercase: true)) at \(version)")
            }
            for (code, category) in Self.agree {
                XCTAssertEqual(unicode.generalCategory(code), category,
                               "U+\(String(code, radix: 16, uppercase: true)) at \(version)")
            }
        }
    }

    func testBlocksAppearInTheirVersion() throws {
        for (index, version) in Self.versions.enumerated() {
            let unicode = try database(version)
            for (name, since, range) in Self.newBlocks {
                let present = index >= Self.versions.firstIndex(of: since)!
                XCTAssertEqual(unicode.block(named: name)?.ranges, present ? [range] : nil, "\(name) at \(version)")
            }
            XCTAssertEqual(unicode.block(named: "BasicLatin")?.ranges, [0...0x7F], version)
        }
    }

    /// 3.1.0's Blocks file names Private Use three times and Specials
    /// twice (as XSD 1.0 Appendix F does); \p{IsSpecials} is both ranges.
    func testABlockNamedTwiceIsAllItsRanges() throws {
        let old = try database("3.1.0")
        XCTAssertEqual(old.block(named: "Specials")?.ranges, [0xFEFF...0xFEFF, 0xFFF0...0xFFFD])
        XCTAssertEqual(old.block(named: "PrivateUse")?.ranges,
                       [0xE000...0xF8FF, 0xF0000...0xFFFFD, 0x100000...0x10FFFD])
        XCTAssertEqual(old.block(named: "Greek")?.ranges, [0x370...0x3FF])
        XCTAssertEqual(try database("15.1.0").block(named: "Specials")?.ranges, [0xFFF0...0xFFFF])
        var env = XPathEnvironment()
        env.unicode = old
        let expr = try XPathParser.parse(#"matches('&#xFEFF;', '^\p{IsSpecials}$')"#.replacingOccurrences(of: "&#xFEFF;", with: "\u{FEFF}"))
        XCTAssertEqual(try XPathEvaluator.eval(expr, env).effectiveBooleanValue(), true)
        env.unicode = .shipped   // U+FEFF is in Arabic Presentation Forms-B since 3.2
        XCTAssertEqual(try XPathEvaluator.eval(expr, env).effectiveBooleanValue(), false)
    }

    /// U+1109A KAITHI LETTER DDDHA (5.2) is the canonical composite of
    /// U+11099 U+110BA from 5.2.0 on; before, neither is assigned and
    /// nothing composes.
    func testACompositeAppearsInItsVersion() throws {
        for version in Self.versions {
            let composes = UnicodeVersion(parsing: version)! >= UnicodeVersion(5, 2, 0)
            let unicode = try database(version)
            XCTAssertEqual(unicode.composite(0x11099, 0x110BA), composes ? 0x1109A : nil, version)
            XCTAssertEqual(UnicodeNormalizer.normalize("\u{11099}\u{110BA}", .nfc, unicode).unicodeScalars.map(\.value),
                           composes ? [0x1109A] : [0x11099, 0x110BA], version)
            // é composes at every version
            XCTAssertEqual(unicode.composite(0x65, 0x301), 0xE9, version)
        }
    }
}
