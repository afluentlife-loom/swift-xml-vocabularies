import XCTest
import XDM
import XQuery
import XQueryParser
@testable import XPath

/// cl plan-0338 (David's decision 540; cl plan-0335's R3): both of this
/// port's XPath readers refuse what the CL engine's XPath doors refuse
/// (FN::REFUSE-RAW-XPATH-NON-CHAR, cl plan-0246): a raw character not a
/// Char of the version in use — U+0000, U+FFFE, U+FFFF always, a C0
/// control under 3.1 with the 1.0 binding or none — is XPST0003 before the
/// grammar reads; what the version's Char admits stands, the C1 controls
/// everywhere and the C0 controls under the 1.1 binding and 4.0 (decision
/// 497). The expectations are the CL engine's own answers at cl fa565a59
/// (cl plan-0338/s1-cl-cells.txt).
final class XPathRawNonCharTests: XCTestCase {
    typealias Ranges = [ClosedRange<UInt32>]
    static let char10Not: Ranges = [0...0x8, 0xB...0xC, 0xE...0x1F, 0xFFFE...0xFFFF]
    static let char11Not: Ranges = [0...0, 0xFFFE...0xFFFF]
    static let doors = ["\"a@b\"", "'a@b'", "(:a@b:) 1"]
    static let cellChars: [UInt32] = [0x41, 0x0, 0x1, 0xB, 0x1F, 0x7F, 0x80, 0x85, 0x9F, 0x2028, 0xFDD0, 0xFFFE, 0xFFFF, 0x1FFFE]
    /// generation, binding, and what the CL XPath doors refuse there
    static let columns: [(lv: String, xv: String, not: Ranges)] = [
        ("3.1", "1.0", char10Not), ("3.1", "1.1", char11Not), ("3.1", "none", char10Not),
        ("4.0", "1.0", char11Not), ("4.0", "1.1", char11Not), ("4.0", "none", char11Not),
    ]

    static func with(_ door: String, _ cp: UInt32) -> String {
        door.replacingOccurrences(of: "@", with: String(Character(Unicode.Scalar(cp)!)))
    }

    static func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil }
        catch let e as ReadError { return e.code }
        catch let e as ParseDiagnostic { return e.code.value }
        catch let e as XDMError { return e.code.value }
        catch { return "\(error)" }
    }

    /// The generated reader, .xpath under 3.1 and .xpath40 under 4.0, at
    /// each binding; and XQuery's XPathExpression.compile, its host door.
    func testTheGeneratedReaderRefusesWhatTheCLXPathDoorsRefuse() {
        var wrong: [String] = []
        for door in Self.doors {
            for cp in Self.cellChars {
                for col in Self.columns {
                    let text = Self.with(door, cp)
                    let (x11, v40) = (col.xv == "1.1", col.lv == "4.0")
                    let want: String? = Self.refused(col.not, cp) ? "XPST0003" : nil
                    let read = XQueryReader.onParserStack { Self.code { _ = try XQueryReader.readHere(text, mode: v40 ? .xpath40 : .xpath, xml11: x11) } }
                    let host = Self.code { _ = try XPathExpression.compile(text, language: v40 ? .xpath40 : .xpath31, xml11: x11) }
                    for (how, got) in [("readHere", read), ("compile", host)] where got != want {
                        wrong.append("\(how) \(door) U+\(String(cp, radix: 16)) \(col.lv)/\(col.xv): \(got ?? "accepted"), the CL doors \(want ?? "accept")")
                    }
                }
            }
        }
        XCTAssertEqual(wrong, [])
    }

    /// The hand-written XPathParser (XPathQuery's, every stylesheet XPath's
    /// and xsl:evaluate's): no generation and no binding, so 3.1 with none.
    func testTheHandWrittenParserRefusesWhatTheCLXPathDoorsRefuse() {
        var wrong: [String] = []
        for door in Self.doors {
            for cp in Self.cellChars {
                let got = Self.code { _ = try XPathParser.parse(Self.with(door, cp)) }
                let want: String? = Self.refused(Self.char10Not, cp) ? "XPST0003" : nil
                if got != want { wrong.append("\(door) U+\(String(cp, radix: 16)): \(got ?? "accepted"), the CL doors \(want ?? "accept")") }
            }
        }
        XCTAssertEqual(wrong, [])
        // the scan is the text's, before the lexer: an editor's recovering
        // parse has its diagnostic, at the character's UTF-16 offset
        let (_, diagnostics) = XPathParser.parseRecovering("'\u{1F600}' || '\u{0}'")
        XCTAssertEqual(diagnostics.map(\.found), ["U+0000"])
        XCTAssertEqual(diagnostics.first?.span.start, 9)
    }

    static func refused(_ ranges: Ranges, _ cp: UInt32) -> Bool { ranges.contains { $0.contains(cp) } }
}
