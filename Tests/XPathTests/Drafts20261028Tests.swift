import XCTest
import XDM
import XDMGenerated
import XPath
import XQuery

/// plan-0082 S3: what the CL export at c5cd2e62 (cl plan-0080, the engine on
/// the QT4 CG drafts of 28 October 2026) adds and widens, through the product
/// route. The five new function-table rows have no implementation here; the
/// widenings of fn:char, fn:partial-apply, fn:unix-dateTime and a parsed
/// CSV's get follow the draft.
final class Drafts20261028Tests: XCTestCase {
    private let fn = "http://www.w3.org/2005/xpath-functions"

    private func run40(_ text: String) throws -> [String] {
        try XPathExpression.compile(text, language: .xpath40).evaluate(XPathEnvironment()).map(\.stringValue)
    }

    private func error40(_ text: String) -> XDMError? {
        do { _ = try run40(text); return nil } catch let e as XDMError { return e } catch { return nil }
    }

    private func code(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// fn:collection#2, fn:uri-collection#2 and fn:generate#2 answer as an
    /// F&O 4.0 row this port has not implemented does
    /// (fn:parse-html#1, the control): a row of the 4.0 space with no
    /// implementation; through XPathExpression.compile (and the qt4tests
    /// bridge, whose resolve is the same rule) XPST0017 `no function' at
    /// compile, since only a 4.0 row this port implements or a function of
    /// 3.1's static context resolves there; through the space itself (the
    /// XSLT host's parser) the name resolves and a call is XPST0017
    /// `declared and not implemented' when it runs, an untaken branch
    /// answering; under 3.1 no function at that arity. Never an answer.
    /// fn:update#2 and #3 were among them until cl plan-0355 (decision 580)
    /// gave fn:update a body (Functions40Update.swift).
    func testTheNewRowsAnswerAsAnUnimplementedRow() throws {
        let calls: [(String, Int, String)] = [
            ("parse-html", 1, "parse-html('<a/>')"),
            ("collection", 2, "collection('a', map{})"),
            ("uri-collection", 2, "uri-collection('a', map{})"),
            ("generate", 2, "generate(1, abs#1)"),
        ]
        let env40 = XPathEnvironment(language: .xpath40)
        for (local, arity, text) in calls {
            let id = try XCTUnwrap(FunctionSpace.builtins40.resolve(namespace: fn, localName: local, arity: arity),
                                   "\(local)#\(arity) is a row of the 4.0 space")
            XCTAssertEqual(FunctionTable.rows[Int(id.raw)].language, .fo40Only)
            XCTAssertNil(FunctionSpace.builtins40.implementation(of: id), "\(local)#\(arity)")
            XCTAssertFalse(FunctionSpace.builtins40.arities(namespace: fn, localName: local)
                            .contains { $0.accepts(arity) }, "\(local)#\(arity) is offered")
            do {
                _ = try XPathExpression.compile(text, language: .xpath40)
                XCTFail("\(text) compiled")
            } catch let e as XDMError {
                XCTAssertEqual(e.code.value, "XPST0017", text)
                XCTAssertEqual(e.message, "no function Q{\(fn)}\(local)#\(arity)")
            }
            let ir = try XPathParser.parse(text, functions: .builtins40)
            do {
                _ = try XPathEvaluator.eval(ir, env40)
                XCTFail("\(text) answered")
            } catch let e as XDMError {
                XCTAssertEqual(e.code.value, "XPST0017", text)
                XCTAssertTrue(e.message.hasSuffix("is declared and not implemented"), "\(text): \(e.message)")
            }
            let untaken = try XPathParser.parse("if (current-date() lt xs:date('2000-01-01')) then \(text) else 'ok'",
                                                functions: .builtins40)
            XCTAssertEqual(try XPathEvaluator.eval(untaken, env40).map(\.stringValue), ["ok"])
            XCTAssertEqual(code { try XPathExpression.compile(text) }, "XPST0017", "\(text) under 3.1")
        }
    }

    /// F&O 4.0 fn:char, 28 October: "(xs:string | xs:integer)"; "This
    /// includes the case where $value is an integer that is zero or
    /// negative" — FOCH0005 (char-305 and char-306 expect 13 October's
    /// XPTY0004 and are out of the c5cd2e62 universe for it).
    func testCharOfZeroOrANegativeIsFOCH0005() throws {
        for text in ["char(0)", "char(-1)", "char(-99999999999999999999)", "char(1114112)", "char(99999999999999999999)"] {
            XCTAssertEqual(error40(text)?.code.value, "FOCH0005", text)
        }
        XCTAssertEqual(try run40("char(65)"), ["A"])
        // 1.0 is no xs:string and no xs:integer, and is relabeled to the
        // integer by the choice's second alternative (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”; the
        // conversion before the body since plan-0133, as CL: char(65.0) is A)
        XCTAssertEqual(try run40("char(65.0)"), ["A"])
    }

    /// fn:partial-apply, 28 October: "$arguments as map(xs:integer, item()*)";
    /// "Any entries in $arguments whose keys are less than one, or greater
    /// than the arity of $function, are ignored."
    func testPartialApplyIgnoresKeysBelowOne() throws {
        XCTAssertEqual(try run40("partial-apply(substring#2, map{0: 'x', -1: 'y', 1: 'abc'})(2)"), ["bc"])
        XCTAssertEqual(try run40("partial-apply(substring#2, map{0: 'x', 3: 'y'})('abc', 2)"), ["bc"])
        XCTAssertEqual(try run40("function-arity(partial-apply(substring#2, map{-5: 'x', 2: 1}))"), ["1"])
        XCTAssertEqual(error40("partial-apply(substring#2, map{'1': 'abc'})")?.code.value, "XPTY0004")
    }

    /// fn:unix-dateTime, 28 October: "$value as xs:integer?", "allowing
    /// instants before 1970".
    func testUnixDateTimeTakesInstantsBefore1970() throws {
        XCTAssertEqual(try run40("unix-dateTime(-1) eq xs:dateTime('1969-12-31T23:59:59.999Z')"), ["true"])
        XCTAssertEqual(try run40("unix-dateTime(-86400000) eq xs:dateTime('1969-12-31T00:00:00Z')"), ["true"])
        XCTAssertEqual(try run40("unix-dateTime(-62135596800000) eq xs:dateTime('0001-01-01T00:00:00Z')"), ["true"])
        XCTAssertEqual(try run40("unix-dateTime(0) eq xs:dateTime('1970-01-01T00:00:00Z')"), ["true"])
    }

    /// A parsed CSV's get, 28 October: both numbers xs:integer, and "If the
    /// value is less than one, or greater than the number of rows returned,
    /// the get function returns a zero-length string" (the column likewise).
    /// The five bodies are parse-csv-914 to -917 and -919, which expect 13
    /// October's XPTY0004 or FORG0001.
    func testAParsedCSVGetBelowOneIsTheEmptyString() throws {
        let csv = "parse-csv(\"a,b,c,d,e,f|p,q,r,s,t,u\" => translate('|', char('\\n')), map{'select-columns':(4,3,1)})"
        for (row, column) in [("-1", "2"), ("0", "2"), ("2", "-1"), ("2", "0"), ("-1", "3"), ("3", "1"), ("1", "4"),
                              ("99999999999999999999", "1"), ("1", "-99999999999999999999")] {
            XCTAssertEqual(try run40("\(csv)?get(\(row), \(column))"), [""], "get(\(row), \(column))")
        }
        XCTAssertEqual(try run40("\(csv)?get(1, 1)"), ["d"])
        XCTAssertEqual(try run40("\(csv)?get(2, 3)"), ["p"])
        XCTAssertEqual(error40("\(csv)?get('1', 1)")?.code.value, "XPTY0004")
    }
}
