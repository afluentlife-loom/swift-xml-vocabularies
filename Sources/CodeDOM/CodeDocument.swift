import Foundation
import XDM
import XPath

/// The code DOM of a Common Lisp source file — `.lisp` or `.asd` — read
/// WITHOUT evaluating anything, as the engine's code-dom reads it.
///
/// THE SEAM. Two public doors into this target: `CodeDocument.read(lisp:path:)`
/// to read, and `CodeEditor` to edit — a file's text edited THROUGH its code
/// DOM, losslessly, with stable NodeIDs, undo and a change feed. Every stage
/// behind them (`SourceParser`, `Builder`, `Projection`, `CodeDOMXML`, the
/// editor's spans and checks) is `internal`, so a consumer cannot come to
/// depend on one. The tests import this module WITHOUT `@testable`, which is
/// the compiler's proof that the doors alone are enough.
///
/// A CodeDocument is one revision, read-only; to change a file, open it in a
/// CodeEditor, whose `code` is the CodeDocument of its current revision.
///
/// What comes out is the CL side's canonical XML (`xml`, the differential's
/// unit) and that XML loaded as a scaffold (`document`), ready for XPath:
///
///     let code = try CodeDocument.read(lisp: text, path: "src/foo.lisp")
///     let names = try code.document.query("//defun/@name")
public struct CodeDocument {
    /// The canonical XML: the engine's code-dom, written as
    /// tools/emit-oracle.lisp writes it.
    public let xml: String
    /// `xml` as a scaffold document.
    public let document: XPathDocument

    /// Read Lisp source TEXT. PATH, when given, becomes the file element's
    /// @path, and its last component its @name — as written, never resolved,
    /// so a document does not depend on where the checkout lives.
    public static func read(lisp text: String, path: String? = nil) throws -> CodeDocument {
        let xml = canonicalXML(lisp: text, path: path)
        return CodeDocument(xml: xml, document: try XPathDocument(scaffold: xml))
    }

    /// Read the file at URL (UTF-8, as the engine reads it).
    public static func read(contentsOf url: URL, path: String? = nil) throws -> CodeDocument {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw XDMError(.FODC0006, "code-dom: \(url.path) is not UTF-8")
        }
        return try read(lisp: text, path: path ?? url.lastPathComponent)
    }

    /// The canonical XML alone — what the CL oracle is compared against,
    /// without the scaffold load.
    static func canonicalXML(lisp text: String, path: String?) -> String {
        let parsed = SourceParser.parse(Array(text.unicodeScalars))
        let file = Builder(source: parsed).fileNode(path: path)
        var projection = Projection(source: parsed)
        projection.project(file)
        return CodeDOMXML(projection: projection).render(file)
    }
}
