import XCTest
import XDM
@testable import XPath

/// `cast as`, `castable as`, `treat as` — and the lone-slash rule that
/// hid them.
final class TypeOperatorTests: XCTestCase {

    private func eval(_ source: String,
                      on xml: String = "<d><a>7</a></d>") throws -> [Item] {
        let document = try XMLLoader.load(string: xml)
        return try XPathEvaluator.eval(try XPathParser.parse(source),
                                       XPathEnvironment(contextItem: .node(document)))
    }

    private func string(_ source: String) throws -> String {
        try eval(source).map(\.stringValue).joined(separator: ",")
    }

    func testCastConverts() throws {
        XCTAssertEqual(try string("'7' cast as xs:integer"), "7")
        XCTAssertEqual(try string("1 cast as xs:string"), "1")
        XCTAssertEqual(try string("//a cast as xs:integer"), "7")
    }

    func testCastOfAnInvalidLexicalFormRaises() throws {
        XCTAssertThrowsError(try eval("'x' cast as xs:integer")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0001)
        }
    }

    func testACastTheTableForbidsIsATypeError() throws {
        // F&O 3.1 §19.1: the casting table decides before the lexical
        // form is looked at (QT3 prod/CastExpr, 490 cases).
        for source in ["xs:double('1e5') cast as xs:date", "1 cast as xs:date", "xs:date(1)",
                       "true() cast as xs:duration", "xs:date('2001-01-01') cast as xs:time"] {
            XCTAssertThrowsError(try eval(source), source) { error in
                XCTAssertEqual((error as? XDMError)?.code, .XPTY0004, source)
            }
        }
        XCTAssertEqual(try string("xs:double('1e5') castable as xs:date"), "false")
        // …and what it allows is unchanged
        XCTAssertEqual(try string("'P1D' cast as xs:dayTimeDuration"), "P1D")
        XCTAssertEqual(try string("'2001-01-01' cast as xs:date"), "2001-01-01")
        XCTAssertEqual(try string("1 cast as xs:boolean"), "true")
        // The table's rows are PRIMITIVE families: a string-derived or a
        // duration-derived source casts from the string or duration row
        // (an NCName read as the name-f TARGET family refused this).
        XCTAssertEqual(try string("xs:NCName('a') cast as xs:string"), "a")
        XCTAssertEqual(try string("xs:dayTimeDuration('P1D') cast as xs:string"), "P1D")
    }

    func testCastableAsksTheQuestionInsteadOfRaising() throws {
        // A failed cast here is the ANSWER, not an error to propagate.
        XCTAssertEqual(try string("'x' castable as xs:integer"), "false")
        XCTAssertEqual(try string("'7' castable as xs:integer"), "true")
    }

    func testTheOccurrenceIndicatorIsPartOfTheTargetType() throws {
        XCTAssertEqual(try eval("() cast as xs:integer?").count, 0)
        XCTAssertThrowsError(try eval("() cast as xs:integer")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
        XCTAssertThrowsError(try eval("(1,2) cast as xs:integer")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPTY0004)
        }
    }

    func testTreatAssertsAndDoesNotConvert() throws {
        // It exists to narrow a STATIC type; converting here would make
        // it a silent `cast as`.
        XCTAssertEqual(try string("1 treat as xs:integer"), "1")
        XCTAssertThrowsError(try eval("1 treat as xs:string")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPDY0050)
        }
    }

    // MARK: The lone slash

    func testALoneSlashBeforeAnOperator() throws {
        // `/ instance of document-node()` tests the ROOT; it does not
        // select an element named `instance`. The ambiguity is real —
        // `/instance` IS a path — and one token of lookahead settles
        // it: `instance` is an operator only when `of` follows.
        XCTAssertEqual(try string("/ instance of document-node()"), "true")
        // Checked as a PARSE, because what `/ to 3` evaluates to is a
        // separate question from which of the two readings the parser
        // took.
        guard case .range = try XPathParser.parse("/ to 3") else {
            return XCTFail("`/ to 3` did not parse as a range")
        }
        guard case .nodeIs = try XPathParser.parse("/ is $x") else {
            return XCTFail("`/ is $x` did not parse as a node comparison")
        }
    }

    func testALoneSlashBeforeANameIsStillAPath() throws {
        // The regression this rule could have caused, pinned.
        let ir = try XPathParser.parse("/instance")
        guard case .path(let steps) = ir, steps.count == 2 else {
            return XCTFail("expected a two-step path, got \(ir)")
        }
        XCTAssertNoThrow(try XPathParser.parse("/to"))
        XCTAssertNoThrow(try XPathParser.parse("/and"))
        XCTAssertNoThrow(try XPathParser.parse("/instance/x"))
    }
}
