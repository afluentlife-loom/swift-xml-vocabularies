// LAW-STATUS: pending
@testable import XPath
import XCTest
import XDM

/// LAW L3 — nothing that parsed raises XPST0017 when it runs.
///
/// Spec §6.6: "Nothing in the evaluator raises XPST0017 any more."
/// That is the claim the whole arc rests on — if an expression can
/// still discover at evaluation that its function does not exist, then
/// resolution did not move, it was merely duplicated, and every
/// argument for ids in the IR is unpaid for.
///
/// Two assertions, deliberately of different kinds. The behavioural
/// one runs the corpus and watches; the structural one reads the
/// source, because a path that is never exercised by the corpus is
/// exactly the path that keeps the old error alive. The spec invites
/// the second ("a structural assertion B may write as a test").
final class NothingAtEvalTests: XCTestCase {

    /// Every corpus expression that parses, evaluated: none may fail
    /// with XPST0017.
    func testNoExpressionThatParsedRaisesXPST0017() throws {
        try pendingUntilD()
        var offenders: [String] = []
        for expression in Corpus.expressions {
            guard let ir = try? XPathParser.parse(expression.text,
                                                  namespaces: Corpus.namespaces)
            else { continue }        // refused at parse — which is the point
            do {
                _ = try XPathEvaluator.eval(ir, XPathEnvironment())
            } catch let error as XDMError where error.code.value == "XPST0017" {
                offenders.append("\(expression.name): \(expression.text)")
            } catch {
                continue             // any other runtime error is fine here
            }
        }
        XCTAssertEqual(offenders, [], "these parsed and then raised XPST0017 at evaluation")
    }

    /// The same over the QT3 export, which is where an unforeseen path
    /// lives. Skipped rather than failed when the export is absent.
    func testNoQT3ExpressionThatParsedRaisesXPST0017() throws {
        try pendingUntilD()
        guard let cases = Corpus.qt3Cases() else {
            throw XCTSkip("the QT3 export is not in this checkout")
        }
        var offenders: [String] = []
        for testCase in cases {
            guard let text = testCase.expr,
                  let ir = try? XPathParser.parse(text, namespaces: Corpus.namespaces)
            else { continue }
            do {
                _ = try XPathEvaluator.eval(ir, XPathEnvironment())
            } catch let error as XDMError where error.code.value == "XPST0017" {
                offenders.append(testCase.name)
            } catch {
                continue
            }
        }
        XCTAssertEqual(offenders.count, 0,
                       "\(offenders.count) QT3 expressions parsed and then raised XPST0017, "
                       + "e.g. \(offenders.prefix(10).joined(separator: ", "))")
    }

    /// The structural half: the evaluator and the registry no longer
    /// mention the code at all.
    ///
    /// Read from the source tree rather than grepped in a shell so it
    /// runs wherever the suite runs. `function-lookup` is allowed to
    /// mention XPST0017 nowhere either — it returns the empty sequence
    /// for a name it cannot find (docs/function-space-spec.md §6.7), which is the F&O rule and
    /// not an error path.
    func testTheEvaluatorNoLongerMentionsXPST0017() throws {
        try pendingUntilD()
        for file in ["Sources/XPath/XPathEvaluator.swift",
                     "Sources/XPath/FunctionRegistry.swift"] {
            let path = Corpus.repositoryRoot.appendingPathComponent(file)
            guard let text = try? String(contentsOf: path, encoding: .utf8) else {
                return XCTFail("\(file) is not in this checkout")
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
                .filter { $0.element.contains("XPST0017") }
                .map { "\(file):\($0.offset + 1): \($0.element.trimmingCharacters(in: .whitespaces))" }
            XCTAssertEqual(lines, [],
                           "XPST0017 survives on a runtime path:\n" + lines.joined(separator: "\n"))
        }
    }

    /// ▶ CORRECTION (C, 2026-08-19): a law the suite was missing
    /// entirely — **nothing asserted that the IR actually carries an
    /// id.** Every other law here is behavioural, and an
    /// implementation that resolved at parse for the diagnostics and
    /// then resolved AGAIN by name at evaluation would satisfy all of
    /// them. §3.5 and §6.9 say the by-name IR case does not survive;
    /// this is where that is checked.
    ///
    /// Written as a source assertion rather than a pattern match on
    /// `XPathIR`, for the same reason the guarded laws exist: the case
    /// with an id does not compile yet. It reads the enum declaration
    /// and requires the two cases to have lost their `namespaceURI:`
    /// and `localName:` payloads.
    func testTheIRNoLongerCarriesFunctionNames() throws {
        try pendingUntilD()
        let path = Corpus.repositoryRoot.appendingPathComponent("Sources/XPath/XPathIR.swift")
        guard let text = try? String(contentsOf: path, encoding: .utf8) else {
            return XCTFail("Sources/XPath/XPathIR.swift is not in this checkout")
        }
        for offender in ["case functionCall(namespaceURI:", "case namedFunctionRef(namespaceURI:"] {
            XCTAssertFalse(text.replacingOccurrences(of: " ", with: "")
                               .contains(offender.replacingOccurrences(of: " ", with: "")),
                           "the by-name IR case survives: \(offender) — resolution was "
                           + "duplicated rather than moved")
        }
        XCTAssertTrue(text.contains("functionCall(FunctionID"),
                      "XPathIR.functionCall does not carry a FunctionID")
    }

    /// The counterpart nobody thinks to write: the errors that must
    /// STAY at evaluation. Moving resolution earlier must not drag
    /// argument typing with it — `abs('x')` is a type error about a
    /// VALUE and cannot be known before the value exists.
    func testTypeErrorsStayAtEvaluation() throws {
        try pendingUntilD()
        for expression in ["abs('not a number')",
                           "xs:integer('not a number')",
                           "abs((1, 2))",
                           "string-length()"] {
            let ir = try XPathParser.parse(expression, namespaces: Corpus.namespaces)
            XCTAssertThrowsError(try XPathEvaluator.eval(ir, XPathEnvironment()),
                                 "`\(expression)` should still fail at evaluation") { error in
                let code = Corpus.specCode(of: error) ?? "?"
                XCTAssertNotEqual(code, "XPST0017", "`\(expression)` failed with XPST0017")
            }
        }
    }
}
