// LAW-STATUS: pending
@testable import XPath
import XCTest
import XDM

/// LAW L7 — the property list, and its sparseness (docs/function-space-spec.md §3.2, §5.2).
///
/// The columns are the load-bearing idea: a function's metadata is one
/// array per property indexed by id, sparse where nothing is declared,
/// and the SPARSE case must behave exactly as it does today. Section
/// 5.2's "behaviour-preserving note" is the trap this law watches: an
/// `fn:` row with no conventions entry must atomize (today's default),
/// so its policy is `.conventions([])` and NOT `.raw` — while `map:`,
/// `array:` and `xs:` rows must not coerce at all. One wrong default
/// there changes the meaning of ninety functions silently. (Since
/// plan-0133 there is one policy, the row's declared signature, and the
/// values below are what it answers: an item()* parameter is passed as it
/// is, an xs:anyAtomicType? one atomized.)
final class PropertyListTests: XCTestCase {

    private func value(_ expression: String, on xml: String? = nil) throws -> String {
        var environment = XPathEnvironment()
        if let xml { environment = XPathEnvironment(contextItem: .node(try XMLLoader.load(string: xml))) }
        return Corpus.canonical(try XPathEvaluator.eval(
            try XPathParser.parse(expression, namespaces: Corpus.namespaces), environment))
    }

    private let document = "<d><i>alpha</i><i>beta</i></d>"

    // MARK: - The conventions column

    /// The DEFAULT: no entry means atomize. A node argument to a
    /// function the conventions table says nothing about arrives as
    /// its atomized value, not as a node.
    ///
    /// ▶ CORRECTION (C, 2026-08-19): this law named `fn:upper-case`,
    /// which HAS an entry —
    /// `ArgConventions.generated.swift:131: "upper-case": [.atomicOf("xs-string")]`.
    /// It would have passed while testing `.atomicOf` coercion rather
    /// than the no-entry default, which is the one thing §5.2's
    /// behaviour-preserving note is about. Twenty-six implemented
    /// names really have no entry (`concat`, `distinct-values`,
    /// `index-of`, `number`, `string-join`, `sum`, `resolve-uri`, …);
    /// `sum` is used here because atomization is visible in its
    /// answer — a node argument that arrived raw could not be added.
    func testAnFnRowWithNoConventionAtomizesItsArguments() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("sum(//n)", on: "<d><n>2</n><n>3</n></d>"), try value("5"))
    }

    /// And the case the previous law was accidentally testing, kept
    /// deliberately: a declared `.atomicOf` convention casts to the
    /// named type rather than merely atomizing.
    func testAnFnRowWithAnAtomicOfConventionCastsToTheNamedType() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("upper-case(/d/i[1])", on: document), try value("'ALPHA'"))
    }

    /// The EXCEPTION: `fn:local-name` declares a `node` convention, so
    /// its argument keeps its identity. If the column were dropped this
    /// would atomize to "alpha" and answer "" or raise.
    func testAnFnRowWithANodeConventionKeepsTheNode() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("local-name(/d/i[1])", on: document), try value("'i'"))
    }

    /// `fn:count` declares `item()*`: the argument is not atomized, and
    /// a sequence of nodes counts as nodes.
    func testAnFnRowWithAnItemStarConventionCountsItems() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("count(//i)", on: document), try value("2"))
    }

    /// `map:` and `array:` rows' `map(*)`/`array(*)` parameters coerce
    /// nothing away (plan-0133: by their declared signatures).
    /// An array holding a two-item sequence has size 1; atomizing it
    /// first would answer 2, which is the shape of the bug the spec's
    /// note exists to prevent.
    func testMapAndArrayRowsAreNotCoerced() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("array:size([(1, 2), 3])"), try value("2"))
        XCTAssertEqual(try value("map:size(map { 'a': (1, 2), 'b': 3 })"), try value("2"))
        XCTAssertEqual(try value("count(map:get(map { 'a': (1, 2) }, 'a'))"), try value("2"))
    }

    /// An `xs:` constructor takes exactly one argument, `xs:anyAtomicType?'
    /// (F&O 3.1 §18.1; plan-0133): the node atomized, its typed value cast.
    func testAConstructorRowTakesItsArgumentRaw() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("xs:string(/d/i[1])", on: document), try value("'alpha'"))
    }

    // MARK: - Sparse columns are not missing rows

    /// Adding a column must not change which names resolve. Every name
    /// the library implements today still parses and still runs after
    /// D — asserted over the whole implemented set rather than a
    /// sample, because "the ones I remembered to list" is how a
    /// regression hides.
    ///
    /// Behind the flag: the set can only be ASKED for through
    /// `FunctionSpace`, since `FunctionLibrary.implementedNames` is on
    /// §6.9's removal list.
    #if FUNCTION_SPACE
    func testEveryImplementedRowStillParsesAndRuns() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        var unresolvable: [String] = []
        for raw in 0..<Int32(space.count) {
            let id = FunctionID(raw: raw)
            guard space.implementation(of: id) != nil else { continue }
            let name = space.name(of: id)
            let arity: Int
            switch space.arity(of: id) {
            case .fixed(let n): arity = n
            case .variadic(let minimum): arity = minimum
            }
            if space.resolve(namespace: name.namespaceURI,
                             localName: name.localName, arity: arity) == nil {
                unresolvable.append("\(name.localName)#\(arity)")
            }
        }
        XCTAssertEqual(unresolvable, [],
                       "rows that carry an implementation but cannot be resolved")
    }
    #endif

    /// The start-up guard (docs/function-space-spec.md §5.2): a hand-written `FunctionEntry`
    /// the emitted table does not know is drift the emitter cannot see,
    /// and the space is supposed to TRAP on it while being built.
    ///
    /// A trap cannot be tested in process — it takes the test runner
    /// with it — so this law asks for the guard in a form a test can
    /// reach: a pure function that REPORTS the join's problems, which
    /// `builtins` then traps on. Finding B-5 asks phase C to require
    /// that shape in the spec, since §5.2 as written is untestable by
    /// construction.
    #if FUNCTION_SPACE
    func testTheStartUpJoinHasNoUnmatchedEntries() throws {
        try pendingUntilD()
        XCTAssertEqual(FunctionSpace.builtinsJoinProblems(), [],
                       "a hand-written FunctionEntry has no row in the emitted table, "
                       + "or a row it claims an arity of does not exist")
    }
    #endif
}
