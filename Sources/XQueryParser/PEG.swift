/// What a generated production MEANS: a port of the CL reader's
/// src/xquery/peg.lisp, the one interpreter of the productions in
/// Grammar*.generated.swift. What a recogniser cannot get from the
/// productions alone is next door in Notes.swift, one function per named
/// grammar note, as in notes.lisp.
///
/// peg.lisp's semantics, kept on purpose so the two parses agree node for
/// node:
/// - a production's result is memoised by (production, position), the
///   position taken AFTER the ignorable whitespace in front of it is
///   skipped (unless the caller is inside a ws:explicit production), which
///   is all the caller's context can change;
/// - ws:explicit is NOT inherited: each production binds its own lexical
///   flag (Notes.productionIsLexical);
/// - ALTERNATION IS UNORDERED, SO IT TAKES THE LONGEST MATCH (the first of
///   equals): the REC's `|' is unordered, and a first-wins choice reads
///   `2.5' as `2';
/// - `A - B' has exactly two shapes, SINGLE (one item A that B does not
///   start) and SPAN (the longest run of A holding no S, matched
///   lexically); a third is refused, not approximated;
/// - a repetition stops at a match that consumes nothing.

/// Recognise TEXT, as it is, against the production START: the parse tree,
/// or SyntaxError (XPST0003) with where and what was expected. Nil when
/// MODE's grammar has no production START.
public func recognize(_ text: String, start: ProductionName, mode: Mode) throws -> PNode? {
    guard let prod = mode.grammar.index(of: start) else { return nil }
    return try Peg(text.unicodeScalars.map(\.value), mode: mode).parse(prod)
}

/// The language a text is read as, and so the grammar: XQuery 3.1's, or
/// XPath 3.1's (plan-0031's generated grammar; plan-0036 D2), or XPath
/// 4.0's — the CL reader's XPath mode under :4.0, XQ::PARSE-XPATH-40: the
/// XPath 3.1 REC's grammar with the adopted names the XPath 4.0 draft's
/// (Grammar.xpath40Mode; plan-0046 D1).
public enum Mode: Sendable {
    case xquery
    case xpath
    case xpath40

    public var grammar: Grammar {
        switch self {
        case .xquery: return .xquery31
        case .xpath: return .xpath31
        case .xpath40: return .xpath40Mode
        }
    }

    /// Either XPath mode: the XPath grammar's start, nothing normalized.
    public var isXPath: Bool { self != .xquery }

    /// Is this the 4.0 generation (CK:*LANGUAGE-VERSION* :4.0)?
    public var is40: Bool { self == .xpath40 }
}

/// One node of the parse tree: a production that matched, its span (in
/// code points), and what it matched — productions and terminals.
public final class PNode: @unchecked Sendable {
    public let prod: Int32
    public let name: ProductionName
    public let start: Int
    public let end: Int
    public let kids: [Kid]

    init(prod: Int32, name: ProductionName, start: Int, end: Int, kids: [Kid]) {
        self.prod = prod
        self.name = name
        self.start = start
        self.end = end
        self.kids = kids
    }

    /// The production nodes under this one (peg.lisp SUB-NODES).
    public var subs: [PNode] {
        kids.compactMap { if case .node(let n) = $0 { return n } else { return nil } }
    }

    /// The first child production named NAME (CHILD).
    public func child(_ name: ProductionName) -> PNode? {
        for k in kids {
            if case .node(let n) = k, n.name == name { return n }
        }
        return nil
    }

    /// Every child production named NAME (CHILDREN).
    public func children(_ name: ProductionName) -> [PNode] {
        kids.compactMap { if case .node(let n) = $0, n.name == name { return n } else { return nil } }
    }

    /// Whether any terminal was matched directly under this node.
    public var hasToken: Bool {
        kids.contains { if case .token = $0 { return true } else { return false } }
    }
}

public enum Kid: Sendable {
    case node(PNode)
    /// A terminal matched directly under the node: its span.
    case token(Int, Int)
}

/// XPST0003, with where and what was expected.
public struct SyntaxError: Error, Sendable {
    public let position: Int
    public let expecting: [String]
}

/// An override: a production matched by hand (Notes.swift), called with
/// the production's index and the position after the skip; it appends its
/// children and answers the end.
typealias Override = (Peg, Int, Int, inout [Kid]) -> Int?

/// The parser state of one parse (peg.lisp's specials).
///
/// The technique: spec:doc-swift-grammar#memoised-descent (implements) “Each production is tried once at each place”.
final class Peg {
    let src: [UInt32]
    let mode: Mode
    let grammar: Grammar
    /// Mode.xquery under 4.0: a module that declares version "4.0"
    /// (XQueryReader.declaresVersion40). This mode's grammar is XQuery 3.1's
    /// either way; what it changes is the draft's Axis (Notes.xqueryForwardAxis,
    /// cl plan-0347).
    var v40 = false
    var lexical = false
    var furthest = 0
    private var expecting: [Expect] = []
    let tables: Notes.Tables
    // The memo, by (production, position): a flat table of node indexes
    // (0 unknown, -1 failed, k the node nodes[k - 1]) while it is small
    // enough, else a dictionary. A Swift Dictionary hashed with SipHash cost
    // a third of a parse.
    private var flatMemo: [Int32]
    private var nodes: [PNode] = []
    private var memo: [Int: PNode?] = [:]
    private let width: Int

    /// What a failure expected, kept cheap: its text is built only for the
    /// error message.
    enum Expect {
        case literal(Int)
        case charClass(Int)
        case text(String)
    }

    init(_ src: [UInt32], mode: Mode) {
        self.src = src
        self.mode = mode
        self.grammar = mode.grammar
        self.tables = Notes.tables(mode)
        self.width = src.count + 1
        let cells = grammar.count * width
        self.flatMemo = cells <= 1 << 22 ? [Int32](repeating: 0, count: cells) : []
    }

    /// The expected terminals at the furthest position, as text.
    var expectingText: [String] {
        expecting.map {
            switch $0 {
            case .literal(let k): return "\"\(grammar.literals[k])\""
            case .charClass(let k): return "[\(grammar.classSources[k])]"
            case .text(let t): return t
            }
        }
    }

    var count: Int { src.count }

    @inline(__always)
    func at(_ i: Int) -> UInt32? {
        i >= 0 && i < src.count ? src[i] : nil
    }

    /// Does the source hold TEXT at I?
    func lookingAt(_ i: Int, _ text: [UInt32]) -> Bool {
        guard i + text.count <= src.count else { return false }
        for (k, c) in text.enumerated() where src[i + k] != c { return false }
        return true
    }

    func lookingAt(_ i: Int, _ text: String) -> Bool {
        lookingAt(i, text.unicodeScalars.map(\.value))
    }

    func text(_ start: Int, _ end: Int) -> String {
        var s = String.UnicodeScalarView()
        for c in src[start..<end] { s.append(Unicode.Scalar(c) ?? "\u{FFFD}") }
        return String(s)
    }

    func noteFailure(_ pos: Int, _ what: Expect) {
        if pos > furthest {
            furthest = pos
            expecting.removeAll(keepingCapacity: true)
            expecting.append(what)
        } else if pos == furthest, expecting.count < 32 {
            expecting.append(what)
        }
    }

    func noteFailure(_ pos: Int, _ what: String) {
        noteFailure(pos, .text(what))
    }

    /// Ignorable whitespace and comments, unless the whitespace is explicit.
    @inline(__always)
    func skipIgnorable(_ pos: Int) -> Int {
        lexical ? pos : Notes.skipWhitespaceAndComments(self, pos)
    }

    /// The literal with index K at POS.
    func matchLiteral(_ k: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let p = skipIgnorable(pos)
        let text = tables.literalScalars[k]
        let end = p + text.count
        if lookingAt(p, text) && Notes.keywordBoundaryOK(self, nonDelimiting: tables.literalNonDelimiting[k], end: end) {
            out.append(.token(p, end))
            return end
        }
        noteFailure(p, .literal(k))
        return nil
    }

    /// A literal by its text (the overrides' MATCH-LITERAL).
    func matchLiteral(_ text: String, _ pos: Int, _ out: inout [Kid]) -> Int? {
        if let k = tables.literalIndex[text] { return matchLiteral(k, pos, &out) }
        let p = skipIgnorable(pos)
        let scalars = text.unicodeScalars.map(\.value)
        let end = p + scalars.count
        if lookingAt(p, scalars) && Notes.keywordBoundaryOK(self, nonDelimiting: tables.nonDelimiting.contains(text), end: end) {
            out.append(.token(p, end))
            return end
        }
        noteFailure(p, .text("\"\(text)\""))
        return nil
    }

    private func matchClass(_ k: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let p = skipIgnorable(pos)
        if let c = at(p), grammar.classes[k].matches(c) {
            out.append(.token(p, p + 1))
            return p + 1
        }
        noteFailure(p, .charClass(k))
        return nil
    }

    /// Match term T at POS, appending its children to OUT; OUT is left as
    /// it was when T fails.
    func matchTerm(_ t: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let mark = out.count
        let g = grammar
        var result: Int?
        switch g.ops[t] {
        case .lit: result = matchLiteral(Int(g.a[t]), pos, &out)
        case .class: result = matchClass(Int(g.a[t]), pos, &out)
        case .nt: result = matchProduction(Int(g.a[t]), pos, &out)
        case .xmlnt: result = Notes.matchXMLProduction(self, Grammar.XMLProduction(rawValue: g.a[t])!, pos, &out)
        case .opt: result = matchTerm(Int(g.a[t]), pos, &out) ?? pos
        case .star: result = matchStar(Int(g.a[t]), pos, &out)
        case .plus:
            if let e = matchTerm(Int(g.a[t]), pos, &out) {
                result = matchStar(Int(g.a[t]), e, &out)
            }
        case .seq:
            var p = pos
            result = p
            for sub in g.children(t) {
                guard let e = matchTerm(Int(sub), p, &out) else {
                    result = nil
                    break
                }
                p = e
                result = p
            }
        case .alt:
            // The best match so far keeps its children in OUT from MARK;
            // each later alternative appends after them, and replaces them
            // only when it reads further. No child array is copied.
            var best: Int?
            for sub in g.children(t) {
                let tried = out.count
                guard let e = matchTerm(Int(sub), pos, &out) else { continue }
                if best.map({ e > $0 }) ?? true {
                    if tried > mark { out.removeSubrange(mark..<tried) }
                    best = e
                } else if out.count > tried {
                    out.removeSubrange(tried...)
                }
            }
            result = best
        case .diff: result = matchDiff(t, pos, &out)
        }
        if result == nil, out.count > mark { out.removeSubrange(mark...) }
        return result
    }

    private func matchStar(_ sub: Int, _ pos: Int, _ out: inout [Kid]) -> Int {
        var p = pos
        while true {
            let mark = out.count
            if let e = matchTerm(sub, p, &out), e > p {
                p = e
            } else {
                if out.count > mark { out.removeSubrange(mark...) }
                return p
            }
        }
    }

    /// Does T match at POS (its children discarded)?
    func matches(_ t: Int, _ pos: Int) -> Bool {
        var scratch: [Kid] = []
        return matchTerm(t, pos, &scratch) != nil
    }

    /// peg.lisp's SAME-GRAMMAR-ITEM-P: the same item whatever its markup said.
    private func sameItem(_ x: Int, _ y: Int) -> Bool {
        let g = grammar
        guard g.ops[x] == g.ops[y] else { return false }
        switch g.ops[x] {
        case .nt, .lit, .class, .xmlnt: return g.a[x] == g.a[y]
        default: return false
        }
    }

    /// peg.lisp's DIFF-SHAPE and EXPAND-DIFF, matched directly.
    private func matchDiff(_ t: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let g = grammar
        let a = Int(g.a[t]), b = Int(g.b[t])
        // SPAN: (X* | X+) - (X* S X*), as (!S X)* or (!S X)+, lexical
        if g.ops[a] == .star || g.ops[a] == .plus, g.ops[b] == .seq, g.b[b] == 3 {
            let parts = Array(g.children(b)).map(Int.init)
            let x = Int(g.a[a])
            if g.ops[parts[0]] == .star, g.ops[parts[2]] == .star,
               sameItem(Int(g.a[parts[0]]), x), sameItem(Int(g.a[parts[2]]), x) {
                let sep = parts[1]
                let saved = lexical
                lexical = true
                defer { lexical = saved }
                var p = pos
                var count = 0
                while true {
                    if matches(sep, p) { break }
                    let mark = out.count
                    if let e = matchTerm(x, p, &out), e > p {
                        p = e
                        count += 1
                    } else {
                        if out.count > mark { out.removeSubrange(mark...) }
                        break
                    }
                }
                return g.ops[a] == .plus && count == 0 ? nil : p
            }
        }
        // SINGLE: one item A that B does not start here
        switch g.ops[a] {
        case .nt, .class, .xmlnt, .lit:
            return matches(b, pos) ? nil : matchTerm(a, pos, &out)
        default:
            fatalError("unsupported difference shape in the grammar: \(g.termJSON(t).text)")
        }
    }

    /// A production at POS: skipped into (unless lexical), memoised,
    /// matched by its override or its term, with its own lexical flag.
    func matchProduction(_ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let pos = lexical ? pos : Notes.skipWhitespaceAndComments(self, pos)
        let key = prod &* width &+ pos
        if !flatMemo.isEmpty {
            let cell = flatMemo[key]
            if cell < 0 { return nil }
            if cell > 0 {
                let node = nodes[Int(cell) - 1]
                out.append(.node(node))
                return node.end
            }
        } else if let hit = memo[key] {
            guard let node = hit else { return nil }
            out.append(.node(node))
            return node.end
        }
        let saved = lexical
        lexical = tables.lexical[prod]
        var kids: [Kid] = []
        let end: Int?
        if let f = tables.overrides[prod] {
            end = f(self, prod, pos, &kids)
        } else {
            end = matchTerm(Int(grammar.roots[prod]), pos, &kids)
        }
        lexical = saved
        guard let end else {
            if flatMemo.isEmpty { memo[key] = .some(nil) } else { flatMemo[key] = -1 }
            return nil
        }
        let node = PNode(prod: Int32(prod), name: grammar.names[prod], start: pos, end: end, kids: kids)
        if flatMemo.isEmpty {
            memo[key] = .some(node)
        } else {
            nodes.append(node)
            flatMemo[key] = Int32(nodes.count)
        }
        out.append(.node(node))
        return end
    }

    /// The production named NAME at POS.
    func matchProduction(_ name: ProductionName, _ pos: Int, _ out: inout [Kid]) -> Int? {
        guard let i = grammar.index(of: name) else { return nil }
        return matchProduction(i, pos, &out)
    }

    /// Parse the whole source against PROD (peg.lisp PARSE-PRODUCTION).
    func parse(_ prod: Int) throws -> PNode {
        var kids: [Kid] = []
        let end = matchProduction(prod, 0, &kids)
        // A.2.4.1: whitespace is allowed after the last terminal
        let final = end.map { Notes.skipWhitespaceAndComments(self, $0) }
        if let final, final == src.count, case .node(let n)? = kids.last {
            return n
        }
        throw SyntaxError(position: max(furthest, final ?? 0), expecting: expectingText)
    }
}
