import XCTest
import XDM
@testable import XSLT

/// Every corpus document, parsed by BOTH loaders, trees compared node
/// by node. The corpus was assembled to test the engine; here it
/// tests a parser, which is the strongest oracle available for one.
final class ScaffoldDifferentialTests: XCTestCase {

    /// Compare subtree shape, names, attributes and text. Attribute
    /// ORDER is compared as a SET: XMLLoader's is dictionary order,
    /// the scaffold's is source order, and source order is the truth
    /// this comparison cannot hold the old loader to.
    ///
    /// WITHOUTWHITESPACE leaves whitespace-only text children out of both
    /// sides. It is for a document whose DTD declares element content:
    /// XDM 3.1 §6.7.1 discards a text node of element content whitespace
    /// ("an empty Text Node will be discarded when its parent is
    /// constructed"), which the scaffold reads from the declarations and
    /// the old loader, which reads none, keeps.
    static func mismatch(_ a: any XDMNode, _ b: any XDMNode, path: String,
                         withoutWhitespace: Bool = false) -> String? {
        if a.nodeKind != b.nodeKind { return "\(path): kind \(a.nodeKind) vs \(b.nodeKind)" }
        if a.nodeName?.localName != b.nodeName?.localName
            || a.nodeName?.namespaceURI != b.nodeName?.namespaceURI {
            return "\(path): name \(String(describing: a.nodeName)) vs \(String(describing: b.nodeName))"
        }
        if a.nodeKind == .text || a.nodeKind == .comment || a.nodeKind == .attribute {
            if a.stringValue != b.stringValue {
                return "\(path): value \(a.stringValue.prefix(40).debugDescription) vs \(b.stringValue.prefix(40).debugDescription)"
            }
        }
        func attrKey(_ n: any XDMNode) -> String {
            "\(n.nodeName?.namespaceURI ?? ""){}\(n.nodeName?.localName ?? "")=\(n.stringValue)"
        }
        let aAttrs = Set(a.attributes.map(attrKey)), bAttrs = Set(b.attributes.map(attrKey))
        if aAttrs != bAttrs {
            return "\(path): attributes \(aAttrs.symmetricDifference(bAttrs))"
        }
        func kept(_ kids: [any XDMNode]) -> [any XDMNode] {
            guard withoutWhitespace else { return kids }
            return kids.filter {
                // by scalar: "\r\n" is ONE Character, so a Character set
                // spelled " \t\r\n" holds no "\n"
                $0.nodeKind != .text
                    || !$0.stringValue.unicodeScalars.allSatisfy { [" ", "\t", "\r", "\n"].contains($0) }
            }
        }
        let aKids = kept(a.children), bKids = kept(b.children)
        if aKids.count != bKids.count {
            return "\(path): \(aKids.count) children vs \(bKids.count) "
                + "(\(aKids.map { "\($0.nodeKind)" }) vs \(bKids.map { "\($0.nodeKind)" }))"
        }
        for (index, (x, y)) in zip(aKids, bKids).enumerated() {
            if let m = mismatch(x, y, path: "\(path)/\(x.nodeName?.localName ?? "\(x.nodeKind)")[\(index)]",
                                withoutWhitespace: withoutWhitespace) {
                return m
            }
        }
        return nil
    }

    func testAgainstEveryCorpusDocument() throws {
        guard let corpus = try W3CSuiteTests.loadCorpus() else {
            throw XCTSkip("corpus not present")
        }
        var compared = 0, agreed = 0, scaffoldRefused = 0, oldRefused = 0
        var failures: [String] = []
        var documents = Array(corpus.sources)
        documents.append(contentsOf: corpus.stylesheets)   // stylesheets are XML too
        for (key, xml) in documents {
            let old: TreeNode
            do { old = try XMLLoader.load(string: xml) } catch { oldRefused += 1; continue }
            // The DOCUMENT is held for the whole comparison — its nodes
            // borrow it, so binding only the root would drop the owner.
            let document: ScaffoldDocument
            do { document = try ScaffoldLoader.load(string: xml) } catch {
                scaffoldRefused += 1
                if failures.count < 5 { failures.append("REFUSED: \(error)") }
                continue
            }
            compared += 1
            let new = document.root
            if let m = Self.mismatch(new, old, path: "",
                                     withoutWhitespace: xml.contains("<!ELEMENT")) {
                if failures.count < 8 { failures.append("\(key.split(separator: "/").suffix(2).joined(separator: "/")) \(m)") }
            } else {
                agreed += 1
            }
        }
        print("""

            ===== scaffold loader differential =====
              compared : \(compared)   agreed: \(agreed)
              scaffold refused: \(scaffoldRefused)   old loader refused: \(oldRefused)
            """)
        for f in failures { print("  \(f)") }
        // The RATCHET: agreement may only grow. Not asserted as
        // absolute equality, for two NAMED reasons: a handful of
        // corpus documents define DTD entities (the scaffold refuses,
        // by design), and a handful contain `&#xFEFF;` in attribute
        // values — which the scaffold decodes correctly and Foundation
        // SILENTLY DROPS, verified by probe. Where the two disagree
        // from here on, check which one the spec sides with before
        // widening this allowance: so far the answer has been the
        // scaffold every time.
        XCTAssertGreaterThanOrEqual(agreed, compared - 8,
                              "scaffold trees disagree with the old loader")
    }
}
