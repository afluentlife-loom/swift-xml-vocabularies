import XCTest
import XDM
import Schematron   // NOT @testable: the public door must be enough

/// The driver end to end, through the public API alone: compile, validate,
/// the typed report, phases, parameters, includes through the loader, and
/// each refusal naming its stage.
final class DriverTests: XCTestCase {

    private let schema = """
    <schema xmlns="http://purl.oclc.org/dsdl/schematron" queryBinding="xslt3" defaultPhase="all">
      <ns prefix="h" uri="urn:h"/>
      <param name="limit" value="2"/>
      <phase id="all"><active pattern="p1"/><active pattern="p2"/></phase>
      <phase id="one"><active pattern="p1"/></phase>
      <pattern id="p1">
        <rule context="h:item" role="item-rule">
          <assert test="@id" id="has-id" role="error" diagnostics="d">An item needs an id.</assert>
          <report test="count(../h:item) gt $limit" flag="many">More than <value-of select="$limit"/> items.</report>
        </rule>
      </pattern>
      <pattern id="p2">
        <rule context="h:list"><assert test="h:item">A list has items.</assert></rule>
      </pattern>
      <diagnostics><diagnostic id="d">Add @id to <name/>.</diagnostic></diagnostics>
    </schema>
    """

    private func data(_ s: String) -> Data { Data(s.utf8) }

    func testFindingsWithTheirLocationsRolesAndText() throws {
        let compiled = try Schematron.compile(data: data(schema))
        let result = try compiled.validate(data: data("<list xmlns='urn:h'><item id='a'/><item/><item id='c'/></list>"))
        let report = result.report
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(report.activePatterns, ["p1", "p2"])
        XCTAssertEqual(report.firedRules, 4)
        XCTAssertEqual(report.failedAsserts.count, 1)
        let missing = try XCTUnwrap(report.failedAsserts.first)
        XCTAssertEqual(missing.location, "/Q{urn:h}list[1]/Q{urn:h}item[2]")
        XCTAssertEqual(missing.id, "has-id")
        XCTAssertEqual(missing.role, "error")
        XCTAssertEqual(missing.text, "An item needs an id.")
        XCTAssertEqual(missing.diagnostics.map(\.id), ["d"])
        XCTAssertEqual(missing.diagnostics.first?.text, "Add @id to item.")
        XCTAssertEqual(report.successfulReports.count, 3)
        XCTAssertEqual(report.successfulReports.first?.text, "More than 2 items.")
        XCTAssertEqual(report.successfulReports.first?.flag, "many")
        // the SVRL document itself
        let root = try XCTUnwrap(result.svrl.children.first { $0.nodeKind == .element })
        XCTAssertEqual(root.nodeName?.localName, "schematron-output")
        XCTAssertEqual(root.nodeName?.namespaceURI, "http://purl.oclc.org/dsdl/svrl")
    }

    func testAValidDocument() throws {
        let compiled = try Schematron.compile(data: data(schema))
        XCTAssertTrue(try compiled.validate(data: data("<list xmlns='urn:h'><item id='a'/></list>")).report.isValid)
    }

    func testAPhaseAndAParameterOverride() throws {
        let one = try Schematron.compile(data: data(schema), phase: "one")
        let empty = data("<list xmlns='urn:h'/>")
        XCTAssertTrue(try one.validate(data: empty).report.isValid, "p2 is not active in phase one")
        XCTAssertFalse(try Schematron.compile(data: data(schema)).validate(data: empty).report.isValid)
        let three = data("<list xmlns='urn:h'><item id='a'/><item id='b'/><item id='c'/></list>")
        XCTAssertEqual(try one.validate(data: three).report.successfulReports.count, 3)
        XCTAssertTrue(try one.validate(data: three, parameters: ["limit": [.atomic(.number(.integer(5)))]]).report.isValid)
    }

    func testAnIncludeThroughTheLoader() throws {
        let main = """
        <schema xmlns="http://purl.oclc.org/dsdl/schematron"><include href="lib.sch#p"/></schema>
        """
        let lib = """
        <lib xmlns="http://purl.oclc.org/dsdl/schematron"><pattern id="p"><rule context="r">\
        <assert test="false()">from the library</assert></rule></pattern></lib>
        """
        let compiled = try Schematron.compile(data: data(main), baseURI: "mem:/s/main.sch") { uri in
            guard uri == "mem:/s/lib.sch" else { throw XDMError(.FODC0002, uri) }
            return lib
        }
        XCTAssertEqual(try compiled.validate(data: data("<r/>")).report.findings.map(\.text), ["from the library"])
    }

    func testEachRefusalNamesItsStage() throws {
        func stage(_ body: () throws -> Void) -> SchematronStage? {
            do { try body(); return nil } catch let error as SchematronError { return error.stage } catch { return nil }
        }
        XCTAssertEqual(stage { _ = try Schematron.compile(data: data("<schema xmlns='http://purl.oclc.org/dsdl/schematron'><include href='nowhere.sch'/></schema>"), baseURI: "file:///nonexistent/s.sch") }, .include)
        XCTAssertEqual(stage { _ = try Schematron.compile(data: data("<schema xmlns='http://purl.oclc.org/dsdl/schematron'><pattern is-a='missing'/></schema>")) }, .expand)
        XCTAssertEqual(stage { _ = try Schematron.compile(data: data(schema), phase: "nope") }, .compile)
        XCTAssertEqual(stage { _ = try Schematron.compile(data: data("<schema xmlns='http://purl.oclc.org/dsdl/schematron'><pattern><rule context='r'><assert test='1 +'/></rule></pattern></schema>")) }, .generated)
        let compiled = try Schematron.compile(data: data("<schema xmlns='http://purl.oclc.org/dsdl/schematron'><pattern><rule context='r'><assert test='1 div xs:integer(0)'/></rule></pattern></schema>"))
        XCTAssertEqual(stage { _ = try compiled.validate(data: data("<r/>")) }, .run)
    }

    func testTheCacheCompilesOncePerSchemaAndPhase() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sch-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.sch")
        try data(schema).write(to: url)
        let cache = SchematronCache()
        let a = try cache.schema(contentsOf: url)
        XCTAssertTrue(a === (try cache.schema(contentsOf: url)))
        XCTAssertFalse(a === (try cache.schema(contentsOf: url, phase: "one")))
        try data(schema.replacingOccurrences(of: "value=\"2\"", with: "value=\"9\"")).write(to: url)
        XCTAssertFalse(a === (try cache.schema(contentsOf: url)), "an edited schema compiles again")
    }
}
