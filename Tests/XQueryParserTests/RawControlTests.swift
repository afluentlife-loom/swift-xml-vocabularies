import XCTest
import XDM
@testable import XQueryParser

/// cl plan-0335 (David's decision 532; cl plan-0320's R3): this reader takes
/// cl plan-0246's rule for raw characters in query text (decision 435). A
/// raw character of XQuery text must be a Char of the version in use and,
/// where the XML 1.1 rules apply (4.0, or the 1.1 binding), not a C0 or C1
/// control (XML 1.1 [2a] RestrictedChar), which XQuery writes as a
/// reference; else XPST0003, before the grammar reads. XPath text keeps
/// what its version's Char admits (decision 497). The expectations are the
/// CL engine's own answers at cl 2eace280 (FN::QUERY-TEXT-CHAR-P's table and
/// PARSE-XQUERY's at each door; cl plan-0335/s1-cl-cells.txt).
final class RawControlTests: XCTestCase {
    typealias Ranges = [ClosedRange<UInt32>]
    static let rules10: Ranges = [0...0x8, 0xB...0xC, 0xE...0x1F, 0xFFFE...0xFFFF]
    static let rules11: Ranges = [0...0x8, 0xB...0xC, 0xE...0x1F, 0x7F...0x84, 0x86...0x9F, 0xFFFE...0xFFFF]
    static let char11: Ranges = [0...0, 0xFFFE...0xFFFF]

    /// The columns: generation, binding (none is bound as 1.0), and what
    /// FN::QUERY-TEXT-CHAR-P refuses there with references (XQuery) and
    /// without (XPath).
    static let columns: [(lv: String, xv: String, refs: Ranges, norefs: Ranges)] = [
        ("3.1", "1.0", rules10, rules10), ("3.1", "1.1", rules11, char11), ("3.1", "none", rules10, rules10),
        ("4.0", "1.0", rules11, char11), ("4.0", "1.1", rules11, char11), ("4.0", "none", rules11, char11),
    ]

    static func refused(_ ranges: Ranges, _ cp: UInt32) -> Bool { ranges.contains { $0.contains(cp) } }

    func testTheOwnerAnswersAsQueryTextCharPInEveryColumn() {
        let sweep = Array(0...0xA0) + [0x2028, 0xFDD0, 0xFFFD, 0xFFFE, 0xFFFF, 0x1FFFE, 0x10FFFF] as [UInt32]
        for col in Self.columns {
            for cp in sweep {
                let (x11, v40) = (col.xv == "1.1", col.lv == "4.0")
                XCTAssertEqual(QueryTextChars.isQueryTextChar(cp, references: true, xml11: x11, v40: v40), !Self.refused(col.refs, cp),
                               "U+\(String(cp, radix: 16)) with references, \(col.lv)/\(col.xv)")
                XCTAssertEqual(QueryTextChars.isQueryTextChar(cp, references: false, xml11: x11, v40: v40), !Self.refused(col.norefs, cp),
                               "U+\(String(cp, radix: 16)) without, \(col.lv)/\(col.xv)")
            }
        }
    }

    /// Each XQuery door of plan-0246's cells, `@' the raw character.
    static let xqueryDoors = ["\"a@b\"", "'a@b'", "<e>a@b</e>", "<e a=\"a@b\"/>", "<e a='a@b'/>", "<e><![CDATA[a@b]]></e>",
                              "<!--a@b-->", "<?pi a@b?>", "``[a@b]``", "(:a@b:) 1", "(# Q{urn:x}p a@b #) {1}"]
    static let cellChars: [UInt32] = [0x41, 0x0, 0x1, 0xB, 0x1F, 0x7F, 0x80, 0x85, 0x9F, 0x2028, 0xFDD0, 0xFFFE, 0xFFFF, 0x1FFFE]

    static func with(_ door: String, _ cp: UInt32) -> String {
        door.replacingOccurrences(of: "@", with: String(Character(Unicode.Scalar(cp)!)))
    }

    static func code(_ text: String, _ mode: Mode, xml11: Bool) -> String? {
        do { _ = try XQueryReader.read(text, mode: mode, xml11: xml11); return nil } catch { return (error as? ReadError)?.code ?? "\(error)" }
    }

    /// This port's XQuery is 3.1's alone: its three bindings.
    func testEveryXQueryDoorRefusesWhatTheCLReaderRefuses() {
        var wrong: [String] = []
        for door in Self.xqueryDoors {
            for cp in Self.cellChars {
                for col in Self.columns where col.lv == "3.1" {
                    let got = Self.code(Self.with(door, cp), .xquery, xml11: col.xv == "1.1")
                    let want: String? = Self.refused(col.refs, cp) ? "XPST0003" : nil
                    if got != want { wrong.append("\(door) U+\(String(cp, radix: 16)) \(col.xv): \(got ?? "accepted"), the CL reader \(want ?? "accepts")") }
                }
            }
        }
        XCTAssertEqual(wrong, [])
    }

    /// Decision 497: no RestrictedChar clause in XPath, no references to
    /// write a control with: a C1 control stands in every column, a C0
    /// control wherever its version's Char admits it (the 1.1 binding,
    /// 4.0; under 3.1 with 1.0 or none it is not a Char: cl plan-0338).
    func testXPathTextKeepsTheControlsItsCharAdmits() {
        for door in ["\"a@b\"", "'a@b'", "(:a@b:) 1"] {
            for cp: UInt32 in [0x1, 0x1F, 0x7F, 0x80, 0x9F] {
                for (mode, x11, norefs) in [(Mode.xpath, false, Self.rules10), (.xpath, true, Self.char11), (.xpath40, false, Self.char11)] {
                    XCTAssertEqual(Self.code(Self.with(door, cp), mode, xml11: x11) == nil, !Self.refused(norefs, cp),
                                   "\(door) U+\(String(cp, radix: 16)) \(mode) \(x11)")
                }
            }
        }
    }

    /// The row cl plan-0320 booked, raw U+007F in element content under
    /// the 1.1 binding (its expectation any-of(XPST0003, the element)), and
    /// an imported library module's literal, as the CL reader reads them.
    func testTheParityRowAndALibraryModuleReadAsTheCLReader() throws {
        let doc = JSON.object([("environments", .object([]))])
        func ir(_ version: String) throws -> String? {
            let row = JSON.object([("name", .string("XML10-5ed-Included-char-1-new")), ("expr", .string("<foo>\u{7f}</foo>")),
                                   ("dependencies", .object([("xml-version", .string(version))]))])
            return try XQueryReader.onParserStack { Parity.xqueryMembers(doc, row) }.get().first { $0.0 == "ir" }?.1.text
        }
        XCTAssertEqual(try ir("1.1"), #"{"h":"static-error","a":["XPST0003"]}"#)
        XCTAssertEqual(try ir("1.0")?.hasPrefix(#"{"h":"element""#), true)
        let lib = "module namespace m = \"urn:m\"; declare variable $m:v := \"a\u{80}b\";"
        let refused = { (x11: Bool) in XQueryReader.onParserStack { Parity.libraryModuleMembers(lib, xml11: x11) }.first { $0.0 == "refused" }?.1.string }
        XCTAssertEqual(refused(true), "XPST0003")
        XCTAssertNil(refused(false))
    }
}
