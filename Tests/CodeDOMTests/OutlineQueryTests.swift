import XCTest
import XPath
import CodeDOM   // NOT @testable: what an app can call

/// S4: the queries an OUTLINE view would ask of a file, over
/// library/src/reader.lisp of the sample (a file written for the
/// fixture, shaped like a real source file). Every answer pinned here is
/// the CL engine's own answer to the same XPath over its own code DOM
/// (cd:code-query on cd:file-document, engine 41df38e0, 2026-10-14) — so
/// the pin is two implementations agreeing, not Swift agreeing with itself.
final class OutlineQueryTests: XCTestCase {
    private func reader() throws -> XPathDocument {
        try Sample.read(Sample.root.appendingPathComponent("library"), "src/reader.lisp").document
    }

    /// 1. The outline: every top-level definition, its kind and name, in order.
    func testDefinitionsInOrder() throws {
        let got = try reader().query("/file/*[@name][not(self::call)]/concat(local-name(), ' ', @name)").map(\.string)
        XCTAssertEqual(got, [
            "define-condition TALLY-WARNING", "defun WARN-AT", "defvar *POSITION*",
            "defvar *LINE*", "defparameter *WORD-CONSTITUENTS*", "defconstant +TAB-WIDTH+",
            "defstruct TOKEN", "defstruct SCAN-STATE", "deftype TOKEN-KIND",
            "defun WORD-CHAR-P", "defun CHAR-KIND", "defun TAB-STOP", "defun WEIGHT",
            "defun LEVEL-NAME", "defun SCAN", "defun SCAN-LINES-OF", "defun SPLIT-KEY",
            "defun READ-SETTINGS", "defun SPAN-LENGTH", "defun COUNT-WORDS", "defun WIDEST",
            "defun EXPANDED-LENGTH", "defun READ-FILE-TEXT", "defun SCAN-FILE",
            "defgeneric DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE",
            "defmethod DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE",
            "defmethod DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE", "defmethod DESCRIBE-VALUE",
            "defun TYPE-LABEL", "defun ORIGIN-LABEL", "defun REPORT-LINE", "defun SUMMARISE",
            "defun SUMMARISE-FILE", "defun PROCESS-ALL"])
    }

    /// 2. Section headings: the file's own `;;; Title` comments between forms.
    func testSectionHeadings() throws {
        XCTAssertEqual(try reader().query("/file/comment()[matches(., '^;;; [A-Za-z]')]/string()").map(\.string), [
            ";;; Conditions and state",
            ";;; Classifying characters",
            ";;; Scanning",
            ";;; Describing values — one method per kind of thing"])
    }

    /// 3. A generic function's methods, by the class each specialises its
    ///    first parameter on — `(value cons)` reads as a call named VALUE,
    ///    and a qualifier (`:around`) does not move the parameters.
    func testMethodSpecialisers() throws {
        XCTAssertEqual(try reader().query(
            "/file/defmethod[@name='DESCRIBE-VALUE']/params/*[1]/symbol[1]/@name/string()").map(\.string),
            ["CONS", "SYMBOL", "NUMBER", "STRING", "CHARACTER", "TOKEN", "T", "SCAN-STATE"])
    }

    /// 4. A definition's docstring, for a hover.
    func testDocstring() throws {
        XCTAssertEqual(try reader().string("string(/file/defun[@name='SUMMARISE-FILE']/docstring/@value)"),
                       "SUMMARISE the file at PATH; NIL when it cannot be read.")
    }

    /// 5. The line a definition's head token is on, for jump-to: the text
    ///    and comments before it, in document order, ARE the file before it.
    func testDefinitionLine() throws {
        let q = """
            for $d in /file/defun[@name='SCAN'] return
              let $before := string-join($d/head/preceding::node()[self::text() or self::comment()]/string(), '')
              return 1 + string-length($before) - string-length(translate($before, codepoints-to-string(10), ''))
            """
        XCTAssertEqual(try reader().query(q).map(\.string), ["79"])
    }
}
