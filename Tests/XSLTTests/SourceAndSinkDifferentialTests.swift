import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// One transform, four ways: the source loaded as a TREE (XMLLoader) or a
/// SCAFFOLD (ScaffoldLoader), the result built as a TREE or as PIECES —
/// and the serialized bytes must be the same all four ways.
///
/// PieceModeTests already held the two SINKS together, over tree sources
/// only. The difference the real-workload benchmark showed as "tree vs
/// pieces" was not the sink at all: it was the SOURCE. A scaffold node is
/// not a TreeNode, and the copies that carried namespace nodes found them
/// by `as? TreeNode` — so a transform of a scaffold source dropped every
/// declaration its names did not need (the 625 bytes on the benchmark
/// workload: ten declarations on w:document). Separately, xsl:copy-of
/// carried none from ANY source. Both were wrong by XSLT 3.0 §11.9.1 /
/// §11.9.2, as Saxon HE 12.9's output below shows; `NamespaceCopy` is
/// now the one place a copy's namespaces are decided.
final class SourceAndSinkDifferentialTests: XCTestCase {

    /// The four outputs of STYLESHEET over XML, keyed by "source/sink".
    private func fourWays(_ stylesheet: String, _ xml: String) throws -> [String: String] {
        let compiled = try StylesheetCompiler.compile(source: stylesheet)
        let tree = try XMLLoader.load(string: xml)
        let scaffold = try ScaffoldLoader.load(string: xml)
        func text(_ node: TreeNode) -> String {
            Serializer.serialize(node, method: compiled.outputMethod,
                                 characterMap: compiled.characterMap)
        }
        func text(_ node: PieceNode) -> String {
            Serializer.serialize(node, method: compiled.outputMethod,
                                 characterMap: compiled.characterMap)
        }
        // A refusal is an OUTCOME, compared like output: one way refusing
        // where another answers is a difference, and so is a different
        // error.
        func outcome(_ body: () throws -> String) -> String {
            do { return try body() } catch { return "REFUSED \(error)" }
        }
        return withExtendedLifetime(scaffold) {
            [
                "tree/tree": outcome { text(try Transformer(compiled).run(on: tree)) },
                "tree/pieces": outcome { text(try Transformer(compiled).runPieces(on: tree)) },
                "scaffold/tree": outcome { text(try Transformer(compiled).run(on: scaffold.root)) },
                "scaffold/pieces": outcome {
                    text(try Transformer(compiled).runPieces(on: scaffold.root))
                },
            ]
        }
    }

    private static let xsl = "xmlns:xsl='http://www.w3.org/1999/XSL/Transform' version='3.0'"
    private static let identity = "<xsl:template match='@*|node()'><xsl:copy>"
        + "<xsl:apply-templates select='@*|node()'/></xsl:copy></xsl:template>"

    /// A prefix declared and not used, one declared deeper, a default
    /// namespace and its undeclaration, whitespace between elements.
    private static let document = "<p:r xmlns:p='urn:p' xmlns:u='urn:u'> <p:c xmlns:v='urn:v' a='1'/> "
        + "<d xmlns='urn:d'><e xmlns=''/></d> </p:r>"

    /// (name, stylesheet body, Saxon HE 12.9's serialization after the
    /// XML declaration — taken 2026-10-15 through Benchmarks' MODE=real).
    private static let cases: [(String, String, String)] = [
        ("xsl:copy", identity,
         #"<p:r xmlns:p="urn:p" xmlns:u="urn:u"> <p:c xmlns:v="urn:v" a="1"/> <d xmlns="urn:d"><e xmlns=""/></d> </p:r>"#),
        ("xsl:strip-space + xsl:copy", "<xsl:strip-space elements='*'/>" + identity,
         #"<p:r xmlns:p="urn:p" xmlns:u="urn:u"><p:c xmlns:v="urn:v" a="1"/><d xmlns="urn:d"><e xmlns=""/></d></p:r>"#),
        ("on-no-match=shallow-copy", "<xsl:mode on-no-match='shallow-copy'/>",
         #"<p:r xmlns:p="urn:p" xmlns:u="urn:u"> <p:c xmlns:v="urn:v" a="1"/> <d xmlns="urn:d"><e xmlns=""/></d> </p:r>"#),
        ("xsl:copy-of the document", "<xsl:template match='/'><xsl:copy-of select='.'/></xsl:template>",
         #"<p:r xmlns:p="urn:p" xmlns:u="urn:u"> <p:c xmlns:v="urn:v" a="1"/> <d xmlns="urn:d"><e xmlns=""/></d> </p:r>"#),
        ("xsl:copy-of inner elements", "<xsl:template match='/'><out><xsl:copy-of select='/*/*'/></out></xsl:template>",
         #"<out><p:c xmlns:p="urn:p" xmlns:u="urn:u" xmlns:v="urn:v" a="1"/><d xmlns="urn:d" xmlns:p="urn:p" xmlns:u="urn:u"><e xmlns=""/></d></out>"#),
        ("fn:copy-of", "<xsl:template match='/'><out><xsl:sequence select='copy-of(/*/*[1])'/></out></xsl:template>",
         #"<out><p:c xmlns:p="urn:p" xmlns:u="urn:u" xmlns:v="urn:v" a="1"/></out>"#),
        // copy-namespaces="no": only what the names use. Once copies
        // carried every namespace node (above), these became the
        // difference — si-copy-of-020 / -026 assert exactly gml and xml.
        ("xsl:copy-of inner elements, copy-namespaces=no",
         "<xsl:template match='/'><out><xsl:copy-of select='/*/*' copy-namespaces='no'/></out></xsl:template>",
         #"<out><p:c xmlns:p="urn:p" a="1"/><d xmlns="urn:d"><e xmlns=""/></d></out>"#),
        ("…under a default namespace",
         "<xsl:template match='/'><out xmlns='urn:o'><xsl:copy-of select='/*/*' copy-namespaces='no'/></out></xsl:template>",
         #"<out xmlns="urn:o"><p:c xmlns:p="urn:p" a="1"/><d xmlns="urn:d"><e xmlns=""/></d></out>"#),
        ("xsl:copy-of the document, copy-namespaces=no",
         "<xsl:template match='/'><xsl:copy-of select='.' copy-namespaces='no'/></xsl:template>",
         #"<p:r xmlns:p="urn:p"> <p:c a="1"/> <d xmlns="urn:d"><e xmlns=""/></d> </p:r>"#),
        ("xsl:copy, copy-namespaces=no",
         "<xsl:template match='@*|node()'><xsl:copy copy-namespaces='no'>"
            + "<xsl:apply-templates select='@*|node()'/></xsl:copy></xsl:template>",
         #"<p:r xmlns:p="urn:p"> <p:c a="1"/> <d xmlns="urn:d"><e xmlns=""/></d> </p:r>"#),
    ]

    func testCopyNamespacesTakesOnlyYesOrNo() {
        XCTAssertThrowsError(try StylesheetCompiler.compile(source:
            "<xsl:stylesheet \(Self.xsl)><xsl:template match='/'>"
            + "<xsl:copy-of select='.' copy-namespaces='maybe'/></xsl:template></xsl:stylesheet>")) {
            XCTAssertTrue("\($0)".contains("XTSE0020"), "\($0)")
        }
    }

    func testNamespaceNodesAreCopiedTheSameFourWaysAndAsSaxonDoes() throws {
        for (name, body, saxon) in Self.cases {
            let outputs = try fourWays("<xsl:stylesheet \(Self.xsl)>\(body)</xsl:stylesheet>",
                                       Self.document)
            XCTAssertEqual(Set(outputs.values).count, 1, "\(name): \(outputs)")
            for (way, output) in outputs {
                // Saxon writes no newline after the XML declaration;
                // that difference is known and is not this test's.
                let body = output.split(separator: "\n", maxSplits: 1).last.map(String.init) ?? ""
                XCTAssertEqual(body, saxon, "\(name), \(way)")
            }
        }
    }

    /// The hand corpus, all four ways. A case the scaffold cannot load
    /// (it does not read DTDs, for one) is counted, not compared.
    func testTheCorpusIsTheSameFourWays() throws {
        let cases = try XSLTCorpusTests.loadCases()
        var compared = 0, unloadable = 0, refusedByAll = 0
        for testCase in cases {
            guard (try? StylesheetCompiler.compile(source: testCase.stylesheet)) != nil,
                  (try? XMLLoader.load(string: testCase.source)) != nil else { continue }
            guard (try? ScaffoldLoader.load(string: testCase.source)) != nil else {
                unloadable += 1; continue
            }
            let outputs = try fourWays(testCase.stylesheet, testCase.source)
            XCTAssertEqual(Set(outputs.values).count, 1, "\(testCase.name): \(outputs)")
            if outputs.values.allSatisfy({ $0.hasPrefix("REFUSED") }) {
                refusedByAll += 1
            } else {
                compared += 1
            }
        }
        print("source x sink differential: \(compared) compared four ways, "
              + "\(unloadable) not loadable as a scaffold, \(refusedByAll) refused all four ways")
        XCTAssertGreaterThan(compared, 40, "the differential barely ran — corpus shape changed?")
    }
}
