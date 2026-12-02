import XCTest
@testable import XPath
import XDMGenerated

/// plan-0094 S3 (David, cl plan-0087 Q9: the re-pin adds map and array
/// cases to the port's SequenceType, so the rows EXPORTABLE-SIGNATURE-P
/// leaves out can be carried). The cases were already there:
/// SequenceType.ItemType.map(key:value:) and .array(_:) (2026-09-11); what
/// no export row wrote was either, because the CL emitter's SWIFT-ITEM-TYPE
/// rendered neither. plan-0094 compiled the ten rows here as a fixture, in
/// the spelling cl-emit-swift-map-array.patch would write. cl plan-0096 S2
/// made map and array tests renderable (emitter version 3), and since the
/// 9ab8fc91 export (plan-0100) FunctionSignatures.generated.swift carries
/// them: these tests hold the EXPORT'S rows, by key and by FunctionTable
/// row, to the port's own reading of the F&O 3.1 type each renders.
final class MapArraySignatureRowsTests: XCTestCase {
    /// The ten rows plan-0094 S3 named, the derived table's that name a map
    /// or array. Since the 61e3b4b6 export (cl plan-0105, plan-0109 S1) the
    /// table keys each with its prefix, `fn:apply#2'.
    static let keys = [
        "apply#2", "json-doc#2", "json-to-xml#2", "load-xquery-module#1", "load-xquery-module#2", "parse-json#2",
        "random-number-generator#0", "random-number-generator#1", "transform#1", "xml-to-json#2",
    ]

    static func split(_ key: String) -> (String, Int) {
        let parts = key.split(separator: "#")
        return (String(parts[0]), Int(parts[1])!)
    }

    static func tableIndex(_ local: String, _ arity: Int) -> Int? {
        FunctionTable.rows.firstIndex {
            $0.namespaceURI == fnNamespace && $0.localName == local && $0.minArity == arity && $0.maxArity == arity
        }
    }

    /// Each exported row — in `table' and in `byID' at its FunctionTable row —
    /// is what the port's own sequence-type parser reads from the declared
    /// F&O 3.1 type (DeclaredSignatures, the CL's :fn-31 rows the derived
    /// table is made from), and names a map or an array.
    func testEachExportedRowIsThePortsReadingOfTheDeclaredType() throws {
        XCTAssertEqual(Self.keys.count, 10)
        func namesMapOrArray(_ t: SequenceType) -> Bool {
            switch t.itemType {
            case .map, .array: return true
            default: return false
            }
        }
        for key in Self.keys {
            let (local, arity) = Self.split(key)
            let row = try XCTUnwrap(FunctionSignatures.table["fn:\(key)"], key)
            let index = try XCTUnwrap(Self.tableIndex(local, arity), key)
            let byID = try XCTUnwrap(FunctionSignatures.byID[index], key)
            XCTAssertEqual(byID.parameters, row.parameters, key)
            XCTAssertEqual(byID.result, row.result, key)
            let declared = try XCTUnwrap(DeclaredSignatures.parsedArguments(fnNamespace, local, arity: arity), key)
            XCTAssertEqual(row.parameters, declared.parameters, key)
            XCTAssertEqual(row.result, declared.result, key)
            XCTAssertTrue((row.parameters + [row.result]).contains(where: namesMapOrArray), key)
        }
    }

    /// No F&O 3.1 fixed-arity fn row the export leaves out: fn:error's four
    /// (`none') were the only ones (cl plan-0096 S2: of *FN-SIGNATURES*' 231
    /// rows only fn:error#0-3) until emitter version 5 carried them as
    /// .noneType (cl plan-0149 S2; the export at f6b127b7, cl plan-0218), and
    /// the 3.1 index carries F&O 3.1's map:, array: and math: rows beside fn:'s.
    func testNoFnRowIsLeftOut() {
        let left = FunctionTable.rows.filter { row in
            row.namespaceURI == fnNamespace && row.maxArity == row.minArity
                && DeclaredSignatures.declares(fnNamespace, row.localName, arity: row.minArity)
                && FunctionSignatures.table["fn:\(row.localName)#\(row.minArity)"] == nil
        }.map { "\($0.localName)#\($0.minArity)" }
        XCTAssertEqual(Set(left), [])
        // plan-0109 S2: and the export says so itself (cl plan-0105's
        // leftOut, emitter version 4, empty since version 5)
        XCTAssertEqual(FunctionSignatures.leftOut, [:])
        XCTAssertEqual(FunctionSignatures.table["fn:error#0"]?.parameters, [])
        XCTAssertEqual(FunctionSignatures.table["fn:error#0"]?.result, SequenceType(.noneType))
        XCTAssertEqual(FunctionSignatures.table.count, 275)
        XCTAssertEqual(FunctionSignatures.byID.compactMap { $0 }.count, 274)
    }

    /// plan-0100 S3: carried, they are what a 3.1 function test reads of
    /// these functions (plan-0094 P3 measured it on a scratch copy; the
    /// arity alone answered before 9ab8fc91): exact where it was true by
    /// arity, and the true ones still true. Under 4.0 the test reads F&O
    /// 4.0's types (declared40), unchanged by these rows.
    func testAFunctionTestUnder31ReadsThem() throws {
        func eval31(_ source: String) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
        }
        for (expr, answer) in [
            ("parse-json#2 instance of function(xs:string?, xs:integer) as item()?", "false"),
            ("parse-json#2 instance of function(xs:string?, map(*)) as item()?", "true"),
            ("random-number-generator#0 instance of function() as xs:string", "false"),
            ("random-number-generator#0 instance of function() as map(xs:string, item())", "true"),
            ("apply#2 instance of function(function(*), xs:string) as item()*", "false"),
            ("apply#2 instance of function(function(*), array(*)) as item()*", "true"),
            ("transform#1 instance of function(map(*)) as map(*)", "true"),
            ("transform#1 instance of function(array(*)) as map(*)", "false"),
        ] {
            XCTAssertEqual(try eval31(expr), answer, expr)
        }
    }
}
