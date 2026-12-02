import XCTest
import XDM
import XPath
import CodeDOM
import SwiftSyntaxDOM

/// The Swift editor against the CL reference (cl-xml-vocabularies
/// src/swift-dom): Resources/swift-dom-sample/script.xml run step by step,
/// compared with expected.xml — what the CL editor did, written by
/// tools/swift-dom-oracle.sh. Status, refusal reason, revision, the NodeIDs
/// each batch created, retired, inserted and changed, every splice, and
/// the whole text after every step.
final class EditorDifferentialTests: XCTestCase {
    func attr(_ n: any XDMNode, _ name: String) -> String? {
        n.attributes.first { $0.nodeName?.localName == name }?.stringValue
    }
    func elements(_ n: any XDMNode) -> [any XDMNode] { n.children.filter { $0.nodeKind == .element } }

    func perform(_ e: SwiftSyntaxEditor, _ step: any XDMNode) throws -> ChangeBatch? {
        let op = attr(step, "op")!
        switch op {
        case "undo": return try e.undo()
        case "redo": return try e.redo()
        case "transaction":
            return try e.transaction { e in for s in elements(step) { _ = try perform(e, s) } }
        default: break
        }
        guard let id = try e.first(attr(step, "select")!) else {
            XCTFail("step \(attr(step, "name") ?? op) selects nothing"); return nil
        }
        switch op {
        case "set-atom": return try e.setAtom(id, to: attr(step, "value")!)
        case "replace": return try e.replace(id, with: attr(step, "source")!)
        case "replace-text": return try e.replaceText(in: id, attr(step, "old")!, with: attr(step, "new")!)
        case "insert-before": return try e.insert(attr(step, "source")!, before: id)
        case "insert-after": return try e.insert(attr(step, "source")!, after: id)
        case "append": return try e.append(attr(step, "source")!, to: id)
        case "delete": return try e.delete(id)
        case "set-property": return try e.setProperty(attr(step, "key")!, to: attr(step, "source")!, in: id)
        default: XCTFail("unknown op \(op)"); return nil
        }
    }

    func ids(_ list: [NodeID]) -> String { list.map { String($0.rawValue) }.joined(separator: " ") }

    func testEditScriptAgainstTheCLReference() throws {
        let script = try XPathDocument(contentsOf: Sample.root.appendingPathComponent("script.xml"))
        let expected = try XPathDocument(contentsOf: Sample.root.appendingPathComponent("expected.xml"))
        let steps = try script.query("/script/step").compactMap(\.node)
        let results = try expected.query("/results/step").compactMap(\.node)
        XCTAssertEqual(steps.count, results.count)
        XCTAssertEqual(steps.count, 29, "enumerate before quantifying")
        let e = SwiftSyntaxEditor(text: Sample.text, path: "sample.swift")
        for (step, want) in zip(steps, results) {
            let name = attr(want, "name") ?? ""
            var batch: ChangeBatch?
            var refusal: CodeEditRefusal?
            do { batch = try perform(e, step) } catch let r as CodeEditRefusal { refusal = r }
            let status = refusal != nil ? "refused" : batch == nil ? "nothing" : "ok"
            XCTAssertEqual(status, attr(want, "status"), name)
            XCTAssertEqual(String(e.revision), attr(want, "revision"), name)
            if let refusal {
                XCTAssertEqual("\(refusal.reason)", attr(want, "reason"), "\(name): \(refusal.message)")
            }
            if let batch {
                XCTAssertEqual("\(batch.reason)", attr(want, "reason"), name)
                XCTAssertEqual(ids(batch.created), attr(want, "created"), "\(name): created")
                XCTAssertEqual(ids(batch.retired), attr(want, "retired"), "\(name): retired")
                XCTAssertEqual(ids(batch.inserted), attr(want, "inserted"), "\(name): inserted")
                XCTAssertEqual(ids(batch.changed), attr(want, "changed"), "\(name): changed")
                let splices = elements(want).filter { $0.nodeName?.localName == "splice" }
                XCTAssertEqual(batch.splices.count, splices.count, name)
                for (got, w) in zip(batch.splices, splices) {
                    XCTAssertEqual(String(got.offset), attr(w, "offset"), name)
                    XCTAssertEqual(got.removed, attr(w, "removed"), name)
                    XCTAssertEqual(got.inserted, attr(w, "inserted"), name)
                }
            }
            let text = elements(want).first { $0.nodeName?.localName == "text" }!.stringValue
            XCTAssertEqual(e.text, text, "\(name): text")
        }
    }
}
