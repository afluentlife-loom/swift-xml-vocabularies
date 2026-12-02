import Foundation
import SaxonXSLT
import XDM
import XPath
import XSLT

/// A THREE-WAY differential: this engine, the CL engine, and Saxon HE.
///
/// The corpus's "expected" column is the CL engine's answer, so a
/// disagreement has never said WHICH side is wrong. Saxon is the
/// reference implementation; with three answers the question becomes
/// decidable per case:
///
///   ours = saxon ≠ CL   the CL engine is the odd one out
///   CL = saxon ≠ ours   OUR bug, and the only bucket worth working
///   ours = CL ≠ saxon   both reimplementations share an assumption
///   all three differ    nobody agrees; usually serialisation
private struct Corpus: Decodable {
    struct Case: Decodable {
        let name: String, set: String, stylesheet: String
        let source: String?, expected: String?
    }
    let stylesheets: [String: String], sources: [String: String], cases: [Case]
}

/// Compared after stripping the XML declaration and edge whitespace.
///
/// All three write the declaration differently — Saxon omits the
/// newline this engine emits — and that is a serialisation parameter,
/// not a disagreement about the transform.
private func normalise(_ text: String) -> String {
    var out = text
    if out.hasPrefix("<?xml"), let close = out.range(of: "?>") {
        out = String(out[close.upperBound...])
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Do two serialisations differ ONLY in the order of attributes?
///
/// XML says attributes are unordered and the data model agrees, but
/// both other engines preserve source order and this one cannot: the
/// cross-platform parser (XMLParser, the only one available on iOS)
/// hands over a DICTIONARY, so the order is gone before any of this
/// code sees it. Counted apart from real disagreements — it is a
/// known limitation, not a bug to chase.
private func differsOnlyByAttributeOrder(_ a: String, _ b: String) -> Bool {
    func sortedAttributes(_ tag: String) -> String {
        // The self-closing slash belongs to the TAG, not to whichever
        // attribute is last: leaving it attached made `empty=""/` and
        // `empty=""` sort differently and hid every case in this
        // bucket behind a phantom difference.
        var tag = tag
        let selfClosing = tag.hasSuffix("/")
        if selfClosing { tag.removeLast() }
        var pieces: [String] = []
        var current = ""
        var quote: Character?
        for character in tag {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
                continue
            }
            switch character {
            case "\"", "'": quote = character; current.append(character)
            case " ":
                if !current.isEmpty { pieces.append(current); current = "" }
            default: current.append(character)
            }
        }
        if !current.isEmpty { pieces.append(current) }
        guard let name = pieces.first else { return tag }
        return ([name] + pieces.dropFirst().sorted()).joined(separator: " ")
            + (selfClosing ? "/" : "")
    }

    func canonical(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<") {
            out += rest[..<open]
            var index = rest.index(after: open)
            var tag = ""
            var quote: Character?
            while index < rest.endIndex {
                let character = rest[index]
                if let open = quote {
                    if character == open { quote = nil }
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == ">" {
                    break
                }
                tag.append(character)
                index = rest.index(after: index)
            }
            out += "<" + sortedAttributes(tag) + ">"
            rest = index < rest.endIndex ? rest[rest.index(after: index)...] : rest[rest.endIndex...]
        }
        return out + rest
    }
    return a != b && canonical(a) == canonical(b)
}

func runDifferential() throws {
    let path = ProcessInfo.processInfo.environment["CORPUS"]
        ?? "../Tests/XSLTTests/Resources/xslt30-cases.json"
    guard let data = FileManager.default.contents(atPath: path) else {
        print("no corpus at \(path) — set CORPUS, or run tools/emit-xslt30-corpus.lisp")
        return
    }
    let corpus = try JSONDecoder().decode(Corpus.self, from: data)
    let processor = try SaxonProcessor()

    var counts: [String: Int] = [:]
    var ourBugs: [(name: String, ours: String, both: String)] = []
    var clOddities: [(name: String, both: String, cl: String)] = []
    var scanned = 0
    let only = ProcessInfo.processInfo.environment["ONLY_SET"]

    for testCase in corpus.cases {
        guard let expected = testCase.expected,
              let stylesheet = corpus.stylesheets[testCase.stylesheet] else { continue }
        if let only, testCase.set != only { continue }
        let source = testCase.source.flatMap { corpus.sources[$0] } ?? stylesheet

        // A refusal is not material here: this pass is about cases
        // where all three PRODUCED something and they differ.
        guard let mine = try? Transformer.transform(stylesheet: stylesheet, document: source)
        else { counts["we refused", default: 0] += 1; continue }
        guard let saxon = try? {
            try processor.compileStylesheet(fromString: stylesheet).transformString(source)
        }() else { counts["saxon refused", default: 0] += 1; continue }

        scanned += 1
        let (m, s, c) = (normalise(mine), normalise(saxon), normalise(expected))
        switch (m == s, s == c, m == c) {
        case (true, true, _):
            counts["all three agree", default: 0] += 1
        case (true, false, false):
            counts["ours = saxon, CL differs", default: 0] += 1
            clOddities.append((name: "\(testCase.set)/\(testCase.name)", both: m, cl: c))
        case (false, true, false):
            if differsOnlyByAttributeOrder(m, s) {
                counts["ours differs by ATTRIBUTE ORDER only", default: 0] += 1
            } else {
                counts["CL = saxon, OURS differs", default: 0] += 1
                ourBugs.append((name: "\(testCase.set)/\(testCase.name)", ours: m, both: s))
            }
        case (false, false, true):
            counts["ours = CL, saxon differs", default: 0] += 1
        default:
            counts["all three differ", default: 0] += 1
        }
    }

    print("\n===== three-way differential: \(scanned) cases compared =====")
    for (label, count) in counts.sorted(by: { $0.value > $1.value }) {
        print(String(format: "  %6d  %@", count, label))
    }
    print("\n--- CL and SAXON agree, we do not: OUR bugs, in priority order ---")
    for bug in ourBugs {
        print("  \(bug.name)")
        print("     ours : \(bug.ours.prefix(96).debugDescription)")
        print("     both : \(bug.both.prefix(96).debugDescription)")
    }
    print("\n--- we and SAXON agree, the CL oracle does not (CL-side leads) ---")
    for lead in clOddities {
        print("  \(lead.name)")
        print("     ours/saxon : \(lead.both.prefix(96).debugDescription)")
        print("     CL         : \(lead.cl.prefix(96).debugDescription)")
    }
}
