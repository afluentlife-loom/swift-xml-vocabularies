import XCTest
import XDM
@testable import XSLT

/// The scene frame contract (cl-xml-vocabularies docs/backlog/xforms-scene.xhtml
/// §4, cl plan-0250): what a thin native player reads. Each golden frame is
/// parsed by this package and serialized back, and must come back byte for
/// byte — through both of XDM's parsers: XMLLoader's tree, and the scaffold
/// read as the canonical piece document (`xpd`'s path). cl plan-0238 runs
/// these on macOS and on an iPad simulator.
final class SceneFrameTests: XCTestCase {

    // computed, as `doors': neither type is Sendable (cl plan-0301)
    static var parameters: SerializationParameters { SerializationParameters(omitXMLDeclaration: true) }

    /// FRAME parsed into a tree and serialized.
    static func throughTree(_ frame: String) throws -> String {
        try Serializer.serialize(try XMLLoader.load(string: frame), parameters: parameters)
    }

    /// FRAME scanned, written as canonical piece bytes, read back and serialized.
    static func throughPieces(_ frame: String) throws -> String {
        let document = try ScaffoldLoader.load(string: frame)
        let root = try CanonicalPiece.read(CanonicalPiece.write(document.root))
        return try Serializer.serialize(root, parameters: parameters)
    }

    static var doors: [(String, (String) throws -> String)] { [("tree", throughTree), ("pieces", throughPieces)] }

    static func goldenFrames() throws -> [String] {
        let directory = try XCTUnwrap(Bundle.module.url(forResource: "scene-frames", withExtension: nil))
        let text = try String(contentsOf: directory.appendingPathComponent("golden-frames.txt"), encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// Every golden frame, both doors: 22 of 22 each.
    func testGoldenFramesComeBackByteForByte() throws {
        let frames = try Self.goldenFrames()
        XCTAssertEqual(frames.count, 22)
        for (door, roundTrip) in Self.doors {
            var equal = 0
            for (line, frame) in frames.enumerated() {
                let back = try roundTrip(frame)
                if Array(back.utf8) == Array(frame.utf8) { equal += 1 }
                else { XCTFail("\(door): frame \(line + 1) came back as \(back)") }
            }
            print("scene frames, \(door): \(equal) / \(frames.count) byte-identical")
        }
    }

    static let root = #"<frame xmlns="http://afluentlife.com/ns/ui-scene" xmlns:s="http://afluentlife.com/ns/ui-scene" xmlns:svg="http://www.w3.org/2000/svg" revision="1">"#

    /// §4.3's escaping rules, which no golden frame exercises: in attribute
    /// values &, <, >, " and tab, newline and carriage return as &#9;
    /// &#10; &#13;; in text &, <, > and carriage return.
    func testTheEscapingRulesComeBackByteForByte() throws {
        let cells = [
            #"<set id="a" name="title" value="a&amp;b&lt;c&gt;d&quot;e'f"/>"#,
            #"<set id="a" name="title" value="x&#9;y&#10;z&#13;w"/>"#,
            #"<content id="a~t">a&amp;b&lt;c&gt;d&#13;e"f'g</content>"#,
            #"<insert parent="scene"><svg:g class="valid" s:id="a" s:key="a"/></insert>"#,
        ]
        for (door, roundTrip) in Self.doors {
            for cell in cells {
                let frame = Self.root + cell + "</frame>"
                XCTAssertEqual(try roundTrip(frame), frame, door)
            }
        }
    }

    /// The one class where §4.3 and the XML output method part: §4.3 lists
    /// no reference for NEL (U+85) or LINE SEPARATOR (U+2028), so a frame
    /// carries them raw, and Serialization 3.1 §5 makes the serializer write
    /// them as references. A player that parses is unaffected — both read
    /// back as the same characters — but this serializer cannot reproduce
    /// such a frame's bytes.
    func testNELAndLineSeparatorAreWrittenAsReferences() throws {
        let frame = Self.root + "<content id=\"a~t\">x\u{85}y\u{2028}z</content></frame>"
        for (door, roundTrip) in Self.doors {
            let back = try roundTrip(frame)
            XCTAssertEqual(back, Self.root + "<content id=\"a~t\">x&#133;y&#8232;z</content></frame>", door)
            XCTAssertEqual(try XMLLoader.load(string: back).stringValue,
                           try XMLLoader.load(string: frame).stringValue, door)
        }
    }
}
