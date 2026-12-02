import XCTest
import XDM
import XPath
import CodeDOM   // NOT @testable: the public door must be enough

/// The reader on inline text: what it must never do (evaluate), and what
/// it keeps as written.
final class ReaderTests: XCTestCase {

    /// A Lisp comment may hold `--`, which XML 1.0 does not allow in a
    /// comment; the code DOM keeps it verbatim and the scaffold scanner
    /// takes it. 2,345 comments of the engine census hold one, so a port of
    /// the CL scanner's `--' refusal (engine 3e1fc1d0) must not reach this
    /// load path — this test is the tripwire.
    func testCommentHoldingDoubleHyphenLoads() throws {
        let doc = try CodeDocument.read(lisp: ";;; ---- section --\n(defun f () 1) ; -- x -\n")
        // both are the defun's: owned leading and trailing trivia
        XCTAssertEqual(try doc.document.query("/file/defun/comment()").map(\.string),
                       [";;; ---- section --", "; -- x -"])
    }

    /// Nothing is evaluated: #. stays a read-eval element, and BOTH
    /// branches of a feature expression stay, whatever the features.
    func testNothingIsEvaluated() throws {
        let doc = try CodeDocument.read(lisp: "(list #.(error \"boom\") #+no-such-feature (a) #-sbcl (b))")
        XCTAssertEqual(try doc.document.query("count(//read-eval/call[@name='ERROR'])").first?.double, 1)
        XCTAssertEqual(try doc.document.query("//feature/@expression").map(\.string),
                       ["no-such-feature", "sbcl"])
        XCTAssertEqual(try doc.document.query("//feature/call/@name").map(\.string), ["A", "B"])
    }

    /// Package prefixes stay as WRITTEN — there is no package system here,
    /// and the CL code DOM does not consult one either (builder.lisp
    /// WRITTEN-PACKAGE): @package is the prefix's text, absent for an
    /// unqualified, keyword or #: symbol; @name is the name after the
    /// reader's case conversion.
    func testPackagePrefixesAreKeptAsWritten() throws {
        let doc = try CodeDocument.read(lisp: "(list foo cl:car Pkg::Bar :key #:g |Mixed| (nav:node-p x))")
        XCTAssertEqual(try doc.document.query("//symbol/concat(@name, '|', string(@package))").map(\.string),
                       ["FOO|", "CAR|CL", "BAR|PKG", "G|", "Mixed|", "X|"])
        XCTAssertEqual(try doc.document.query("//call[@name='NODE-P']/@package").map(\.string), ["NAV"])
    }
}
