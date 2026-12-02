import XCTest
@testable import XPath
import XDMGenerated

/// plan-0094 S2 (David, plan-0082 Q2: FunctionSignatures40 frozen).
/// Sources/XPath/FunctionSignatures40.generated.swift is written by
/// tools/fo40-signatures.py from the CL tree's F&O 4.0 draft, which no file
/// of the 750c870b export carried (Tests/frozen-exports.json pins the file,
/// its generator and the draft's digest by export path; since the 9ab8fc91
/// export carries the draft the digest is held to the manifest's row,
/// plan-0100 S1). What the export also carries from the same draft is the
/// function catalogue: FunctionTable's rows, each with the F&O catalogues
/// that declare it. So every (namespace, local name, arity) this file
/// declares is held here to FunctionTable's 4.0 rows, both ways: a draft
/// the engine adopts that adds, retires or re-arities a function moves the
/// export's FunctionTable, and is red here until this file is written from
/// the same draft.
final class FunctionSignatures40CatalogueTests: XCTestCase {
    static let namespaces: [String: String] = [
        "http://www.w3.org/2005/xpath-functions": "fn",
        "http://www.w3.org/2005/xpath-functions/map": "map",
        "http://www.w3.org/2005/xpath-functions/array": "array",
        "http://www.w3.org/2005/xpath-functions/math": "math",
    ]

    /// In the draft and not FunctionTable's 4.0 fixed-arity rows, each
    /// with why (750c870b): fn:concat is a variadic row there (minArity 2;
    /// the draft's `$values as xs:anyAtomicType* ...' := () reads as
    /// arities 0 and 1 here); fn:invisible-xml and fn:location are in the
    /// draft and not built by the engine (cl test/qt4-gate.sexp,
    /// +KEYWORDS-FUNCTION-NOT-BUILT-BOOKINGS+); fn:median#1 is an example
    /// in the draft's prose, written as a prototype.
    static let onlyInTheDraft: Set<String> = [
        "fn:concat#0", "fn:concat#1",
        "fn:invisible-xml#0", "fn:invisible-xml#1", "fn:invisible-xml#2",
        "fn:location#0", "fn:location#1",
        "fn:median#1",
    ]

    static func draftCatalogue() -> Set<String> {
        var out = Set<String>()
        for s in FunctionSignatures40.all {
            guard let prefix = namespaces[s.namespace] else { continue }
            // the notation section's templates, `function-name($parameter-name
            // as parameter-type, ...)' (as Functions40.signature40 skips them)
            if s.parameters.contains(where: { $0.name == "parameter-name" || $0.name == "..." }) { continue }
            let required = s.parameters.firstIndex { $0.defaultValue != nil } ?? s.parameters.count
            for arity in required...s.parameters.count { out.insert("\(prefix):\(s.localName)#\(arity)") }
        }
        return out
    }

    static func tableCatalogue() -> Set<String> {
        var out = Set<String>()
        for row in FunctionTable.rows where row.language == .fo31AndFo40 || row.language == .fo40Only {
            guard let prefix = namespaces[row.namespaceURI], let high = row.maxArity else { continue }
            for arity in row.minArity...high { out.insert("\(prefix):\(row.localName)#\(arity)") }
        }
        return out
    }

    func testTheDraftsCatalogueIsTheExportedFunctionTables() {
        let draft = Self.draftCatalogue(), table = Self.tableCatalogue()
        XCTAssertGreaterThan(table.count, 400)
        XCTAssertEqual(draft.subtracting(table), Self.onlyInTheDraft, "declared by the draft FunctionSignatures40 was written from, not by the export's FunctionTable")
        XCTAssertEqual(table.subtracting(draft), [], "in the export's FunctionTable as F&O 4.0's, not in FunctionSignatures40's draft")
    }
}
