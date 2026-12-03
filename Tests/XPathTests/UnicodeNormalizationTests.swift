import Foundation
import XCTest
@testable import XPath
@testable import XDM
import XQuery

/// fn:normalize-unicode (F&O 3.1 §5.4.6) over the run's `UnicodeDatabase`,
/// at the shipped 15.1.0 and the test-only 9.0.0.
final class UnicodeNormalizationTests: XCTestCase {
    let older = try! UnicodeDatabase.forVersion("9.0.0")

    private func codes(_ input: String, _ form: String?, _ unicode: UnicodeDatabase = .shipped) throws -> [UInt32] {
        var env = XPathEnvironment()
        env.unicode = unicode
        env.variables = ["in": [.atomic(.string(input))]]
        if let form { env.variables["form"] = [.atomic(.string(form))] }
        let call = form == nil ? "normalize-unicode($in)" : "normalize-unicode($in, $form)"
        let result = try XPathEvaluator.eval(try XPathParser.parse(call), env)
        return result.first.map { $0.stringValue.unicodeScalars.map(\.value) } ?? []
    }

    /// The W3C suite's normalize-unicode-006, -007 and -009, as their
    /// catalogue states them.
    func testTheSuitesCells() throws {
        let angstroms = "\u{C5}A\u{30A}\u{212B}"
        XCTAssertEqual(try codes(angstroms, "NFC"), [197, 197, 197])
        XCTAssertEqual(try codes(angstroms, "NFD"), [65, 778, 65, 778, 65, 778])
        XCTAssertEqual(try codes(angstroms, "NFKC"), [197, 197, 197])
        XCTAssertEqual(try codes(angstroms, "NFKD"), [65, 778, 65, 778, 65, 778])
        let affinity = "Affinity A\u{FB03}nity"
        let kept = affinity.unicodeScalars.map(\.value)
        XCTAssertEqual(try codes(affinity, "NFC"), kept)
        XCTAssertEqual(try codes(affinity, "NFD"), kept)
        XCTAssertEqual(try codes(affinity, "NFKC"), "Affinity Affinity".unicodeScalars.map(\.value))
        XCTAssertEqual(try codes("\u{1E0B}", "NFC"), [7691])
        XCTAssertEqual(try codes("d\u{307}", "NFC"), [7691])
        XCTAssertEqual(try codes("\u{1E0B}", "NFD"), [100, 775])
        XCTAssertEqual(try codes("\t\n\r", nil), [9, 10, 13])
    }

    /// The canonical ordering and composition rules, Hangul included.
    func testTheAlgorithm() throws {
        // reordered by class (dot below 220 before acute 230), then composed
        XCTAssertEqual(try codes("q\u{301}\u{323}", "NFD"), [0x71, 0x323, 0x301])
        XCTAssertEqual(try codes("a\u{323}\u{302}", "NFC"), [0x1EAD])         // ậ
        XCTAssertEqual(try codes("a\u{302}\u{323}", "NFC"), [0x1EAD])
        // not blocked by a lower class between: a + rafe (23) + acute
        XCTAssertEqual(try codes("a\u{5BF}\u{301}", "NFC"), [0xE1, 0x5BF])
        // blocked by an equal class between: e + double acute + acute
        XCTAssertEqual(try codes("e\u{30B}\u{301}", "NFC"), [0x65, 0x30B, 0x301])
        // blocked by a starter between: the acute joins the e
        XCTAssertEqual(try codes("ae\u{301}", "NFC"), [0x61, 0xE9])
        // a composite composes again: å + acute = ǻ
        XCTAssertEqual(try codes("a\u{30A}\u{301}", "NFC"), [0x1FB])
        // Hangul, both directions: 한 = ᄒ ᅡ ᆫ
        XCTAssertEqual(try codes("\u{D55C}", "NFD"), [0x1112, 0x1161, 0x11AB])
        XCTAssertEqual(try codes("\u{1112}\u{1161}\u{11AB}", "NFC"), [0xD55C])
        XCTAssertEqual(try codes("\u{1112}\u{1161}", "NFC"), [0xD558])
        // a listed exclusion decomposes and does not recompose
        XCTAssertEqual(try codes("\u{958}", "NFC"), [0x915, 0x93C])
        // a singleton: Ω (ohm) is Ω (omega)
        XCTAssertEqual(try codes("\u{2126}", "NFC"), [0x3A9])
        // compatibility only under K
        XCTAssertEqual(try codes("\u{FB01}", "NFC"), [0xFB01])
        XCTAssertEqual(try codes("\u{FB01}", "NFKD"), [0x66, 0x69])
        XCTAssertEqual(try codes("\u{1E9B}\u{323}", "NFKC"), [0x1E69])        // ẛ̣ -> ṩ
        XCTAssertEqual(try codes("\u{1E9B}\u{323}", "NFC"), [0x1E9B, 0x323])
    }

    /// F&O 3.1 §5.4.6: the effective form is upper-case(normalize-space(…));
    /// "" is no normalization; another is FOCH0003; FULLY-NORMALIZED
    /// prepends a space to a leading composing character.
    func testTheForms() throws {
        XCTAssertEqual(try codes("e\u{301}", " nfc "), [0xE9])
        XCTAssertEqual(try codes("e\u{301}", ""), [0x65, 0x301])
        XCTAssertEqual(try codes("", "NFD"), [])
        do {
            _ = try codes("a", "NFX")
            XCTFail("NFX accepted")
        } catch let error as XDMError {
            XCTAssertEqual(error.code.value, "FOCH0003")
        }
        XCTAssertEqual(try codes("\u{301}e", "FULLY-NORMALIZED"), [0x20, 0x301, 0x65])
        // U+0CD5 has class 0 but is the second of U+0CC0's mapping
        XCTAssertEqual(try codes("\u{CD5}", "fully-normalized"), [0x20, 0xCD5])
        XCTAssertEqual(try codes("e\u{301}", "FULLY-NORMALIZED"), [0xE9])
    }

    /// fn:codepoint-equal (F&O 3.1 §5.3.7), which the suite's
    /// normalize-unicode-008 compares the forms with: by code points, so
    /// two forms of one string are not equal.
    func testCodepointEqual() throws {
        func call(_ expression: String) throws -> XDMSequence {
            try XPathEvaluator.eval(try XPathParser.parse(expression), XPathEnvironment())
        }
        XCTAssertEqual(try call("codepoint-equal('abc', 'abc')").first?.stringValue, "true")
        XCTAssertEqual(try call("codepoint-equal(normalize-unicode('\u{E9}', 'NFD'), '\u{E9}')").first?.stringValue,
                       "false")
        XCTAssertEqual(try call("codepoint-equal(normalize-unicode('e\u{301}'), '\u{E9}')").first?.stringValue,
                       "true")
        XCTAssertTrue(try call("codepoint-equal((), 'a')").isEmpty)
    }

    /// One code, two versions: what 9.0.0 does not know it leaves alone.
    func testVersionsDifferWhereTheDataDoes() throws {
        // U+11938 DIVES AKURU VOWEL SIGN O (13.0) = U+11935 U+11930
        XCTAssertEqual(try codes("\u{11935}\u{11930}", "NFC"), [0x11938])
        XCTAssertEqual(try codes("\u{11935}\u{11930}", "NFC", older), [0x11935, 0x11930])
        XCTAssertEqual(try codes("\u{11938}", "NFD"), [0x11935, 0x11930])
        XCTAssertEqual(try codes("\u{11938}", "NFD", older), [0x11938])
        // U+0899 (14.0, class 220) reorders before an acute at 15.1.0 only
        XCTAssertEqual(try codes("a\u{301}\u{899}", "NFD"), [0x61, 0x899, 0x301])
        XCTAssertEqual(try codes("a\u{301}\u{899}", "NFD", older), [0x61, 0x301, 0x899])
        // and agree on what both know
        for database in [UnicodeDatabase.shipped, older] {
            XCTAssertEqual(try codes("\u{C5}\u{212B}", "NFD", database), [65, 778, 65, 778])
            XCTAssertEqual(try codes("\u{1112}\u{1161}\u{11AB}", "NFC", database), [0xD55C])
            XCTAssertEqual(try codes("\u{4E2D}\u{301}", "NFC", database), [0x4E2D, 0x301])
        }
    }

    /// A NormalizationTest.txt, every line, by its five-column invariants
    /// (UAX #15's NormalizationTest): skipped unless NORMALIZATION_TEST
    /// names one. The W3C suite's own is Unicode 4.1.0's
    /// (fn/normalize-unicode/NormalizationTest.txt); NORMALIZATION_TEST_VERSION
    /// =<version> runs it against that shipped version instead of the default.
    func testANormalizationTestFile() throws {
        guard let path = ProcessInfo.processInfo.environment["NORMALIZATION_TEST"] else {
            throw XCTSkip("set NORMALIZATION_TEST=<path to a NormalizationTest.txt>")
        }
        let unicode = try ProcessInfo.processInfo.environment["NORMALIZATION_TEST_VERSION"]
            .map { try UnicodeDatabase.forVersion($0) } ?? .shipped
        let run = Self.normalizationTest(try String(contentsOfFile: path, encoding: .utf8), unicode)
        print("NORMALIZATION-TEST \(path) at \(unicode.version): \(run.lines) lines, "
              + "\(run.unlisted) unlisted code points")
        for (form, lines) in run.failures.sorted(by: { $0.key < $1.key }) {
            print("NORMALIZATION-TEST \(form): \(lines.count) differ")
            for line in lines { print("NORMALIZATION-TEST   \(line)") }
        }
    }

    /// Every line of a NormalizationTest.txt by its five-column invariants,
    /// and (UAX #15, the file's Part 1 rule) every code point Part 1 does
    /// not list, which each form must leave as it is. Failures by form.
    /// The second half (about a million code points, four forms each) is the
    /// expensive one; `sweep: false` leaves it out.
    static func normalizationTest(_ text: String, _ unicode: UnicodeDatabase, sweep: Bool = true)
        -> (lines: Int, unlisted: Int, failures: [String: [String]]) {
        var lines = 0
        var failures: [String: [String]] = [:]
        var part: Substring = ""
        var partOne: Set<UInt32> = []
        // by SCALARS: Swift's String == is canonical equivalence, under
        // which every form of a string equals every other
        func gives(_ form: UnicodeNormalizer.Form, _ inputs: [String], _ expected: String) -> Bool {
            inputs.allSatisfy {
                Array(UnicodeNormalizer.normalize($0, form, unicode).unicodeScalars)
                    == Array(expected.unicodeScalars)
            }
        }
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line.hasPrefix("@") { part = line.prefix { $0 != " " && $0 != "#" }; continue }
            guard !line.hasPrefix("#") else { continue }
            let columns = line.split(separator: ";", omittingEmptySubsequences: false).prefix(5).map {
                $0.split(separator: " ").compactMap { UInt32($0, radix: 16) }
            }
            guard columns.count == 5 else { continue }
            let fields = columns.map(string)
            lines += 1
            if part == "@Part1", columns[0].count == 1 { partOne.insert(columns[0][0]) }
            let comment = line.split(separator: "#").last.map(String.init) ?? ""
            let (c1, c2, c3, c4, c5) = (fields[0], fields[1], fields[2], fields[3], fields[4])
            let checks: [(String, Bool)] = [
                ("NFC", gives(.nfc, [c1, c2, c3], c2) && gives(.nfc, [c4, c5], c4)),
                ("NFD", gives(.nfd, [c1, c2, c3], c3) && gives(.nfd, [c4, c5], c5)),
                ("NFKC", gives(.nfkc, fields, c4)),
                ("NFKD", gives(.nfkd, fields, c5)),
            ]
            for (form, holds) in checks where !holds {
                failures[form, default: []].append(String(line.prefix(80)) + " #" + comment.prefix(60))
            }
        }
        var unlisted = 0
        if sweep, !partOne.isEmpty {
            for code: UInt32 in 0...0x10FFFF where !(0xD800...0xDFFF).contains(code) && !partOne.contains(code) {
                unlisted += 1
                let one = string([code])
                for form in [UnicodeNormalizer.Form.nfc, .nfd, .nfkc, .nfkd] where !gives(form, [one], one) {
                    failures["\(form.rawValue) (unlisted)", default: []].append("U+" + String(code, radix: 16, uppercase: true))
                }
            }
        }
        return (lines, unlisted, failures)
    }

    /// plan-0065 S5: FULLY-NORMALIZED, an optional form in both F&O 3.1
    /// (§5.4.6: "If the effective value of $normalizationForm is
    /// FULLY-NORMALIZED, then the value returned by the function is the value
    /// of the argument in fully-normalized form") and F&O 4.0, which the CL
    /// engine supports in both (cl plan-0045 S5, plan-0057). Its two QT3
    /// cases, cbcl-fn-normalize-unicode-001 and -006, as the CL engine
    /// answers them in the fe8d5646 export (the universe's "expect"), through
    /// the product route in each version's function space, on the shipped
    /// 15.1.0 tables: U+09BE (BENGALI VOWEL SIGN AA) has class 0 and is the
    /// second of U+09CB's canonical mapping, so it is composing and gains
    /// the leading space.
    func testFullyNormalizedInBothVersions() throws {
        XCTAssertEqual(UnicodeDatabase.shipped.version.description, "15.1.0")
        XCTAssertTrue(UnicodeDatabase.shipped.isComposing(0x9BE))
        var env = XPathEnvironment()
        env.unicode = .shipped
        for language in [XPathLanguage.xpath31, .xpath40] {
            func run(_ text: String) throws -> [UInt32] {
                try XPathExpression.compile(text, language: language).evaluate(env)
                    .map(\.stringValue).joined().unicodeScalars.map(\.value)
            }
            XCTAssertEqual(try run(#"normalize-unicode("blah","FULLY-NORMALIZED")"#),
                           "blah".unicodeScalars.map(\.value), "\(language) -001")
            XCTAssertEqual(try run(#"normalize-unicode(codepoints-to-string(2494),"FULLY-NORMALIZED")"#),
                           [0x20, 0x9BE], "\(language) -006")
        }
    }
}

/// The scalars as a string.
private func string(_ codes: [UInt32]) -> String {
    String(String.UnicodeScalarView(codes.compactMap(Unicode.Scalar.init)))
}
