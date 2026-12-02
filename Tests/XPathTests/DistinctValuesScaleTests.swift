import XCTest
@testable import XPath
@testable import XDM

/// fn:distinct-values through `SameKeyIndex`: linear, and the same
/// answer as the pairwise scan it replaced.
final class DistinctValuesScaleTests: XCTestCase {

    private func eval(_ expression: String) throws -> XDMSequence {
        try XPathEvaluator.eval(try XPathParser.parse(expression), XPathEnvironment())
    }

    /// The old algorithm, kept here as the oracle: every value against
    /// every value kept, under the one relation.
    private func pairwise(_ atoms: [AtomicValue], _ collation: Collation) -> [AtomicValue] {
        var kept: [AtomicValue] = []
        for atom in atoms where !kept.contains(where: {
            FunctionLibrary.distinctValuesEqual($0, atom, collation)
        }) { kept.append(atom) }
        return kept
    }

    private func indexed(_ atoms: [AtomicValue], _ collation: Collation) -> [AtomicValue] {
        var seen = SameKeyIndex(collation: collation)
        return atoms.filter { seen.insert($0) }
    }

    /// Every family the relation distinguishes, with the cross-type
    /// equalities that make bucketing hard: 1 = 1.0 = 1e0 = xs:float(1),
    /// 0.1 (decimal, compared as a double against 0.1e0), -0 = 0, NaN
    /// as its own duplicate (float and double), string = untypedAtomic
    /// = anyURI, the two duration subtypes' zero, and dates (equal to
    /// nothing under this relation).
    static let bag = """
        (1, 1.0, 1e0, xs:float(1), 2, 0.1, 0.1e0, xs:float(0.1), -0e0, 0, 0.0,
         xs:double('NaN'), xs:float('NaN'), xs:double('INF'), xs:float('INF'),
         xs:integer('12345678901234567890'), xs:decimal('12345678901234567890.0'), 1.2345678901234567e19,
         'a', xs:untypedAtomic('a'), xs:anyURI('a'), 'A', 'b',
         true(), false(), true(),
         QName('urn:x', 'p:n'), QName('urn:x', 'q:n'), QName('urn:y', 'n'),
         xs:yearMonthDuration('P0Y'), xs:dayTimeDuration('PT0S'), xs:duration('P1M'),
         xs:yearMonthDuration('P1M'),
         xs:date('2020-01-01'), xs:date('2020-01-01'), xs:integer(3), xs:short(3))
        """

    func testTheIndexAgreesWithThePairwiseScan() throws {
        let atoms = try eval(Self.bag).map { item -> AtomicValue in
            guard case .atomic(let atom) = item else { throw XDMError(.XPTY0004, "not atomic") }
            return atom
        }
        for collation in [Collation.codepoint, .htmlASCIICaseInsensitive] {
            let expected = pairwise(atoms, collation).map(\.lexicalForm)
            XCTAssertEqual(indexed(atoms, collation).map(\.lexicalForm), expected, "\(collation)")
            // Order too: the first of each class, in input order.
            XCTAssertEqual(indexed(atoms.reversed(), collation).map(\.lexicalForm),
                           pairwise(atoms.reversed(), collation).map(\.lexicalForm), "\(collation)")
        }
    }

    func testThroughTheFunction() throws {
        XCTAssertEqual(try eval("count(distinct-values((1, 1.0, 1e0, xs:float(1), 'a', xs:untypedAtomic('a'))))").first?.stringValue, "2")
        XCTAssertEqual(try eval("count(distinct-values((xs:double('NaN'), xs:float('NaN'))))").first?.stringValue, "1")
        XCTAssertEqual(try eval("string-join(distinct-values(('a', 'A', 'b'), 'http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive'), ',')").first?.stringValue, "a,b")
    }

    /// 200,000 values, 100,000 distinct. Pairwise this is ~5·10⁹
    /// comparisons — minutes in a debug build; linear it is well under
    /// the bound.
    func testLinearAtScale() throws {
        let start = Date()
        XCTAssertEqual(try eval("count(distinct-values((1 to 100000, reverse(1 to 100000))))")
                        .first?.stringValue, "100000")
        XCTAssertEqual(try eval("count(distinct-values((1 to 100000) ! string()))")
                        .first?.stringValue, "100000")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }
}
