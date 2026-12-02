import XCTest
@testable import XPath
@testable import XDM

/// fn:json-to-xml (F&O 3.1 §17.5.3) and fn:xml-to-json (§17.5.4) over
/// their one lexical owner, `JSONText`: the grammar and what `liberal`
/// admits, the escape and fallback options, duplicates, the option
/// parameter conventions, and the FOJS codes.
final class JSONTextTests: XCTestCase {

    private func query(_ expression: String) throws -> String {
        try XPathDocument(string: "<doc/>").query(expression).map(\.string).joined(separator: " ")
    }

    private func code(_ expression: String) -> String? {
        do { _ = try query(expression); return nil } catch {
            return (error as? XDMError)?.code.value ?? "\(error)"
        }
    }

    private let fn = "Q{http://www.w3.org/2005/xpath-functions}"

    /// xml-to-json over XML, and the error code it raises, if any.
    private func json(_ xml: String, _ options: String = "") throws -> String {
        try XPathDocument(string: xml).query("xml-to-json(." + options + ")").map(\.string).joined()
    }

    private func jsonCode(_ xml: String) -> String? {
        do { _ = try json(xml); return nil } catch {
            return (error as? XDMError)?.code.value ?? "\(error)"
        }
    }

    // MARK: json-to-xml: the representation (§17.4.2)

    func testTheSpecExample() throws {
        XCTAssertEqual(try query("""
            xml-to-json(json-to-xml('{"x": 1, "y": [3,4,5]}'))
            """), #"{"x":1,"y":[3,4,5]}"#)
        XCTAssertEqual(try query("""
            let $m := json-to-xml('{"x": 1, "y": [3,4,5]}')/*
            return ($m/local-name(), $m/\(fn)number/@key, count($m/\(fn)array/*))
            """), "map x 3")
    }

    func testANumberKeepsItsLexicalForm() throws {
        XCTAssertEqual(try query("string(json-to-xml('[1.50e+3]')//\(fn)number)"), "1.50e+3")
    }

    func testAnyValueAtTheTopAndAByteOrderMark() throws {
        XCTAssertEqual(try query("json-to-xml('42')/*/local-name()"), "number")
        XCTAssertEqual(try query("json-to-xml('\u{FEFF} null ')/*/local-name()"), "null")
        XCTAssertEqual(try query("count(json-to-xml(()))"), "0")
    }

    // MARK: escape and fallback

    func testUnescapedIsTheCharacterItself() throws {
        XCTAssertEqual(try query(#"string(json-to-xml('{"x": "\\", "y": "\u0025"}')//*[@key='x'])"#), "\\")
        XCTAssertEqual(try query(#"string(json-to-xml('"\u0025"'))"#), "%")
        XCTAssertEqual(try query(#"count(json-to-xml('"a\nb"')//@escaped)"#), "0")
        // a surrogate pair is one character
        XCTAssertEqual(try query(#"string-length(json-to-xml('"\uD83D\uDE00"'))"#), "1")
    }

    func testEscapedFormEscapesTheSpecialCharactersOnly() throws {
        let escape = "map{'escape': true()}"
        // the quote is not special; \u000C has a two-character escape
        XCTAssertEqual(try query(#"string(json-to-xml('"a\"b\u000Cc"', "# + escape + "))"), #"a"b\fc"#)
        XCTAssertEqual(try query(#"string(json-to-xml('"a\u000Cb"', "# + escape + ")/*/@escaped)"), "true")
        XCTAssertEqual(try query(#"count(json-to-xml('"a\"b"', "# + escape + ")/*/@escaped)"), "0")
        XCTAssertEqual(try query(#"string(json-to-xml('{"k\\":1}', "# + escape + ")/*/*/@escaped-key)"), "true")
        // an unpaired surrogate, upper case
        XCTAssertEqual(try query(#"string(json-to-xml('"\udead"', "# + escape + "))"), #"\uDEAD"#)
    }

    func testFallbackReceivesTheEscapeSequence() throws {
        XCTAssertEqual(try query(#"string(json-to-xml('"\uDEAD"'))"#), "\u{FFFD}")
        XCTAssertEqual(try query(#"""
            string(json-to-xml('"a\u0001b\b"', map{'fallback': concat('[', ?, ']')}))
            """#), #"a[\u0001]b[\b]"#)
        XCTAssertEqual(code("json-to-xml('1', map{'escape': true(), 'fallback': string#1})"),
                       "FOJS0005")
    }

    // MARK: the grammar, strict and liberal

    func testStrictRejectsWhatLiberalAdmits() throws {
        for text in [#"[1,]"#, #"{"a":1,}"#, "[01]", "{a:1}", "[\"a\tb\"]"] {
            XCTAssertEqual(code("json-to-xml('\(text)')"), "FOJS0001", text)
            XCTAssertNoThrow(try query("json-to-xml('\(text)', map{'liberal': true()})"), text)
        }
        for text in ["[1 2]", "{\"a\" 1}", "tru", "[1]x", "\"\\x\"", "\"\\u12\"", "-", "1.", "1e"] {
            XCTAssertEqual(code("json-to-xml('\(text)', map{'liberal': true()})"), "FOJS0001", text)
        }
    }

    // MARK: duplicates and the other options

    func testDuplicates() throws {
        let text = #"'{"a":1,"a":2}'"#
        XCTAssertEqual(try query("count(json-to-xml(\(text))/*/*)"), "2")
        XCTAssertEqual(try query("string(json-to-xml(\(text), map{'duplicates':'use-first'}))"), "1")
        XCTAssertEqual(code("json-to-xml(\(text), map{'duplicates':'reject'})"), "FOJS0003")
        XCTAssertEqual(code("json-to-xml(\(text), map{'duplicates':'use-last'})"), "FOJS0005")
        // compared after expanding escapes
        XCTAssertEqual(code(#"json-to-xml('{"\n":1,"\u000A":2}', map{'duplicates':'reject'})"#), "FOJS0003")
    }

    func testTheOptionConventions() throws {
        XCTAssertEqual(code("json-to-xml('1', map{'validate': true()})"), "FOJS0004")
        XCTAssertEqual(code("json-to-xml('1', map{'liberal': 'yes'})"), "XPTY0004")
        XCTAssertEqual(code("json-to-xml('1', map{'duplicates': true()})"), "XPTY0004")
        XCTAssertEqual(try query("count(json-to-xml('1', map{'unknown': 'ignored'}))"), "1")
    }

    // MARK: xml-to-json (§17.5.4)

    func testXMLToJSONChecksTheRepresentation() throws {
        let ns = "xmlns='http://www.w3.org/2005/xpath-functions'"
        for (xml, what) in [
            ("<map \(ns)><null key='a'/><null key='a'/></map>", "a duplicate key"),
            ("<map \(ns)><null key='\\n' escaped-key='true'/><null key='\\u000A' escaped-key='true'/></map>",
             "keys equal once their escapes are expanded"),
            ("<map \(ns) foo='1'/>", "an attribute the schema does not allow"),
            ("<map \(ns)>text</map>", "text in a map"),
            ("<number \(ns)>INF</number>", "infinity"),
            ("<number \(ns)>0x10</number>", "not an xs:double"),
            ("<boolean \(ns)>yes</boolean>", "not an xs:boolean"),
            ("<array \(ns)><null key='k'/></array>", "a key in an array"),
            ("<string \(ns)><b/></string>", "element content in a string"),
        ] {
            XCTAssertEqual(jsonCode(xml), "FOJS0006", what)
        }
        // attributes in other namespaces are stripped first
        XCTAssertEqual(try json("<null \(ns) xmlns:o='urn:o' o:x='1'/>"), "null")
    }

    func testAnInvalidEscapeIsFOJS0007() throws {
        let ns = "xmlns='http://www.w3.org/2005/xpath-functions'"
        XCTAssertEqual(jsonCode("<string \(ns) escaped='true'>a\\x</string>"), "FOJS0007")
        XCTAssertEqual(try json("<string \(ns) escaped='true'>a\\u00e9\"/</string>"),
                       #""a\u00e9\"\/""#)
    }

    func testIndentInsertsWhitespaceAndCompactNone() throws {
        let tree = #"json-to-xml('{"a":[1,{"b":null}]}')"#
        XCTAssertEqual(try query("xml-to-json(\(tree))"), #"{"a":[1,{"b":null}]}"#)
        XCTAssertEqual(try query("xml-to-json(\(tree), map{'indent': true()})"),
                       "{\n  \"a\": [\n    1,\n    {\n      \"b\": null\n    }\n  ]\n}")
    }
}
