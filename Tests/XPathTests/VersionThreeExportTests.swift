import XCTest
import XDM
@testable import XPath

/// plan-0026 S2: what the version-3 export (cl-xml-vocabularies plan-0021)
/// carries, read here — normalize-space on a string-value expectation, the
/// xml-version dependency, a case's "reads", element(p:n) inside
/// document-node() — and fn:doc's code for a file that is no document.
final class VersionThreeExportTests: XCTestCase {

    private func json(_ text: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: text.data(using: .utf8)!) as! [String: Any]
    }

    private func export(documents: [String: Data] = [:]) -> QT3Export {
        QT3Export(version: 3, subset: "pin", cases: [], documents: documents, environments: [:],
                  virtualRoot: "file:///qt3tests/")
    }

    /// assert-string-value with normalize-space="true": both sides normalized
    /// (functx-fn-data-5, abbreviatedSyntax-2).
    func testNormalizeSpaceJudgesBothSidesNormalized() throws {
        let result: XDMSequence = [.atomic(.string("   557   Fleece Pullover\n navy black  "))]
        let flagged = try json(#"{"kind": "string-value", "value": "557 Fleece Pullover navy black", "normalize-space": true}"#)
        let plain = try json(#"{"kind": "string-value", "value": "557 Fleece Pullover navy black"}"#)
        XCTAssertTrue(try QT3ConformanceTests().satisfies(result, flagged))
        XCTAssertFalse(try QT3ConformanceTests().satisfies(result, plain))
    }

    /// codepoints-to-string under XML 1.0 refuses the C0 controls but tab,
    /// newline and return (K-CodepointToStringFunc-8); 1.1, the default, allows them.
    func testXMLVersionDecidesTheC0Controls() throws {
        var env = XPathEnvironment()
        XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse("string-to-codepoints(codepoints-to-string(8))"), env)
                        .map(\.stringValue), ["8"])
        env.xmlVersion = "1.0"
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("codepoints-to-string(8)"), env)) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FOCH0001)
        }
        XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse("string-length(codepoints-to-string((9, 10, 13, 32)))"), env)
                        .map(\.stringValue), ["4"])
    }

    /// The bridge sets the version from the case's dependency.
    func testTheBridgeReadsTheXMLVersionDependency() throws {
        let documents = QT3Documents(export())
        let testCase = try json(#"{"name": "c", "dependencies": {"xml-version": "1.0"}}"#)
        let env = try QT3ConformanceTests().environment(for: testCase, documents, regexCache: RegexCache())
        XCTAssertEqual(env.xmlVersion, "1.0")
    }

    /// cl plan-0234 (David's decision 373): an export member this port does
    /// not know — a case's or the header's — is accepted and passed by, never
    /// a decode error: the exporter adds members (cl plan-0220's
    /// "static-namespaces", the header's "environment-variables" once cl
    /// plan-0231 lands) and a reader of the old ones keeps reading. The
    /// export, its case, the bridge's environment and the from-text rewrite
    /// each take one.
    func testAnUnknownMemberIsPassedBy() throws {
        let text = #"""
            {"format":"qt3-ir-cases",
            "version":3,
            "subset":"pin",
            "a-header-member-from-later":{"x":[1,2]},
            "documents":{},
            "environments":{},
            "cases":[{"name":"c","set":"s","expr":"1","env":null,"base":"file:///qt3tests/s.xml","xpath10":false,"default-collation":null,"a-case-member-from-later":[["p","urn:p"]],"ir":{"h":"integer","a":[1]},"expect":{"kind":"true"}}]}
            """#
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan-0234-\(UUID().uuidString).json")
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let export = try QT3Export.load(url: url, resource: "pin")
        XCTAssertEqual(export.version, 3)
        XCTAssertEqual(export.cases.count, 1)
        XCTAssertNotNil(export.cases[0]["a-case-member-from-later"])
        let env = try QT3ConformanceTests().environment(for: export.cases[0], QT3Documents(export), regexCache: RegexCache())
        XCTAssertEqual(env.defaultLanguage, "en")
        XCTAssertEqual(QT3FromText.rewrite(export).first?["name"] as? String, "c")
    }

    /// cl plan-0249 (David's decision 409): the header's
    /// "environment-variables" (cl plan-0231, decision 375: the constant the
    /// CL driver binds as FN::*ENVIRONMENT-VARIABLES* for every case) is read
    /// into every case's environment, so fn:environment-variable and
    /// fn:available-environment-variables answer what the CL engine's run
    /// answers; an export without it exposes none. No corpus verdict shows
    /// it — environment-variable-005..007 and the
    /// fn-available-environment-variables cases are written to pass with no
    /// variable (`empty($all) or ...') — so these cells are its witness.
    func testTheHeadersEnvironmentVariablesAreEveryCasesEnvironment() throws {
        func load(_ header: String) throws -> QT3Export {
            let text = """
                {"format":"qt3-ir-cases",
                "version":3,
                "subset":"pin",
                \(header)"documents":{},
                "environments":{},
                "cases":[{"name":"environment-variable-005","set":"fn/environment-variable","expr":"1","env":null,"base":"file:///qt3tests/fn/environment-variable.xml","xpath10":false,"default-collation":null,"ir":{"h":"integer","a":[1]},"expect":{"kind":"true"}}]}
                """
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan-0249-\(UUID().uuidString).json")
            try Data(text.utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            return try QT3Export.load(url: url, resource: "pin")
        }
        let cells: [(String, String, String)] = [
            ("string-join(available-environment-variables(), ' ')", "QTTEST QTTEST2 QTTESTEMPTY", ""),
            ("concat('[', environment-variable('QTTEST'), ']')", "[42]", "[]"),
            ("concat('[', environment-variable('QTTESTEMPTY'), ']', exists(environment-variable('QTTESTEMPTY')))", "[]true", "[]false"),
            ("concat('[', environment-variable('PATH'), ']')", "[]", "[]"),
            ("concat('[', function-lookup(QName('http://www.w3.org/2005/xpath-functions', 'environment-variable'), 1)('QTTEST2'), ']')", "[other]", "[]"),
            // environment-variable-005's second arm, alone
            (#"string(fn:available-environment-variables() = "QTTEST" and fn:environment-variable("QTTEST") eq "42")"#, "true", "false"),
        ]
        let read = try load(#""environment-variables":{"QTTEST":"42","QTTEST2":"other","QTTESTEMPTY":""},"# + "\n")
        XCTAssertEqual(read.environmentVariables, ["QTTEST": "42", "QTTEST2": "other", "QTTESTEMPTY": ""])
        let none = try load("")
        XCTAssertEqual(none.environmentVariables, [:])
        for (export, column) in [(read, 1), (none, 2)] {
            let env = try QT3ConformanceTests().environment(for: export.cases[0], QT3Documents(export), regexCache: RegexCache())
            for cell in cells {
                let want = column == 1 ? cell.1 : cell.2
                XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse(cell.0), env).map(\.stringValue).joined(separator: " "),
                               want, cell.0)
            }
        }
    }

    /// The carried universe's header carries cl plan-0231's line.
    func testTheCarriedUniverseCarriesTheRunsVariables() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "qt3-universe", withExtension: "json"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\n\"environment-variables\":{\"QTTEST\":\"42\",\"QTTEST2\":\"other\",\"QTTESTEMPTY\":\"\"},\n"))
    }

    /// A directory read (collection-010) is that URI's collection.
    func testADirectoryReadIsACollection() throws {
        let documents = QT3Documents(export(documents: ["d/a.xml": Data("<a/>".utf8), "d/b.xml": Data("<b/>".utf8)]))
        let testCase = try json(#"""
            {"name": "c", "base": "file:///qt3tests/fn/collection.xml",
             "reads": [{"literal": "d/", "uri": "file:///qt3tests/d/", "files": ["d/a.xml", "d/b.xml"]}]}
            """#)
        let env = try QT3ConformanceTests().environment(for: testCase, documents, regexCache: RegexCache())
        XCTAssertEqual(env.collections["file:///qt3tests/d/"]?.count, 2)
    }

    /// document-node(element(p:n)) with p unbound is XPST0081
    /// (K2-NodeTest-22): the inner name is resolved.
    func testAnUnboundPrefixInsideDocumentNodeIsXPST0081() throws {
        let node = try json(#"""
            {"h": "child", "a": [{"h": "kind-test", "a": [{"h": "document-node", "a": []}],
             "inner": {"h": "kind-test", "a": [{"h": "element", "a": []}],
                       "name": {"h": "qname", "a": ["notBound", "ncname"], "unbound": true, "prefix": "notBound"}}}]}
            """#)
        XCTAssertThrowsError(try QT3ConformanceTests().decode(node)) {
            XCTAssertEqual(($0 as? XDMError)?.code, .XPST0081)
        }
    }

    /// fn:doc of a resource that is not well-formed XML is FODC0002 (F&O 3.1
    /// §14.6.1), not parse-xml's FODC0006 (fn-doc-35).
    func testDocOfAMalformedResourceIsFODC0002() throws {
        var env = XPathEnvironment()
        env.documentLookup = { _ in try XMLLoader.load(string: "<a><b></a>") }
        XCTAssertThrowsError(try XPathEvaluator.eval(try XPathParser.parse("doc('file:///x.xml')"), env)) {
            XCTAssertEqual(($0 as? XDMError)?.code, .FODC0002)
        }
        XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse("doc-available('file:///x.xml')"), env)
                        .map(\.stringValue), ["false"])
    }
}
