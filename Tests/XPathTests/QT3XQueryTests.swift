import XCTest
import Foundation
@testable import XPath
@testable import XDM
import XQueryParser
import XQuery

/// The QT3 XQuery cases (plan-0038): qt3-xquery-cases.json, the cases the
/// CL engine passes in its XQuery band, version 4 — a version-3 case with
/// the module's members beside it. 21 MB, committed (David, 2026-10-29,
/// plan-0042 S0) and read from the source tree by path, not bundled, so a
/// plain `swift test` measures XQuery; QT3_XQUERY_CASES names another file.
/// Frozen to its digest (Tests/frozen-exports.json).
///
/// Each row is judged as the universe's are (the same environment loader
/// and judge), counted in exactly one of pass, fail, unsupported and
/// collation, and written with its census BUCKET (Rust's plan-0032 H2) to
/// QT3_OUTCOMES's `{}` as qt3-xquery.
extension QT3ConformanceTests {

    /// The committed export (plan-0042 S0), beside this file.
    static let committedXQueryCases = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Resources/qt3-xquery-cases.json")

    /// The census bucket a row is counted in (Rust's
    /// crates/xpath-ir/src/xquery.rs `bucket`, plan-0032 H2): the first of
    /// these its module reaches — it imports a library module; a
    /// constructor's head is in its body or prolog; it has a prolog or a
    /// setting; a FLWOR; typeswitch, switch or try; else XPath only. BODY
    /// and PROLOG are the module's IR on the wire.
    static func xqueryBucket(_ row: [String: Any], body: Any?, prolog: [Any], hasSettings: Bool) -> String {
        var heads = Set<String>()
        func walk(_ j: Any?) {
            if let o = j as? [String: Any] {
                if let h = o["h"] as? String { heads.insert(h) }
                for v in o.values { walk(v) }
            } else if let a = j as? [Any] {
                for v in a { walk(v) }
            }
        }
        walk(body)
        walk(prolog)
        if let modules = row["modules"] as? [Any], !modules.isEmpty { return "modules" }
        if heads.contains("attrs") || heads.contains("content") || heads.contains("pi")
            || heads.contains("document") || heads.contains("prefix-expr")
            || (heads.contains("namespace") && heads.contains("uri"))
            || (heads.contains("comment") && !heads.contains("kind-test"))
            || (heads.contains("text") && heads.contains("value")) {
            return "constructors"
        }
        if !prolog.isEmpty || hasSettings { return "prolog" }
        if heads.contains("flwor") { return "flwor" }
        if heads.contains("typeswitch") || heads.contains("switch") || heads.contains("try") { return "control" }
        return "xpath-only"
    }

    static let xqueryBuckets = ["modules", "constructors", "prolog", "flwor", "control", "xpath-only"]

    /// Rows not run, with why: each would hold the run for minutes (Rust
    /// plan-0032 names the same three). Counted unsupported, never passed.
    static let xquerySlow: [String: String] = [
        "same-key-023": "kernel limit: a map of 421,875 entries updated one key at a time (map:put copies)",
        "same-key-024": "kernel limit: a map of 28,125 entries updated one key at a time (map:put copies)",
        "same-key-025": "kernel limit: a map of 20,000 entries updated one key at a time (map:put copies)",
    ]

    /// The static context a row's query is compiled in (plan-0038 S2):
    /// its environment's namespaces, the default element namespace (a
    /// QT3 namespace with the empty prefix), its static base URI and XML
    /// version, the variables the environment binds, and the library
    /// modules its "modules" table locates, read from the export's
    /// documents.
    func xqueryStaticContext(_ testCase: [String: Any], _ documents: QT3Documents) -> XQueryStaticContext {
        var sc = XQueryStaticContext()
        let definition = (testCase["env"] as? String).flatMap { documents.export.environments[$0] } ?? [:]
        for pair in definition["namespaces"] as? [[String]] ?? [] where pair.count == 2 {
            if pair[0].isEmpty { sc.defaultElementNamespace = pair[1] } else { sc.namespaces.append((pair[0], pair[1])) }
        }
        sc.baseURI = definition["static-base-uri"] as? String ?? testCase["base"] as? String ?? ""
        sc.xml11 = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String == "1.1"
        for param in definition["params"] as? [[String: Any]] ?? [] {
            if let name = param["name"] as? String { sc.variables.insert(name) }
        }
        for source in definition["sources"] as? [[String: Any]] ?? [] {
            if let role = source["role"] as? String, role.hasPrefix("$") { sc.variables.insert(String(role.dropFirst())) }
        }
        let table = (testCase["modules"] as? [[String: Any]] ?? []).compactMap { m -> (String, String)? in
            guard let uri = m["uri"] as? String, let file = m["file"] as? String else { return nil }
            return (uri, file)
        }
        sc.moduleTexts = { uri, _ in
            table.filter { $0.0 == uri }.compactMap { (_, file) in
                documents.export.documents[file].map {
                    XQueryModuleText(text: String(decoding: $0, as: UTF8.self), baseURI: documents.uri(of: file))
                }
            }
        }
        return sc
    }

    /// Each row's query read from its TEXT and evaluated by XQueryModule
    /// (plan-0038 D2); at S1 it was the row's exported IR through the
    /// universe's bridge, a row with a prolog not run. The census bucket is
    /// read from the row's members, which plan-0036 held equal to the
    /// text's on every row.
    func testAgainstQT3XQueryCases() throws {
        let path = ProcessInfo.processInfo.environment["QT3_XQUERY_CASES"]
            ?? Self.committedXQueryCases.path
        #if os(iOS)
        try SourceTree.require(URL(fileURLWithPath: path), "the QT3 XQuery export, 21 MB")
        #endif
        let export = try QT3Export.load(url: URL(fileURLWithPath: path), resource: "qt3-xquery")
        let only = ProcessInfo.processInfo.environment["QT3_ONLY"]
        let cases = only.map { pattern in
            export.cases.filter { ($0["name"] as? String ?? "").range(of: pattern, options: .regularExpression) != nil }
        } ?? export.cases
        let regexCache = RegexCache()

        // the rows run on several threads, each with the parser's stack (a
        // deep query recurses deeply), each row's run its own: the run is
        // bounded by its slowest rows rather than their sum (plan-0038 H3).
        // QT3_THREADS sets how many.
        let threads = Int(ProcessInfo.processInfo.environment["QT3_THREADS"] ?? "")
            ?? max(1, min(8, ProcessInfo.processInfo.activeProcessorCount / 2))
        let results = XQueryRows(count: cases.count)
        // What every worker READS and none writes, so shared unchecked: the
        // export and its cases, built above and never mutated, and this test
        // case, whose settings (language, productRoute) are fixed before the
        // first thread starts. Neither [String: Any] nor an XCTestCase can be
        // Sendable (cl plan-0301).
        nonisolated(unsafe) let suite = self, shared = (export: export, cases: cases)
        let done = DispatchGroup()
        for _ in 0..<threads {
            done.enter()
            let worker = Thread {
                // a worker's own parsed documents: a tree builds caches as
                // it is read (its namespace-node store), unguarded
                let documents = QT3Documents(shared.export)
                while let i = results.claim() {
                    results.store(i, suite.runXQueryRow(shared.cases[i], documents, regexCache))
                }
                done.leave()
            }
            worker.stackSize = XQueryReader.stackSize
            worker.start()
        }
        done.wait()
        let rows = results.rows.map { $0! }

        if let out = ProcessInfo.processInfo.environment["QT3_OUTCOMES"] {
            let file = out.replacingOccurrences(of: "{}", with: "qt3-xquery")
            let text = rows.map { r in
                [r.set, r.name, r.outcome,
                 r.detail.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " "),
                 r.bucket].joined(separator: "\t")
            }.joined(separator: "\n") + "\n"
            try text.write(toFile: file, atomically: true, encoding: .utf8)
        }
        var table: [String: [String: Int]] = [:]
        for r in rows { table[r.bucket, default: [:]][r.outcome, default: 0] += 1 }
        let passed = rows.filter { $0.outcome == "pass" }.count
        print("\n================ QT3 XQuery cases ================")
        print("  cases: \(rows.count), passed: \(passed)")
        for b in Self.xqueryBuckets {
            let t = table[b] ?? [:]
            print("  \(b): \(t.values.reduce(0, +)) — pass \(t["pass"] ?? 0), fail \(t["fail"] ?? 0), "
                  + "unsupported \(t["unsupported"] ?? 0), collation \(t["collation"] ?? 0)")
        }
        XCTAssertEqual(rows.count, cases.count)
        // 7,856 until the 750c870b export (plan-0094 S1) dropped
        // UseCaseR31-028's "reads" and the three JSON documents they named,
        // which UseCaseR31-027's environment reads too (the exporter's
        // reads walk fails on cl plan-0088 S3's namespace stamp); 7,861 at
        // 9ab8fc91 (plan-0100 S1, cl plan-0096): those two back, and
        // Serialization-json-59 to -63, whose reads the export now writes;
        // 7,855 of 7,890 at b256e6c4 (cl plan-0234 S2): Lookup-025, -046,
        // -123, -146, UnaryLookup-025 and -046, all passing here, left this
        // file for the XPath universes (cl plan-0222: src/parser reads `?()')
        XCTAssertGreaterThanOrEqual(passed, only == nil ? 7_855 : 0,
                                    "QT3 XQuery pass count regressed below the recorded floor")
    }

    /// One row run: compiled from its text in its static context,
    /// evaluated in its environment, judged; with its census bucket.
    func runXQueryRow(_ testCase: [String: Any], _ documents: QT3Documents, _ regexCache: RegexCache,
                      trace: XQUFTrace? = nil)
        -> (set: String, name: String, outcome: String, detail: String, bucket: String) {
        // QT3_TRACE=FILE: each case's name, as it starts, to FILE (written at
        // once, where the test runner's own output is forwarded in chunks)
        if let trace = ProcessInfo.processInfo.environment["QT3_TRACE"],
           let handle = FileHandle(forWritingAtPath: trace) {
            handle.seekToEndOfFile()
            handle.write(Data("CASE \(testCase["name"] as? String ?? "?") \(Date().timeIntervalSince1970)\n".utf8))
            handle.closeFile()
        }
        let bucket = Self.xqueryBucket(testCase, body: testCase["ir"],
                                       prolog: testCase["prolog"] as? [Any] ?? [],
                                       hasSettings: testCase["settings"] != nil)
        let (outcome, detail) = judgeXQueryRow(testCase) {
            // cl plan-0490 (decision 791): a multi-step row (the update
            // export's `steps', the qt4 catalogue's upd/ cases) runs each
            // earlier query first, in order, each its own query over the
            // row's sources, as the CL driver's EVAL-QT3-XQUERY-CASE does
            // (*QT3-UPDATE-STEPS*): a step refused decides the row by that
            // refusal, and `an error one raises is the case's'. Only `expr'
            // is judged. Until this the harness read `expr' alone, over
            // sources no step had touched: 13 false passes (cl plan-0477 F2).
            //
            // cl plan-0491: an update row's sources are LIVE — each made a
            // PieceDocument once for the row and kept through its steps, as
            // the qt4 driver's mutable sources are — and an updating text is
            // evaluated to its pending update list, then applied (XQUF 3.0
            // §2.5), before the next text reads them.
            let live = testCase["updates"] != nil ? LiveSources(testCase, documents) : nil
            func run(_ text: String) throws -> (XQueryModule, XPathEnvironment, XDMSequence) {
                let module = try XQueryModule.compile(text, self.xqueryStaticContext(testCase, documents))
                var env = try self.environment(for: testCase, documents, regexCache: regexCache)
                // the constructed trees' roots, kept while the result is judged
                env.nodeArena = NodeArena()
                live?.adopt(&env)
                // cl plan-0516: each copy modify's list traced as the export records it
                func observed<T>(_ body: () throws -> T) rethrows -> T {
                    guard let trace else { return try body() }
                    return try trace.observing(body)
                }
                guard module.isUpdating else { return (module, env, try observed { try module.evaluate(env) }) }
                let (value, updates) = try observed { try module.evaluateUpdating(env) }
                let entry = trace?.record(updates, live)
                do {
                    try updates.apply()
                } catch let e as XDMError {
                    entry?.after(e.code.value, live)
                    throw e
                }
                entry?.after(nil, live)
                return (module, env, value)
            }
            for step in testCase["steps"] as? [String] ?? [] {
                _ = try run(step)
            }
            let (module, env, result) = try run(testCase["expr"] as? String ?? "")
            let parameters = module.serializationParameters
            let xml11 = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String == "1.1"
            return (result, { try Self.serialize($0, parameters, env, xml11: xml11) })
        }
        return (testCase["set"] as? String ?? "?", testCase["name"] as? String ?? "?", outcome, detail, bucket)
    }

    /// One row judged as the universe judges a case (runCorpus): RUN's
    /// value against the expectation, or its error against the expected
    /// codes; an `Unsupported` is a skip by name, FOCH0002 where no error
    /// is expected the collation bucket. (outcome, detail).
    func judgeXQueryRow(_ testCase: [String: Any],
                        _ run: () throws -> (XDMSequence, serialize: (XDMSequence) throws -> String))
        -> (String, String) {
        if let reason = testCase["unsupported"] as? String { return ("unsupported", "export: " + reason) }
        if let why = Self.xquerySlow[testCase["name"] as? String ?? ""] { return ("unsupported", why) }
        guard let expect = testCase["expect"] as? [String: Any] else { return ("unsupported", "no expect") }
        // a serialization error is the query's (the CL driver's reading):
        // raised by the query, or by serializing its value
        let acceptedCodes = errorCodes(expect) + Self.serializationErrorCodes(expect)
        do {
            let (result, serialize) = try run()
            if !acceptsValue(expect) { return ("fail", "expected error, got a value") }
            if try satisfiesXQuery(result, expect, serialize) { return ("pass", "") }
            // QT3_DUMP=DIR: a failing row's result, serialized, to DIR/NAME
            if let dir = ProcessInfo.processInfo.environment["QT3_DUMP"] {
                let text = (try? serialize(result)) ?? "[serialization raised]"
                try? text.write(toFile: dir + "/" + (testCase["name"] as? String ?? "?"), atomically: true, encoding: .utf8)
            }
            let got = result.map(\.stringValue).joined(separator: " ")
            if Self.mentionsSerialization(expect) {
                let text = (try? serialize(result)).map { String($0.prefix(200)) } ?? "[serialization raised]"
                return ("fail", "wrong value: \(expect["kind"] as? String ?? "?") vs serialized \(text)")
            }
            return ("fail", "wrong value: \(expect["kind"] as? String ?? "?") vs \(got.prefix(120))")
        } catch Unsupported.head(let head) {
            return ("unsupported", head)
        } catch let e as XQueryNotSupported {
            return ("unsupported", e.what)
        } catch Unsupported.malformed {
            return ("unsupported", "malformed")
        } catch let error as XDMError where error.code == .FOCH0002 && acceptedCodes.isEmpty {
            return ("collation", error.message)
        } catch let error as XDMError {
            if !acceptedCodes.isEmpty {
                if acceptedCodes.contains(where: { Self.codeMatches($0, error.code) }) { return ("pass", "") }
                return ("fail", "wanted \(acceptedCodes.joined(separator: "|")), raised \(error.code): \(error.message.prefix(120))")
            }
            return ("fail", "raised \(error.code): \(error.message.prefix(160))")
        } catch {
            return ("fail", "other error: \(error)")
        }
    }
}

extension QT3ConformanceTests {
    /// The serialization assertions, which only the XQuery cases make
    /// (plan-0038 S3): serialization-matches holds the value SERIALIZE
    /// writes to the expected regular expression (fn:matches with the
    /// flags); serialization-error holds that serializing raises the code.
    /// Every other assertion is the universe's judge's.
    func satisfiesXQuery(_ result: XDMSequence, _ expect: [String: Any],
                         _ serialize: (XDMSequence) throws -> String) throws -> Bool {
        let parts = (expect["parts"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        switch expect["kind"] as? String ?? "" {
        case "serialization-matches":
            let text = try serialize(result)
            guard let id = FunctionSpace.builtins.resolve(namespace: fnNamespace, localName: "matches", arity: 3) else {
                return false
            }
            return try XPathEvaluator.eval(.functionCall(id, arguments: [
                .literal(text), .literal(expect["value"] as? String ?? ""), .literal(expect["flags"] as? String ?? ""),
            ]), XPathEnvironment()).effectiveBooleanValue()
        case "serialization-error":
            do {
                _ = try serialize(result)
                return false
            } catch let e as XDMError {
                return Self.codeMatches(expect["value"] as? String ?? "", e.code)
            }
        case "all-of":
            return try parts.allSatisfy { try satisfiesXQuery(result, $0, serialize) }
        case "any-of":
            return try parts.contains { try satisfiesXQuery(result, $0, serialize) }
        case "not":
            guard let part = parts.first else { return false }
            return try !satisfiesXQuery(result, part, serialize)
        default:
            return try satisfies(result, expect)
        }
    }

    static func serializationErrorCodes(_ expect: [String: Any]) -> [String] {
        let parts = (expect["parts"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        switch expect["kind"] as? String ?? "" {
        case "serialization-error": return [expect["value"] as? String ?? ""]
        case "all-of", "any-of": return parts.flatMap(serializationErrorCodes)
        default: return []
        }
    }

    static func mentionsSerialization(_ expect: [String: Any]) -> Bool {
        if (expect["kind"] as? String ?? "").hasPrefix("serialization") { return true }
        return ((expect["parts"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []).contains(where: mentionsSerialization)
    }

    /// RESULT serialized as the query's output declarations say
    /// (XQuery 3.1 §2.2.4; the parameters as written, an EQName list's
    /// names as Q{uri}local), by the environment's writer.
    static func serialize(_ result: XDMSequence, _ parameters: [(String, String)],
                          _ env: XPathEnvironment, xml11: Bool = false) throws -> String {
        var request = SerializationRequest()
        // a processor reading XML 1.1 writes it (QT3 K2-Serialization-7)
        if xml11 { request.version = "1.1" }
        // a query's output keeps the XML declaration unless it declares
        // otherwise (the parameter's default is "no"; fn:serialize's own
        // default, which the request starts from, is "yes")
        request.omitXMLDeclaration = false
        let scope = TreeNode(kind: .element, name: QName(localName: "scope"))
        for (name, value) in parameters {
            if name == "parameter-document" { throw Unsupported.head("serialization: parameter-document") }
            if name == "cdata-section-elements" || name == "suppress-indentation" {
                let names = value.split(whereSeparator: { " \t\n\r".contains($0) }).map { token -> QName in
                    let t = String(token)
                    if t.hasPrefix("Q{"), let close = t.firstIndex(of: "}") {
                        return QName(namespaceURI: String(t[t.index(t.startIndex, offsetBy: 2)..<close]),
                                     localName: String(t[t.index(after: close)...]))
                    }
                    return QName(localName: t)
                }
                if name == "cdata-section-elements" { request.cdataSectionElements = names } else { request.suppressIndentation = names }
                continue
            }
            guard let kind = SerializationRequest.kinds[name] else {
                throw XDMError(.SEPM0017, "\(name) is not a serialization parameter")
            }
            // an output method written as an EQName in no namespace, Q{}xml
            // (QT3 K2-Serialization-29)
            var value = value
            if kind == .method {
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
                if value.hasPrefix("Q{}") { value = String(value.dropFirst(3)) }
            }
            do {
                try request.set(name, kind, lexical: value, scope: scope)
            } catch let e as XDMError where e.code == .SEPM0017 {
                // a declaration's value the parameter cannot take (XQuery 3.1
                // §2.2.4: SEPM0016)
                throw XDMError(.SEPM0016, e.message)
            }
        }
        // the html method's version is its HTML version unless html-version
        // says (Serialization 3.1 §7.4.1)
        if request.method == "html", request.htmlVersion == nil,
           let version = parameters.last(where: { $0.0 == "version" })?.1 {
            request.htmlVersion = version
        }
        return try XPathSerialization.serialize(result, request, env)
    }
}

/// The XQuery run's rows, filled by several threads: each claims the next
/// row's index and stores its verdict there.
final class XQueryRows: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private(set) var rows: [(set: String, name: String, outcome: String, detail: String, bucket: String)?]

    init(count: Int) { rows = Array(repeating: nil, count: count) }

    func claim() -> Int? {
        lock.lock(); defer { lock.unlock() }
        guard next < rows.count else { return nil }
        next += 1
        return next - 1
    }

    func store(_ i: Int, _ row: (set: String, name: String, outcome: String, detail: String, bucket: String)) {
        lock.lock(); defer { lock.unlock() }
        rows[i] = row
    }
}
