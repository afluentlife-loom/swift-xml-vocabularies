import XCTest
@testable import XDM

/// The canonical piece document (cl-xml-vocabularies
/// docs/canonical-piece-document.xhtml): the worked example of section 7
/// written LITERALLY, refusals, and the two stores writing one answer.
final class CanonicalPieceTests: XCTestCase {
    static func u32(_ values: [UInt32]) -> [UInt8] {
        values.flatMap { v in [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
    }

    /// `<a x="1">t</a>`, byte for byte as section 7 lays it out.
    static var workedExample: [UInt8] {
        let none = UInt32.max
        return CanonicalPiece.magic + u32([1, 11]) + Array("xdm-nodes/1".utf8)
            + u32([4, 2, 0, 2]) + u32([0, 0, 1]) + Array("a".utf8) + u32([0, 0, 1]) + Array("x".utf8)
            + u32([9, none, none, 0, 0, 1, 0, 0, 0, 0, 2, 1, 1, 0, 1, 3, 1, none, 1, 1])
            + Array("1t".utf8)
    }

    func testWorkedExample() throws {
        let doc = try ScaffoldLoader.load(string: #"<a x="1">t</a>"#)
        XCTAssertEqual(CanonicalPiece.write(doc.root), Self.workedExample)
        XCTAssertEqual(CanonicalPiece.write(try CanonicalPiece.read(Self.workedExample)), Self.workedExample)
    }

    func reason(_ bytes: [UInt8]) -> String {
        do {
            _ = try CanonicalPiece.decode(bytes)
            return "accepted"
        } catch let r as CanonicalPiece.Refusal {
            return r.reason
        } catch {
            return "raised \(error)"
        }
    }

    func testRefusals() {
        let good = Self.workedExample
        var magic = good
        magic[0] = 0
        XCTAssertEqual(reason(magic), "bad-magic")
        XCTAssertEqual(reason(good + [0]), "trailing-octets")
        XCTAssertEqual(reason(Array(good.dropLast())), "truncated")
        // The text record (the last of four, 20 octets each, before the
        // two content octets) relabelled an attribute: it has no name, and
        // names are judged before the tree (section 6's order).
        var unnamed = good
        unnamed[unnamed.count - 2 - 20] = 2
        XCTAssertEqual(reason(unnamed), "bad-name")
        // The attribute's value as ill-formed UTF-8.
        var utf8 = good
        utf8[utf8.count - 2] = 0xFF
        XCTAssertEqual(reason(utf8), "bad-utf8")
    }

    /// The scaffold, the piece document made from it, and the reader's own
    /// result write the same bytes.
    func testStoresAgree() throws {
        let xml = #"<r xmlns="urn:afl-pm-d" xmlns:p="urn:afl-pm-p"><p:e p:a="v" b="w"/>"#
            + #"<f xmlns=""><g xmlns:p="urn:afl-pm-p"/><h xmlns:q="urn:afl-pm-q" q:x="1"/></f>"#
            + #"<!--c--><?pi  data ?>x&amp;y<![CDATA[z]]></r>"#
        let scaffold = try ScaffoldLoader.load(string: xml)
        let bytes = CanonicalPiece.write(scaffold.root)
        XCTAssertEqual(CanonicalPiece.write(PieceDocument.editable(scaffold.root)), bytes)
        XCTAssertEqual(CanonicalPiece.write(try CanonicalPiece.read(bytes)), bytes)
    }

    // MARK: the parity leads (docs/parity-leads-afl-pm.md)

    /// The canonical bytes the scaffold writes for INPUT.
    static func canonical(_ input: [UInt8]) throws -> [UInt8] {
        let document = try ScaffoldLoader.load(bytes: input)
        return CanonicalPiece.write(document.root)
    }

    static func canonical(string input: String) throws -> [UInt8] { try canonical(Array(input.utf8)) }

    /// SPM1. XML 1.0 (Fifth Edition) §4.3.3: the byte order mark "is an
    /// encoding signature, not part of either the markup or the character
    /// data of the XML document". With it the document is the same
    /// document: no text node U+FEFF before the element.
    func testByteOrderMarkIsASignature() throws {
        let plain = #"<?xml version="1.0"?><a x="1">t</a>"#
        XCTAssertEqual(try Self.canonical([0xEF, 0xBB, 0xBF] + Array(plain.utf8)),
                       try Self.canonical(string: plain))
        XCTAssertEqual(try Self.canonical([0xEF, 0xBB, 0xBF] + Array("<a/>".utf8)),
                       try Self.canonical(string: "<a/>"))
        // Only at the start: U+FEFF inside the element is character data.
        let inside = try ScaffoldLoader.load(string: "<a>\u{FEFF}</a>")
        XCTAssertEqual(inside.root.stringValue, "\u{FEFF}")
    }

    /// SPM2. XDM 3.1 §6.7.3: "If the resulting Text Node consists entirely
    /// of whitespace and the [element content whitespace] property of the
    /// character information items used to construct this node are true,
    /// the content of the Text Node is the zero-length string" — and so no
    /// text node. Whitespace is element content whitespace where the
    /// element's declaration is element-only (XML 1.0 §2.10, §3.2.1).
    func testElementContentWhitespaceIsNotText() throws {
        let declared = """
            <!DOCTYPE d [
              <!ELEMENT d (e*)>
              <!ELEMENT e (#PCDATA)>
              <!ELEMENT m (#PCDATA | e)*>
            ]>
            <d>
              <e> x </e>
              <e/>
            </d>
            """
        XCTAssertEqual(try Self.canonical(string: declared),
                       try Self.canonical(string: "<d><e> x </e><e/></d>"))
        // Mixed content keeps its whitespace; so does an undeclared element.
        let mixed = "<!DOCTYPE m [<!ELEMENT m (#PCDATA | e)*>]><m> <e/> </m>"
        let m = try ScaffoldLoader.load(string: mixed)          // held: nodes borrow it
        XCTAssertEqual(m.root.children.first?.children.count, 3)
        let undeclared = "<!DOCTYPE u [<!ELEMENT d (e*)>]><u> <e/> </u>"
        let u = try ScaffoldLoader.load(string: undeclared)
        XCTAssertEqual(u.root.children.first?.children.count, 3)
    }

    /// The scan's answer for INPUT: its canonical bytes, or the refusal.
    static func outcome(_ input: String,
                        externalEntity: ((String) throws -> [UInt8])? = nil) -> String {
        do {
            let document = try ScaffoldLoader.load(bytes: Array(input.utf8), externalEntity: externalEntity)
            return "bytes \(CanonicalPiece.write(document.root))"
        } catch {
            return "refused"
        }
    }

    /// SPM3. XML 1.0 §5.1: a non-validating processor "MUST use the
    /// information in those declarations to ... include the replacement
    /// text of internal entities"; §4.4.2: the replacement text "is
    /// processed in place of the reference itself as though it were part
    /// of the document at the location the reference was recognized".
    func testInternalEntitiesAreIncluded() throws {
        let dtd = #"<!DOCTYPE d [<!ENTITY e "&#xE9;x"><!ENTITY m "<i>x</i>&amp;y&e;">"#
            + #"<!ENTITY long-entity-name "v"><!ENTITY lt "&#38;#60;">]>"#
        // Text: the reference's text joins the text around it.
        XCTAssertEqual(try Self.canonical(string: dtd + "<d>a&e;b</d>"),
                       try Self.canonical(string: "<d>a\u{E9}xb</d>"))
        // Markup: an element in the replacement text is an element.
        XCTAssertEqual(try Self.canonical(string: dtd + "<d>a&m;b</d>"),
                       try Self.canonical(string: "<d>a<i>x</i>&amp;y\u{E9}xb</d>"))
        // An attribute value: the replacement text, normalised (XML 1.0 §3.3.3).
        XCTAssertEqual(try Self.canonical(string: dtd + #"<d a="&e;&long-entity-name;&lt;"/>"#),
                       try Self.canonical(string: #"<d a="\#u{E9}xv&lt;"/>"#))
        // At the start of the document element's content and at its end.
        XCTAssertEqual(try Self.canonical(string: dtd + "<d>&m;</d>"),
                       try Self.canonical(string: "<d><i>x</i>&amp;y\u{E9}x</d>"))
    }

    /// Refusals the inclusion must make: XML 1.0 §4.3.2 (an entity's
    /// content is balanced), WFC: No Recursion, WFC: No < in Attribute
    /// Values, WFC: Parsed Entity, WFC: Entity Declared.
    func testEntityRefusals() {
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY u "<i>">]><d>&u;</i></d>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY u "</d><d>">]><d>&u;</d>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY r "x&r;">]><d>&r;</d>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY m "<i/>">]><d a="&m;"/>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!NOTATION n SYSTEM "n"><!ENTITY p SYSTEM "p.gif" NDATA n>]><d>&p;</d>"#),
                       "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY e "x">]><d>&f;</d>"#), "refused")
    }

    /// An external parsed entity is read through the loader's resolver
    /// (XML 1.0 §4.4.3, included), its text declaration not part of it
    /// (§4.3.1); without one, a reference to it is refused, never dropped.
    func testExternalEntityThroughTheResolver() throws {
        let doc = #"<!DOCTYPE d [<!ENTITY x SYSTEM "x.xml">]><d>&x;</d>"#
        let resolver: (String) throws -> [UInt8] = { id in
            XCTAssertEqual(id, "x.xml")
            return Array(#"<?xml version="1.0" encoding="UTF-8"?><i a="1">t</i><?p q?>"#.utf8)
        }
        XCTAssertEqual(Self.outcome(doc, externalEntity: resolver),
                       "bytes \(try Self.canonical(string: #"<d><i a="1">t</i><?p q?></d>"#))")
        XCTAssertEqual(Self.outcome(doc), "refused")
        // Declared but never referenced: no resolver needed.
        XCTAssertNotEqual(Self.outcome(#"<!DOCTYPE d [<!ENTITY x SYSTEM "x.xml">]><d/>"#), "refused")
    }

    /// SPM4. XML 1.0 §3.3.2 and §5.1: a non-validating processor MUST
    /// "supply default attribute values" — after the specified ones, in
    /// declaration order; a defaulted `xmlns:p` is a namespace declaration
    /// in scope for the element's own name (Infoset §2.2, [namespace
    /// attributes] "specified or defaulted from the DTD"). XML 1.0 §3.3.3: a value
    /// of a tokenized type is further normalised.
    func testDeclaredAttributeDefaults() throws {
        let dtd = #"<!DOCTYPE d [<!ATTLIST d fixed CDATA #FIXED "f" plain CDATA "p" opt CDATA #IMPLIED>"#
            + #"<!ATTLIST p:e xmlns:p CDATA #FIXED "urn:afl-p" n NMTOKENS " a  b ">]>"#
        XCTAssertEqual(try Self.canonical(string: dtd + #"<d plain="mine"><d/><p:e n=" x   y "/></d>"#),
                       try Self.canonical(string: #"<d plain="mine" fixed="f"><d fixed="f" plain="p"/>"#
                                          + #"<p:e xmlns:p="urn:afl-p" n="x y"/></d>"#))
        XCTAssertEqual(try Self.canonical(string: dtd + "<p:e/>"),
                       try Self.canonical(string: #"<p:e xmlns:p="urn:afl-p" n="a b"/>"#))
        // A specified xmlns:p wins over the default.
        XCTAssertEqual(try Self.canonical(string: dtd + #"<p:e xmlns:p="urn:mine"/>"#),
                       try Self.canonical(string: #"<p:e xmlns:p="urn:mine" n="a b"/>"#))
    }

    /// The ten vectors of the CL repository (Resources/canonical-piece):
    /// same input, same bytes as the CL engine's.
    func testTheTenVectors() throws {
        let directory = try XCTUnwrap(Bundle.module.url(forResource: "canonical-piece", withExtension: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".xml") }.map { String($0.dropLast(4)) }.sorted()
        XCTAssertEqual(names.count, 10)
        for name in names {
            let xml = try Data(contentsOf: directory.appendingPathComponent(name + ".xml"))
            let cl = try Data(contentsOf: directory.appendingPathComponent(name + ".xpd"))
            XCTAssertEqual(try Self.canonical([UInt8](xml)), [UInt8](cl), name)
        }
    }

    /// SPM5. XDM 3.1 §6.3.3: "[xml:id] processing is performed. This will
    /// assure that the value does have the type ID and that it is properly
    /// normalized" — as an ID's value is (xml:id 1.0 §4; XML 1.0 §3.3.3).
    func testXMLIDIsNormalised() throws {
        XCTAssertEqual(try Self.canonical(string: #"<d xml:id=" id3 "><e xml:id="a&#x20;&#x20;b" x=" k "/></d>"#),
                       try Self.canonical(string: #"<d xml:id="id3"><e xml:id="a b" x=" k "/></d>"#))
    }

    /// SPM6. XML 1.0 §4.3.3: "it is a fatal error for an entity including
    /// an encoding declaration to be presented to the XML processor in an
    /// encoding other than that named in the declaration", and "All XML
    /// processors MUST accept the UTF-8 and UTF-16 encodings". The declared
    /// encoding is read, or the document refused — never misread.
    func testTheDeclaredEncodingIsRead() throws {
        let utf8 = try Self.canonical(string: #"<?xml version="1.0"?><p a="\#u{E9}">p\#u{E8}re</p>"#)
        let latin1: [UInt8] = Array(#"<?xml version="1.0" encoding="ISO-8859-1"?><p a=""#.utf8) + [0xE9]
            + Array(#"">p"#.utf8) + [0xE8] + Array("re</p>".utf8)
        XCTAssertEqual(try Self.canonical(latin1), utf8)
        let text = #"<?xml version="1.0" encoding="UTF-16"?><p a="\#u{E9}">p\#u{E8}re</p>"#
        XCTAssertEqual(try Self.canonical([0xFE, 0xFF] + text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }),
                       utf8)
        XCTAssertEqual(try Self.canonical([0xFF, 0xFE] + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }),
                       utf8)
        // Refused: Latin-1 octets presented as UTF-8; an encoding not read;
        // UTF-16 declared without its signature.
        XCTAssertThrowsError(try Self.canonical(Array("<p>p".utf8) + [0xE8] + Array("re</p>".utf8)))
        XCTAssertThrowsError(try Self.canonical(string: #"<?xml version="1.0" encoding="EBCDIC-x"?><p/>"#))
        XCTAssertThrowsError(try Self.canonical(string: #"<?xml version="1.0" encoding="UTF-16"?><p/>"#))
    }

    /// SPM7. XML 1.0 §2.1, [1] document ::= prolog element Misc*: exactly
    /// one document element, and around it only comments, processing
    /// instructions and whitespace.
    func testIllFormedDocumentsAreRefused() {
        XCTAssertEqual(Self.outcome("<a/><b/>"), "refused")
        XCTAssertEqual(Self.outcome("<?xml version='1.0'?><!-- c --><?p?>"), "refused")
        XCTAssertEqual(Self.outcome(""), "refused")
        XCTAssertEqual(Self.outcome("<?xml version='1.0'?>Kirche"), "refused")
        XCTAssertEqual(Self.outcome("<a/>after"), "refused")
        XCTAssertEqual(Self.outcome("<a/><![CDATA[ ]]>"), "refused")
        XCTAssertEqual(Self.outcome("&#65;<a/>"), "refused")
        XCTAssertEqual(Self.outcome(#"<!DOCTYPE a [<!ENTITY e "<a/>">]>&e;"#), "refused")
        // Whitespace, comments and PIs around the element are the prolog
        // and Misc, CRLF included.
        XCTAssertNotEqual(Self.outcome("<?xml version='1.0'?>\r\n<!--c-->\r\n<a/>\r\n<?p?> \n"), "refused")
    }

    /// Found on the way (the matrix's last five producer differences: id164,
    /// unparsed-entity-uri-050, number-45, bug-09, l10n). The CL engine
    /// reads the external DTD subset; XML 1.0 §5.1 lets a non-validating
    /// processor read it or not, and two engines that are each other's
    /// oracle must make the same choice. Read through the loader's resolver:
    /// the internal subset first (§2.8, so its declarations bind), then the
    /// external one, where parameter-entity references may occur inside
    /// declarations (§4.4.8 included as PE, §4.4.5 included in literal) and
    /// conditional sections are allowed (§3.4).
    func testTheExternalSubsetThroughTheResolver() throws {
        let files: [String: String] = [
            "dtd/d.dtd": """
                <?xml version="1.0" encoding="UTF-8"?>
                <!ENTITY % prefix "p">
                <!ENTITY % e "%prefix;:e">
                <!ENTITY % uri "'urn:afl-p'">
                <!ELEMENT d (%e;)*>
                <!ATTLIST d a CDATA "external" b CDATA "eb">
                <!ENTITY % xmlns "xmlns:%prefix;">
                <!ATTLIST %e; %xmlns; CDATA #FIXED %uri;>
                <![%inc;[ <!ENTITY x "<p:e/>"> ]]>
                <![ IGNORE [ <!ENTITY x "ignored"> <![INCLUDE[ <!ENTITY y "nested, ignored"> ]]> ]]>
                <!ENTITY % more SYSTEM "more.ent">
                %more;
                """,
            "dtd/more.ent": #"<!ATTLIST d c CDATA "from more.ent">"#,
        ]
        var asked: [String] = []
        let resolver: (String) throws -> [UInt8] = { id in
            asked.append(id)
            guard let text = files[id] else { throw XDMError(.FODC0002, "no \(id)") }
            return Array(text.utf8)
        }
        let doc = #"<!DOCTYPE d SYSTEM "dtd/d.dtd" [<!ENTITY % inc "INCLUDE"><!ATTLIST d a CDATA "internal">]>"#
            + "<d>\n  <p:e/>\n  &x;\n</d>"
        let expected = try Self.canonical(string: #"<d a="internal" b="eb" c="from more.ent">"#
                                          + #"<p:e xmlns:p="urn:afl-p"/><p:e xmlns:p="urn:afl-p"/></d>"#)
        XCTAssertEqual(Self.outcome(doc, externalEntity: resolver), "bytes \(expected)")
        XCTAssertEqual(asked, ["dtd/d.dtd", "dtd/more.ent"])
        // Without a resolver the external subset is not read (XML 1.0 §5.1 allows
        // it): no defaults from it, and the p prefix is then undeclared.
        XCTAssertEqual(Self.outcome(doc), "refused")
        XCTAssertNotEqual(Self.outcome(#"<!DOCTYPE d SYSTEM "dtd/d.dtd"><d/>"#), "refused")
    }

    /// Found on the way (S10's falsification wrote one, and the scaffold
    /// read it): XML 1.0 §3.1, WFC: Unique Att Spec, and XML Names
    /// §6.3 — no attribute twice by name or by expanded name, no prefix
    /// declared twice.
    func testAnAttributeAppearsOnce() {
        XCTAssertEqual(Self.outcome(#"<a b="1" b="2"/>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<a xmlns:p="urn:x" xmlns:q="urn:x" p:b="1" q:b="2"/>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<a xmlns="urn:f" xmlns:t="urn:c" xmlns="urn:c"/>"#), "refused")
        XCTAssertEqual(Self.outcome(#"<a xmlns:p="urn:x" xmlns:p="urn:x"/>"#), "refused")
        XCTAssertNotEqual(Self.outcome(#"<a xmlns:p="urn:x" xmlns:q="urn:y" p:b="1" q:b="2" b="3"/>"#), "refused")
    }
}
