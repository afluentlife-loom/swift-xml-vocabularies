import XCTest
@testable import XQueryParser

/// cl plan-0355 (decision 581): a module that declares `xquery version
/// "4.0"' is read under 4.0's character rules, as the CL reader's
/// PARSE-XQUERY binds the declared generation before REFUSE-RAW-NON-CHAR and
/// CHAR-REFERENCE-CHAR ask it — a raw C1 control refused (XQuery 4.0
/// Extra-grammatical Constraints, `It is RECOMMENDED that implementations
/// should follow the XML 1.1 rules', the RECOMMENDED taken), and a reference
/// to a C0 control admitted (XDM 4.0 `Implementations are now required to
/// accept all characters allowed by XML 1.1'). Under 3.1 with the 1.0
/// binding both stay as they were. Each cell's outcome is the CL reader's
/// (cl plan-0355/s1-oracle-raw.tsv, `xquery-x10').
final class Raw40_0355Tests: XCTestCase {
    /// TEXT read as a module with the 1.0 binding: nil, or the reader's code.
    private func code(_ text: String) -> String? {
        XQueryReader.onParserStack {
            do { _ = try XQueryReader.readHere(text, mode: .xquery, xml11: false); return nil }
            catch let e as ReadError { return e.code } catch { return "\(error)" }
        }
    }

    func testADeclared40RefusesARawC1Control() {
        for c in ["\u{7F}", "\u{80}", "\u{9F}"] {
            for body in ["\"a\(c)b\"", "(: a\(c)b :) 1", "<e>a\(c)b</e>", "<e x=\"a\(c)b\"/>"] {
                XCTAssertEqual(code("xquery version \"4.0\"; \(body)"), "XPST0003", body)
                XCTAssertEqual(code("xquery version \"4.0\" encoding \"utf-8\"; \(body)"), "XPST0003", body)
            }
        }
    }

    func testADeclared40AdmitsAReferenceToAC0Control() {
        XCTAssertNil(code("xquery version \"4.0\"; \"a&#x1;b\""))
    }

    func testUnder31TheC1ControlReadsAndTheC0ReferenceIsRefused() {
        for prolog in ["", "xquery version \"3.1\"; "] {
            XCTAssertNil(code("\(prolog)\"a\u{80}b\""))
            XCTAssertEqual(code("\(prolog)\"a&#x1;b\""), "XQST0090")
        }
        XCTAssertNil(code("xquery version \"4.0\"; \"a\u{85}b\""))
    }
}
