import XCTest
@testable import XQueryParser

/// cl plan-0347 (decision 572): a module that declares version "4.0" is
/// read under 4.0 (reader.lisp DECLARED-VERSION-OF-TEXT), and here that
/// means the draft's Axis (spec:xquery-40#axes “Axes”) — the four -or-self
/// axes, `item' and the namespace axis (`XQuery supports the namespace
/// axis'), with the abbreviated `namespace-node()' step defaulting to it
/// (spec:xquery-40#abbrev). Until cl plan-0347 Mode.xquery refused each of
/// them under any declaration (cl plan-0345 R3). Each cell's wire is the CL
/// reader's (cl plan-0347/s1-oracle.tsv, `xquery-4.0'); under 3.1 each stays
/// refused.
final class XQuery40Axes0347Tests: XCTestCase {
    static let cells: [(String, String)] = [
        ("following-or-self::a[1]",
         #"{"h":"filter","a":[{"h":"union","a":[{"h":"self","a":[{"h":"name","a":["a"],"uri":""}]},{"h":"following","a":[{"h":"name","a":["a"],"uri":""}]}]},{"h":"integer","a":[1]}]}"#),
        ("preceding-sibling-or-self::a[1]",
         #"{"h":"path","a":[{"h":"filter","a":[{"h":"call","ns":"","uri":"http://www.w3.org/2005/xpath-functions","name":"reverse","a":[{"h":"union","a":[{"h":"self","a":[{"h":"name","a":["a"],"uri":""}]},{"h":"preceding-sibling","a":[{"h":"name","a":["a"],"uri":""}]}]}]},{"h":"integer","a":[1]}]},{"h":"context-item","a":[]}]}"#),
        ("item::a", #"{"h":"item","a":[{"h":"literal","a":["a"]}]}"#),
        ("item :: a", #"{"h":"item","a":[{"h":"literal","a":["a"]}]}"#),
        ("namespace::a", #"{"h":"namespace","a":[{"h":"name","a":["a"],"uri":""}]}"#),
        ("namespace-node()", #"{"h":"namespace","a":[{"h":"kind-test","a":[{"h":"namespace-node","a":[]}]}]}"#),
    ]

    /// TEXT's module body as the export writes it, or the reader's code.
    static func wire(_ text: String) -> String {
        do {
            let (ir, bindings) = try XQueryReader.read(text, mode: .xquery)
            let statics = Statics(namespaces: bindings + xqueryPredeclaredNamespaces + implicitNamespaces,
                                  defaultElementNamespace: "")
            var w = ""
            (try statics.moduleJSON(ir).body ?? .null).write(to: &w)
            return w
        } catch let e as ReadError {
            return e.code
        } catch {
            return "\(error)"
        }
    }

    func testTheAxesAreReadUnderADeclared40() {
        for (text, want) in Self.cells {
            XCTAssertEqual(Self.wire("xquery version \"4.0\"; " + text), want, text)
        }
    }

    func testUnder31TheyStayRefused() {
        for (text, _) in Self.cells {
            let want = text == "namespace-node()" ? "XQST0134" : "XPST0003"
            XCTAssertEqual(Self.wire(text), want, text)
            XCTAssertEqual(Self.wire("xquery version \"3.1\"; " + text), want, text)
        }
        XCTAssertEqual(Self.wire("xquery version \"4.0\"; following-or-self : : a"), "XPST0003")
    }
}
