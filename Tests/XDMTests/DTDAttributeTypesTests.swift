import XCTest
@testable import XDM

/// Which attributes an internal DTD subset declares ID (XML 1.0 §3.3),
/// and the tree's dm:is-id that rests on it — issue #19 L4.
final class DTDAttributeTypesTests: XCTestCase {

    private func ids(_ subset: String) -> Set<String> {
        DTDAttributeTypes.idAttributes(in: Data("<!DOCTYPE r [\(subset)]><r/>".utf8))
    }

    func testEachAttDefIsReadPastItsTypeAndDefault() {
        XCTAssertEqual(ids("""
          <!ATTLIST a kind (x|y) "x" code NOTATION (n1|n2) #IMPLIED
                      note CDATA #FIXED 'has > and ID in it' key ID #REQUIRED>
        """), ["a key"])
    }

    func testTheFirstDeclarationOfAnAttributeBinds() {
        XCTAssertEqual(ids("<!ATTLIST a k CDATA #IMPLIED><!ATTLIST a k ID #IMPLIED>"), [])
        XCTAssertEqual(ids("<!ATTLIST a k ID #IMPLIED><!ATTLIST a k CDATA #IMPLIED>"), ["a k"])
    }

    func testCommentsAndOtherDeclarationsAreNotAttlists() {
        XCTAssertEqual(ids("""
          <!-- <!ATTLIST a fake ID #IMPLIED> --><!ELEMENT a ANY><?pi <!ATTLIST a pi ID #IMPLIED>?>
          <!ATTLIST p:a p:id ID #IMPLIED>
        """), ["p:a p:id"])
    }

    func testNoInternalSubsetIsNoIDs() {
        XCTAssertEqual(DTDAttributeTypes.idAttributes(in: Data("<!DOCTYPE r SYSTEM 'r.dtd'><r/>".utf8)), [])
        XCTAssertEqual(DTDAttributeTypes.idAttributes(in: Data("<r a='[x]'/>".utf8)), [])
    }

    func testTheLoaderMarksDeclaredIDsAndXMLID() throws {
        let document = try XMLLoader.load(string: """
          <!DOCTYPE r [ <!ATTLIST e id ID #REQUIRED> ]><r><e id="1" other="2"/><f id="3" xml:id="4"/></r>
          """)
        let elements = document.children[0].children
        let marked = elements.flatMap(\.attributes).filter(\.isID).map(\.stringValue)
        XCTAssertEqual(marked, ["1", "4"])
    }
}
