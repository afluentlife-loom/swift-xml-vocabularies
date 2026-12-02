/// The grammar a parse reads, as the generator writes it
/// (Grammar*.generated.swift, from the CL engine's grammar JSON by
/// GrammarGenerator): every production of the REC's appendix A — number,
/// name, id, notes, ws:explicit, the REC's right-hand side — and its TERM,
/// stored flat. Nothing here is transcribed from the specification by hand;
/// what a term MEANS is PEG.swift's, and what a context-free grammar cannot
/// state is Notes.swift's.
///
/// A term is one row of three parallel arrays (op, a, b):
///
///   lit    a: the literal's index in `literals`
///   class  a: the character class's index in `classes` (its REC source)
///   nt     a: the production's index; b: 1 when the REC did not link the
///          mention (`{"unlinked": true}` in the JSON), else 0
///   xmlnt  a: XMLProduction's raw value (one of the six XML imports)
///   opt, star, plus   a: the term repeated
///   seq, alt          a: the first child's index in `kids`; b: the count
///   diff   a: A; b: B, for XML EBNF's `A - B`
public struct Grammar: Sendable {
    public enum Op: UInt8, Sendable {
        case lit = 0, `class`, nt, xmlnt, opt, star, plus, seq, alt, diff
    }

    /// The six productions XQuery imports from XML (xgc:xml-version),
    /// matched by hand in Notes.swift.
    public enum XMLProduction: Int32, Sendable, CaseIterable {
        case char = 0, s, ncname, qname, pitarget, charref

        public var name: String {
            switch self {
            case .char: return "Char"
            case .s: return "S"
            case .ncname: return "NCName"
            case .qname: return "QName"
            case .pitarget: return "PITarget"
            case .charref: return "CharRef"
            }
        }
    }

    /// The JSON's "grammar": "xquery-31" or "xpath-31".
    public let key: String
    // one entry per production, in the generated file's order
    public let numbers: [Int]
    public let names: [ProductionName]
    public let ids: [String]
    /// /* ws: explicit */
    public let explicitWhitespace: [Bool]
    public let notes: [[String]]
    public let rhs: [String]
    public let roots: [Int32]
    // the terms
    public let ops: [Op]
    public let a: [Int32]
    public let b: [Int32]
    public let kids: [Int32]
    public let literals: [String]
    /// Character classes as the REC writes them ([^"&], [#x20-#xD7FF] …).
    public let classSources: [String]
    /// A.3's reserved function names.
    public let reservedFunctionNames: [String]
    /// A.2.2's terminal classes: "delimiting" and "non-delimiting", each
    /// (isProduction, text).
    public let terminalClasses: [(String, [(Bool, String)])]
    /// The note catalogue: anchor and how many productions it governs.
    public let noteCatalogue: [(String, Int)]
    /// The productions the JSON says a port matches by hand.
    public let overrides: [String]
    /// A 4.0 grammar's "adopted": the names whose draft production the
    /// reader reads under 4.0 (the XQuery reader's *ADOPTED-40-PRODUCTIONS*
    /// that this grammar defines). Empty for a 3.1 grammar.
    public let adopted: [String]
    /// An XPath 4.0 grammar's "adopted-xpath": the names the XPath mode
    /// ALSO reads as the draft's, besides "adopted" (actions.lisp
    /// ADOPT-XPATH-40-PRODUCTIONS; cl plan-0054 S6, Swift plan-0046 Q1).
    /// Empty for every other grammar.
    public let adoptedXPath: [String]
    /// The CL engine revision the grammar JSON was written at (its
    /// "engine-revision", cl plan-0054 S3), nil when the file names none.
    public let engineRevision: String?

    /// The compiled character classes, by index.
    public let classes: [CharClass]
    /// Production index by name.
    let indexByName: [ProductionName: Int]
    /// Each production's index by ProductionName's raw value (-1: absent).
    let indexByNameRaw: [Int32]

    public init(key: String, numbers: [Int], names: [ProductionName], ids: [String],
                explicitWhitespace: [Bool], notes: [[String]], rhs: [String], roots: [Int32],
                ops: [UInt8], a: [Int32], b: [Int32], kids: [Int32], literals: [String],
                classSources: [String], reservedFunctionNames: [String],
                terminalClasses: [(String, [(Bool, String)])], noteCatalogue: [(String, Int)],
                overrides: [String], adopted: [String] = [], adoptedXPath: [String] = [],
                engineRevision: String? = nil) {
        self.key = key
        self.numbers = numbers
        self.names = names
        self.ids = ids
        self.explicitWhitespace = explicitWhitespace
        self.notes = notes
        self.rhs = rhs
        self.roots = roots
        self.ops = ops.map { Op(rawValue: $0)! }
        self.a = a
        self.b = b
        self.kids = kids
        self.literals = literals
        self.classSources = classSources
        self.reservedFunctionNames = reservedFunctionNames
        self.terminalClasses = terminalClasses
        self.noteCatalogue = noteCatalogue
        self.overrides = overrides
        self.adopted = adopted
        self.adoptedXPath = adoptedXPath
        self.engineRevision = engineRevision
        self.classes = classSources.map(CharClass.init(source:))
        var byName: [ProductionName: Int] = [:]
        var raw = [Int32](repeating: -1, count: ProductionName.allCases.count)
        for (i, n) in names.enumerated() {
            byName[n] = i
            raw[n.rawValue] = Int32(i)
        }
        self.indexByName = byName
        self.indexByNameRaw = raw
    }

    public var count: Int { names.count }

    /// The index of the production NAME, or nil when this grammar has none.
    public func index(of name: ProductionName) -> Int? {
        let i = indexByNameRaw[name.rawValue]
        return i < 0 ? nil : Int(i)
    }

    /// The children of a seq or alt term.
    @inline(__always)
    func children(_ t: Int) -> ArraySlice<Int32> {
        let start = Int(a[t])
        return kids[start..<(start + Int(b[t]))]
    }
}

/// A character class as the REC writes it, compiled as peg.lisp's
/// COMPILE-CHARCLASS compiles it: an optional `^', then characters and
/// ranges, a character written literally or as #xHHHH.
public struct CharClass: Sendable {
    public let source: String
    public let negate: Bool
    public let ranges: [(UInt32, UInt32)]

    public init(source: String) {
        self.source = source
        let s = Array(source.unicodeScalars)
        var i = 0
        var negate = false
        if let first = s.first, first == "^" {
            negate = true
            i = 1
        }
        func one() -> UInt32 {
            if s[i] == "#", i + 1 < s.count, s[i + 1] == "x" || s[i + 1] == "X" {
                var end = i + 2
                var v: UInt32 = 0
                while end < s.count, let d = Int(String(s[end]), radix: 16) {
                    v = v * 16 + UInt32(d)
                    end += 1
                }
                i = end
                return v
            }
            defer { i += 1 }
            return s[i].value
        }
        var ranges: [(UInt32, UInt32)] = []
        while i < s.count {
            let lo = one()
            if i < s.count, s[i] == "-", i + 1 < s.count {
                i += 1
                ranges.append((lo, one()))
            } else {
                ranges.append((lo, lo))
            }
        }
        self.negate = negate
        self.ranges = ranges
    }

    @inline(__always)
    public func matches(_ c: UInt32) -> Bool {
        var hit = false
        for (lo, hi) in ranges where lo <= c && c <= hi {
            hit = true
            break
        }
        return hit != negate
    }
}
