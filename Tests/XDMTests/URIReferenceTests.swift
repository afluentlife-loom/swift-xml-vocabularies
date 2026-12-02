import XCTest
@testable import XDM

/// `URIReference`, the package's one RFC 3986 §5.2 resolver. The
/// table is §5.4's own: every normal and abnormal example, against
/// the RFC's base `http://a/b/c/d;p?q`.
final class URIReferenceTests: XCTestCase {

    private let base = "http://a/b/c/d;p?q"

    func testRFC3986NormalExamples() {
        let normal: [(String, String)] = [
            ("g:h", "g:h"), ("g", "http://a/b/c/g"), ("./g", "http://a/b/c/g"),
            ("g/", "http://a/b/c/g/"), ("/g", "http://a/g"), ("//g", "http://g"),
            ("?y", "http://a/b/c/d;p?y"), ("g?y", "http://a/b/c/g?y"),
            ("#s", "http://a/b/c/d;p?q#s"), ("g#s", "http://a/b/c/g#s"),
            ("g?y#s", "http://a/b/c/g?y#s"), (";x", "http://a/b/c/;x"),
            ("g;x", "http://a/b/c/g;x"), ("g;x?y#s", "http://a/b/c/g;x?y#s"),
            ("", "http://a/b/c/d;p?q"), (".", "http://a/b/c/"), ("./", "http://a/b/c/"),
            ("..", "http://a/b/"), ("../", "http://a/b/"), ("../g", "http://a/b/g"),
            ("../..", "http://a/"), ("../../", "http://a/"), ("../../g", "http://a/g"),
        ]
        for (reference, expected) in normal {
            XCTAssertEqual(URIReference.resolve(reference, against: base), expected, reference)
        }
    }

    func testRFC3986AbnormalExamples() {
        let abnormal: [(String, String)] = [
            ("../../../g", "http://a/g"), ("../../../../g", "http://a/g"),
            ("/./g", "http://a/g"), ("/../g", "http://a/g"),
            ("g.", "http://a/b/c/g."), (".g", "http://a/b/c/.g"),
            ("g..", "http://a/b/c/g.."), ("..g", "http://a/b/c/..g"),
            ("./../g", "http://a/b/g"), ("./g/.", "http://a/b/c/g/"),
            ("g/./h", "http://a/b/c/g/h"), ("g/../h", "http://a/b/c/h"),
            ("g;x=1/./y", "http://a/b/c/g;x=1/y"), ("g;x=1/../y", "http://a/b/c/y"),
            ("g?y/./x", "http://a/b/c/g?y/./x"), ("g?y/../x", "http://a/b/c/g?y/../x"),
            ("g#s/./x", "http://a/b/c/g#s/./x"), ("g#s/../x", "http://a/b/c/g#s/../x"),
            ("http:g", "http:g"),   // strict parser (§5.4.2)
        ]
        for (reference, expected) in abnormal {
            XCTAssertEqual(URIReference.resolve(reference, against: base), expected, reference)
        }
    }

    /// The defect: an absolute reference resolved as a relative path.
    func testAnAbsoluteFileURIIsTakenAsIs() {
        XCTAssertEqual(URIReference.resolve("file:///Users/x/lib.xsl",
                                            against: "/work/sico/main.xsl"),
                       "file:///Users/x/lib.xsl")
        XCTAssertEqual(URIReference.resolve("file:///Users/x/./a/../lib.xsl",
                                            against: "file:///work/sico/main.xsl"),
                       "file:///Users/x/lib.xsl")
    }

    func testAFileBaseKeepsItsEmptyAuthority() {
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "file:///work/sico/main.xsl"),
                       "file:///work/sico/lib.xsl")
        XCTAssertEqual(URIReference.resolve("../lib.xsl", against: "file:///work/sico/main.xsl"),
                       "file:///work/lib.xsl")
    }

    /// A "/" in the base's query or fragment is not a directory.
    func testTheBaseQueryAndFragmentTakeNoPart() {
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "http://e.com/s/main.xsl?v=a/b#f/g"),
                       "http://e.com/s/lib.xsl")
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "s/main.xsl#x/y"), "s/lib.xsl")
    }

    /// Plain-path bases (no scheme): the string-only callers.
    func testPlainPathBases() {
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "a/b/main.xsl"), "a/b/lib.xsl")
        XCTAssertEqual(URIReference.resolve("../lib.xsl", against: "a/b/main.xsl"), "a/lib.xsl")
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "/a/main.xsl"), "/a/lib.xsl")
        XCTAssertEqual(URIReference.resolve("/x/lib.xsl", against: "a/main.xsl"), "/x/lib.xsl")
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: "main.xsl"), "lib.xsl")
        XCTAssertEqual(URIReference.resolve("lib.xsl", against: ""), "lib.xsl")
    }

    func testOnlyASyntacticSchemeIsOne() {
        XCTAssertTrue(URIReference.hasScheme("file:///x"))
        XCTAssertTrue(URIReference.hasScheme("urn:x"))
        XCTAssertFalse(URIReference.hasScheme("my file:x"))
        XCTAssertFalse(URIReference.hasScheme("1x:y"))
        XCTAssertFalse(URIReference.hasScheme(":x"))
        XCTAssertEqual(URIReference.resolve("my file:x", against: "a/b.xsl"), "a/my file:x")
    }
}
