import XCTest
@testable import XPath
@testable import XDM

/// `fn:xml-to-json` — F&O 3.1 §17.5.4, ported from the CL implementation.
///
/// These expectations were first checked against the oracle; the two
/// that mattered were the solidus escape and the number canonicalisation.
/// The second turned out to be a bug in this engine's double rendering.
/// The first was the oracle's: §17.5.4 escapes the solidus only in a
/// string marked escaped="true" (F&O 4.0 says the same), corrected
/// 2026-10-21 (M2). The rules themselves are `JSONText`'s; JSONTextTests
/// pins them.
final class XMLToJSONTests: XCTestCase {

    static let ns = "xmlns=\"http://www.w3.org/2005/xpath-functions\""

    func json(_ xml: String) throws -> String {
        let doc = try XPathDocument(string: xml)
        return try doc.query("xml-to-json(.)").map(\.string).first ?? ""
    }

    func testObjectOfEveryLeafKind() throws {
        XCTAssertEqual(
            try json("<map \(Self.ns)><string key='a'>hi</string>"
                     + "<number key='n'>007</number>"
                     + "<boolean key='b'>true</boolean><null key='z'/></map>"),
            #"{"a":"hi","n":7,"b":true,"z":null}"#)
    }

    func testArraysNestAndNumbersAreCanonicalised() throws {
        // 007 → 7 and -1E-6 → -0.000001: the lexical form is not
        // preserved, the VALUE is written in XPath's canonical form.
        XCTAssertEqual(
            try json("<array \(Self.ns)><number>1</number><number>-1E-6</number>"
                     + "<number>2.5</number></array>"),
            "[1,-0.000001,2.5]")
    }

    func testEscaping() throws {
        // The solidus is escaped in both forms (plan-0026 S4). The F&O 3.1
        // REC's §17.5.4 lists it for the escaped="true" form only; QT3
        // xml-to-json-017 ("Solidus is now escaped: see bug 29665") and
        // the CL engine (%JSON-STRING-ESCAPE) escape it always, and this
        // follows them — the conflict is asked in plan-0026's QUESTIONS.md.
        XCTAssertEqual(try json("<string \(Self.ns)>x/y</string>"), #""x\/y""#)
        XCTAssertEqual(try json("<string \(Self.ns) escaped='true'>x/y</string>"), #""x\/y""#)
        XCTAssertEqual(try json("<string \(Self.ns)>a\tb \"q\"</string>"),
                       #""a\tb \"q\"""#)
    }

    func testEscapedAttributeMeansAlreadyEscaped() throws {
        // Content that already carries JSON escapes passes through:
        // the backslash is NOT doubled a second time.
        XCTAssertEqual(try json("<string \(Self.ns) escaped='true'>a\\nb</string>"),
                       #""a\nb""#)
    }

    func testNesting() throws {
        XCTAssertEqual(
            try json("<map \(Self.ns)><array key='k'><map>"
                     + "<string key='deep'>v</string></map></array></map>"),
            #"{"k":[{"deep":"v"}]}"#)
    }

    func testUnknownElementIsFOJS0006() throws {
        XCTAssertThrowsError(try json("<oops \(Self.ns)/>")) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "FOJS0006")
        }
    }

    func testMapChildWithoutAKeyIsFOJS0006() throws {
        XCTAssertThrowsError(
            try json("<map \(Self.ns)><string>no key</string></map>")) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "FOJS0006")
        }
    }
}
