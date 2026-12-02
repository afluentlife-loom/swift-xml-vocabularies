// Benchmarks/workload/make-workload.swift — writes the real-workload
// benchmark's SOURCE document: a flat-OPC WordprocessingML package
// (one XML file, the shape Word's "Save as XML" writes), generated
// rather than downloaded so the benchmark needs no third-party document
// and ships under this package's own licence.
//
//   swift Benchmarks/workload/make-workload.swift OUT.xml
//
// The output is DETERMINISTIC (a fixed-seed generator, no clock, no
// randomness from the system): two runs write the same bytes, so a
// timing on one machine is comparable with a timing on another.
//
// It is shaped after a long regulatory-style manual — parts, divisions,
// numbered sections, lists, tables, a run of schedules at the end — and
// sized to match the document the benchmark was first measured on:
// about 3.3 MB, 88,000 elements, depth 14, exactly 4,648 paragraphs
// directly under w:body (the positional queries in Expressions.swift
// and Patterns.swift name paragraphs near that end). Benchmarks/README.md
// has the shape of both side by side.

import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-workload.swift OUT.xml\n".data(using: .utf8)!)
    exit(2)
}

// SplitMix64: small, fixed, and the same on every platform.
struct Generator {
    var state: UInt64 = 0x5EED_0F_0FC1_A55E
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
}
var g = Generator()

let words = """
    the of and to a in is that for be by with as on are this or an at from
    which it not any must may each such other under person member holder
    training test record permit grade endorsement standard unit
    competency element performance criteria knowledge range variables
    approved course assessment assessor teacher applicant candidate
    procedure method control system process document condition
    requirement section part division schedule table appendix provision
    subsection paragraph item specified relevant applicable following
    demonstrate perform maintain manage identify complete conduct apply
    normal abnormal urgent situation environment safety risk review
    error management communication report notice written oral annual
    entry exit start finish period interval quarter month week day
    """.split(whereSeparator: \.isWhitespace).map(String.init)

func sentence(_ count: Int) -> String {
    var out: [String] = []
    for i in 0..<count {
        var w = words[g.below(words.count)]
        if i == 0 { w = w.prefix(1).uppercased() + w.dropFirst() }
        out.append(w)
    }
    return out.joined(separator: " ") + "."
}
func prose(_ minChars: Int) -> String {
    var s = ""
    while s.count < minChars { s += (s.isEmpty ? "" : " ") + sentence(3 + g.below(9)) }
    return s
}
func esc(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
}
func rsid() -> String { String(format: "00%06X", g.below(0xFFFFFF)) }

var out = ""
out.reserveCapacity(3_600_000)
func emit(_ s: String) { out += s }

// --- the package wrapper and its small parts -------------------------

let W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
let documentNamespaces = """
    xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas" \
    xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" \
    xmlns:o="urn:schemas-microsoft-com:office:office" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
    xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" \
    xmlns:v="urn:schemas-microsoft-com:vml" \
    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
    xmlns:w10="urn:schemas-microsoft-com:office:word" \
    xmlns:w="\(W)" \
    xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" \
    xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup" \
    xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" \
    mc:Ignorable="w14"
    """

emit("""
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <?mso-application progid="Word.Document"?>
    <pkg:package xmlns:pkg="http://schemas.microsoft.com/office/2006/xmlPackage">
    """)
emit("""
    <pkg:part pkg:name="/_rels/.rels" pkg:contentType="application/vnd.openxmlformats-package.relationships+xml" pkg:padding="512"><pkg:xmlData>\
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>\
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
    </Relationships></pkg:xmlData></pkg:part>
    """)

// --- the document part ---------------------------------------------

struct Style { let id: String; let name: String; let level: Int? }
var styles: [Style] = (1...4).map { (n: Int) in Style(id: "Heading\(n)", name: "heading \(n)", level: n) }
styles += [Style(id: "Normal", name: "Normal", level: nil),
           Style(id: "ListParagraph", name: "List Paragraph", level: nil),
           Style(id: "ScheduleHeading", name: "Schedule Heading", level: 1),
           Style(id: "TableText", name: "Table Text", level: nil),
           Style(id: "Note", name: "Note", level: nil)]
// The long tail every real manual accumulates: styles used a handful of
// times each, so a style-dispatching stylesheet has a real table to search.
styles += (1...73).map { Style(id: "Body\($0)", name: "Body \($0)", level: nil) }
let tailStyles = styles.filter { $0.id.hasPrefix("Body") }

func runProperties() -> String {
    var s = "<w:rPr>"
    if g.chance(12) { s += "<w:b/>" }
    if g.chance(8) { s += "<w:i/>" }
    s += "<w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:cs=\"Arial\"/>"
    let size = [20, 22, 24][g.below(3)]
    s += "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/>"
    if g.chance(60) { s += "<w:lang w:val=\"en-AU\"/>" }
    return s + "</w:rPr>"
}
func run(_ text: String) -> String {
    "<w:r w:rsidR=\"\(rsid())\" w:rsidRPr=\"\(rsid())\">\(runProperties())<w:t xml:space=\"preserve\">\(esc(text))</w:t></w:r>"
}
func paragraph(style: String, text: String, runs: Int = 1, numbered: (Int, Int)? = nil) -> String {
    var s = "<w:p w:rsidR=\"\(rsid())\" w:rsidRDefault=\"\(rsid())\" w:rsidP=\"\(rsid())\"><w:pPr>"
    s += "<w:pStyle w:val=\"\(style)\"/>"
    if let (num, level) = numbered {
        s += "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(num)\"/></w:numPr>"
    }
    if g.chance(45) { s += "<w:spacing w:before=\"\(60 * g.below(4))\" w:after=\"120\"/>" }
    if g.chance(25) { s += "<w:ind w:left=\"\(360 * (1 + g.below(4)))\" w:hanging=\"360\"/>" }
    if g.chance(30) { s += "<w:rPr><w:sz w:val=\"22\"/></w:rPr>" }
    s += "</w:pPr>"
    if g.chance(4) { s += "<w:bookmarkStart w:id=\"\(g.below(9999))\" w:name=\"_Ref\(g.below(999_999))\"/>" }
    if runs == 0 { return s + "</w:p>" }
    // Split the text across RUNS the way an edited document does.
    let parts = text.split(separator: " ", omittingEmptySubsequences: false)
    let per = max(1, parts.count / runs)
    var i = 0
    while i < parts.count {
        let chunk = parts[i..<min(parts.count, i + per)].joined(separator: " ")
        i += per
        s += run(i < parts.count ? chunk + " " : chunk)
        if g.chance(4) { s += "<w:r><w:tab/></w:r>" }
        if g.chance(10) { s += "<w:proofErr w:type=\"gramStart\"/>" }
    }
    if g.chance(4) { s += "<w:bookmarkEnd w:id=\"\(g.below(9999))\"/>" }
    return s + "</w:p>"
}
func cell(_ text: String, width: Int) -> String {
    "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/></w:tcPr>"
        + paragraph(style: "TableText", text: text) + "</w:tc>"
}
func table(rows: Int, columns: Int, wrapped: Bool) -> String {
    let width = 9000 / columns
    var s = "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"0\" w:type=\"auto\"/>"
    s += "<w:tblLook w:val=\"04A0\" w:firstRow=\"1\" w:lastRow=\"0\"/></w:tblPr><w:tblGrid>"
    for _ in 0..<columns { s += "<w:gridCol w:w=\"\(width)\"/>" }
    s += "</w:tblGrid>"
    for r in 0..<rows {
        s += "<w:tr w:rsidR=\"\(rsid())\">"
        for c in 0..<columns {
            s += cell(r == 0 ? "Column \(c + 1)" : prose(8 + g.below(22)), width: width)
        }
        s += "</w:tr>"
    }
    s += "</w:tbl>"
    // A few tables sit in a content control, as forms in real manuals do:
    // that is where the document's deepest elements are.
    return wrapped
        ? "<w:sdt><w:sdtPr><w:alias w:val=\"Form\"/><w:id w:val=\"\(g.below(99999))\"/></w:sdtPr><w:sdtContent>"
          + s + "</w:sdtContent></w:sdt>"
        : s
}

// The body: exactly 4,648 paragraphs, 48 tables among them, and the
// schedules in the last eighth.
let bodyParagraphs = 4648, tables = 48
var body = ""
var written = 0, tablesWritten = 0
var part = 0, division = 0, section = 0, schedule = 0
let scheduleStart = bodyParagraphs - 620
func add(_ p: String) { body += p; written += 1 }

while written < bodyParagraphs {
    let remaining = bodyParagraphs - written
    if written >= scheduleStart && (schedule == 0 || g.chance(2)) && schedule < 9 && remaining > 6 {
        schedule += 1
        add(paragraph(style: "ScheduleHeading", text: "Schedule \(schedule)  " + sentence(3 + g.below(4))))
        continue
    }
    if written < scheduleStart && (part == 0 || g.chance(1)) {
        part += 1; division = 0
        add(paragraph(style: "Heading1", text: "Part \(part)  " + sentence(3 + g.below(3))))
        continue
    }
    if written < scheduleStart && (division == 0 || g.chance(3)) {
        division += 1; section = 0
        add(paragraph(style: "Heading2", text: "Division \(part).\(division)  " + sentence(3 + g.below(5))))
        continue
    }
    if g.chance(12) {
        section += 1
        add(paragraph(style: "Heading3", text: "\(part).\(division).\(section)  " + sentence(2 + g.below(6))))
        continue
    }
    if g.chance(3) { add(paragraph(style: "Heading4", text: sentence(3 + g.below(4)))); continue }
    if g.chance(6) { add(paragraph(style: "Normal", text: "", runs: 0)); continue }
    if g.chance(22) {
        add(paragraph(style: "ListParagraph", text: prose(10 + g.below(45)), runs: 1 + g.below(2),
                      numbered: (1 + g.below(6), g.below(3))))
    } else {
        let style = g.chance(10) ? tailStyles[g.below(tailStyles.count)].id
                  : g.chance(5) ? "Note" : "Normal"
        add(paragraph(style: style, text: prose(10 + g.below(40)), runs: 1 + g.below(2)))
    }
    // Tables spread evenly through the body.
    if tablesWritten < tables && written >= (tablesWritten + 1) * bodyParagraphs / (tables + 1) {
        body += table(rows: 4 + g.below(6), columns: 2 + g.below(4), wrapped: tablesWritten % 6 == 0)
        tablesWritten += 1
    }
}

emit("""
    <pkg:part pkg:name="/word/document.xml" pkg:contentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"><pkg:xmlData>\
    <w:document \(documentNamespaces)><w:body>
    """)
emit(body)
emit("""
    <w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/><w:cols w:space="708"/></w:sectPr>\
    </w:body></w:document></pkg:xmlData></pkg:part>
    """)

// --- styles and numbering -------------------------------------------

emit("""
    <pkg:part pkg:name="/word/styles.xml" pkg:contentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"><pkg:xmlData>\
    <w:styles xmlns:w="\(W)"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/><w:sz w:val="22"/></w:rPr></w:rPrDefault></w:docDefaults>
    """)
for style in styles {
    emit("<w:style w:type=\"paragraph\" w:styleId=\"\(style.id)\"><w:name w:val=\"\(style.name)\"/>")
    if style.id != "Normal" { emit("<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/>") }
    emit("<w:uiPriority w:val=\"\(1 + g.below(99))\"/><w:qFormat/><w:pPr>")
    if let level = style.level { emit("<w:keepNext/><w:outlineLvl w:val=\"\(level - 1)\"/>") }
    emit("<w:spacing w:before=\"120\" w:after=\"120\"/></w:pPr><w:rPr>")
    if style.level != nil { emit("<w:b/>") }
    emit("<w:sz w:val=\"\(style.level.map { 32 - 2 * $0 } ?? 22)\"/></w:rPr></w:style>")
}
emit("<w:style w:type=\"table\" w:styleId=\"TableGrid\"><w:name w:val=\"Table Grid\"/><w:tblPr><w:tblBorders><w:top w:val=\"single\" w:sz=\"4\"/><w:bottom w:val=\"single\" w:sz=\"4\"/></w:tblBorders></w:tblPr></w:style>")
emit("</w:styles></pkg:xmlData></pkg:part>")

emit("""
    <pkg:part pkg:name="/word/numbering.xml" pkg:contentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"><pkg:xmlData>\
    <w:numbering xmlns:w="\(W)">
    """)
for n in 1...6 {
    emit("<w:abstractNum w:abstractNumId=\"\(n)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>")
    for level in 0..<9 {
        let format = ["decimal", "lowerLetter", "lowerRoman"][level % 3]
        emit("<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/>"
             + "<w:lvlText w:val=\"%\(level + 1).\"/><w:lvlJc w:val=\"left\"/>"
             + "<w:pPr><w:ind w:left=\"\(720 * (level + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>")
    }
    emit("</w:abstractNum>")
}
for n in 1...6 { emit("<w:num w:numId=\"\(n)\"><w:abstractNumId w:val=\"\(n)\"/></w:num>") }
emit("</w:numbering></pkg:xmlData></pkg:part>")

emit("""
    <pkg:part pkg:name="/docProps/core.xml" pkg:contentType="application/vnd.openxmlformats-package.core-properties+xml"><pkg:xmlData>\
    <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
    xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
    xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
    <dc:title>Generated benchmark manual</dc:title><dc:creator>make-workload.swift</dc:creator>\
    <dcterms:created xsi:type="dcterms:W3CDTF">2026-01-01T00:00:00Z</dcterms:created>\
    </cp:coreProperties></pkg:xmlData></pkg:part>
    """)
emit("</pkg:package>\n")

try out.write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
print("wrote \(CommandLine.arguments[1]): \(out.utf8.count) bytes, \(written) body paragraphs, \(tablesWritten) tables, \(schedule) schedules")
