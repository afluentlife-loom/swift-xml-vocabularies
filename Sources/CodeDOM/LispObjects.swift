// LispObjects.swift — the few Lisp objects the lexical builder makes.
//
// The engine's builder (src/code-dom/builder.lisp) turns each parse node
// into a LEXICAL form: lists are conses, a token is an UNINTERNED symbol
// of its name, a number is a number. Its element choice is then CL
// semantics over those objects — CONSP, SYMBOLP, (CDR (LAST FORM)), EQ
// identity in hash tables — so the port models exactly those objects,
// conses included, rather than a tidier tree that would have to
// re-derive what a dotted tail or a shared NIL does.
//
// Identity: a cons, a symbol and a kept-as-text construct are classes,
// and the CL builder's *LEX* table (object -> parse node) is a field on
// them (`pn`), set by REGISTER exactly where the CL side registers.

final class LCons {
    var car: LObj
    var cdr: LObj
    var pn: PNode?
    init(_ car: LObj, _ cdr: LObj) { self.car = car; self.cdr = cdr }
}

/// A lexical construct's marker kind (*LEX-MARKERS*).
enum MarkerKind: String {
    case backquote, unquote, unquoteSplicing = "unquote-splicing", feature, readEval = "read-eval", vector
}

final class LSym {
    let name: String
    var pn: PNode?
    var marker: MarkerKind?
    init(_ name: String, marker: MarkerKind? = nil) { self.name = name; self.marker = marker }

    /// NAME with every character CHAR-UPCASEd: what STRING-EQUAL compares,
    /// made once — SYM-EQ asks it of one symbol ~50 times per form.
    private(set) lazy var key: String = LispChars.upcaseKey(name)
}

/// LEX-TEXT: a construct kept as its text (#P, #S, #n#, an unknown
/// character name …).
final class LText {
    let text: String
    var pn: PNode?
    init(_ text: String) { self.text = text }
}

/// LEX-TAIL: a dotted tail kept whole, (k . ,x).
final class LTail {
    let form: LObj
    init(_ form: LObj) { self.form = form }
}

enum LNumberKind { case integer, ratio, float }

enum LObj {
    case null                       // NIL: the empty list, and a symbol
    case cons(LCons)
    case sym(LSym)
    case number(LNumberKind, String) // its PRINC text
    case string(String)
    case char(Unicode.Scalar)
    case text(LText)
    case tail(LTail)
    case bitVector(String)          // #*101, printed

    var isCons: Bool { if case .cons = self { return true }; return false }
    var isNull: Bool { if case .null = self { return true }; return false }
    var isList: Bool { isCons || isNull }
    var isSymbol: Bool {
        switch self { case .null, .sym: return true; default: return false }
    }
    var isString: Bool { if case .string = self { return true }; return false }
    var consCell: LCons? { if case .cons(let c) = self { return c }; return nil }

    var car: LObj { consCell?.car ?? .null }
    var cdr: LObj { consCell?.cdr ?? .null }

    /// SYMBOL-NAME, for a symbol (NIL's is "NIL").
    var symbolName: String? {
        switch self {
        case .null: return "NIL"
        case .sym(let s): return s.name
        default: return nil
        }
    }

    static func list(_ items: [LObj], tail: LObj = .null) -> LObj {
        var out = tail
        for x in items.reversed() { out = .cons(LCons(x, out)) }
        return out
    }

    func nthcdr(_ n: Int) -> LObj {
        var x = self
        for _ in 0..<n { x = x.cdr }
        return x
    }

    /// (CDR (LAST X)) is non-NIL: a dotted list.
    var isDotted: Bool {
        guard var c = consCell else { return false }
        while case .cons(let next) = c.cdr { c = next }
        return !c.cdr.isNull
    }

    /// ELEMENTS: X's elements as a proper list, a dotted tail as the last
    /// element; none for an atom.
    var elements: [LObj] {
        var out: [LObj] = []
        var x = self
        guard isCons else { return [] }
        while case .cons(let c) = x { out.append(c.car); x = c.cdr }
        if !x.isNull { out.append(x) }
        return out
    }

    /// PRINC-TO-STRING, for the objects the builder prints.
    var princ: String {
        switch self {
        case .null: return "NIL"
        case .sym(let s): return s.name
        case .number(_, let t): return t
        case .string(let s): return s
        case .char(let c): return String(Character(c))
        case .bitVector(let b): return b
        case .text(let t): return "#S(LEX-TEXT :TEXT \(t.text))"
        case .tail(let t): return "#S(LEX-TAIL :FORM \(t.form.princ))"
        case .cons: return "(" + printList { $0.princ } + ")"
        }
    }

    /// PRINC-TO-STRING as SBCL's PRETTY printer lays a list out (it is on
    /// by default): PPRINT-FILL with the right margin at 80 — an element
    /// goes to a new line, indented one past its list's `(`, when it would
    /// not fit on this one or the element before it broke. Only the
    /// builder's last-resort definition name reaches it (one file of the
    /// census: a defstruct whose name-and-options is `(,name …)').
    var prettyPrinc: String {
        var out = ""
        var column = 0
        LObj.fill(self, &out, &column, closers: 0)
        return out
    }

    private static let rightMargin = 80

    private static func fill(_ x: LObj, _ out: inout String, _ column: inout Int, closers: Int) {
        guard x.isCons else {
            let s = x.princ
            out += s; column += s.count
            return
        }
        let indent = column + 1
        out += "("; column += 1
        var items: [(LObj, dot: Bool)] = []
        var y = x
        while case .cons(let c) = y { items.append((c.car, false)); y = c.cdr }
        if !y.isNull { items.append((y, true)) }
        var brokeBefore = false
        for (i, (e, dot)) in items.enumerated() {
            let last = i == items.count - 1
            let tail = last ? closers + 1 : 0
            if i > 0 {
                let width = (dot ? 2 : 0) + e.princ.count + tail
                if brokeBefore || column + 1 + width > rightMargin {
                    out += "\n" + String(repeating: " ", count: indent); column = indent
                } else {
                    out += " "; column += 1
                }
                if dot { out += ". "; column += 2 }
            }
            let before = out.count
            fill(e, &out, &column, closers: last ? closers + 1 : 0)
            brokeBefore = out.dropFirst(before).contains("\n")
        }
        out += ")"; column += 1
    }

    /// PRIN1-TO-STRING, for the objects KEY-TEXT falls back to.
    var prin1: String {
        switch self {
        case .string(let s):
            var out = "\""
            for c in s.unicodeScalars {
                if c == "\"" || c == "\\" { out.append("\\") }
                out.unicodeScalars.append(c)
            }
            return out + "\""
        case .char(let c): return LispChars.prin1(c)
        case .text(let t): return "#S(LEX-TEXT :TEXT \(LObj.string(t.text).prin1))"
        case .cons: return "(" + printList { $0.prin1 } + ")"
        default: return princ
        }
    }

    private func printList(_ each: (LObj) -> String) -> String {
        var parts: [String] = []
        var x = self
        while case .cons(let c) = x { parts.append(each(c.car)); x = c.cdr }
        var s = parts.joined(separator: " ")
        if !x.isNull { s += " . " + each(x) }
        return s
    }
}

// MARK: - characters

enum LispChars {
    /// S with every character CHAR-UPCASEd (the key STRING-EQUAL compares).
    static func upcaseKey(_ s: String) -> String {
        if s.utf8.allSatisfy({ !(0x61...0x7A).contains($0) && $0 < 0x80 }) { return s }
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars { out.append(charUpcase(c)) }
        return String(out)
    }

    /// SBCL's CHAR-UPCASE: the simple uppercase mapping, only where it is
    /// a case PAIR (downcasing it gives the character back).
    static func charUpcase(_ c: Unicode.Scalar) -> Unicode.Scalar {
        if c.isASCII {
            if c.value >= 0x61 && c.value <= 0x7A { return Unicode.Scalar(c.value - 32)! }
            return c
        }
        let up = c.properties.uppercaseMapping.unicodeScalars
        guard up.count == 1, let u = up.first, u != c else { return c }
        let down = u.properties.lowercaseMapping.unicodeScalars
        return (down.count == 1 && down.first == c) ? u : c
    }

    /// DIGIT-CHAR-P in radix 10.
    static func decimalDigit(_ c: Unicode.Scalar) -> Int? {
        if c.value >= 0x30 && c.value <= 0x39 { return Int(c.value - 0x30) }
        if !c.isASCII, c.properties.numericType == .decimal, let v = c.properties.numericValue {
            return Int(v)
        }
        return nil
    }

    private static let controlNames = [
        "Nul", "Soh", "Stx", "Etx", "Eot", "Enq", "Ack", "Bel", "Backspace", "Tab", "Newline", "Vt",
        "Page", "Return", "So", "Si", "Dle", "Dc1", "Dc2", "Dc3", "Dc4", "Nak", "Syn", "Etb", "Can",
        "Em", "Sub", "Esc", "Fs", "Gs", "Rs", "Us"]

    /// The names NAME-CHAR accepts beyond the printed ones (case-insensitive).
    private static let aliases: [String: UInt32] = [
        "NULL": 0, "LINEFEED": 10, "LF": 10, "CR": 13, "ESCAPE": 27, "ALTMODE": 27, "SPACE": 32,
        "RUBOUT": 127, "DELETE": 127, "DEL": 127]

    /// NAME-CHAR, for the text after #\ when it is more than one character.
    static func nameChar(_ name: String) -> Unicode.Scalar? {
        let up = name.uppercased()
        if let i = controlNames.firstIndex(where: { $0.uppercased() == up }) {
            return Unicode.Scalar(UInt32(i))
        }
        if let v = aliases[up] { return Unicode.Scalar(v) }
        if up.hasPrefix("U+") || (up.hasPrefix("U") && up.count > 1) {
            let hex = up.hasPrefix("U+") ? String(up.dropFirst(2)) : String(up.dropFirst())
            if !hex.isEmpty, hex.allSatisfy({ $0.isHexDigit }), let v = UInt32(hex, radix: 16),
               let s = Unicode.Scalar(v) { return s }
        }
        return UnicodeNames.lookup(up.replacingOccurrences(of: "_", with: " "))
    }

    /// PRIN1 of a character, as SBCL prints it (probed 2026-10-14): ASCII
    /// graphics and SPACE as themselves (#\  — not #\Space), C0 and
    /// DEL by name, anything past ASCII by its Unicode name with `_' for
    /// spaces (#\GREEK_SMALL_LETTER_LAMDA), or U<hex> when it has none.
    static func prin1(_ c: Unicode.Scalar) -> String {
        let v = c.value
        if v < 32 { return "#\\" + controlNames[Int(v)] }
        if v < 127 { return "#\\" + String(Character(c)) }
        if v == 127 { return "#\\Rubout" }
        if v >= 160, let name = c.properties.name {
            return "#\\" + name.replacingOccurrences(of: " ", with: "_")
        }
        return "#\\U" + String(v, radix: 16, uppercase: true)
    }

    /// SBCL's CHAR-DOWNCASE, the mirror of CHAR-UPCASE.
    static func charDowncase(_ c: Unicode.Scalar) -> Unicode.Scalar {
        if c.isASCII {
            if c.value >= 0x41 && c.value <= 0x5A { return Unicode.Scalar(c.value + 32)! }
            return c
        }
        let down = c.properties.lowercaseMapping.unicodeScalars
        guard down.count == 1, let d = down.first, d != c else { return c }
        return charUpcase(d) == c ? d : c
    }
}

/// Unicode character names, built once on first need: SBCL's NAME-CHAR
/// knows every one, and a source file may write #\GREEK_SMALL_LETTER_PI.
enum UnicodeNames {
    private static let table: [String: Unicode.Scalar] = {
        var t: [String: Unicode.Scalar] = [:]
        for v in UInt32(0xA0)...UInt32(0x2FFFF) {
            if let s = Unicode.Scalar(v), let n = s.properties.name { t[n] = s }
        }
        return t
    }()
    static func lookup(_ name: String) -> Unicode.Scalar? { table[name] }
}
