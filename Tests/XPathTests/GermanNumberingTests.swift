import XCTest
import XDM
@testable import XPath

/// plan-0019 S4: German month and day names and numbers in words, which
/// the QT3 format-date-de1xx cells and format-integer-065 ask for; the
/// engine answered in English with the [Language: en] marker (13 cases).
final class GermanNumberingTests: XCTestCase {

    private func string(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined(separator: " ")
    }

    func testNames() throws {
        XCTAssertEqual(try string("format-date(xs:date('2024-03-04'), '[FNn] [D] [MNn] [Y]', 'de', (), ())"), "Montag 4 März 2024")
        XCTAssertEqual(try string("format-date(xs:date('2024-03-05'), '[FN,2-2] [MN,3-3]', 'de', (), ())"), "DI MÄR")
    }

    func testWords() {
        let de = German()
        XCTAssertEqual(de.words(21, ordinal: false, case: .lower), "einundzwanzig")
        XCTAssertEqual(de.words(1001, ordinal: false, case: .lower), "eintausendeins")
        XCTAssertEqual(de.words(20, ordinal: true, case: .title), "Zwanzigste")
        XCTAssertEqual(de.words(3, ordinal: true, case: .lower), "dritte")
        XCTAssertEqual(de.words(107, ordinal: true, case: .lower), "einhundertsiebte")
    }
}
