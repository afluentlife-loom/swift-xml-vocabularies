// CodeSpans.swift — where an edit goes in a file's text: the span rules of
// the engine's src/code-dom/splice.lisp (SPAN-SPLICE, OWNED-COMMENT-START,
// %TRIVIA-LINE), once, over a snapshot's elements.
//
// An edit is a SPLICE: the characters [from, to) of the file becoming
// `insert`. Only what an edit makes is new text; every other character is
// the file's own.

struct Splice {
    var from: Int
    var to: Int
    var insert: [Unicode.Scalar]
}

enum SpanOp { case replace, insertBefore, insertAfter, delete }

extension CodeSnapshot {
    private func isBlank(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" }

    private func lineStart(_ i: Int) -> Int {
        var j = i
        while j > 0 && scalars[j - 1] != "\n" { j -= 1 }
        return j
    }

    /// %TRIVIA-LINE: the line at I (a line's start) before END, a stretch
    /// between two top-level forms: the next line's start and its kind.
    private enum LineKind { case fileComment, comment, blank }

    private func triviaLine(_ i: Int, _ end: Int) -> (next: Int, kind: LineKind) {
        var j = i
        while j < end && isBlank(scalars[j]) { j += 1 }
        func afterLine(_ k: Int) -> Int {
            var m = k
            while m < end && scalars[m] != "\n" { m += 1 }
            return m < end ? m + 1 : end
        }
        if j >= end { return (end, .blank) }
        if scalars[j] == ";" {
            var k = j
            while k < end && scalars[k] == ";" { k += 1 }
            return (afterLine(j), k - j == 4 ? .fileComment : .comment)
        }
        if scalars[j] == "#", j + 1 < end, scalars[j + 1] == "|" {
            var k = j + 2
            while k + 1 < end && !(scalars[k] == "|" && scalars[k + 1] == "#") { k += 1 }
            return (k + 1 < end ? afterLine(k + 2) : end, .comment)
        }
        return (afterLine(j), .blank)
    }

    /// OWNED-COMMENT-START: where the comments a top-level form starting at
    /// START owns begin, the previous top-level form ending at PREV-END
    /// (nil for the first) — the comments between them, blank lines
    /// included; not the file header, not the previous form's same-line
    /// comment, not a ;;;; comment or anything above one.
    func ownedCommentStart(prevEnd: Int?, start: Int) -> Int {
        guard let prevEnd else { return start }
        var p = prevEnd
        while p < start && scalars[p] != "\n" { p += 1 }
        guard p < start else { return start }
        var firstOwned: Int?
        var i = p + 1
        while i < start {
            let (next, kind) = triviaLine(i, start)
            switch kind {
            case .fileComment: firstOwned = nil
            case .comment: if firstOwned == nil { firstOwned = i }
            case .blank: break
            }
            i = next
        }
        return firstOwned ?? start
    }

    /// NODE-OWNED-START for top-level element I.
    func ownedStart(_ i: Int) -> Int {
        guard let raw = elements[i].raw else { return 0 }
        let prev = children(of: elements[i].parent)
            .prefix(while: { $0 != i })
            .last(where: { elements[$0].raw != nil })
        return ownedCommentStart(prevEnd: prev.flatMap { elements[$0].raw?.end }, start: raw.start)
    }

    /// SPAN-SPLICE: the splice OP at element I makes, CONTENT inserted or
    /// put in place. A top-level insert goes above the comments the form
    /// owns, or after it, one blank line apart; a delete takes them and the
    /// gap after it. Inside a form an insert lines up with the node — on a
    /// line of its own when it is first on its line, else a space apart —
    /// and a delete takes its lines when it is alone on them, else it and
    /// a space.
    /// The file's line end: CRLF when its first line ends so, else LF — what
    /// an insert writes, so a CRLF file stays one.
    var newline: [Unicode.Scalar] {
        guard let k = scalars.firstIndex(of: "\n") else { return ["\n"] }
        return k > 0 && scalars[k - 1] == "\r" ? ["\r", "\n"] : ["\n"]
    }

    func spanSplice(_ op: SpanOp, _ i: Int, _ content: [Unicode.Scalar]) -> Splice? {
        guard let (rs, re) = elements[i].raw else { return nil }
        let n = scalars.count
        let top = elements[i].parent == 0
        let ls = lineStart(rs)
        let firstOnLine = scalars[ls..<rs].allSatisfy(isBlank)
        let nl = newline
        let sep: [Unicode.Scalar] = firstOnLine ? nl + scalars[ls..<rs] : [" "]
        switch op {
        case .replace:
            return Splice(from: rs, to: re, insert: content)
        case .insertBefore:
            if top {
                let os = ownedStart(i)
                return Splice(from: os, to: os, insert: content + nl + nl)
            }
            return Splice(from: rs, to: rs, insert: content + sep)
        case .insertAfter:
            if top { return Splice(from: re, to: re, insert: nl + nl + content) }
            return Splice(from: re, to: re, insert: sep + content)
        case .delete:
            if top {
                var after = re
                while after < n, SourceParser.isWhitespace(scalars[after]) { after += 1 }
                return Splice(from: ownedStart(i), to: after, insert: [])
            }
            var eol = re
            while eol < n && scalars[eol] != "\n" { eol += 1 }
            // (a CR before the LF is the line's end, not its content)
            let lineEnd = eol > re && scalars[eol - 1] == "\r" ? eol - 1 : eol
            if firstOnLine && scalars[re..<lineEnd].allSatisfy(isBlank) {
                return Splice(from: ls, to: min(n, eol + 1), insert: [])
            }
            var after = re
            while after < n && isBlank(scalars[after]) { after += 1 }
            if after < n && scalars[after] == ")" {
                var before = rs
                while before > 0 && isBlank(scalars[before - 1]) { before -= 1 }
                return Splice(from: before, to: re, insert: [])
            }
            return Splice(from: rs, to: after, insert: [])
        }
    }
}
