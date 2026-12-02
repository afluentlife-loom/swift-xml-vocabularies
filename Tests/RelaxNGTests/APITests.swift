import XCTest
import XDM
import RelaxNG

/// The public surface: compile from text, validate, the typed error.
final class APITests: XCTestCase {

    let schema = """
        <element name="order" xmlns="http://relaxng.org/ns/structure/1.0"
                 datatypeLibrary="http://www.w3.org/2001/XMLSchema-datatypes">
          <attribute name="id"><data type="NCName"/></attribute>
          <oneOrMore>
            <element name="item">
              <attribute name="qty"><data type="positiveInteger"/></attribute>
              <optional><attribute name="tags"><data type="NMTOKENS"/></attribute></optional>
              <text/>
            </element>
          </oneOrMore>
        </element>
        """

    func testAValidDocument() throws {
        let s = try RelaxNGSchema(string: schema)
        let doc = try XMLLoader.load(string: #"<order id="o1"><item qty="2" tags="a b">pen</item><item qty="1"/></order>"#)
        XCTAssertTrue(s.isValid(doc))
    }

    func testTheFirstErrorIsLocatedAndNamesItsSection() throws {
        let s = try RelaxNGSchema(string: schema)
        let doc = try XMLLoader.load(string: #"<order id="o1"><item qty="2"/><item qty="0"/></order>"#)
        guard case .invalid(let e) = s.validate(doc) else { return XCTFail("expected invalid") }
        XCTAssertEqual(e.step, .attribute)
        XCTAssertEqual(e.location, "/order[1]/item[2]/@qty")
        XCTAssertEqual(e.section, "6.2.7")

        let missing = try XMLLoader.load(string: #"<order><item qty="2"/></order>"#)
        guard case .invalid(let m) = s.validate(missing) else { return XCTFail("expected invalid") }
        XCTAssertEqual(m.step, .missingAttribute)
        XCTAssertEqual(m.location, "/order[1]")

        let wrong = try XMLLoader.load(string: #"<order id="o"><thing/></order>"#)
        guard case .invalid(let w) = s.validate(wrong) else { return XCTFail("expected invalid") }
        XCTAssertEqual(w.step, .startTag)
        XCTAssertEqual(w.location, "/order[1]/thing[1]")

        let empty = try XMLLoader.load(string: #"<order id="o"/>"#)
        guard case .invalid(let x) = s.validate(empty) else { return XCTFail("expected invalid") }
        XCTAssertEqual(x.step, .endTag)
    }

    func testAnIncorrectSchemaNamesItsSection() {
        XCTAssertThrowsError(try RelaxNGSchema(string: #"""
            <grammar xmlns="http://relaxng.org/ns/structure/1.0">
              <start><ref name="a"/></start>
              <define name="a"><ref name="a"/></define>
            </grammar>
            """#)) { error in
            XCTAssertEqual((error as? RelaxNGSchemaError)?.section, "4.19")
        }
    }

    func testTheCompactSyntaxMeansWhatTheXMLSyntaxMeans() throws {
        let compact = try RelaxNGSchema(compact: """
            datatypes xsd = "http://www.w3.org/2001/XMLSchema-datatypes"
            start = element order {
              attribute id { xsd:NCName },
              element item { attribute qty { xsd:positiveInteger },
                             attribute tags { xsd:NMTOKENS }?, text }+
            }
            """)
        let xml = try RelaxNGSchema(string: schema)
        for doc in [#"<order id="o1"><item qty="2" tags="a b">pen</item></order>"#,
                    #"<order id="o1"><item qty="0"/></order>"#, #"<order/>"#] {
            let d = try XMLLoader.load(string: doc)
            XCTAssertEqual(compact.isValid(d), xml.isValid(d), doc)
        }
        XCTAssertThrowsError(try RelaxNGSchema(compact: "element a { text, empty & text }")) { error in
            XCTAssertEqual((error as? RelaxNGSchemaError)?.section, "compact 2")
        }
    }

    /// The README's example, verbatim.
    func testTheReadmeExample() throws {
        let schema = try RelaxNGSchema(compact: """
            datatypes xsd = "http://www.w3.org/2001/XMLSchema-datatypes"
            start = element order { attribute id { xsd:NCName }, element item { xsd:positiveInteger }+ }
            """)
        let doc = try XMLLoader.load(string: #"<order id="o"><item>3</item><item>0</item></order>"#)
        guard case .invalid(let e) = schema.validate(doc) else { return XCTFail("expected invalid") }
        XCTAssertEqual("\(e.location)  \(e.step)  \(e.section)  \(e.message)",
                       #"/order[1]/item[2]  text  6.2.8  text "0" is not allowed in item or is not a valid value"#)
    }

    func testOneSchemaValidatesFromManyThreads() throws {
        let s = try RelaxNGSchema(string: schema)
        DispatchQueue.concurrentPerform(iterations: 8) { i in
            let doc = try! XMLLoader.load(string: #"<order id="o\#(i)"><item qty="\#(i + 1)"/></order>"#)
            XCTAssertTrue(s.isValid(doc))
        }
    }
}
