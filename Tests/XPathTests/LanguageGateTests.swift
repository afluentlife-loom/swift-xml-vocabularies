import XCTest
import XDM
import XDMGenerated
@testable import XPath
import XQuery

/// plan-0065 S4: the emitted function table at emitter version 2 (cl
/// plan-0054 S1, S2) — its language column, read rather than typed, and
/// fn:transform's row at arity 1 — and the gate the column makes: a 3.1
/// function space resolves no `.fo40Only` row (XPath 3.1 §3.1.5.1, "If the
/// expanded QName and number of arguments in a static function call do not
/// match the name and arity of a function signature in the static context, a
/// static error is raised [err:XPST0017]"), while the 4.0 space resolves
/// every row.
final class LanguageGateTests: XCTestCase {
    private let fn = "http://www.w3.org/2005/xpath-functions"

    private func code(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch let e as XDMError { return e.code.value } catch { return "\(error)" }
    }

    /// The column's counts as the emitter states them (cl plan-0054 S2); 535
    /// and 170 fo40Only until cl plan-0080 added fn:collection#2,
    /// fn:uri-collection#2, fn:generate#2 and fn:update#2-3 (plan-0082 S1);
    /// 540 and 45 engineOnly until the export at f6b127b7 (cl plan-0218) left
    /// out twelve: csv-to-arrays#1-2, subsequence-where#1-3 (cl plan-0182),
    /// jposition#0-1 (cl plan-0180), in-scope-prefixes#0, parse-xml#0,
    /// parse-xml-fragment#0, fn: and array:sort-by#1 (cl plan-0149).
    func testTheLanguageColumn() {
        XCTAssertEqual(FunctionTable.rows.count, 528)
        var counts: [FunctionTable.Language: Int] = [:]
        for row in FunctionTable.rows { counts[row.language, default: 0] += 1 }
        XCTAssertEqual(counts, [.fo31AndFo40: 320, .fo40Only: 175, .engineOnly: 33])
        XCTAssertEqual(FunctionSignatures.byID.count, FunctionTable.rows.count)
    }

    /// fn:transform is the table's own row at arity 1, implemented by the
    /// port's body, with no row appended by hand (R-S2).
    func testTransformIsTheTablesRow() throws {
        XCTAssertEqual(FunctionSpace.builtinsJoinProblems(), [])
        let space = FunctionSpace.builtins
        let id = try XCTUnwrap(space.resolve(namespace: fn, localName: "transform", arity: 1))
        XCTAssertLessThan(Int(id.raw), FunctionTable.rows.count, "fn:transform#1 is an emitted row")
        XCTAssertEqual(FunctionTable.rows[Int(id.raw)].language, .fo31AndFo40)
        XCTAssertNotNil(space.implementation(of: id))
        XCTAssertNil(space.resolve(namespace: fn, localName: "transform", arity: 3))
        XCTAssertEqual(space.count, FunctionTable.rows.count + Constructors.unionTypes.count)
    }

    /// Every `.fo40Only` row: hidden from the 3.1 space and from a host space
    /// built on it, resolved by the 4.0 space.
    func testNoFo40OnlyRowResolvesIn31() throws {
        var host = FunctionSpace.Builder(extending: .builtins)
        try host.register(namespace: "urn:host", localName: "f", arity: 0) { _, _ in [] }
        let hostSpace = host.build()
        var hidden = 0
        for (index, row) in FunctionTable.rows.enumerated() where row.language == .fo40Only {
            hidden += 1
            for space in [FunctionSpace.builtins, hostSpace] {
                if let id = space.resolve(namespace: row.namespaceURI, localName: row.localName, arity: row.minArity) {
                    XCTAssertNotEqual(Int(id.raw), index, "\(row.localName)#\(row.minArity) resolves in a 3.1 space")
                    XCTAssertNotEqual(FunctionTable.rows[Int(id.raw)].language, .fo40Only)
                }
            }
            XCTAssertNotNil(FunctionSpace.builtins40.resolve(namespace: row.namespaceURI, localName: row.localName,
                                                             arity: row.minArity),
                            "\(row.localName)#\(row.minArity) does not resolve in builtins40")
        }
        XCTAssertEqual(hidden, 175)
        // a name all of whose rows are 4.0's is no function in 3.1
        XCTAssertEqual(FunctionSpace.builtins.arities(namespace: fn, localName: "char"), [])
        XCTAssertFalse(FunctionSpace.builtins.isDeclaredButNotImplemented(namespace: fn, localName: "char"))
        XCTAssertFalse(FunctionSpace.builtins40.arities(namespace: fn, localName: "char").isEmpty)
    }

    /// Through the product route: a 4.0-only arity of a 3.1 function and a
    /// 4.0-only function are XPST0017 when the expression is compiled as 3.1,
    /// and run under 4.0.
    func testTheGateAtCompileTime() throws {
        XCTAssertEqual(code { try XPathExpression.compile("char(65)") }, "XPST0017")
        XCTAssertEqual(code { try XPathExpression.compile("replace('abc', 'b')") }, "XPST0017")
        XCTAssertEqual(code { try XPathExpression.compile("doc('x.xml', map{})") }, "XPST0017")
        XCTAssertEqual(try XPathExpression.compile("char(65)", language: .xpath40)
                        .evaluate(XPathEnvironment()).map(\.stringValue), ["A"])
        XCTAssertEqual(try XPathExpression.compile("replace('abc', 'b', 'x')")
                        .evaluate(XPathEnvironment()).map(\.stringValue), ["axc"])
    }

    /// fn:subsequence-where is no function of either space (cl plan-0234,
    /// David's decision 352): F&O 4.0 has no section for it, the CL engine
    /// retired it (cl plan-0182) and the emitted FunctionTable has carried no
    /// row for it since the f6b127b7 export (cl plan-0218), so the 4.0 row
    /// this port registered by hand with its body (plan-0046) is gone too;
    /// a call is XPST0017, as the CL engine answers it.
    func testSubsequenceWhereIsRetired() {
        for language in [XPathLanguage.xpath31, .xpath40] {
            for arity in 1...3 {
                XCTAssertNil(FunctionSpace.builtins40.resolve(namespace: fn, localName: "subsequence-where", arity: arity))
                let args = ["(1, 2, 3)", "function($x) { $x = 2 }", "function($x) { $x = 3 }"].prefix(arity)
                XCTAssertEqual(code { try XPathExpression.compile("subsequence-where(\(args.joined(separator: ", ")))",
                                                                  language: language) }, "XPST0017", "\(language) #\(arity)")
            }
        }
    }
}
