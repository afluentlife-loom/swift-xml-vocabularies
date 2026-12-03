// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import Foundation
import XCTest
import XDM

/// LAW L9 — what a `FunctionSpace` promises about itself (docs/function-space-spec.md §3.2–3.4).
///
/// Guarded, like L5 and L10: the type does not exist yet. These are the
/// invariants the rest of the design leans on — an id is a row index
/// into ONE space, and a child space is its parent plus rows, so an IR
/// resolved against the parent means the same thing in the child. If
/// any of these fails, ids in the IR are unsound and nothing above them
/// is worth testing.
///
/// One invariant the spec states is deliberately NOT tested here: §3.4
/// makes an out-of-range id a `precondition` failure, which takes the
/// test runner down with it and cannot be asserted in process. Finding
/// B-8.
#if FUNCTION_SPACE
final class SpaceInvariantTests: XCTestCase {

    private func extended(_ parent: FunctionSpace = .builtins,
                          _ names: [String]) throws -> FunctionSpace {
        var builder = FunctionSpace.Builder(extending: parent)
        for name in names {
            try builder.register(namespace: "urn:host", localName: name, arity: 1) { _, _ in [] }
        }
        return builder.build()
    }

    func testIdsAreDenseFromZero() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        XCTAssertGreaterThan(space.count, 0)
        for raw in 0..<Int32(space.count) {
            let id = FunctionID(raw: raw)
            XCTAssertFalse(space.name(of: id).localName.isEmpty, "row \(raw) has no name")
        }
    }

    func testExtendsIsReflexive() throws {
        try pendingUntilD()
        XCTAssertTrue(FunctionSpace.builtins.extends(.builtins))
    }

    func testAChildExtendsItsParentAndItsGrandparent() throws {
        try pendingUntilD()
        let child = try extended(.builtins, ["a"])
        let grandchild = try extended(child, ["b"])
        XCTAssertTrue(child.extends(.builtins))
        XCTAssertTrue(grandchild.extends(child))
        XCTAssertTrue(grandchild.extends(.builtins), "extends is not transitive")
        XCTAssertFalse(FunctionSpace.builtins.extends(child),
                       "a parent must not claim to extend its child")
    }

    /// The point of the whole prefix rule: a row's id does not move
    /// when the space is extended, so an IR that resolved `fn:count` to
    /// 137 in the parent still means `fn:count` in the child.
    func testTheParentsIdsAreUnchangedInTheChild() throws {
        try pendingUntilD()
        let child = try extended(.builtins, ["a", "b"])
        let parent = FunctionSpace.builtins
        XCTAssertGreaterThan(child.count, parent.count)
        for raw in 0..<Int32(parent.count) {
            let id = FunctionID(raw: raw)
            XCTAssertEqual(child.name(of: id), parent.name(of: id), "row \(raw) moved")
            XCTAssertEqual(child.arity(of: id), parent.arity(of: id), "row \(raw) moved")
        }
    }

    func testTierRangesAreContiguousAndInTierOrder() throws {
        try pendingUntilD()
        let stylesheet = try StylesheetCompiler.compile(
            source: Corpus.Sheet.wrap("""
              <xsl:function name="my:f"><xsl:param name="a"/>x</xsl:function>
              <xsl:template match="/"/>
            """),
            functions: try extended(.builtins, ["a"]))
        let space = stylesheet.functionSpace
        let builtin = space.tierRange(.builtin)
        let host = space.tierRange(.host)
        let sheet = space.tierRange(.stylesheet)
        XCTAssertEqual(builtin.lowerBound, 0)
        XCTAssertEqual(builtin.upperBound, host.lowerBound, "a gap between tier 0 and tier 1")
        XCTAssertEqual(host.upperBound, sheet.lowerBound, "a gap between tier 1 and tier 2")
        XCTAssertEqual(sheet.upperBound, Int32(space.count))
        XCTAssertFalse(host.isEmpty)
        XCTAssertFalse(sheet.isEmpty)
        for raw in builtin { XCTAssertEqual(space.tier(of: FunctionID(raw: raw)), .builtin) }
        for raw in host { XCTAssertEqual(space.tier(of: FunctionID(raw: raw)), .host) }
        for raw in sheet { XCTAssertEqual(space.tier(of: FunctionID(raw: raw)), .stylesheet) }
    }

    /// `lookup` is `resolve` with the name spelled differently
    /// (docs/function-space-spec.md §3.2). Two resolvers can disagree; one may not.
    func testLookupAndResolveAgreeOnEveryRow() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        for raw in 0..<Int32(space.count) {
            let id = FunctionID(raw: raw)
            guard space.implementation(of: id) != nil else { continue }
            let name = space.name(of: id)
            let arity: Int
            switch space.arity(of: id) {
            case .fixed(let n): arity = n
            case .variadic(let minimum): arity = minimum
            }
            XCTAssertEqual(space.resolve(namespace: name.namespaceURI,
                                         localName: name.localName, arity: arity),
                           space.lookup(name, arity: arity),
                           "\(name.localName)#\(arity)")
        }
    }

    /// `arities` answers for a name that exists and is empty for one
    /// that does not — the two states the diagnostics distinguish
    /// (docs/function-space-spec.md §4.3: unknown vs wrong arity).
    func testAritiesReportsTheSpellingsThatExist() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        let fn = "http://www.w3.org/2005/xpath-functions"
        XCTAssertEqual(Set(space.arities(namespace: fn, localName: "substring")),
                       [.fixed(2), .fixed(3)])
        XCTAssertEqual(space.arities(namespace: fn, localName: "concat"),
                       [.variadic(minimum: 2)])
        XCTAssertEqual(space.arities(namespace: fn, localName: "no-such-function"), [])
    }

    /// A row is resolvable at every arity it accepts and at no other.
    func testAVariadicRowResolvesFromItsMinimumUpwards() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        let fn = "http://www.w3.org/2005/xpath-functions"
        XCTAssertNil(space.resolve(namespace: fn, localName: "concat", arity: 1))
        for arity in 2...12 {
            XCTAssertNotNil(space.resolve(namespace: fn, localName: "concat", arity: arity),
                            "concat#\(arity)")
        }
        // …and every arity of one variadic family is ONE row.
        XCTAssertEqual(space.resolve(namespace: fn, localName: "concat", arity: 2),
                       space.resolve(namespace: fn, localName: "concat", arity: 9))
    }

    /// Sendable in the way that matters: the same space read from
    /// several threads at once. `FunctionSpace` is declared
    /// `final class … Sendable` (docs/function-space-spec.md §3.3), and the package builds
    /// with StrictConcurrency, so this is a check that the declaration
    /// is honoured by the flattening rather than merely written.
    func testASpaceIsReadableFromManyThreadsAtOnce() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        let fn = "http://www.w3.org/2005/xpath-functions"
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            XCTAssertNotNil(space.resolve(namespace: fn, localName: "count", arity: 1))
        }
    }
}
#endif
