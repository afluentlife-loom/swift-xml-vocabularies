import XCTest
import XDM
@testable import XPath

/// plan-0019 S3: fn:random-number-generator (F&O 3.1 §16.6.1), declared
/// and not implemented until then (47 QT3 cases).
final class RandomNumberGeneratorTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment())
            .map(\.stringValue).joined(separator: " ")
    }

    func testTheMapAndItsNumbers() throws {
        XCTAssertEqual(try string("sort(map:keys(random-number-generator(1)))"), "next number permute")
        XCTAssertEqual(try string("let $r := random-number-generator(1)?number return $r ge 0 and $r lt 1"), "true")
        XCTAssertEqual(try string("random-number-generator(1)?next()?number instance of xs:double"), "true")
    }

    func testItIsDeterministicInItsSeed() throws {
        XCTAssertEqual(try string("random-number-generator('a')?number eq random-number-generator('a')?number"), "true")
        XCTAssertEqual(try string("random-number-generator()?number eq random-number-generator(())?number"), "true")
        XCTAssertEqual(try string("deep-equal(random-number-generator(0)?permute(1 to 100), random-number-generator(1)?permute(1 to 100))"), "false")
        XCTAssertEqual(try string("random-number-generator(0)?number eq random-number-generator(0)?next()?number"), "false")
    }

    func testPermuteIsAPermutation() throws {
        XCTAssertEqual(try string("sort(random-number-generator(7)?permute(1 to 20)) => string-join(',')"),
                       (1...20).map(String.init).joined(separator: ","))
        XCTAssertEqual(try string("count(random-number-generator(7)?permute(()))"), "0")
    }
}
