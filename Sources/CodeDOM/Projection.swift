// Projection.swift — the code DOM as a PROJECTION over the file's text.
//
// The twin of the engine's src/code-dom/projection.lisp (the build half:
// spans, alignment, ownership, heads) and of its XDM view (MIXED-CHILDREN,
// GAP-NODES). THE LAW, as there: the text and comment nodes of a file's
// document, in document order, concatenate to the file's text.
//
// SPANS. An element's span is its parse node's [start, end); an atom the
// lexer never registered (a string, a number, a character, NIL) is
// ALIGNED, in order, to the unused parse nodes of its owner; a wrapper
// (body, test, slots) spans its children. OWNERSHIP then widens a span
// over the trivia around it when — and only when — that trivia holds a
// comment.

struct Projection {
    let source: ParsedSource
    /// Comment starts and ends, ascending (PROJECTION-CSTARTS / -CENDS).
    let commentStarts: [Int]
    let commentEnds: [Int]
    private let comments: [PNode]
    /// A byte per character: trivia (whitespace outside every token, or
    /// inside a comment) and comment.
    private var trivia: [Bool]
    private var inComment: [Bool]
    private var used = Set<ObjectIdentifier>()
    private var raw: [ObjectIdentifier: (Int, Int)] = [:]
    private var rawStarts = Set<Int>()

    init(source: ParsedSource) {
        self.source = source
        var cs: [PNode] = []
        func walk(_ pn: PNode) {
            if pn.isComment { cs.append(pn) } else { pn.children.forEach(walk) }
        }
        source.forms.forEach(walk)
        cs.sort { $0.start < $1.start }   // a stable sort, as SORT on a list is in SBCL
        comments = cs
        let n = source.text.count
        commentStarts = cs.map(\.start)
        commentEnds = cs.map { min(n, $0.end) }
        trivia = source.text.map { SourceParser.isWhitespace($0) }
        inComment = Array(repeating: false, count: n)
        func mark(_ pn: PNode) {
            switch pn.kind {
            case .comment, .blockComment: break
            case .token, .string, .char, .dispatch, .labelRef, .error:
                for i in pn.start..<min(n, pn.end) { trivia[i] = false }
                pn.children.forEach(mark)
            default: pn.children.forEach(mark)
            }
        }
        source.forms.forEach(mark)
        for c in cs {
            for i in c.start..<min(n, c.end) { trivia[i] = true; inComment[i] = true }
        }
    }

    /// PROJECT-FILE: give FILE's tree its spans.
    mutating func project(_ file: CodeNode) {
        assignRawSpans(file)
        rawStarts = Set(raw.values.map(\.0))
        for c in file.children { _ = assignSpans(c) }
        file.spanStart = 0
        file.spanEnd = source.text.count
        file.projected = true
    }

    // MARK: alignment (ASSIGN-RAW-SPANS)

    private enum Owned { case bound(Int); case atom(CodeNode) }

    private func ownedAtoms(_ n: CodeNode) -> [Owned] {
        var out: [Owned] = []
        for c in n.children {
            if let pn = c.pn { out.append(.bound(pn.end)) }
            else if c.kind == .atom { out.append(.atom(c)) }
            else { out.append(contentsOf: ownedAtoms(c)) }
        }
        return out
    }

    /// ALIGNABLE-CHILDREN: a dotted tail list's children spliced in.
    private func alignableChildren(_ pn: PNode) -> [PNode] {
        var out: [PNode] = []
        let cs = pn.children
        for (i, c) in cs.enumerated() {
            if i + 1 < cs.count, c.kind == .token, c.package == .none, c.name == ".",
               cs[i + 1].kind == .list {
                out.append(contentsOf: alignableChildren(cs[i + 1]))
                break
            }
            out.append(c)
        }
        return out
    }

    /// COMPATIBLE-P: can origin-less atom NODE be parse node PN?
    private func compatible(_ node: CodeNode, _ pn: PNode) -> Bool {
        switch node.tag {
        case "string", "docstring": return pn.kind == .string
        case "character": return pn.kind == .char
        case "integer", "float", "ratio", "number":
            guard pn.kind == .token || pn.kind == .dispatch,
                  let v = readsAsNumber(pn) else { return false }
            return v == node.attribute("value")
        case "symbol":
            return (pn.kind == .token && pn.name == "NIL") || (pn.kind == .list && pn.children.isEmpty)
        default:
            return pn.kind == .dispatch
        }
    }

    /// The PRINC of the number PN's text READS as, or nil.
    private func readsAsNumber(_ pn: PNode) -> String? {
        let text = Array(source.text[pn.start..<pn.end])
        let value: LObj?
        if pn.kind == .dispatch {
            guard let name = pn.name, let last = name.unicodeScalars.last,
                  "XBOR".unicodeScalars.contains(last) else { return nil }
            value = LispNumbers.readDispatch(name: name, text: source.slice(pn.start, pn.end))
        } else {
            guard pn.package == .none, !text.contains("|"), !text.contains("\\"),
                  LispNumbers.isNumericToken(text) else { return nil }
            value = LispNumbers.readDecimal(text)
        }
        if case .number(_, let printed)? = value { return printed }
        return nil
    }

    private mutating func assignRawSpans(_ root: CodeNode) {
        var all: [CodeNode] = []
        func collect(_ n: CodeNode) { all.append(n); n.children.forEach(collect) }
        collect(root)
        all.reverse()   // the CL side PUSHes, so it walks them last-first
        for n in all {
            if let pn = n.pn {
                used.insert(ObjectIdentifier(pn))
                raw[ObjectIdentifier(n)] = (pn.start, pn.end)
            }
        }
        for owner in all {
            guard let pn = owner.pn else { continue }
            var cands = alignableChildren(pn).filter { !used.contains(ObjectIdentifier($0)) && !$0.isComment }[...]
            for owned in ownedAtoms(owner) {
                switch owned {
                case .bound(let end):
                    // REMOVE-IF start < END: CANDS are children, in source
                    // order, so that is a prefix
                    cands = cands.drop { $0.start < end }
                case .atom(let atom):
                    if let hit = cands.firstIndex(where: { compatible(atom, $0) }) {
                        let c = cands[hit]
                        raw[ObjectIdentifier(atom)] = (c.start, c.end)
                        used.insert(ObjectIdentifier(c))
                        cands = cands[(hit + 1)...]
                    }
                }
            }
        }
    }

    // MARK: ownership

    private func prevTokenEnd(_ pos: Int) -> Int {
        var i = pos - 1
        while i >= 0 { if !trivia[i] { return i + 1 }; i -= 1 }
        return 0
    }

    private func nextTokenStart(_ pos: Int) -> Int {
        var i = pos
        while i < trivia.count { if !trivia[i] { return i }; i += 1 }
        return trivia.count
    }

    private func trailingEnd(_ pos: Int) -> Int {
        let limit = nextTokenStart(pos)
        var i = pos
        while i < limit {
            if source.text[i] == "\n" && !inComment[i] { return i + 1 }
            i += 1
        }
        return limit
    }

    private func leadingStart(_ pos: Int) -> Int {
        let prev = prevTokenEnd(pos)
        let from = min(prev == 0 ? 0 : trailingEnd(prev), pos)
        var cut = from, lineStart = from, blank = true
        var i = from
        while i < pos {
            let c = source.text[i]
            if c == "\n" && !inComment[i] {
                if blank && (i > lineStart || i > from) { cut = i + 1 }
                lineStart = i + 1; blank = true
            } else if inComment[i] || !(c == " " || c == "\t" || c == "\r" || c == "\u{0C}") {
                blank = false
            }
            i += 1
        }
        return cut
    }

    private func hasComment(_ from: Int, _ to: Int) -> Bool {
        guard from < to else { return false }
        return inComment[from..<to].contains(true)
    }

    /// A ;;;; comment — exactly four semicolons: about the FILE.
    private func isFileComment(_ pn: PNode) -> Bool {
        guard pn.kind == .comment else { return false }
        let t = source.text, i = pn.start
        guard i + 3 < t.count, t[i] == ";", t[i + 1] == ";", t[i + 2] == ";", t[i + 3] == ";" else {
            return false
        }
        return i + 4 >= t.count || t[i + 4] != ";"
    }

    /// PAST-FILE-COMMENTS: LS moved past every ;;;; comment in [LS, S).
    /// The CL side walks every comment of the file per span; LS only
    /// grows, so starting at the first comment at or after it is the same
    /// walk without the quadratic prefix.
    private func pastFileComments(_ ls: Int, _ s: Int) -> Int {
        var ls = ls
        var i = lowerBound(commentStarts, ls)
        while i < comments.count && comments[i].start < s {
            let c = comments[i]
            if c.start >= ls && isFileComment(c) { ls = min(s, c.end) }
            i += 1
        }
        return ls
    }

    func lowerBound(_ v: [Int], _ x: Int) -> Int {
        var lo = 0, hi = v.count
        while lo < hi { let mid = (lo + hi) / 2; if v[mid] < x { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    private func ownedSpan(_ raw: (Int, Int)) -> (Int, Int) {
        let s = nextTokenStart(raw.0), e = prevTokenEnd(raw.1)
        let ls = pastFileComments(leadingStart(s), s), te = trailingEnd(e)
        return (hasComment(ls, s) ? ls : s, hasComment(e, te) ? te : e)
    }

    /// HEAD-TOKEN-PN: N's first token when no node holds it.
    private func headToken(_ n: CodeNode) -> PNode? {
        guard let pn = n.pn, pn.kind == .list,
              let first = pn.children.first(where: { !$0.isComment }),
              first.kind == .token, !rawStarts.contains(first.start) else { return nil }
        return first
    }

    private mutating func assignSpans(_ n: CodeNode) -> (Int, Int)? {
        if let h = headToken(n) {
            let s = ownedSpan((h.start, h.end))
            n.headSpan = (s.0, s.1)
            n.headRaw = (h.start, h.end)
        }
        let kids = n.children.compactMap { assignSpans($0) }
        if let r = raw[ObjectIdentifier(n)] {
            n.rawSpan = (r.0, r.1)
        } else if let first = n.children.first(where: { $0.rawSpan != nil })?.rawSpan,
                  let last = n.children.last(where: { $0.rawSpan != nil })?.rawSpan {
            n.rawSpan = (first.start, last.end)
        }
        let span: (Int, Int)?
        if let r = raw[ObjectIdentifier(n)] {
            span = ownedSpan(r)
        } else if let first = kids.first, let last = kids.last {
            span = (first.0, last.1)
        } else {
            span = nil
        }
        if let span { n.spanStart = span.0; n.spanEnd = span.1 }
        n.projected = true
        return span
    }
}
