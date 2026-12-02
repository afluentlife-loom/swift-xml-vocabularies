import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The XSLT differential against the CL engine.
///
/// Every expectation in `xslt-cases.json` is an answer the CL engine
/// actually produced, captured by `tools/emit-xslt-cases.lisp` at emit
/// time. None is typed in from reading the spec. That is the same
/// arrangement that carried this package's XPath to 3382/3382, aimed
/// one layer up — and the unit is `stylesheet + source -> result`,
/// which is what the W3C suite defines, rather than agreement about
/// an IR that no spec describes.
final class XSLTCorpusTests: XCTestCase {

    struct Case: Decodable {
        let name: String
        let stylesheet: String
        let source: String
        let method: String
        let expected: String?
        /// Present when the ORACLE itself errored on this case. Kept
        /// in the corpus rather than dropped: a corpus filtered down
        /// to what already works cannot tell you what does not.
        let error: String?
    }

    /// Cases beyond phase 1, refused by name.
    ///
    /// Written out rather than counted: "9 refusals" stays true while
    /// the nine change underneath it.
    static let declaredGaps: Set<String> = []

    /// Do two serialized documents parse back to the same tree?
    ///
    /// Namespace URIs are compared; PREFIXES are not, because that is
    /// exactly the thing XSLT declares insignificant.
    static func sameTree(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = try? XMLLoader.load(string: lhs),
              let b = try? XMLLoader.load(string: rhs) else { return false }
        return sameNode(a, b)
    }

    private static func sameNode(_ a: any XDMNode, _ b: any XDMNode) -> Bool {
        guard a.nodeKind == b.nodeKind,
              a.nodeName?.localName == b.nodeName?.localName,
              a.nodeName?.namespaceURI == b.nodeName?.namespaceURI
        else { return false }
        if a.nodeKind == .text || a.nodeKind == .attribute || a.nodeKind == .comment {
            guard a.stringValue == b.stringValue else { return false }
        }
        let aAttributes = a.attributes.sorted { attributeKey($0) < attributeKey($1) }
        let bAttributes = b.attributes.sorted { attributeKey($0) < attributeKey($1) }
        guard aAttributes.count == bAttributes.count,
              zip(aAttributes, bAttributes).allSatisfy(sameNode) else { return false }
        let aChildren = a.children, bChildren = b.children
        return aChildren.count == bChildren.count
            && zip(aChildren, bChildren).allSatisfy(sameNode)
    }

    private static func attributeKey(_ node: any XDMNode) -> String {
        "\(node.nodeName?.namespaceURI ?? "")|\(node.nodeName?.localName ?? "")"
    }

    static func loadCases() throws -> [Case] {
        guard let url = Bundle.module.url(forResource: "xslt-cases",
                                          withExtension: "json") else {
            XCTFail("xslt-cases.json missing from the test bundle")
            return []
        }
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    func testCorpusAgreesWithTheOracle() throws {
        let cases = try Self.loadCases()
        XCTAssertFalse(cases.isEmpty, "corpus is empty — nothing was measured")

        var passed = 0
        var agreedError = 0
        var equivalent: [String] = []
        var failures: [String] = []
        var refused: [String] = []

        for testCase in cases {
            guard let expected = testCase.expected else {
                // The oracle ERRORED. This used to `continue`, which
                // checked nothing at all — and that is how a real
                // divergence hid: CL answered `false` where the spec
                // says XPST0051, this side raised the code, and the
                // corpus recorded a CL error and then skipped it.
                //
                // The MESSAGE is not compared: two engines have no
                // reason to phrase an error alike. What is compared is
                // that both refuse. Claiming a value where the oracle
                // refuses is the divergence worth catching.
                do {
                    let actual = try Transformer.transform(stylesheet: testCase.stylesheet,
                                                           document: testCase.source)
                    failures.append("""
                        \(testCase.name)
                              mine: \(actual.debugDescription)
                              CL:   errored — \(testCase.error ?? "?")
                        """)
                } catch {
                    agreedError += 1
                }
                continue
            }
            do {
                let actual = try Transformer.transform(stylesheet: testCase.stylesheet,
                                                       document: testCase.source)
                if actual == expected {
                    passed += 1
                } else if testCase.method == "xml",
                          Self.sameTree(actual, expected) {
                    // Byte equality is STRICTER THAN THE SPEC for XML
                    // output. Two serializations of the same result
                    // tree can differ in namespace prefix and in which
                    // declaration carries a URI, and XSLT says outright
                    // that the prefix is not significant. CL writes
                    // `<out xmlns="urn:x">` where this side keeps the
                    // stylesheet's own prefix: `<x:out xmlns:x="urn:x">`.
                    // Both parse back to the same tree.
                    //
                    // So a mismatch is re-asked structurally before it
                    // is called a defect. This is not leniency — the
                    // byte check runs first and is what caught the
                    // empty-element form and the escaping — it is the
                    // difference between "the trees differ" and "the
                    // printers differ", which are not the same finding.
                    equivalent.append(testCase.name)
                } else {
                    failures.append("""
                        \(testCase.name)
                              mine: \(actual.debugDescription)
                              CL:   \(expected.debugDescription)
                        """)
                }
            } catch {
                // A refusal is reported separately from a wrong
                // answer. They are different states: one is a gap this
                // phase declared, the other is a defect.
                refused.append("\(testCase.name): \(error)")
            }
        }

        print("""

            ================== XSLT corpus vs the CL engine ==================
              cases    : \(cases.count)
              passed   : \(passed)
              both refused : \(agreedError)
              equivalent (serialization differs) : \(equivalent.count)
              failed   : \(failures.count)
              refused  : \(refused.count)
            ==================================================================
            """)
        for line in equivalent { print("  EQUIVALENT \(line) — same tree, different prefixes") }
        for line in failures { print("  FAIL \(line)") }
        for line in refused { print("  REFUSED \(line)") }

        // A DISAGREEMENT is a defect: both sides answered and the
        // answers differ. Zero, always.
        XCTAssertTrue(failures.isEmpty, "\(failures.count) case(s) disagree with the oracle")

        // A REFUSAL is a declared gap: this phase does not implement
        // the instruction and says so. Those are listed by name, not
        // counted, so that the set can only change deliberately —
        // a new refusal is a regression, and a refusal that becomes a
        // silent wrong answer is the thing this whole arrangement
        // exists to catch.
        XCTAssertEqual(Set(refused.map { $0.components(separatedBy: ":")[0] }),
                       Self.declaredGaps,
                       "the set of refused cases changed")
    }
}
