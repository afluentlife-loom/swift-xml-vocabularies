import XCTest
@testable import XDM

/// Namespaces in XML 1.0 §5, "Prefix Declared": a prefix other than xml
/// and xmlns must be declared — on an element name or an attribute name.
final class UndeclaredPrefixTests: XCTestCase {
    func testAnUndeclaredPrefixIsRefused() {
        for source in ["<p:r/>", "<r p:a='1'/>", "<r xmlns:p='urn:p'/><!-- -->".replacingOccurrences(of: "/><!-- -->", with: "><s/></r>").replacingOccurrences(of: "<s/>", with: "<q:s/>")] {
            XCTAssertThrowsError(try XMLLoader.load(string: source), source) { error in
                XCTAssertEqual((error as? XDMError)?.code, .FODC0006, "\(error)")
            }
        }
    }

    func testDeclaredAndBuiltInPrefixesLoad() throws {
        let document = try XMLLoader.load(string: "<p:r xmlns:p='urn:p' xml:lang='en'><p:s p:a='1'/></p:r>")
        let root = try XCTUnwrap(document.childNodes.first)
        XCTAssertEqual(root.nodeName?.namespaceURI, "urn:p")
    }
}
