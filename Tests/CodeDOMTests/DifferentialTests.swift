import XCTest
import XDM
import XPath
import CodeDOM   // NOT @testable: the public door must be enough

/// The committed sample (Resources/code-dom-sample), its manifest the
/// census.tsv tools/code-dom-oracle.sh writes in each tree.
enum Sample {
    static let root = Bundle.module.url(forResource: "code-dom-sample", withExtension: nil)!

    /// (tree directory, census path) for every sample file.
    static func files(_ tree: String) throws -> [(URL, String)] {
        let dir = root.appendingPathComponent(tree)
        let census = try String(contentsOf: dir.appendingPathComponent("census.tsv"), encoding: .utf8)
        return census.split(separator: "\n").dropFirst().map {
            (dir, String($0.split(separator: "\t", omittingEmptySubsequences: false)[0]))
        }
    }

    static func read(_ dir: URL, _ path: String) throws -> CodeDocument {
        try CodeDocument.read(contentsOf: dir.appendingPathComponent(path), path: path)
    }
}

final class DifferentialTests: XCTestCase {

    /// S3: every sample file's XML is the CL oracle's, byte for byte.
    func testSampleIsByteIdenticalToTheCLOracle() throws {
        let library = try Sample.files("library"), synthetic = try Sample.files("synthetic")
        // enumerate before quantifying: the 7 library files and the 7
        // synthetic ones, so an empty or truncated sample cannot pass
        XCTAssertEqual(library.count, 7)
        XCTAssertEqual(synthetic.count, 7)
        for (dir, path) in library + synthetic {
            let expected = try String(contentsOf: dir.appendingPathComponent(path + ".xml"), encoding: .utf8)
            let got = try Sample.read(dir, path)
            XCTAssertTrue(got.xml == expected, "\(dir.lastPathComponent)/\(path) differs from the CL oracle")
        }
    }

    /// THE LAW, read back through the SCAFFOLD (not the XML string): the
    /// text and comment nodes of the loaded document, in document order,
    /// are the file's text — control characters and `--` in comments
    /// included. ONE loss, pinned: a CR inside a comment (a `;` comment of
    /// a CRLF file runs to the LF, so it ends in CR) has no escape in XML,
    /// and the scanner's end-of-line handling (XML 1.0 §2.11) makes it LF.
    /// The XML string is exact; only its load loses it. 0 of the 615
    /// census files have one; the synthetic crlf.lisp does.
    func testTextAndCommentNodesConcatenateToTheFile() throws {
        var crBecameLF: [String] = []
        for (dir, path) in try Sample.files("library") + Sample.files("synthetic") {
            let source = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            let doc = try Sample.read(dir, path)
            var out = ""
            func walk(_ n: any XDMNode) {
                switch n.nodeKind {
                case .text, .comment: out += n.stringValue
                default: n.children.forEach(walk)
                }
            }
            walk(doc.document.root)
            let a = Array(source.unicodeScalars), b = Array(out.unicodeScalars)
            XCTAssertEqual(a.count, b.count, "\(path): the scaffold's text is not the file")
            let differing = zip(a, b).filter { $0 != $1 }
            XCTAssertTrue(differing.allSatisfy { $0 == ("\r", "\n") }, "\(path): the scaffold's text is not the file")
            if !differing.isEmpty { crBecameLF.append(path) }
        }
        XCTAssertEqual(crBecameLF, ["src/crlf.lisp"])
    }

    /// What the differential COVERS: each construct of the reader, and the
    /// query that finds it in a file's code DOM. The sample is written for
    /// the purpose (library/ and synthetic/), so nothing guarantees by
    /// accident that a construct is in it — this list is the guarantee.
    /// It holds every element shape the earlier sample (21 engine files)
    /// held, plus the lexical constructs by name.
    static let constructs: [(String, String)] = [
        ("feature expression #+", "//feature[@polarity='+']"),
        ("feature expression #-", "//feature[@polarity='-']"),
        ("compound feature expression", "//feature[starts-with(@expression, '(')]"),
        ("block comment #| |#", "//comment()[starts-with(., '#|')]"),
        ("nested block comment", "//comment()[starts-with(., '#|')][contains(substring(., 3), '#|')]"),
        ("; comment", "//comment()[starts-with(., ';')]"),
        ("read-eval #.", "//read-eval"),
        ("string", "//string"),
        ("string with escapes", "//string[string(.) != concat('\"', @value, '\"')]"),
        ("multi-line string", "//string[contains(@value, codepoints-to-string(10))]"),
        ("|…| symbol", "//symbol[contains(., '|')]"),
        ("\\-escaped symbol", "//symbol[contains(., '\\')]"),
        ("package-qualified symbol", "//symbol[@package]"),
        ("package-qualified call", "//call[@package]"),
        ("uninterned #:symbol", "//symbol[starts-with(., '#:')]"),
        ("keyword", "//keyword"),
        ("decimal integer", "//integer[matches(., '^[+-]?[0-9]+\\.?$')]"),
        ("binary #b", "//integer[matches(., '^#[bB]')]"),
        ("octal #o", "//integer[matches(., '^#[oO]')]"),
        ("hexadecimal #x", "//integer[matches(., '^#[xX]')]"),
        ("radix #nR", "//integer[matches(., '^#[0-9]+[rR]')]"),
        ("ratio", "//ratio"),
        ("float", "//float"),
        ("exponent markers", "//float[matches(., '[eEdDfFsSlL][+-]?[0-9]+$')]"),
        ("character", "//character"),
        ("named character", "//character[string-length(.) > 3]"),
        ("vector #(…)", "//vector"),
        ("other dispatch #P #S #C #nA #*", "//atom[starts-with(@value, '#')]"),
        ("label #n= / #n#", "//*[contains(text()[1], '#1=') or contains(., '#2#')]"),
        ("quote '", "//quote"),
        ("function #'", "//function-ref"),
        ("backquote `", "//backquote"),
        ("unquote ,", "//unquote"),
        ("unquote-splicing ,@", "//unquote-splicing"),
        ("dotted pair", "//list[text()[contains(., ' . ')]]"),
        ("docstring", "//docstring"),
        ("define-record", "//define-record"),
        ("define-record options", "//define-record/options"),
        ("case key: character", "//clause[starts-with(@key, '#\\')]"),
        ("case key: integer", "//clause[matches(@key, '^-?[0-9]+$')]"),
        ("case key: keyword", "//clause[matches(@key, '^:[^ ]+$')]"),
        ("case key: list", "//clause[contains(@key, ' ')]"),
        ("case key: qualified symbol", "//clause[matches(@key, '^[^:# ]+:')]"),
    ] + [
        // Every definer, special form and wrapper element the earlier
        // sample held, by element name.
        "defclass", "defconstant", "defgeneric", "define-condition", "defmacro",
        "defmethod", "defpackage", "defparameter", "defstruct", "deftype", "defun",
        "defvar", "and", "or", "case", "ecase", "typecase", "cond", "if", "when",
        "unless", "let", "let-star", "flet", "labels", "lambda", "progn", "loop",
        "dolist", "dotimes", "do-star", "destructuring-bind", "multiple-value-bind",
        "handler-case", "unwind-protect", "call", "list", "head", "params", "body",
        "bindings", "binding", "clause", "test", "then", "else", "keyform", "slots",
        "slot", "superclasses", "options",
    ].map { ($0, "//\($0)") }

    func testTheSampleHoldsEveryConstruct() throws {
        var missing: [String] = []
        var table: [String] = []
        let files = try Sample.files("library") + Sample.files("synthetic")
        let documents = try files.map { ("\($0.0.lastPathComponent)/\($0.1)", try Sample.read($0.0, $0.1)) }
        for (construct, query) in Self.constructs {
            let holders = try documents.filter {
                try $0.1.document.query("exists(\(query))").first?.bool ?? false
            }.map(\.0)
            if holders.isEmpty { missing.append(construct) }
            table.append("| \(construct) | \(holders.prefix(3).joined(separator: ", ")) |")
        }
        XCTAssertEqual(missing, [], "constructs the sample no longer holds")
        if ProcessInfo.processInfo.environment["CODEDOM_PRINT_COVERAGE"] != nil {
            print(table.joined(separator: "\n"))
        }
    }

    /// An `.asd` file is Lisp source and nothing more, as on the CL side.
    func testAsdIsLispSource() throws {
        let doc = try Sample.read(Sample.root.appendingPathComponent("library"), "tally.asd")
        XCTAssertGreaterThan(try doc.document.query("count(/file/call[@name='DEFSYSTEM'])").first?.double ?? 0, 10)
    }
}
