import XCTest
@testable import XPath
@testable import XDM

/// plan-0004 S5: the Studio-facing entry point and the telemetry seam.
final class XPathQueryTests: XCTestCase {

    private let xml = """
        <lib><book id="b1"><title>Alpha</title><price>10</price></book>\
        <book id="b2"><title>Beta</title><price>25.5</price></book></lib>
        """

    /// Keeps every record it is given.
    final class Recorder: XPathTelemetryObserver {
        var compiles: [XPathCompileRecord] = []
        var evaluations: [XPathEvaluationRecord] = []
        var traces: [XPathTraceBatch] = []
        func compiled(_ record: XPathCompileRecord) { compiles.append(record) }
        func evaluated(_ record: XPathEvaluationRecord) { evaluations.append(record) }
        func traced(_ batch: XPathTraceBatch) { traces.append(batch) }
    }

    private func staticError(_ text: String,
                             _ context: XPathStaticContext = XPathStaticContext())
        -> XPathStaticError? {
        do { _ = try XPathQuery.compile(text, in: context); return nil }
        catch let error as XPathStaticError { return error }
        catch { XCTFail("\(text): not a static error: \(error)"); return nil }
    }

    // MARK: - Static errors, with code and position

    func testStaticErrorsCarryCodeAndCaret() throws {
        let truncated = try XCTUnwrap(staticError("1 +"))
        XCTAssertEqual(truncated.code, "XPST0003")
        XCTAssertEqual(truncated.line, 1)
        XCTAssertEqual(truncated.column, 4)

        let prefix = try XCTUnwrap(staticError("count(\n  nope:x)"))
        XCTAssertEqual(prefix.code, "XPST0081")
        XCTAssertEqual(prefix.line, 2)
        XCTAssertEqual(prefix.column, 3)
        XCTAssertEqual(prefix.offset, 9)

        let unknown = try XCTUnwrap(staticError("no-such-function(1)"))
        XCTAssertEqual(unknown.code, "XPST0017")
    }

    func testDeclaredVariablesAreCheckedAtCompile() throws {
        let declared = XPathStaticContext(variables: ["x"])
        let undeclared = try XCTUnwrap(staticError("'$y' || $x + $y", declared))
        XCTAssertEqual(undeclared.code, "XPST0008")
        // The `$y` in the string literal is not the reference.
        XCTAssertEqual(undeclared.offset, 13)

        let query = try XPathQuery.compile("let $y := $x return for $z in 1 to $y return $z",
                                           in: declared)
        XCTAssertEqual(query.freeVariables, ["x"])
        XCTAssertEqual(try query.evaluate(contextItem: nil,
                                          variables: ["x": [.atomic(.number(.integer(2)))]])
                        .map(\.stringValue), ["1", "2"])
        // A declared variable with no value is a missing part of the
        // dynamic context, XPDY0002, not an unbound name.
        XCTAssertThrowsError(try query.evaluate(contextItem: nil)) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "XPDY0002")
        }
        // Undeclared, the old rule: unbound when reached.
        let open = try XPathQuery.compile("$y")
        XCTAssertThrowsError(try open.evaluate(contextItem: nil)) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "XPST0008")
        }
    }

    // MARK: - Compile once, evaluate many

    func testCompileOnceEvaluateAgainstChangingData() throws {
        let query = try XPathQuery.compile("sum(//price) * $rate",
                                           in: XPathStaticContext(variables: ["rate"]))
        let first = try XPathDocument(string: xml)
        let second = try XPathDocument(string: xml.replacingOccurrences(of: "25.5", with: "30"))
        let rate: [String: XDMSequence] = ["rate": [.atomic(.number(.integer(2)))]]
        XCTAssertEqual(try query.evaluate(contextNode: first.root, variables: rate)
                        .map(\.stringValue), ["71"])
        XCTAssertEqual(try query.evaluate(contextNode: second.root, variables: rate)
                        .map(\.stringValue), ["80"])
        // The same answer the interpreter gives through the seam.
        let interpreted = try XPathQuery.compile(
            "sum(//price) * $rate",
            in: XPathStaticContext(variables: ["rate"], strategy: .interpret))
        XCTAssertEqual(try interpreted.evaluate(contextNode: first.root, variables: rate)
                        .map(\.stringValue), ["71"])
    }

    // MARK: - Telemetry

    func testNoObserverNoRecords() throws {
        let recorder = Recorder()
        let query = try XPathQuery.compile("1 + 1")
        _ = try query.evaluate(contextItem: nil)
        XCTAssertTrue(recorder.compiles.isEmpty && recorder.evaluations.isEmpty)
    }

    func testSummaryRecordsJoinByIDAndCarryTheCallersIDs() throws {
        let recorder = Recorder()
        let telemetry = XPathTelemetry(observer: recorder, level: .summary,
                                       requestID: "studio-42", dataVersion: "gen-7")
        let document = try XPathDocument(string: xml)
        let query = try XPathQuery.compile("(//book[price > 5]/(title, @id), count(//book))",
                                           telemetry: telemetry)
        _ = try query.evaluate(contextNode: document.root, telemetry: telemetry)

        let compile = try XCTUnwrap(recorder.compiles.first)
        XCTAssertEqual(compile.expressionID, query.id)
        XCTAssertEqual(compile.requestID, "studio-42")
        XCTAssertNil(compile.error)
        XCTAssertNil(compile.cacheHit)
        let plan = try XCTUnwrap(compile.plan)
        XCTAssertEqual(plan.calls, ["fn:count": 1])
        XCTAssertEqual(plan.predicates, 1)
        XCTAssertEqual(plan.fallbacks, [:])

        let evaluation = try XCTUnwrap(recorder.evaluations.first)
        XCTAssertEqual(evaluation.expressionID, query.id)
        XCTAssertEqual(evaluation.requestID, "studio-42")
        XCTAssertEqual(evaluation.dataVersion, "gen-7")
        XCTAssertEqual(evaluation.result,
                       XPathResultShape(items: 5, kinds: ["element": 2, "attribute": 2,
                                                          "xs:integer": 1]))
        XCTAssertNil(evaluation.nodes, "summary level carries no profile")

        // Stable: the same text in the same context is the same id;
        // another context is another.
        XCTAssertEqual(try XPathQuery.compile("(//book[price > 5]/(title, @id), count(//book))").id,
                       query.id)
        XCTAssertNotEqual(try XPathQuery.compile("(//book[price > 5]/(title, @id), count(//book))",
                                                 in: XPathStaticContext(variables: [])).id,
                          query.id)
        // Codable as it stands: what a transport sends.
        let json = try JSONEncoder().encode(evaluation)
        XCTAssertEqual(try JSONDecoder().decode(XPathEvaluationRecord.self, from: json), evaluation)
    }

    func testAFailedCompileAndAFailedEvaluationAreRecordsToo() throws {
        let recorder = Recorder()
        let telemetry = XPathTelemetry(observer: recorder)
        XCTAssertThrowsError(try XPathQuery.compile("1 +", telemetry: telemetry))
        XCTAssertEqual(recorder.compiles.first?.error?.code, "XPST0003")
        XCTAssertNil(recorder.compiles.first?.plan)

        let query = try XPathQuery.compile("xs:integer('x')", telemetry: telemetry)
        XCTAssertThrowsError(try query.evaluate(contextItem: nil, telemetry: telemetry))
        XCTAssertEqual(recorder.evaluations.first?.error?.code, "FORG0001")
        XCTAssertNil(recorder.evaluations.first?.error?.nodeID, "summary cannot say where")
    }

    func testProfileBreaksDownStepsAndFunctionsAndLocatesTheError() throws {
        let recorder = Recorder()
        let telemetry = XPathTelemetry(observer: recorder, level: .profile)
        let document = try XPathDocument(string: xml)
        let query = try XPathQuery.compile("count(/lib/book[price > 5]/title)")
        let value = try query.evaluate(contextNode: document.root, telemetry: telemetry)
        XCTAssertEqual(value.map(\.stringValue), ["2"])

        let record = try XCTUnwrap(recorder.evaluations.first)
        let nodes = try XCTUnwrap(record.nodes)
        let steps = nodes.filter { $0.label.hasPrefix("step ") }
        XCTAssertEqual(steps.map(\.inputs), [1, 1, 2, 2],
                       "lib from the root, book from lib, price from each book, title from 2 books")
        XCTAssertEqual(steps.map(\.outputs), [1, 2, 2, 2])
        XCTAssertEqual(record.functions?["fn:count"]?.calls, 1)
        // The predicate ran once per book.
        XCTAssertEqual(nodes.first { $0.label == "generalGreaterThan" }?.calls, 2)

        // The innermost node that raised, by id and label.
        let failing = try XPathQuery.compile("//book/(if (@id = 'b2') then xs:integer(title) else 0)")
        XCTAssertThrowsError(try failing.evaluate(contextNode: document.root, telemetry: telemetry))
        let error = try XCTUnwrap(recorder.evaluations.last?.error)
        XCTAssertEqual(error.code, "FORG0001")
        XCTAssertEqual(error.nodeLabel, "call xs:integer")
        XCTAssertNotNil(error.nodeID)

        // The ordinary tree is untouched: a later summary evaluation
        // carries no profile.
        _ = try query.evaluate(contextNode: document.root,
                               telemetry: XPathTelemetry(observer: recorder))
        XCTAssertNil(recorder.evaluations.last?.nodes)
    }

    func testTraceIsOrderedAndCapped() throws {
        let recorder = Recorder()
        let telemetry = XPathTelemetry(observer: recorder, level: .trace)
        let small = try XPathQuery.compile("for $i in 1 to 2 return $i + 1")
        _ = try small.evaluate(contextItem: nil, telemetry: telemetry)
        let batch = try XCTUnwrap(recorder.traces.first)
        XCTAssertFalse(batch.truncated)
        XCTAssertEqual(batch.events.first?.kind, .enter)
        XCTAssertEqual(batch.events.last?.kind, .leave)
        XCTAssertEqual(batch.events.filter { $0.kind == .enter }.count,
                       batch.events.filter { $0.kind == .leave }.count)

        let large = try XPathQuery.compile("for $i in 1 to 20000 return $i + 1")
        let value = try large.evaluate(contextItem: nil, telemetry: telemetry)
        XCTAssertEqual(value.count, 20000, "the evaluation goes on past the cap")
        XCTAssertTrue(recorder.traces.last!.truncated)
        XCTAssertEqual(recorder.traces.last!.events.count, traceEventLimit)
    }

    func testTheCacheReportsHitsAndMisses() throws {
        let recorder = Recorder()
        let telemetry = XPathTelemetry(observer: recorder)
        let cache = XPathQueryCache()
        let a = try XPathQuery.compile("1 + 1", telemetry: telemetry, cache: cache)
        let b = try XPathQuery.compile("1 + 1", telemetry: telemetry, cache: cache)
        XCTAssertTrue(a === b)
        XCTAssertEqual(recorder.compiles.map(\.cacheHit), [false, true])
        XCTAssertEqual(cache.count, 1)
    }

    func testTheInterpreterStrategyReportsNoProfile() throws {
        let recorder = Recorder()
        let query = try XPathQuery.compile("1 + $n",
                                           in: XPathStaticContext(strategy: .interpret))
        _ = try query.evaluate(contextItem: nil, variables: ["n": [.atomic(.number(.integer(1)))]],
                               telemetry: XPathTelemetry(observer: recorder, level: .profile))
        XCTAssertEqual(recorder.evaluations.first?.strategy, "interpret")
        XCTAssertNil(recorder.evaluations.first?.nodes)
    }
}
