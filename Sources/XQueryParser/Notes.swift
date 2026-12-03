import XDM

/// The named grammar notes and the sections they hang off: a port of the
/// CL reader's src/xquery/notes.lisp, THE WHOLE HAND-WRITTEN PART OF THE
/// RECOGNISER. The productions came out of the REC's markup (via the
/// grammar JSON); PEG.swift says once what a production means; what is
/// left is what a context-free grammar cannot state, and the REC
/// enumerates it: seven notes, `/* gn: … */', `/* xgc: … */' and `/* ws:
/// … */', attached to productions the JSON names. Each note is one entry
/// of `notes`, with the productions it governs — checked against the
/// JSON's own attachments (GrammarTests) — and what implements it.
///
/// Two sections that are not named notes are here too, as in notes.lisp:
/// A.2.4.1 Default Whitespace Handling (the rule ws:explicit switches off)
/// and A.2.2 Terminal Delimitation (where the boundary rule is stated).
///
/// THE OVERRIDES. The JSON lists 32 productions a port matches by hand
/// (`overrideDispositions`). Under 3.1 seven of them change what is
/// matched — the reserved-name guard on three, CommonContent's `{{', and
/// A.2.2's guard on the three numeric literals (plan-0031) — and the
/// other 25 are XQuery 4.0's, inert under 3.1 exactly as notes.lisp's are
/// (each tests *LANGUAGE-VERSION* first). XPath mode reads the XPath 3.1
/// REC's grammar (plan-0036 D2), and the overrides keyed by a name that
/// grammar has apply to it as notes.lisp's do (its *OVERRIDES* is keyed by
/// name). It has ONE tokenizer decision of its own, which the generated
/// grammar cannot carry and the CL engine's XPath parser (src/parser, the
/// export's oracle) makes: `xpathModeOverrides`.
enum Notes {
    struct Note {
        let anchor: String
        let governs: [String]
        let implementedBy: String
        let decision: String
    }

    static let notes: [Note] = [
        Note(anchor: "id-terminal-delimitation", governs: [],
             implementedBy: "keywordBoundaryOK; numericLiteralBoundaryOK",
             decision: "A.2.2: after a NON-DELIMITING terminal the next character may not be a name character (`:' excepted: `child::' is the axis keyword), so the literal `for' never matches inside `format'. The same rule where T is a numeric literal, a PRODUCTION: a NameStartChar right after it is refused, so `10div 3' is XPST0003 (notes.lisp, plan-0031 H3)."),
        Note(anchor: "DefaultWhitespaceHandling", governs: [],
             implementedBy: "skipWhitespaceAndComments",
             decision: "A.2.4.1: ignorable whitespace and comments are skipped before every terminal outside a ws:explicit production, on entry to every production, and once more at the end of input."),
        Note(anchor: "parse-note-comments", governs: ["Comment"],
             implementedBy: "skipComment",
             decision: "Comments are consumed by the whitespace skipper, nested and counted; an unbalanced `(:' opens no comment and is left to the terminal in front of it."),
        Note(anchor: "ws-explicit",
             governs: ["Pragma", "Wildcard", "DirElemConstructor", "DirAttributeList", "DirAttributeValue",
                       "DirCommentConstructor", "DirCommentContents", "DirPIConstructor", "DirPIContents",
                       "CDataSection", "CDataSectionContents", "StringConstructor", "StringConstructorContent",
                       "StringConstructorChars", "DecimalLiteral", "DoubleLiteral", "StringLiteral",
                       "URIQualifiedName", "BracedURILiteral", "PredefinedEntityRef", "Comment"],
             implementedBy: "productionIsLexical",
             decision: "Each production binds its own lexical flag on entry, so the notation is not inherited; entering a marked production from unmarked context still skips the gap in front of it."),
        Note(anchor: "parse-note-parens", governs: ["FunctionCall"],
             implementedBy: "skipWhitespaceAndComments",
             decision: "Realised by order: the skipper runs before an ArgumentList's `(' and eats a comment whole, so `address (: c :)' is no FunctionCall."),
        Note(anchor: "parse-note-leading-lone-slash", governs: ["PathExpr"],
             implementedBy: "the longest-match alternation; Reader.pathExpr's `<' refusal",
             decision: "No recogniser code: [108]'s greedy `?' takes the RelativePathExpr whenever one starts. Except `<' in XQuery, decided by the token in the [108] action (REFUSE-LONE-SLASH-BEFORE-LESS-THAN)."),
        Note(anchor: "parse-note-occurrence-indicators", governs: ["OccurrenceIndicator"],
             implementedBy: "the greedy `?' of SequenceType",
             decision: "No code: an indicator that can be read as an occurrence indicator is."),
        Note(anchor: "parse-note-reserved-function-names", governs: ["FunctionDecl", "FunctionCall", "NamedFunctionRef"],
             implementedBy: "reservedNameGuard",
             decision: "A post-check on the three productions: one whose EQName child is an unprefixed name of A.3 (the JSON's list) fails, so `element(foo)' is left to ElementTest."),
        Note(anchor: "parse-note-xml-version", governs: ["PITarget", "CharRef", "QName", "NCName", "S", "Char"],
             implementedBy: "matchXMLProduction",
             decision: "The six imported productions, matched by hand, with nothing skipped inside: `prefix : localname' is no QName."),
    ]

    /// The JSON's overrides, and what each does under XQuery 3.1.
    static let overrideDispositions: [(String, String)] = [
        ("FunctionCall", "3.1: reservedNameGuard"),
        ("NamedFunctionRef", "3.1: reservedNameGuard"),
        ("FunctionDecl", "3.1: reservedNameGuard (4.0's ParamListWithDefaults inert)"),
        ("CommonContent", "3.1: matchCommonContent (`{{' is the escaped brace)"),
        ("IntegerLiteral", "3.1: numericDelimitationGuard (A.2.2, `10div 3')"),
        ("DecimalLiteral", "3.1: numericDelimitationGuard (A.2.2)"),
        ("DoubleLiteral", "3.1: numericDelimitationGuard (A.2.2)"),
        ("AnnotatedDecl", "4.0 only: ItemTypeDecl, LabeledRecordTypeDecl (NominativeRecordTypeDecl until the 28 October 2026 draft)"),
        ("AnyFunctionTest", "4.0 only: AnyFunctionType"),
        ("AtomicOrUnionType", "4.0 only: EnumerationType"),
        ("AttributeTest", "4.0 only: AttributeNodeType"),
        ("BinaryDigits", "4.0 only: a production 3.1 does not have"),
        ("ContextItemDecl", "4.0 only: ContextValueDecl"),
        ("Digits", "4.0 only: the digit run with underscores; 3.1's Digits is matched as written"),
        ("DocumentTest", "4.0 only: DocumentNodeType"),
        ("ElementTest", "4.0 only: ElementNodeType"),
        ("ForBinding", "4.0 only: ForMemberBinding, ForEntryBinding"),
        ("ForwardAxis", "4.0 only: Axis"),
        ("HexDigits", "4.0 only: a production 3.1 does not have"),
        ("ItemType", "4.0 only: JNodeType, AnyXNodeType"),
        ("MapTest", "4.0 only: RecordType"),
        ("NodeTest", "4.0 only: JNodeType, UnionNodeTest, DynamicNodeTest"),
        ("ParenthesizedItemType", "4.0 only: ChoiceItemType"),
        ("PositionalArguments", "4.0 only: a production 3.1 does not have"),
        ("PostfixExpr", "4.0 only: MethodCall"),
        ("StringTemplate", "4.0 only: a production 3.1 does not have"),
        ("StringTemplateVariablePart", "4.0 only: a production 3.1 does not have"),
        ("TypedFunctionTest", "4.0 only: TypedFunctionType"),
        ("TypedMapTest", "4.0 only: TypedMapType"),
        ("TypeswitchExpr", "4.0 only: BracedTypeswitchCases"),
        ("UnreservedNCName", "4.0 only: a production 3.1 does not have"),
        ("UnreservedName", "4.0 only: a production 3.1 does not have"),
    ]

    // MARK: - A.2.4.1 and gn:comments

    /// S, from XML 1.0.
    @inline(__always)
    static func isXMLSpace(_ c: UInt32) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A
    }

    static func skipWhitespaceAndComments(_ peg: Peg, _ pos: Int) -> Int {
        var p = pos
        let n = peg.count
        while true {
            while p < n, isXMLSpace(peg.src[p]) { p += 1 }
            if p + 1 < n, peg.src[p] == 0x28, peg.src[p + 1] == 0x3A {
                guard let e = skipComment(peg, p) else { return p }
                p = e
            } else {
                return p
            }
        }
    }

    /// POS is at `(:'; the position after the `:)' that balances it, or
    /// nil when none does (then `(:' opens no comment).
    static func skipComment(_ peg: Peg, _ pos: Int) -> Int? {
        var p = pos + 2, depth = 1
        let n = peg.count
        while true {
            if p + 1 >= n {
                peg.noteFailure(pos, "\":)\" closing a comment")
                return nil
            }
            let c = peg.src[p], d = peg.src[p + 1]
            if c == 0x28, d == 0x3A {
                depth += 1
                p += 2
            } else if c == 0x3A, d == 0x29 {
                depth -= 1
                p += 2
                if depth == 0 { return p }
            } else {
                p += 1
            }
        }
    }

    // MARK: - A.2.2 Terminal Delimitation

    /// May a literal that ends at END stand there? Not when it is
    /// non-delimiting and a name character follows (`for' in `format'),
    /// the colon excepted (`child::').
    @inline(__always)
    static func keywordBoundaryOK(_ peg: Peg, nonDelimiting: Bool, end: Int) -> Bool {
        guard nonDelimiting, end < peg.count else { return true }
        let c = peg.src[end]
        return c == 0x3A || !XMLNames.isNameChar(c)
    }

    /// NUMERIC-LITERAL-BOUNDARY-OK-P: a numeric literal ending at END may
    /// not run into a NameStartChar (`10div 3' is XPST0003).
    static func numericLiteralBoundaryOK(_ peg: Peg, _ end: Int) -> Bool {
        end >= peg.count || !XMLNames.isNCNameStartChar(peg.src[end])
    }

    // MARK: - ws:explicit and xgc:xml-version: is a production lexical?

    static let directContentProductions: Set<ProductionName> = [
        .DirElemContent, .DirectConstructor, .CommonContent, .ElementContentChar,
        .QuotAttrValueContent, .AposAttrValueContent, .QuotAttrContentChar, .AposAttrContentChar,
    ]

    /// Does A.2.4.1 NOT apply inside this production? notes.lisp's
    /// PRODUCTION-LEXICAL-P: ws:explicit; the xgc:xml-version productions;
    /// the direct constructor's content productions, whose terminals match
    /// whitespace; the A.2.1 terminal symbols defined by a production but
    /// unmarked (IntegerLiteral, Digits, EscapeQuot, EscapeApos), since a
    /// terminal is one symbol.
    static func productionIsLexical(_ g: Grammar, _ i: Int) -> Bool {
        let name = g.names[i]
        return g.explicitWhitespace[i]
            || g.notes[i].contains("parse-note-xml-version")
            || directContentProductions.contains(name)
            || name == .IntegerLiteral || name == .Digits || name == .EscapeQuot || name == .EscapeApos
    }

    // MARK: - xgc:xml-version: the six imported productions

    static func matchNCName(_ peg: Peg, _ pos: Int) -> Int? {
        guard let c = peg.at(pos), XMLNames.isNCNameStartChar(c) else { return nil }
        var p = pos + 1
        while let c = peg.at(p), XMLNames.isNCNameChar(c) { p += 1 }
        return p
    }

    /// The grammar's Char terminal: XML 1.0's Char, the owner's
    /// (QueryTextChars, XDM; cl plan-0338).
    static func isXMLChar(_ c: UInt32) -> Bool {
        QueryTextChars.isXMLChar(c)
    }

    static func matchXML(_ peg: Peg, _ x: Grammar.XMLProduction, _ p: Int) -> Int? {
        switch x {
        case .char:
            if let c = peg.at(p), isXMLChar(c) { return p + 1 }
            return nil
        case .s:
            var e = p
            while let c = peg.at(e), isXMLSpace(c) { e += 1 }
            return e > p ? e : nil
        case .ncname:
            return matchNCName(peg, p)
        case .qname:
            // NOTHING IS SKIPPED AROUND THE COLON
            guard let e = matchNCName(peg, p) else { return nil }
            return peg.at(e) == 0x3A ? (matchNCName(peg, e + 1) ?? e) : e
        case .pitarget:
            guard let e = matchNCName(peg, p) else { return nil }
            return e - p == 3 && peg.text(p, e).lowercased() == "xml" ? nil : e
        case .charref:
            guard peg.at(p) == 0x26, peg.at(p + 1) == 0x23 else { return nil }
            let hex = peg.at(p + 2) == 0x78
            let start = hex ? p + 3 : p + 2
            var e = start
            while let c = peg.at(e), hex ? isHexDigit(c) : (0x30...0x39).contains(c) { e += 1 }
            return e > start && peg.at(e) == 0x3B ? e + 1 : nil
        }
    }

    static func isHexDigit(_ c: UInt32) -> Bool {
        (0x30...0x39).contains(c) || (0x41...0x46).contains(c) || (0x61...0x66).contains(c)
    }

    /// Whitespace skipped BEFORE entry (the XQuery side's rule), never inside.
    static func matchXMLProduction(_ peg: Peg, _ x: Grammar.XMLProduction, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let p = peg.skipIgnorable(pos)
        if let e = matchXML(peg, x, p) {
            out.append(.token(p, e))
            return e
        }
        peg.noteFailure(p, x.name)
        return nil
    }

    // MARK: - xgc:reserved-function-names

    /// An unprefixed name of A.3 (the grammar's own list), as written.
    static func isReservedFunctionName(_ text: String, _ reserved: Set<String>) -> Bool {
        if text.contains(":") { return false }
        if text.unicodeScalars.count > 1, text.hasPrefix("Q") { return false }
        return reserved.contains(trimXMLSpace(text))
    }

    static func trimXMLSpace(_ text: String) -> String {
        let s = text.unicodeScalars
        guard let first = s.firstIndex(where: { !isXMLSpace($0.value) }),
              let last = s.lastIndex(where: { !isXMLSpace($0.value) }) else { return "" }
        return String(s[first...last])
    }

    static func reservedNameGuard(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let mark = out.count
        guard let end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out) else { return nil }
        for k in out[mark...] {
            if case .node(let n) = k, n.name == .EQName {
                if isReservedFunctionName(peg.text(n.start, n.end), peg.tables.reserved) {
                    out.removeSubrange(mark...)
                    return nil
                }
                break
            }
        }
        return end
    }

    /// CommonContent: at `{{' it is the escaped brace (XQuery 3.1 §3.9.1),
    /// and not from the whitespace in front of it.
    /// The names XQuery 4.0's Axis adds to XQuery 3.1's ForwardAxis and
    /// ReverseAxis (spec:xquery-40#axes “Axes”): the four -or-self axes, `item',
    /// and `namespace' (`XQuery supports the namespace axis').
    static let xquery40Axes = ["following-or-self", "following-sibling-or-self", "preceding-or-self",
                               "preceding-sibling-or-self", "item", "namespace"]

    /// [113] ForwardAxis in Mode.xquery: its own term, and under 4.0 each of
    /// `xquery40Axes' and `::', the furthest read winning, the production's
    /// own on a tie — the draft's Axis as notes.lisp installs it over
    /// ForwardAxis (INSTALL-DRAFT-ALTERNATIVE "ForwardAxis" "Axis"), for a
    /// module that declares version "4.0". Until cl plan-0347 this mode read
    /// the 3.1 names alone under any declaration.
    static func xqueryForwardAxis(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        var best: [Kid] = []
        var end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &best)
        if peg.v40 {
            for name in xquery40Axes {
                var kids: [Kid] = []
                if let e = peg.matchLiteral(name, pos, &kids).flatMap({ peg.matchLiteral("::", $0, &kids) }),
                   end.map({ e > $0 }) ?? true {
                    end = e
                    best = kids
                }
            }
        }
        if end != nil { out.append(contentsOf: best) }
        return end
    }

    static func matchCommonContent(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let brace = skipWhitespaceAndComments(peg, pos)
        if !peg.lookingAt(brace, [0x7B, 0x7B]) {
            return peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out)
        }
        if brace == pos { return peg.matchLiteral("{{", pos, &out) }
        return nil
    }

    /// INSTALL-NUMERIC-DELIMITATION-GUARD: the production's match, refused
    /// where it runs straight into a NameStartChar.
    static func numericDelimitationGuard(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let mark = out.count
        guard let end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out) else { return nil }
        if numericLiteralBoundaryOK(peg, end) { return end }
        out.removeSubrange(mark...)
        peg.noteFailure(end, "a symbol separator (A.2.2)")
        return nil
    }

    // MARK: - XPath mode's tokenizer decision

    /// What XPath mode decides that the XPath 3.1 grammar does not say.
    static let xpathModeOverrides: [(String, String)] = [
        ("KeySpecifier", "XPath 3.1 A.2.1's longest token: an NCName key directly followed by `:' and a name is a QName token, which no KeySpecifier is (`$m?a:true()' is XPST0003, as src/parser's \"a lookup key is an NCName, not the QName a:true\"; QT3 MapConstructor-025)"),
    ]

    /// XPath's tokenizer takes the longest token (XPath 3.1 A.2.1 Terminal
    /// Symbols: `the longest possible match that is consistent with the
    /// EBNF is used'): after `?', `a:true' is ONE token, a QName, and a
    /// KeySpecifier's name is an NCName, so `$m?a:true()' is XPST0003 where
    /// the scannerless reader reads the key `a' and a map entry's `:'. The
    /// CL engine's XPath parser refuses it; its reader, in either mode,
    /// does not (plan-0036 S4).
    static func xpathKeySpecifier(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        let mark = out.count
        guard let end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out) else { return nil }
        let ncname = out[mark...].contains { if case .node(let n) = $0 { return n.name == .NCName } else { return false } }
        if ncname, peg.at(end) == 0x3A, let c = peg.at(end + 1), XMLNames.isNCNameStartChar(c) {
            out.removeSubrange(mark...)
            peg.noteFailure(end, "a lookup key (a QName is no NCName)")
            return nil
        }
        return end
    }

    // MARK: - XPath 4.0 (notes.lisp's :4.0 overrides, plan-0046 D1)
    //
    // The overrides notes.lisp installs by NAME and gates on
    // CK:*LANGUAGE-VERSION* :4.0, read by the XPath mode as by the XQuery
    // reader (its *OVERRIDES* is keyed by name). Under the 3.1 modes they
    // are not installed, which is what their gate amounts to there.

    /// One draft alternative: the draft production's TERM, its children
    /// spliced into the 3.1 node (a draft NAME in INSTALL-DRAFT-ALTERNATIVE),
    /// or the production as ONE child (a term `(:nt NAME)').
    enum Draft {
        case term(ProductionName)
        case node(ProductionName)
    }

    /// INSTALL-DRAFT-ALTERNATIVE: the 3.1 production's term and, under 4.0,
    /// each draft alternative; the furthest read wins, the 3.1 production on
    /// a tie, an earlier draft over a later.
    static func draftAlternative(_ drafts: [Draft]) -> Override {
        return { peg, prod, pos, out in
            var best: [Kid] = []
            var end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &best)
            for d in drafts {
                var kids: [Kid] = []
                let e: Int?
                switch d {
                case .term(let name):
                    guard let i = peg.grammar.index(of: name) else { continue }
                    e = peg.matchTerm(Int(peg.grammar.roots[i]), pos, &kids)
                case .node(let name):
                    e = peg.matchProduction(name, pos, &kids)
                }
                if let e, end.map({ e > $0 }) ?? true {
                    end = e
                    best = kids
                }
            }
            if end != nil { out.append(contentsOf: best) }
            return end
        }
    }

    /// MATCH-SIMPLE-NODE-TEST: [118] NodeTest's own term, and under 4.0 also
    /// the draft's JNodeType, the longer winning (spec:xpath-40#node-tests “Node Tests”:
    /// SimpleNodeTest ::= TypeTest | Selector, TypeTest ::= GNodeType |
    /// XNodeType | JNodeType) — and the draft's AnyXNodeType, `xnode()', an
    /// XNodeType the 3.1 KindTest does not spell (cl plan-0209 S2; cl
    /// plan-0334), each in turn, the longer winning.
    static func matchSimpleNodeTest(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        var kids: [Kid] = []
        var end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &kids)
        for draft in [ProductionName.JNodeType, .AnyXNodeType] {
            var dkids: [Kid] = []
            if let e = peg.matchProduction(draft, pos, &dkids), end.map({ e > $0 }) ?? true {
                end = e
                kids = dkids
            }
        }
        if end != nil { out.append(contentsOf: kids) }
        return end
    }

    /// MATCH-NODE-TEST: the simple node test, and where none matches and the
    /// test follows an axis's `::' or `@', the draft's UnionNodeTest ::= "("
    /// (SimpleNodeTest ++ "|") ")" over the 3.1 NodeTest, or its
    /// DynamicNodeTest ::= EnclosedExpr. spec:xpath-40#abbrev “Abbreviated Syntax”:
    /// `An abbreviated axis step that omits the axis name must use a
    /// SimpleNodeTest rather than a UnionNodeTest or an EnclosedExpr.'
    static func matchNodeTest(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        if let e = matchSimpleNodeTest(peg, prod, pos, &out) { return e }
        var before = pos - 1
        while before >= 0, isXMLSpace(peg.src[before]) { before -= 1 }
        guard before >= 0,
              peg.src[before] == 0x40 || (before > 0 && peg.src[before - 1] == 0x3A && peg.src[before] == 0x3A)
        else { return nil }
        // (:alt (:seq "(" NodeTest (:star (:seq "|" NodeTest)) ")") EnclosedExpr)
        var union: [Kid] = []
        var unionEnd: Int?
        if var p = peg.matchLiteral("(", pos, &union), let first = peg.matchProduction(.NodeTest, p, &union) {
            p = first
            while true {
                let mark = union.count
                guard let bar = peg.matchLiteral("|", p, &union), let e = peg.matchProduction(.NodeTest, bar, &union) else {
                    if union.count > mark { union.removeSubrange(mark...) }
                    break
                }
                p = e
            }
            unionEnd = peg.matchLiteral(")", p, &union)
        }
        var enclosed: [Kid] = []
        let enclosedEnd = peg.matchProduction(.EnclosedExpr, pos, &enclosed)
        if let u = unionEnd, enclosedEnd.map({ u >= $0 }) ?? true {
            out.append(contentsOf: union)
            return u
        }
        if let e = enclosedEnd {
            out.append(contentsOf: enclosed)
            return e
        }
        return nil
    }

    /// The draft alternative on [121] PostfixExpr: 3.1's loop with the
    /// draft's MethodCall ::= PostfixExpr "=?>" NCName PositionalArgumentList
    /// as one more postfix, a term: (:seq PrimaryExpr (:star (:alt Predicate
    /// ArgumentList Lookup (:seq "=?>" NCName PositionalArgumentList)))).
    static func methodCallPostfix(_ peg: Peg, _ pos: Int, _ out: inout [Kid]) -> Int? {
        var kids: [Kid] = []
        guard var p = peg.matchProduction(.PrimaryExpr, pos, &kids) else { return nil }
        while true {
            // the alternation: longest, the first of equals
            var best: Int?
            var bestKids: [Kid] = []
            for name in [ProductionName.Predicate, .ArgumentList, .Lookup] {
                var k: [Kid] = []
                if let e = peg.matchProduction(name, p, &k), best.map({ e > $0 }) ?? true {
                    best = e
                    bestKids = k
                }
            }
            var k: [Kid] = []
            if let a = peg.matchLiteral("=?>", p, &k), let b = peg.matchProduction(.NCName, a, &k),
               let e = peg.matchProduction(.PositionalArgumentList, b, &k), best.map({ e > $0 }) ?? true {
                best = e
                bestKids = k
            }
            guard let e = best, e > p else { break }
            kids += bestKids
            p = e
        }
        out.append(contentsOf: kids)
        return p
    }

    static func matchPostfixExpr(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        var kids: [Kid] = []
        let end = peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &kids)
        var mkids: [Kid] = []
        if let e = methodCallPostfix(peg, pos, &mkids), end.map({ e > $0 }) ?? true {
            out.append(contentsOf: mkids)
            return e
        }
        if end != nil { out.append(contentsOf: kids) }
        return end
    }

    /// KEYWORD-ASSIGNMENT-FOLLOWS-P: is the next terminal the `:=' of a
    /// KeywordArgument?
    static func keywordAssignmentFollows(_ peg: Peg, _ pos: Int) -> Bool {
        peg.lookingAt(skipWhitespaceAndComments(peg, pos), [0x3A, 0x3D])
    }

    /// MATCH-POSITIONAL-ARGUMENTS: (Argument ++ ","), stopping before an
    /// Argument followed by `:=' (spec:xquery-40#id-function-calls “Static Function Call Syntax”: `The argument list
    /// consists of zero or more positional arguments, followed by zero or
    /// more keyword arguments.').
    static func matchPositionalArguments(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        var acc: [Kid] = []
        guard var end = peg.matchProduction(.Argument, pos, &acc), !keywordAssignmentFollows(peg, end) else { return nil }
        while true {
            var more: [Kid] = []
            guard let comma = peg.matchLiteral(",", end, &more),
                  let e = peg.matchProduction(.Argument, comma, &more),
                  !keywordAssignmentFollows(peg, e) else { break }
            acc += more
            end = e
        }
        out.append(contentsOf: acc)
        return end
    }

    /// INSTALL-DIGIT-RUN-OVERRIDE: the draft's Digits, HexDigits and
    /// BinaryDigits, `D ((D | "_")* D)?', as the longest run of digits and
    /// underscores that begins and ends with a digit (spec:xpath-40#id-numeric-literals “Numeric Literals”:
    /// `Underscores must not appear at the beginning or end of a sequence of
    /// digits, only in intermediate positions.'). The 3.1 production of the
    /// name is matched as written.
    static func digitRun(_ isDigit: @escaping (UInt32) -> Bool, _ what: String) -> Override {
        return { peg, prod, pos, out in
            guard peg.grammar.isDraft(prod) else {
                return peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out)
            }
            guard let c = peg.at(pos), isDigit(c) else {
                peg.noteFailure(pos, "a digit (\(what))")
                return nil
            }
            var last = pos + 1
            var e = pos + 1
            while let c = peg.at(e), c == 0x5F || isDigit(c) {
                if isDigit(c) { last = e + 1 }
                e += 1
            }
            out.append(.token(pos, last))
            return last
        }
    }

    /// MATCH-STRING-TEMPLATE-VARIABLE-PART: only at its own `{', and not at
    /// `{{' (spec:xquery-40#id-string-templates “String Templates”: `any occurrence of {{ within the fixed part
    /// is interpreted as an escaped left curly bracket').
    static func matchStringTemplateVariablePart(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        guard peg.at(pos) == 0x7B, !peg.lookingAt(pos, [0x7B, 0x7B]) else { return nil }
        return peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out)
    }

    /// MATCH-STRING-TEMPLATE: no StringTemplate at ``[ (spec:xquery-40#id-string-templates “String Templates”: `the
    /// construct ``[1] is not recognized as a StringTemplate followed by a
    /// predicate').
    static func matchStringTemplate(_ peg: Peg, _ prod: Int, _ pos: Int, _ out: inout [Kid]) -> Int? {
        if peg.lookingAt(pos, [0x60, 0x60, 0x5B]) { return nil }
        return peg.matchTerm(Int(peg.grammar.roots[prod]), pos, &out)
    }

    // MARK: - the tables a parse reads, per mode

    struct Tables: @unchecked Sendable {
        let lexical: [Bool]
        let overrides: [Override?]
        let literalScalars: [[UInt32]]
        let literalNonDelimiting: [Bool]
        let literalIndex: [String: Int]
        let nonDelimiting: Set<String>
        let reserved: Set<String>
    }

    static func build(_ mode: Mode) -> Tables {
        let g = mode.grammar
        let nonDelimiting = Set((g.terminalClasses.first { $0.0 == "non-delimiting" }?.1 ?? [])
            .filter { !$0.0 }.map(\.1))
        var overrides = [Override?](repeating: nil, count: g.count)
        func install(_ name: ProductionName, _ f: @escaping Override) {
            if let i = g.index(of: name) { overrides[i] = f }
        }
        install(.FunctionCall, reservedNameGuard)
        install(.NamedFunctionRef, reservedNameGuard)
        install(.FunctionDecl, reservedNameGuard)
        install(.CommonContent, matchCommonContent)
        if mode == .xquery { install(.ForwardAxis, xqueryForwardAxis) }
        if mode.is40 {
            // notes.lisp's :4.0 overrides, by name (plan-0046 D1)
            install(.ForwardAxis, draftAlternative([.term(.Axis)]))
            install(.AnyFunctionTest, draftAlternative([.term(.AnyFunctionType)]))
            install(.TypedFunctionTest, draftAlternative([.term(.TypedFunctionType)]))
            install(.ParenthesizedItemType, draftAlternative([.term(.ChoiceItemType)]))
            install(.AtomicOrUnionType, draftAlternative([.term(.EnumerationType)]))
            install(.TypedMapTest, draftAlternative([.term(.TypedMapType)]))
            install(.MapTest, draftAlternative([.term(.RecordType)]))
            install(.ForBinding, draftAlternative([.term(.ForMemberBinding), .term(.ForEntryBinding)]))
            install(.ElementTest, draftAlternative([.term(.ElementNodeType)]))
            install(.AttributeTest, draftAlternative([.term(.AttributeNodeType)]))
            install(.DocumentTest, draftAlternative([.term(.DocumentNodeType)]))
            install(.ItemType, draftAlternative([.node(.JNodeType), .node(.AnyXNodeType)]))
            install(.PostfixExpr, matchPostfixExpr)
            install(.NodeTest, matchNodeTest)
            install(.StringTemplateVariablePart, matchStringTemplateVariablePart)
            install(.StringTemplate, matchStringTemplate)
            install(.Digits, digitRun({ (0x30...0x39).contains($0) }, "0123456789"))
            install(.HexDigits, digitRun(isHexDigit, "0123456789abcdefABCDEF"))
            install(.BinaryDigits, digitRun({ $0 == 0x30 || $0 == 0x31 }, "01"))
            install(.PositionalArguments, matchPositionalArguments)
        }
        install(.IntegerLiteral, numericDelimitationGuard)
        install(.DecimalLiteral, numericDelimitationGuard)
        install(.DoubleLiteral, numericDelimitationGuard)
        // David, 2026-10-29: MapConstructor-025's 3.1 tokenization stays, in
        // the 4.0 mode too, as long as the tests accept either reading
        if mode.isXPath { install(.KeySpecifier, xpathKeySpecifier) }
        var literalIndex: [String: Int] = [:]
        for (i, l) in g.literals.enumerated() { literalIndex[l] = i }
        return Tables(
            lexical: (0..<g.count).map { productionIsLexical(g, $0) },
            overrides: overrides,
            literalScalars: g.literals.map { $0.unicodeScalars.map(\.value) },
            literalNonDelimiting: g.literals.map { nonDelimiting.contains($0) },
            literalIndex: literalIndex,
            nonDelimiting: nonDelimiting,
            reserved: Set(g.reservedFunctionNames))
    }

    static let xqueryTables = build(.xquery)
    static let xpathTables = build(.xpath)
    static let xpath40Tables = build(.xpath40)

    static func tables(_ mode: Mode) -> Tables {
        switch mode {
        case .xquery: return xqueryTables
        case .xpath: return xpathTables
        case .xpath40: return xpath40Tables
        }
    }
}
