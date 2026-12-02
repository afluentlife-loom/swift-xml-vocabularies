import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: function items against typed function tests — inline
/// functions by their declared signatures, maps and arrays by their
/// values (XPath 3.1 §2.5.6.2), map and array subtyping; and function
/// coercion, which asks only the arity of an inline function (10 QT3
/// cases).
final class FunctionTypeMatchingTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
    }

    func testMapsAndArraysMatchByTheirValues() throws {
        XCTAssertEqual(try string("map{1: 'A', 'x': 'B'} instance of function(xs:integer) as xs:string?"), "true")
        XCTAssertEqual(try string("map{1: 'A', 'x': 'B'} instance of function(xs:integer) as xs:string"), "false")
        XCTAssertEqual(try string("map{} instance of function(xs:integer) as empty-sequence()"), "true")
        XCTAssertEqual(try string("['a', 'b'] instance of function(xs:integer) as xs:string"), "true")
        XCTAssertEqual(try string("['a', 1] instance of function(xs:integer) as xs:string"), "false")
    }

    func testAnInlineFunctionCarriesItsSignature() throws {
        let mapParameter = SequenceType(.map(key: "integer", value: SequenceType(.atomic("string"))))
        let function = XPathEvaluator.inlineFunction(
            [XPathIR.InlineParameter(name: "m", type: mapParameter)],
            result: SequenceType(.atomic("integer")), captured: XPathEnvironment(), body: { _ in [] })
        let space = FunctionSpace.builtins
        let wantsAnyMap = SequenceType(.function(.typed(parameters: [SequenceType(.map(key: nil, value: nil))],
                                                        result: SequenceType(.atomic("integer")))))
        let wantsItsOwn = SequenceType(.function(.typed(parameters: [mapParameter],
                                                        result: SequenceType(.atomic("decimal")))))
        XCTAssertFalse(wantsAnyMap.matches(function, in: space))   // map(*) is not a map(xs:integer, xs:string)
        XCTAssertTrue(wantsItsOwn.matches(function, in: space))
        // …and function coercion asks only its arity.
        XCTAssertNoThrow(try Coercion.convert(function, to: wantsAnyMap, function: QName(localName: "f"),
                                              position: 1, in: space))
    }
}
