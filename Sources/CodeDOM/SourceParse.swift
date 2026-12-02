// SourceParse.swift — Lisp source as text, with spans.
//
// The twin of the engine's src/source-parse/parse.lisp, line for line
// where it can be. It reads the standard syntax LEXICALLY: a token is
// its name and its package as strings; nothing is interned, no package
// is consulted, nothing is evaluated (`#.` is a node, not a value).
// Every node carries its span [start, end) in UNICODE SCALARS — the CL
// side counts characters, which in SBCL are code points, so a Swift
// `Character` (a grapheme cluster: CR LF is one) would be the wrong unit.
//
// RECOVERY, as there: a file whose text ends inside a list is parsed
// again treating a `(` in column 0 as the start of a new top-level form.

enum PackageMark: Equatable {
    case none            // unqualified
    case keyword         // :name
    case uninterned      // #:name
    case named(String)   // pkg:name / pkg::name

    var string: String? {
        if case .named(let s) = self { return s }
        return nil
    }
}

enum PKind: Equatable {
    case list, vector, token, string, comment, blockComment, char
    case quote, backquote, unquote, unquoteSplicing, function, readEval
    case feature, label, labelRef, dispatch, error
}

/// One parse node. A CLASS, because the builder keys tables by node
/// identity exactly as the CL builder's EQ hash tables do.
final class PNode {
    let kind: PKind
    let start: Int
    let end: Int
    let children: [PNode]
    let name: String?
    let package: PackageMark
    let internalP: Bool
    let text: String?
    let incompleteP: Bool

    init(_ kind: PKind, _ start: Int, _ end: Int, children: [PNode] = [], name: String? = nil,
         package: PackageMark = .none, internalP: Bool = false, text: String? = nil,
         incompleteP: Bool = false) {
        self.kind = kind; self.start = start; self.end = end; self.children = children
        self.name = name; self.package = package; self.internalP = internalP
        self.text = text; self.incompleteP = incompleteP
    }

    var isComment: Bool { kind == .comment || kind == .blockComment }
}

struct ParsedSource {
    let text: [Unicode.Scalar]
    let forms: [PNode]
    let recoveredP: Bool

    func slice(_ start: Int, _ end: Int) -> String {
        var s = String.UnicodeScalarView()
        s.append(contentsOf: text[start..<min(end, text.count)])
        return String(s)
    }
}

struct SourceParser {
    private let text: [Unicode.Scalar]
    private let len: Int
    private var pos = 0
    private var resync = false

    static func parse(_ text: [Unicode.Scalar]) -> ParsedSource {
        var p = SourceParser(text: text)
        var forms = p.parseTopLevel(resync: false)
        let recovered = forms.contains { ($0.kind == .list || $0.kind == .vector) && $0.incompleteP }
        if recovered { forms = p.parseTopLevel(resync: true) }
        return ParsedSource(text: text, forms: forms, recoveredP: recovered)
    }

    private init(text: [Unicode.Scalar]) {
        self.text = text
        self.len = text.count
    }

    private func peek(_ offset: Int = 0) -> Unicode.Scalar? {
        let i = pos + offset
        return i < len ? text[i] : nil
    }

    static func isWhitespace(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x20, 0x09, 0x0A, 0x0D, 0x0C: return true
        default: return false
        }
    }

    static func isTerminating(_ c: Unicode.Scalar) -> Bool {
        if isWhitespace(c) { return true }
        switch c {
        case "(", ")", "\"", "'", "`", ",", ";": return true
        default: return false
        }
    }

    private mutating func skipWhitespace() {
        while pos < len && Self.isWhitespace(text[pos]) { pos += 1 }
    }

    private func columnZero() -> Bool {
        pos == 0 || text[pos - 1] == "\n"
    }

    // ── atoms

    private mutating func readStringNode(_ start: Int) -> PNode {
        pos += 1
        var out = String.UnicodeScalarView()
        while true {
            guard let c = peek() else {
                return PNode(.string, start, pos, text: String(out), incompleteP: true)
            }
            if c == "\"" {
                pos += 1
                return PNode(.string, start, pos, text: String(out))
            } else if c == "\\" {
                pos += 1
                if let d = peek() { out.append(d); pos += 1 }
            } else {
                out.append(c); pos += 1
            }
        }
    }

    private mutating func readLineComment(_ start: Int) -> PNode {
        var end = pos
        while end < len && text[end] != "\n" { end += 1 }
        pos = end
        return PNode(.comment, start, end, text: slice(start, end))
    }

    private mutating func readBlockComment(_ start: Int) -> PNode {
        pos += 2
        var depth = 1
        while true {
            guard let c = peek() else {
                return PNode(.blockComment, start, pos, text: slice(start, pos), incompleteP: true)
            }
            if c == "|" && peek(1) == "#" {
                pos += 2
                depth -= 1
                if depth == 0 { return PNode(.blockComment, start, pos, text: slice(start, pos)) }
            } else if c == "#" && peek(1) == "|" {
                pos += 2; depth += 1
            } else {
                pos += 1
            }
        }
    }

    private func slice(_ a: Int, _ b: Int) -> String {
        var s = String.UnicodeScalarView()
        s.append(contentsOf: text[a..<b])
        return String(s)
    }

    /// The token's characters with escapes removed, which were escaped,
    /// the indices of its unescaped colons, and whether the text ended
    /// inside it.
    private mutating func scanToken() -> (chars: [Unicode.Scalar], escaped: [Bool], colons: [Int], incomplete: Bool) {
        var chars: [Unicode.Scalar] = []
        var escaped: [Bool] = []
        var colons: [Int] = []
        var incomplete = false
        func take(_ c: Unicode.Scalar, _ esc: Bool) {
            if !esc && c == ":" { colons.append(chars.count) }
            chars.append(c); escaped.append(esc)
        }
        loop: while true {
            guard let c = peek(), !Self.isTerminating(c) else { break }
            if c == "\\" {
                pos += 1
                if let d = peek() { take(d, true); pos += 1 } else { incomplete = true; break loop }
            } else if c == "|" {
                pos += 1
                inner: while true {
                    guard let d = peek() else { incomplete = true; break inner }
                    if d == "|" { pos += 1; break inner }
                    if d == "\\" {
                        pos += 1
                        if let e = peek() { take(e, true); pos += 1 }
                    } else {
                        take(d, true); pos += 1
                    }
                }
                if incomplete { break loop }
            } else {
                take(c, false); pos += 1
            }
        }
        return (chars, escaped, colons, incomplete)
    }

    /// CHARS[from, to) in the standard readtable case: unescaped letters
    /// upcased — CHAR-UPCASE, which in SBCL is a one-to-one simple case
    /// mapping (ß stays ß).
    private static func tokenCase(_ chars: [Unicode.Scalar], _ escaped: [Bool], _ from: Int, _ to: Int) -> String {
        var s = String.UnicodeScalarView()
        for i in from..<max(from, to) {
            s.append(escaped[i] ? chars[i] : LispChars.charUpcase(chars[i]))
        }
        return String(s)
    }

    private mutating func readTokenNode(_ start: Int, packageOverride: PackageMark? = nil) -> PNode {
        let (chars, escaped, colons, incomplete) = scanToken()
        let n = chars.count
        let package: PackageMark
        let name: String
        var internalP = false
        if let o = packageOverride {
            package = o; name = Self.tokenCase(chars, escaped, 0, n)
        } else if colons.isEmpty {
            package = .none; name = Self.tokenCase(chars, escaped, 0, n)
        } else if colons[0] == 0 {
            let from = (colons.count > 1 && colons[1] == 1) ? 2 : 1
            package = .keyword; name = Self.tokenCase(chars, escaped, from, n)
        } else {
            let first = colons[0]
            let double = colons.count > 1 && colons[1] == first + 1
            package = .named(Self.tokenCase(chars, escaped, 0, first))
            name = Self.tokenCase(chars, escaped, first + (double ? 2 : 1), n)
            internalP = double
        }
        return PNode(.token, start, pos, name: name, package: package, internalP: internalP,
                     incompleteP: incomplete)
    }

    // ── forms

    private mutating func readDelimited(_ start: Int, _ kind: PKind) -> PNode {
        pos += 1
        var children: [PNode] = []
        while true {
            skipWhitespace()
            guard let c = peek() else {
                return PNode(kind, start, pos, children: children, incompleteP: true)
            }
            if c == ")" {
                pos += 1
                return PNode(kind, start, pos, children: children)
            } else if resync && c == "(" && columnZero() {
                return PNode(kind, start, children.last.map { $0.end } ?? start + 1,
                             children: children, incompleteP: true)
            } else {
                children.append(readNode())
            }
        }
    }

    /// The comments and the one form that follow a prefix.
    private mutating func readOperand() -> (children: [PNode], found: Bool) {
        var children: [PNode] = []
        while true {
            skipWhitespace()
            let c = peek()
            if c == nil || c == ")" || (resync && c == "(" && columnZero()) {
                return (children, false)
            }
            let n = readNode()
            children.append(n)
            if !n.isComment { return (children, true) }
        }
    }

    private mutating func readPrefix(_ start: Int, _ width: Int, _ kind: PKind, name: String? = nil) -> PNode {
        pos += width
        let (children, found) = readOperand()
        return PNode(kind, start, children.last?.end ?? pos, children: children, name: name,
                     incompleteP: !found)
    }

    private mutating func readCharacterNode(_ start: Int) -> PNode {
        pos += 2
        guard peek() != nil else { return PNode(.char, start, pos, incompleteP: true) }
        let from = pos
        pos += 1
        while let c = peek(), !Self.isTerminating(c) { pos += 1 }
        return PNode(.char, start, pos, name: slice(from, pos))
    }

    private mutating func readFeature(_ start: Int, _ c: Unicode.Scalar) -> PNode {
        pos += 1
        let (test, foundTest) = readOperand()
        var form: [PNode] = []
        var foundForm = false
        if foundTest { (form, foundForm) = readOperand() }
        let children = test + form
        return PNode(.feature, start, children.last?.end ?? pos, children: children,
                     name: String(Character(c)), incompleteP: !(foundTest && foundForm))
    }

    private mutating func readNamedDispatch(_ start: Int, _ arg: String?, _ c: Unicode.Scalar) -> PNode {
        func named() -> String { (arg ?? "") + String(Character(LispChars.charUpcase(c))) }
        pos += 1
        func leaf(_ name: String) -> PNode {
            while let d = peek(), !Self.isTerminating(d) { pos += 1 }
            return PNode(.dispatch, start, pos, name: name)
        }
        if arg != nil && c == "=" { return readPrefix(start, 0, .label, name: arg) }
        if arg != nil && c == "#" { return PNode(.labelRef, start, pos, name: arg) }
        switch c {
        case "P", "p", "S", "s", "C", "c", "A", "a":
            return readPrefix(start, 0, .dispatch, name: named())
        case "X", "x", "B", "b", "O", "o", "R", "r", "*":
            return leaf(named())
        default:
            return leaf(String(Character(LispChars.charUpcase(c))))
        }
    }

    private mutating func readDispatch(_ start: Int) -> PNode {
        pos += 1
        let argStart = pos
        while let d = peek(), LispChars.decimalDigit(d) != nil { pos += 1 }
        let arg: String? = pos > argStart ? slice(argStart, pos) : nil
        guard let c = peek() else {
            return PNode(.error, start, pos, text: "# at end of text", incompleteP: true)
        }
        switch c {
        case "\\": pos = argStart - 1; return readCharacterNode(start)
        case "'": return readPrefix(start, 1, .function)
        case "(": return readDelimited(start, .vector)
        case "|": pos = argStart - 1; return readBlockComment(start)
        case ":": pos += 1; return readTokenNode(start, packageOverride: .uninterned)
        case ".": pos += 1; return readPrefix(start, 0, .readEval)
        case "+", "-": return readFeature(start, c)
        default:
            if Self.isTerminating(c) {
                return PNode(.error, start, pos, text: "# followed by a terminator")
            }
            return readNamedDispatch(start, arg, c)
        }
    }

    private mutating func readNode() -> PNode {
        let start = pos
        switch peek()! {
        case "(": return readDelimited(start, .list)
        case ")":
            pos += 1
            return PNode(.error, start, pos, text: "unmatched close parenthesis")
        case "\"": return readStringNode(start)
        case ";": return readLineComment(start)
        case "'": return readPrefix(start, 1, .quote)
        case "`": return readPrefix(start, 1, .backquote)
        case ",":
            let n = peek(1)
            return (n == "@" || n == ".") ? readPrefix(start, 2, .unquoteSplicing)
                                          : readPrefix(start, 1, .unquote)
        case "#": return readDispatch(start)
        default: return readTokenNode(start)
        }
    }

    private mutating func parseTopLevel(resync: Bool) -> [PNode] {
        self.resync = resync
        pos = 0
        var forms: [PNode] = []
        while true {
            skipWhitespace()
            if pos >= len { return forms }
            forms.append(readNode())
        }
    }
}
