// SwiftSpans.swift — where an edit goes in a Swift file's text: the port of
// the CL reference's src/swift-dom/spans.lisp, rule for rule (the oracle in
// Tests/SwiftSyntaxDOMTests holds the two to the same results).
//
// An edit is a SPLICE: the scalars [from, to) of the text becoming
// `insert`. How a node sits among its siblings decides the separator — its
// PARENT's kind:
//   - a LINE list (statements, members, switch cases): lines of their own,
//     at the node's indentation, a blank line apart at top level; a node
//     owns the comment lines directly above it; a node sharing its line is
//     separated by `; `.
//   - a COMMA list (arguments, parameters, elements, …): `, `, or a comma
//     and a new line when the node starts its line.
//   - anything else (modifiers, attributes, …): a space.

import CodeDOM

/// One revision of a Swift file, as the editor needs it: the elements in
/// preorder with tag, kind, range, attributes and parent.
struct SwiftSnapshot {
    struct Element {
        let tag: String
        let kind: String
        let start: Int
        let end: Int
        /// Every attribute but @start / @end, in order.
        let attributes: [(name: String, value: String)]
        let parent: Int
        var children: [Int]
        let node: SyntaxDOMNode
    }
    let document: SwiftDocument
    let scalars: [Unicode.Scalar]
    let elements: [Element]
    var missing: Int { document.missingTokens }
    var unexpected: Int { document.unexpectedNodes }
    var text: String { document.text }
    var count: Int { elements.count }

    init(text: String, path: String?) {
        document = SwiftDocument.read(swift: text, path: path)
        scalars = document.tree.scalars
        var els: [Element] = []
        for n in document.tree.elements {
            let parent = n.parentNode?.elementIndex ?? -1
            var kind = "", start = 0, end = 0
            var attrs: [(name: String, value: String)] = []
            for a in n.attributeNodes {
                let name = a.nodeName?.localName ?? ""
                switch name {
                case "start": start = Int(a.value)!
                case "end": end = Int(a.value)!
                default:
                    if name == "kind" { kind = a.value }
                    attrs.append((name, a.value))
                }
            }
            els.append(Element(tag: n.tag, kind: kind, start: start, end: end, attributes: attrs,
                               parent: parent, children: [], node: n))
            if parent >= 0 { els[parent].children.append(els.count - 1) }
        }
        elements = els
    }

    func attr(_ i: Int, _ name: String) -> String? {
        elements[i].attributes.first { $0.name == name }?.value
    }
    func isToken(_ i: Int) -> Bool { elements[i].tag == "token" }
    func isComment(_ i: Int) -> Bool { elements[i].tag == "comment" }
    /// I's children that are syntax nodes: neither tokens nor comments.
    func syntaxChildren(_ i: Int) -> [Int] {
        elements[i].children.filter { !isToken($0) && !isComment($0) }
    }
    func slice(_ from: Int, _ to: Int) -> String {
        var s = ""
        s.unicodeScalars.append(contentsOf: scalars[from..<to])
        return s
    }
}

struct Splice {
    var from: Int
    var to: Int
    var insert: [Unicode.Scalar]
}

enum SpanOp { case replace, insertBefore, insertAfter, delete }

enum SwiftSpans {
    static let lineLists: Set<String> = ["codeBlockItemList", "memberBlockItemList", "switchCaseList"]
    static let commaLists: Set<String> = [
        "labeledExprList", "functionParameterList", "closureParameterList",
        "closureShorthandParameterList", "enumCaseParameterList", "arrayElementList",
        "dictionaryElementList", "genericArgumentList", "genericParameterList",
        "genericRequirementList", "inheritedTypeList", "enumCaseElementList",
        "patternBindingList", "tupleTypeElementList", "tuplePatternElementList",
        "conditionElementList", "switchCaseItemList", "catchItemList",
        "closureCaptureList", "availabilityArgumentList", "primaryAssociatedTypeList",
        "yieldedExpressionList", "differentiabilityArgumentList",
    ]
    static let notAppendableLists: Set<String> = ["attributeList", "declModifierList"]

    static func isListKind(_ kind: String) -> Bool { kind.count > 4 && kind.hasSuffix("List") }
    static func isBlank(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" }
    static func scalars(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }
}

extension SwiftSnapshot {
    func lineStart(_ i: Int) -> Int {
        var j = i
        while j > 0 && scalars[j - 1] != "\n" { j -= 1 }
        return j
    }

    /// The index of the newline at or after I, or the text's length.
    func eol(_ i: Int) -> Int {
        var j = i
        while j < scalars.count && scalars[j] != "\n" { j += 1 }
        return j
    }

    /// Where the line at I ends, before its CR LF or LF.
    func contentEnd(_ i: Int) -> Int {
        let e = eol(i)
        return e > i && scalars[e - 1] == "\r" ? e - 1 : e
    }

    /// The file's line end: CRLF when its first line ends so, else LF.
    var newline: [Unicode.Scalar] {
        guard let k = scalars.firstIndex(of: "\n") else { return ["\n"] }
        return k > 0 && scalars[k - 1] == "\r" ? ["\r", "\n"] : ["\n"]
    }

    func firstOnLine(_ i: Int) -> Bool {
        scalars[lineStart(i)..<i].allSatisfy(SwiftSpans.isBlank)
    }

    /// The blanks before I on its line, when only blanks are; else empty.
    func indent(_ i: Int) -> [Unicode.Scalar] {
        firstOnLine(i) ? Array(scalars[lineStart(i)..<i]) : []
    }

    /// The scalars [from, to) trimmed of space, tab and CR at both ends.
    func trimmed(_ from: Int, _ to: Int) -> [Unicode.Scalar] {
        var a = from, b = to
        func trim(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\r" }
        while a < b && trim(scalars[a]) { a += 1 }
        while b > a && trim(scalars[b - 1]) { b -= 1 }
        return Array(scalars[a..<b])
    }

    static func hasPrefix(_ s: [Unicode.Scalar], _ p: String) -> Bool {
        let q = Array(p.unicodeScalars)
        return s.count >= q.count && Array(s[0..<q.count]) == q
    }

    /// I starts its line and nothing but blanks or a // comment follows it.
    func aloneOnLine(_ i: Int) -> Bool {
        let re = elements[i].end
        let rest = trimmed(re, contentEnd(re))
        return firstOnLine(elements[i].start) && (rest.isEmpty || Self.hasPrefix(rest, "//"))
    }

    /// The end of the last token before I's start, or 0.
    func previousTokenEnd(_ i: Int) -> Int {
        let rs = elements[i].start
        var best = 0
        for k in elements.indices where isToken(k) && elements[k].end <= rs && elements[k].start < rs {
            best = max(best, elements[k].end)
        }
        return best
    }

    /// Where the lines I owns begin: its line's start, or above it the
    /// comment lines directly over it, never reaching back past the
    /// previous token. I must start its line; else its start.
    func ownedStart(_ i: Int) -> Int {
        let rs = elements[i].start
        guard firstOnLine(rs) else { return rs }
        let floor = previousTokenEnd(i)
        var at = lineStart(rs)
        while at > 0 {
            let ps = lineStart(at - 1)
            let line = trimmed(ps, at - 1)
            if ps >= floor && (Self.hasPrefix(line, "//") || Self.hasPrefix(line, "/*")
                               || Self.hasPrefix(line, "*")) {
                at = ps
            } else {
                break
            }
        }
        return at
    }

    func parentKind(_ i: Int) -> String {
        let p = elements[i].parent
        return p >= 0 ? elements[p].kind : ""
    }

    /// I is an element of the file's statement list.
    func topLevel(_ i: Int) -> Bool {
        let p = elements[i].parent
        return p >= 0 && elements[p].parent == 0
    }

    /// I's own trailing comma token, when its last child is one.
    func trailingComma(_ i: Int) -> Int? {
        guard let last = elements[i].children.last, isToken(last), attr(last, "kind") == "comma"
        else { return nil }
        return last
    }

    func siblings(_ i: Int) -> [Int] {
        let p = elements[i].parent
        return p >= 0 ? syntaxChildren(p) : [i]
    }

    /// The node an insert beside I or a delete of I acts on: I, or the
    /// outermost ancestor that is an ELEMENT of a collection and is I with at
    /// most its trailing comma. Never the file element.
    func siblingOf(_ i: Int) -> Int {
        var at = i
        while true {
            let p = elements[at].parent
            if p < 0 || SwiftSpans.isListKind(elements[p].kind) { break }
            let comma = trailingComma(p)
            if p > 0 && elements[p].start == elements[i].start
                && (elements[p].end == elements[i].end
                    || (comma.map { elements[$0].start == elements[i].end } ?? false)) {
                at = p
            } else {
                break
            }
        }
        let p = elements[at].parent
        return p >= 0 && SwiftSpans.isListKind(elements[p].kind) ? at : i
    }

    /// The splice OP at element I makes, CONTENT inserted or put in place.
    func spanSplice(_ op: SpanOp, _ i: Int, _ content: [Unicode.Scalar]) -> Splice {
        let n = scalars.count
        let rs = elements[i].start, re = elements[i].end
        let kind = parentKind(i)
        let nl = newline
        let ind = indent(rs)
        if op == .replace { return Splice(from: rs, to: re, insert: content) }
        let semi = SwiftSpans.scalars("; "), comma = SwiftSpans.scalars(", ")
        if SwiftSpans.lineLists.contains(kind) {
            if aloneOnLine(i) {
                let gap: [Unicode.Scalar] = topLevel(i) ? nl : []
                switch op {
                case .insertBefore:
                    let at = ownedStart(i)
                    return Splice(from: at, to: at, insert: ind + content + nl + gap)
                case .insertAfter:
                    let at = contentEnd(re)
                    return Splice(from: at, to: at, insert: nl + gap + ind + content)
                default:
                    let from = ownedStart(i)
                    var to = min(n, eol(re) + 1)
                    if topLevel(i) {
                        // and the blank lines after it
                        while to < n && trimmed(to, contentEnd(to)).isEmpty && eol(to) < n {
                            to = eol(to) + 1
                        }
                    }
                    return Splice(from: from, to: to, insert: [])
                }
            }
            switch op {
            case .insertBefore: return Splice(from: rs, to: rs, insert: content + semi)
            case .insertAfter: return Splice(from: re, to: re, insert: semi + content)
            default:
                var to = re
                while to < n && SwiftSpans.isBlank(scalars[to]) { to += 1 }
                if to < n && scalars[to] == ";" {
                    to += 1
                    while to < n && SwiftSpans.isBlank(scalars[to]) { to += 1 }
                }
                return Splice(from: rs, to: to, insert: [])
            }
        }
        if SwiftSpans.commaLists.contains(kind) {
            let own = trailingComma(i)
            let ownLine = firstOnLine(rs)
            switch op {
            case .insertBefore:
                return Splice(from: rs, to: rs, insert: ownLine ? content + [","] + nl + ind : content + comma)
            case .insertAfter:
                if ownLine, let own {
                    let at = elements[own].end
                    return Splice(from: at, to: at, insert: nl + ind + content + [","])
                }
                if ownLine { return Splice(from: re, to: re, insert: [","] + nl + ind + content) }
                let at = own.map { elements[$0].start } ?? re
                return Splice(from: at, to: at, insert: comma + content)
            default:
                let sibs = siblings(i)
                let k = sibs.firstIndex(of: i)!
                let next = k + 1 < sibs.count ? sibs[k + 1] : nil
                let prev = k > 0 ? sibs[k - 1] : nil
                if own != nil, let next { return Splice(from: rs, to: elements[next].start, insert: []) }
                if let own { return Splice(from: rs, to: elements[own].end, insert: []) }
                if let prev, let pc = trailingComma(prev) {
                    return Splice(from: elements[pc].start, to: re, insert: [])
                }
                return Splice(from: rs, to: re, insert: [])
            }
        }
        switch op {
        case .insertBefore: return Splice(from: rs, to: rs, insert: content + [" "])
        case .insertAfter: return Splice(from: re, to: re, insert: [" "] + content)
        default:
            var to = re
            while to < n && SwiftSpans.isBlank(scalars[to]) { to += 1 }
            if to > re { return Splice(from: rs, to: to, insert: []) }
            var from = rs
            while from > 0 && SwiftSpans.isBlank(scalars[from - 1]) { from -= 1 }
            return Splice(from: from, to: re, insert: [])
        }
    }

    /// The collection `append` to I adds to: I itself when it is one, else
    /// its first child collection (not its attributes or modifiers), else
    /// that of its member block, code block or accessor block; or nil.
    func resolveList(_ i: Int) -> Int? {
        if !isToken(i) && !isComment(i) && SwiftSpans.isListKind(elements[i].kind) { return i }
        if let k = syntaxChildren(i).first(where: {
            SwiftSpans.isListKind(elements[$0].kind)
                && !SwiftSpans.notAppendableLists.contains(elements[$0].kind)
        }) { return k }
        if let block = syntaxChildren(i).first(where: {
            ["memberBlock", "codeBlock", "accessorBlock"].contains(elements[$0].kind)
        }) { return resolveList(block) }
        return nil
    }

    /// The splice that appends CONTENT to the EMPTY collection LIST, or nil:
    /// between braces on a line of its own, one level in; inside parens or
    /// brackets as it stands; at the start of an empty file.
    func appendSplice(_ list: Int, _ content: [Unicode.Scalar]) -> Splice? {
        let nl = newline
        let p = elements[list].parent
        let sibs = p >= 0 ? elements[p].children : []
        let pos = sibs.firstIndex(of: list)
        let left = pos.flatMap { $0 > 0 ? sibs[$0 - 1] : nil }
        let right = pos.flatMap { $0 + 1 < sibs.count ? sibs[$0 + 1] : nil }
        let lk = left.flatMap { isToken($0) ? attr($0, "kind") : nil }
        let rk = right.flatMap { isToken($0) ? attr($0, "kind") : nil }
        if lk == "leftBrace", rk == "rightBrace", let left, let right {
            let ls = lineStart(elements[left].start)
            var k = ls
            while k < scalars.count && SwiftSpans.isBlank(scalars[k]) { k += 1 }
            let base = Array(scalars[ls..<k])
            return Splice(from: elements[left].end, to: elements[right].start,
                          insert: nl + base + SwiftSpans.scalars("    ") + content + nl + base)
        }
        if lk == "leftParen" || lk == "leftSquare", let left {
            return Splice(from: elements[left].end, to: elements[left].end, insert: content)
        }
        if p == 0 { return Splice(from: 0, to: 0, insert: content + nl) }
        return nil
    }
}
