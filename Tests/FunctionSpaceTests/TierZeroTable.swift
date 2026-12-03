// LAW-STATUS: live
@testable import XPath
import XCTest
import XDM
import XDMGenerated

/// LAW L10 — the emitted table and its numbering (docs/function-space-spec.md §5).
///
/// Guarded: `FunctionTable` does not exist yet. The CL emitter assigns
/// tier-0 ids, and everything downstream — the IR, `FunctionSignatures`
/// by id, `check-drift` — is only coherent if the numbering is exactly
/// what §5.1 says: one row per (namespace, local, arity), one row per
/// variadic family, sorted by `(namespaceURI, localName, arity)`.
///
/// `check-drift` itself is a CL-side gate and is not runnable from
/// here; it is phase D's to keep green (docs/function-space-spec.md §10) and this suite says
/// only what the SWIFT side can see about the same file.
#if FUNCTION_SPACE
final class TierZeroTableTests: XCTestCase {

    func testRowsAreSortedByNamespaceThenNameThenArity() throws {
        let keys = FunctionTable.rows.map { ($0.namespaceURI, $0.localName, $0.minArity) }
        for index in 1..<keys.count {
            let (previous, current) = (keys[index - 1], keys[index])
            XCTAssertTrue(previous < current,
                          "rows \(index - 1) and \(index) are out of order: "
                          + "\(previous) then \(current)")
        }
    }

    /// The five namespaces §5.3 puts in tier 0. Keeping any of them out
    /// would leave a by-name path alive, which is what F6 measured the
    /// cost of.
    func testEveryFunctionNamespaceHasRows() throws {
        let namespaces = Set(FunctionTable.rows.map(\.namespaceURI))
        for expected in ["http://www.w3.org/2005/xpath-functions",
                         "http://www.w3.org/2005/xpath-functions/math",
                         "http://www.w3.org/2005/xpath-functions/map",
                         "http://www.w3.org/2005/xpath-functions/array",
                         "http://www.w3.org/2001/XMLSchema"] {
            XCTAssertTrue(namespaces.contains(expected), "no rows for \(expected)")
        }
        // …and nothing that is not a function namespace (docs/function-space-spec.md §5.1:
        // `op:` and `sparql-fn:` are excluded, `xsl:` is instructions).
        XCTAssertEqual(namespaces.count, 5, "unexpected namespaces: \(namespaces)")
    }

    /// The columns are indexed by the SAME id as the rows. A column
    /// one shorter than the rows is a silent off-by-one in every
    /// lookup past the gap.
    func testEveryColumnIsAsLongAsTheRows() throws {
        XCTAssertEqual(FunctionTable.conventions.count, FunctionTable.rows.count)
        XCTAssertEqual(FunctionSignatures.byID.count, FunctionTable.rows.count)
        // the third column FunctionSpaceBuiltins reads by row index (plan-0082 S2)
        XCTAssertEqual(FunctionSignatures.variadicByID.count, FunctionTable.rows.count)
    }

    /// Per-arity rows, and one row for a variadic family (docs/function-space-spec.md §5.1).
    func testTheVariadicFamilyIsOneRow() throws {
        let fn = "http://www.w3.org/2005/xpath-functions"
        let concat = FunctionTable.rows.filter {
            $0.namespaceURI == fn && $0.localName == "concat"
        }
        XCTAssertEqual(concat.count, 1, "fn:concat should be one variadic row")
        XCTAssertEqual(concat.first?.minArity, 2,
                       "the F&O minimum, not the CL lambda list's 0 (spec F12)")
        XCTAssertNil(concat.first?.maxArity ?? nil, "fn:concat is unbounded")

        let substring = FunctionTable.rows.filter {
            $0.namespaceURI == fn && $0.localName == "substring"
        }
        XCTAssertEqual(substring.count, 2, "fn:substring#2 and #3 are two rows")
    }

    /// The ids the emitter assigns are the row indices, and the space
    /// agrees with the table it was built from.
    func testTheSpacesTierZeroIsTheEmittedTable() throws {
        let space = FunctionSpace.builtins
        XCTAssertEqual(space.tierRange(.builtin).count, FunctionTable.rows.count)
        for (index, row) in FunctionTable.rows.enumerated() {
            let id = FunctionID(raw: Int32(index))
            XCTAssertEqual(space.name(of: id),
                           QName(namespaceURI: row.namespaceURI, localName: row.localName),
                           "row \(index)")
        }
    }

    /// A row the CL side declares and this engine does not implement
    /// stays in the table and resolves to nothing — which is what makes
    /// `math:pi()` a parse error naming the gap rather than an unknown
    /// name (docs/function-space-spec.md §3.2).
    func testADeclaredButUnimplementedRowExistsAndDoesNotResolve() throws {
        let space = FunctionSpace.builtins
        let math = "http://www.w3.org/2005/xpath-functions/math"
        XCTAssertFalse(space.arities(namespace: math, localName: "pi").isEmpty,
                       "math:pi has no row: the table is not the CL universe")
        XCTAssertNil(space.resolve(namespace: math, localName: "pi", arity: 0),
                     "math:pi resolves, but nothing implements it")
    }

    /// Every row converts its arguments by a declared signature (plan-0133,
    /// which removed `.conventions' and `.raw'): fn:count#1's `item()*',
    /// fn:sum#1's `xs:anyAtomicType*', and the map:, array: and xs: rows'
    /// declared types.
    func testEveryRowConvertsByADeclaredSignature() throws {
        let space = FunctionSpace.builtins
        for (namespace, name, arity) in [
            ("http://www.w3.org/2005/xpath-functions", "count", 1),
            ("http://www.w3.org/2005/xpath-functions", "sum", 1),
            ("http://www.w3.org/2005/xpath-functions/map", "size", 1),
            ("http://www.w3.org/2005/xpath-functions/array", "size", 1),
            ("http://www.w3.org/2001/XMLSchema", "string", 1),
        ] {
            guard let id = space.resolve(namespace: namespace, localName: name, arity: arity)
            else { return XCTFail("\(name)#\(arity) does not resolve") }
            guard case .arguments(let s) = space.argumentPolicy(of: id), s.parameters.count == arity else {
                return XCTFail("\(namespace)#\(name) does not convert by its declared signature")
            }
        }
    }
}
#endif
