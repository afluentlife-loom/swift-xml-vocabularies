import XCTest
@testable import XPathDevice

/// The device engine's JSON (plan-0011 S2): the shapes the Kotlin
/// wrapper reads and the oracle compares.
final class XPathDeviceTests: XCTestCase {
    let address = #"<address><country>Australia</country><code>AU</code><name>Ann</name><rural>false</rural></address>"#
    let countries = #"<countries><country code="AU" name="Australia"/><country code="JP" name="日本"/></countries>"#

    func run(_ expression: String, context: String? = nil,
             variables: [String: DeviceValue]? = nil, instances: Bool = true) -> DeviceAnswer {
        DeviceEngine().run(DeviceCase(
            id: "t", expression: expression,
            instances: instances ? [DeviceInstance(id: "address", xml: address),
                                    DeviceInstance(id: "countries", xml: countries)] : [],
            context: context, variables: variables))
    }

    func testInstanceAnswersTheRootElementOfTheNamedOrDefaultInstance() {
        XCTAssertEqual(run("string(instance('countries')/country[@code = instance('address')/code]/@name)").result,
                       [DeviceItem(type: "xs:string", value: "Australia")])
        XCTAssertEqual(run("local-name(instance())").result, [DeviceItem(type: "xs:string", value: "address")])
        XCTAssertEqual(run("count(instance('nowhere'))").result, [DeviceItem(type: "xs:integer", value: "0")])
    }

    func testTheContextPathSelectsTheContextNode() {
        XCTAssertEqual(run("../code != ''", context: "/address/name").result,
                       [DeviceItem(type: "xs:boolean", value: "true")])
        XCTAssertEqual(run("name(.)").result, [DeviceItem(type: "xs:string", value: "address")])
        XCTAssertEqual(run("1", context: "/address/*").error?.code, "bridge")
    }

    func testItemsCarryTypeNameAndValue() {
        XCTAssertEqual(run("instance('countries')/country[2]/@name").result,
                       [DeviceItem(type: "attribute()", name: "name", value: "日本")])
        XCTAssertEqual(run("data(instance()/name), 1e20, xs:byte(3)").result,
                       [DeviceItem(type: "xs:untypedAtomic", value: "Ann"),
                        DeviceItem(type: "xs:double", value: "1.0E20"),
                        DeviceItem(type: "xs:byte", value: "3")])
    }

    func testErrorsCarryTheirCodes() {
        let parse = run("1 +").error
        XCTAssertEqual(parse?.code, "XPST0003")
        XCTAssertEqual(parse?.line, 1)
        XCTAssertEqual(run("xs:integer('x')").error?.code, "FORG0001")
        XCTAssertEqual(run("nonesuch()").error?.code, "XPST0017")
    }

    func testVariablesAreBuiltByTheConstructorOfTheirType() {
        XCTAssertEqual(run("$v * 2", variables: ["v": DeviceValue(type: "xs:integer", value: "21")]).result,
                       [DeviceItem(type: "xs:integer", value: "42")])
        XCTAssertEqual(run("$v", variables: ["v": DeviceValue(type: "xs:integer", value: "x")]).error?.code,
                       "FORG0001")
    }

    func testHandlesAreReleased() {
        let engine = DeviceEngine()
        let model = engine.createModel(instancesJSON: "[]")
        XCTAssertEqual(model, #"{"model":1}"#)
        XCTAssertTrue(engine.compile(model: 1, expression: "1 + $x").contains(#""free":["x"]"#))
        engine.release(2)
        XCTAssertTrue(engine.evaluate(query: 2, context: nil, variablesJSON: nil).contains("no query 2"))
        engine.release(1)
        XCTAssertTrue(engine.compile(model: 1, expression: "1").contains("no model 1"))
    }
}
