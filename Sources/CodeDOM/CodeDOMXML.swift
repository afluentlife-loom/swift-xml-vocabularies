// CodeDOMXML.swift — the XDM view of a projected code DOM, as XML.
//
// MIXED-CHILDREN and GAP-NODES (projection.lisp), written in the
// canonical form the CL oracle uses (emit-oracle.lisp, REPORT.md S3):
//   - attributes sorted by name; an element with no children is <x/>;
//   - text: & < > escaped, CR as &#13;;
//   - attribute values: & < > " escaped, TAB LF CR as &#9; &#10; &#13;;
//   - a C0 control but TAB LF CR as &#xN; (uppercase hex);
//   - a comment as <!--…--> with its text VERBATIM, `--` and all: the
//     XDM comment's value is the Lisp comment, and the scaffold scanner
//     takes it (pinned by CodeDOMTests.testCommentHoldingDoubleHyphenLoads).

struct CodeDOMXML {
    let projection: Projection

    func render(_ file: CodeNode) -> String {
        var out = UTF8Out(capacity: projection.source.text.count * 4)
        element(file, &out)
        return String(decoding: out.bytes, as: UTF8.self)
    }

    private enum Child { case element(CodeNode); case text(Int, Int); case comment(Int, Int) }

    /// NAV:CHILD-NODES: elements only for an unprojected or spanless node,
    /// else its head and elements interleaved with the gaps between them.
    private func children(_ n: CodeNode) -> [Child] {
        guard n.projected, let start = n.spanStart, let end = n.spanEnd else {
            return n.children.map { .element($0) }
        }
        var woven = n.children
        if let h = n.headSpan {
            let head = CodeNode(.head, "head")
            head.spanStart = h.start; head.spanEnd = h.end; head.projected = true
            woven.insert(head, at: 0)
        }
        var out: [Child] = []
        var cursor = start
        for c in woven {
            guard let s = c.spanStart, let e = c.spanEnd else { out.append(.element(c)); continue }
            gaps(cursor, s, &out)
            out.append(.element(c))
            cursor = e
        }
        gaps(cursor, end, &out)
        return out
    }

    /// GAP-NODES: text and comment nodes for [from, to).
    private func gaps(_ from: Int, _ to: Int, _ out: inout [Child]) {
        let cs = projection.commentStarts, ce = projection.commentEnds
        var cursor = from
        var i = projection.lowerBound(cs, from)
        while i < cs.count && cs[i] < to {
            if ce[i] <= to {
                if cursor < cs[i] { out.append(.text(cursor, cs[i])) }
                out.append(.comment(cs[i], ce[i]))
                cursor = ce[i]
            }
            i += 1
        }
        if cursor < to { out.append(.text(cursor, to)) }
    }

    private func element(_ n: CodeNode, _ out: inout UTF8Out) {
        out.write("<"); out.write(n.tag)
        for a in n.attributes.sorted(by: { $0.name.unicodeScalars.lexicographicallyPrecedes($1.name.unicodeScalars) }) {
            out.write(" "); out.write(a.name); out.write("=\"")
            escape(a.value.unicodeScalars, attribute: true, &out)
            out.write("\"")
        }
        let kids = children(n)
        if kids.isEmpty { out.write("/>"); return }
        out.write(">")
        let text = projection.source.text
        for k in kids {
            switch k {
            case .element(let c): element(c, &out)
            case .text(let a, let b): escape(text[a..<b], attribute: false, &out)
            case .comment(let a, let b):
                out.write("<!--")
                for c in text[a..<b] { out.append(c) }
                out.write("-->")
            }
        }
        out.write("</"); out.write(n.tag); out.write(">")
    }

    private func escape<S: Sequence>(_ s: S, attribute: Bool, _ out: inout UTF8Out)
    where S.Element == Unicode.Scalar {
        for c in s {
            switch c {
            case "&": out.write("&amp;")
            case "<": out.write("&lt;")
            case ">": out.write("&gt;")
            case "\"" where attribute: out.write("&quot;")
            case "\t" where attribute: out.write("&#9;")
            case "\n" where attribute: out.write("&#10;")
            case "\r": out.write("&#13;")
            default:
                if c.value < 32 && c != "\t" && c != "\n" {
                    out.write("&#x\(String(c.value, radix: 16, uppercase: true));")
                } else {
                    out.append(c)
                }
            }
        }
    }
}

/// The output buffer: UTF-8 bytes, made a String once at the end. (A
/// String.UnicodeScalarView appended to scalar by scalar was measured
/// QUADRATIC here — 31 s for the engine's largest file, 2 MB.)
struct UTF8Out {
    private(set) var bytes: [UInt8] = []

    init(capacity: Int) { bytes.reserveCapacity(capacity) }

    mutating func write(_ s: String) { bytes.append(contentsOf: s.utf8) }

    mutating func append(_ c: Unicode.Scalar) {
        let v = c.value
        if v < 0x80 {
            bytes.append(UInt8(v))
        } else if v < 0x800 {
            bytes.append(UInt8(0xC0 | (v >> 6))); bytes.append(UInt8(0x80 | (v & 0x3F)))
        } else if v < 0x10000 {
            bytes.append(UInt8(0xE0 | (v >> 12))); bytes.append(UInt8(0x80 | ((v >> 6) & 0x3F)))
            bytes.append(UInt8(0x80 | (v & 0x3F)))
        } else {
            bytes.append(UInt8(0xF0 | (v >> 18))); bytes.append(UInt8(0x80 | ((v >> 12) & 0x3F)))
            bytes.append(UInt8(0x80 | ((v >> 6) & 0x3F))); bytes.append(UInt8(0x80 | (v & 0x3F)))
        }
    }
}
