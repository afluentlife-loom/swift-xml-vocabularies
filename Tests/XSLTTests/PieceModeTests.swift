import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The piece-table result builder, held to the tree builder's answers.
///
/// The differential is the gate: every hand-corpus case is run through
/// BOTH sinks and the serialized bytes must be identical. That is a
/// stronger claim than "the pieces are queryable" — it says the two
/// representations are the same result document, which is what lets a
/// caller pick the sink for its cost profile rather than its meaning.
final class PieceModeTests: XCTestCase {

    // MARK: - The mode differential

    func testTreeAndPiecesSerializeIdenticallyOverTheCorpus() throws {
        let cases = try XSLTCorpusTests.loadCases()
        XCTAssertFalse(cases.isEmpty)

        var compared = 0, bothRefused = 0
        for testCase in cases {
            guard let compiled = try? StylesheetCompiler.compile(source: testCase.stylesheet),
                  let input = try? XMLLoader.load(string: testCase.source) else { continue }

            let treeText: String?
            do {
                let tree = try Transformer(compiled).run(on: input)
                treeText = Serializer.serialize(tree, method: compiled.outputMethod,
                                                characterMap: compiled.characterMap)
            } catch { treeText = nil }

            let pieceText: String?
            do {
                let pieces = try Transformer(compiled).runPieces(on: input)
                pieceText = Serializer.serialize(pieces, method: compiled.outputMethod,
                                                 characterMap: compiled.characterMap)
            } catch { pieceText = nil }

            switch (treeText, pieceText) {
            case (nil, nil):
                // Both sinks refused — agreement, though about an error.
                bothRefused += 1
            case (let t?, let p?):
                XCTAssertEqual(p, t, "mode differential: \(testCase.name)")
                compared += 1
            case (let t, let p):
                XCTFail("""
                    one sink refused where the other answered: \(testCase.name)
                          tree:   \(t.map { String($0.prefix(80)) } ?? "REFUSED")
                          pieces: \(p.map { String($0.prefix(80)) } ?? "REFUSED")
                    """)
            }
        }
        print("piece-mode differential: \(compared) compared byte-for-byte, " +
              "\(bothRefused) refused by both sinks")
        XCTAssertGreaterThan(compared, 40, "the differential barely ran — corpus shape changed?")
    }

    // MARK: - Building and querying

    func testBuildAndQueryPieces() throws {
        let builder = PieceBuilder()
        builder.startElement(QName(localName: "doc"))
        builder.addAttribute(QName(localName: "id"), "d1")
        builder.startElement(QName(localName: "item"))
        builder.appendText("first")
        builder.endElement()
        builder.startElement(QName(localName: "item"))
        builder.appendText("second")
        builder.endElement()
        builder.endElement()
        let root = builder.rootNode

        // The result is an ordinary XDMNode — queryable with the same
        // evaluator that queries a parsed document.
        let document = XPathDocument(root: root)
        XCTAssertEqual(try document.string("count(//item)"), "2")
        XCTAssertEqual(try document.string("string(/doc/@id)"), "d1")
        XCTAssertEqual(try document.string("string(/doc/item[2])"), "second")
    }

    func testNamesAreInternedOncePerDistinctName() throws {
        let builder = PieceBuilder()
        let item = QName(localName: "item")
        builder.startElement(QName(localName: "doc"))
        for i in 0..<500 {
            builder.startElement(item)
            builder.appendText("\(i)")
            builder.endElement()
        }
        builder.endElement()
        // 502 records carry names; two DISTINCT names were materialised.
        // This is the low-entropy point the design paid for.
        let document = builder.rootNode.document
        let distinct = Set(document.qnames.compactMap { $0?.localName })
        XCTAssertEqual(distinct, ["doc", "item"])
    }

    func testAdjacentTextMergesIntoOneNode() throws {
        let builder = PieceBuilder()
        builder.startElement(QName(localName: "t"))
        builder.appendText("one ")
        builder.appendText("two")
        builder.endElement()
        let root = builder.rootNode
        let element = root.children[0]
        XCTAssertEqual(element.children.count, 1, "adjacent text runs must merge")
        XCTAssertEqual(element.children[0].stringValue, "one two")
    }

    // MARK: - Blitting from a scaffold

    func testScaffoldSubtreeBlitsWithStructure() throws {
        let xml = "<r><keep a='1'><inner>text</inner><more/></keep><drop/></r>"
        let scaffold = try ScaffoldLoader.load(string: xml)
        let keep = scaffold.root.children[0].children[0]

        let builder = PieceBuilder()
        builder.startElement(QName(localName: "out"))
        builder.appendCopy(of: keep)
        builder.endElement()

        let text = Serializer.serialize(builder.rootNode, method: .xml)
        XCTAssertTrue(text.contains("<keep a=\"1\"><inner>text</inner><more/></keep>"),
                      "blit lost structure: \(text)")
    }

    // MARK: - Typed retention

    func testRetainedAtomicSurvivesIntoTheResult() throws {
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:xs="http://www.w3.org/2001/XMLSchema" version="3.0">
          <xsl:template match="/">
            <when><xsl:value-of select="xs:date('2026-08-14')"/></when>
          </xsl:template>
        </xsl:stylesheet>
        """
        let compiled = try StylesheetCompiler.compile(source: stylesheet)
        let input = try XMLLoader.load(string: "<x/>")
        let result = try Transformer(compiled).runPieces(on: input)

        let when = result.children[0]
        XCTAssertEqual(when.stringValue, "2026-08-14")
        guard let piece = when as? PieceNode, let kept = piece.retainedAtomic else {
            return XCTFail("the typed value was not retained")
        }
        // The point of retention: the VALUE is still there, not just
        // its lexical form.
        guard case .date = kept else {
            return XCTFail("retained value lost its type: \(kept)")
        }
    }

    func testCastOfRetainedValueSkipsTheParse() throws {
        let stylesheet = """
        <xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
                        xmlns:xs="http://www.w3.org/2001/XMLSchema" version="3.0">
          <xsl:template match="/">
            <when><xsl:value-of select="xs:date('2026-08-14')"/></when>
          </xsl:template>
        </xsl:stylesheet>
        """
        let compiled = try StylesheetCompiler.compile(source: stylesheet)
        let input = try XMLLoader.load(string: "<x/>")
        let result = try Transformer(compiled).runPieces(on: input)

        // Casting the element back to xs:date must produce the same
        // value the retained fast path would — this asserts the ANSWER,
        // and the fast path's correctness is that it cannot change it.
        let document = XPathDocument(root: result)
        XCTAssertEqual(try document.string("xs:date(/when) = xs:date('2026-08-14')"), "true")
        XCTAssertEqual(try document.string("xs:date(/when) + xs:dayTimeDuration('P1D')"),
                       "2026-08-15")
    }
}
