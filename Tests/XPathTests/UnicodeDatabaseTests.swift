import XCTest
@testable import XPath

/// The Unicode seam, over two REAL versions: the shipped 15.1.0 tables and
/// the test-only 9.0.0 set (tools/unicode-pins.tsv). One body of code reads
/// both; cells that must differ by version, and cells that must agree.
final class UnicodeDatabaseTests: XCTestCase {
    let current = UnicodeDatabase.shipped
    let older = try! UnicodeDatabase.forVersion("9.0.0")

    func testVersionsAreTheTablesOwn() {
        XCTAssertEqual(current.version, UnicodeVersion(15, 1, 0))
        XCTAssertEqual(older.version, UnicodeVersion(9, 0, 0))
        XCTAssertEqual(XPathEnvironment().unicode.version, current.version)
    }

    /// Assigned after 9.0.0: Cn there, assigned at 15.1.0.
    func testCharactersAssignedAfterNineDiffer() {
        let cells: [(UInt32, String, String)] = [
            (0x11A00, "Lo", "ZANABAZAR SQUARE LETTER A (10.0)"),
            (0x1F97A, "So", "FACE WITH PLEADING EYES (11.0)"),
            (0x08BE, "Lo", "ARABIC LETTER PEH WITH SMALL V (13.0)"),
            (0x1FAE8, "So", "SHAKING FACE (15.0)"),
            (0x2EBF0, "Lo", "first of CJK UNIFIED IDEOGRAPHS EXTENSION I (15.1)"),
        ]
        for (code, category, name) in cells {
            XCTAssertEqual(older.generalCategory(code), "Cn", name)
            XCTAssertEqual(current.generalCategory(code), category, name)
        }
        // a block added after 9.0.0 exists only in the later set
        XCTAssertNil(older.block(named: "ZanabazarSquare"))
        XCTAssertEqual(current.block(named: "ZanabazarSquare")?.ranges, [0x11A00...0x11A4F])
        XCTAssertNil(older.block(containing: 0x11A00))
    }

    /// Unchanged between the versions: Latin, CJK, a combining mark.
    func testStableCharactersAgree() {
        let cells: [(UInt32, String)] = [(0x41, "Lu"), (0x61, "Ll"), (0x4E2D, "Lo"),
                                         (0x0301, "Mn"), (0x0660, "Nd"), (0x20, "Zs"),
                                         (0xE000, "Co"), (0xD800, "Cs"), (0x0378, "Cn")]
        for (code, category) in cells {
            XCTAssertEqual(current.generalCategory(code), category, String(code, radix: 16))
            XCTAssertEqual(older.generalCategory(code), category, String(code, radix: 16))
        }
        for database in [current, older] {
            XCTAssertEqual(database.combiningClass(0x0301), 230)
            XCTAssertEqual(database.combiningClass(0x41), 0)
            XCTAssertEqual(database.decomposition(0xE9).map { Array($0.scalars) }, [0x65, 0x301])
            XCTAssertEqual(database.decomposition(0xE9)?.compatibility, false)
            XCTAssertEqual(database.decomposition(0xFB01)?.compatibility, true)    // ﬁ
            XCTAssertEqual(database.composite(0x65, 0x301), 0xE9)
            // a listed exclusion and a singleton do not compose
            XCTAssertNil(database.composite(0x915, 0x93C))                          // U+0958
            XCTAssertEqual(database.block(named: "Basic Latin")?.ranges, [0...0x7F])
            XCTAssertEqual(database.block(named: "latin-1_supplement")?.ranges, [0x80...0xFF])
            XCTAssertEqual(database.block(containing: 0x4E2D), "CJK Unified Ideographs")
        }
    }

    /// The categories partition the code space, at either version.
    func testCategoryRangesPartition() {
        for database in [current, older] {
            var total: UInt32 = 0
            for major in ["L", "M", "N", "P", "S", "Z", "C"] {
                total += database.categoryRanges(major)!.reduce(0) { $0 + $1.upperBound - $1.lowerBound + 1 }
            }
            XCTAssertEqual(total, 0x110000, "\(database.version)")
            XCTAssertNil(database.categoryRanges("Lx"))
            XCTAssertNil(database.categoryRanges("IsBasicLatin"))
        }
        // more letters at the later version
        func count(_ db: UnicodeDatabase) -> UInt32 {
            db.categoryRanges("L")!.reduce(0) { $0 + $1.upperBound - $1.lowerBound + 1 }
        }
        XCTAssertGreaterThan(count(current), count(older))
    }
}
