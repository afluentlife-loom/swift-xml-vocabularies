/// The XPath 4.0 mode's grammar (plan-0046 D1): the CL reader's
/// BASE-PRODUCTION under *GRAMMAR* :XPATH-31 and :4.0 (peg.lisp), composed
/// once from two generated tables instead of looked up per name.
///
/// peg.lisp: `Under :4.0 as well, the XPath 4.0 draft's is its delta, as
/// XQuery 4.0's is grammar-31's: an adopted name the XPath draft defines
/// answers its production, a name only the XPath draft defines answers it
/// too, every other name the XPath 3.1 REC's (plan-0035 S5).' So each name
/// is ONE production here — the draft's when the name is adopted and the
/// draft defines it, else the REC's when the REC defines it, else the
/// draft's — and every nonterminal in a copied term is resolved again by
/// NAME in the composed table, as the CL reader resolves `(:nt NAME)' when
/// it is matched. No production is written by hand: every term row is a
/// generated table's (GrammarXPath31.generated.swift,
/// GrammarXPath40.generated.swift).
extension Grammar {
    /// The XPath 4.0 mode's grammar: xpath31 with the adopted names and the
    /// draft-only names answering xpath40. The adopted names are the XQuery
    /// reader's ("adopted") and the XPath-only ones (actions.lisp
    /// ADOPT-XPATH-40-PRODUCTIONS, plan-0037 S2-S4: "adopted-xpath"), both
    /// read from the export (cl plan-0054 S6; until plan-0065 S3 the second
    /// list was written here by hand, the export's gap of plan-0046 D1).
    public static let xpath40Mode: Grammar = compose(base: .xpath31, delta: .xpath40,
                                                     adopted: Set(Grammar.xpath40.adopted + Grammar.xpath40.adoptedXPath),
                                                     key: "xpath-40-mode")

    /// Which grammar answers each name: BASE-PRODUCTION's rule.
    static func compose(base: Grammar, delta: Grammar, adopted: Set<String>, key: String) -> Grammar {
        // the productions, in base's order, then the draft's names base lacks
        var chosen: [(Grammar, Int)] = []
        for i in 0..<base.count {
            let name = base.names[i]
            if adopted.contains(name.text), let j = delta.index(of: name) {
                chosen.append((delta, j))
            } else {
                chosen.append((base, i))
            }
        }
        for j in 0..<delta.count where base.index(of: delta.names[j]) == nil {
            chosen.append((delta, j))
        }
        var position: [ProductionName: Int32] = [:]
        for (k, (g, i)) in chosen.enumerated() { position[g.names[i]] = Int32(k) }

        var ops: [UInt8] = [], a: [Int32] = [], b: [Int32] = [], kids: [Int32] = []
        var literals: [String] = [], literalIndex: [String: Int32] = [:]
        var classes: [String] = [], classIndex: [String: Int32] = [:]
        func copy(_ g: Grammar, _ t: Int) -> Int32 {
            let r = ops.count
            ops.append(g.ops[t].rawValue)
            a.append(0)
            b.append(0)
            switch g.ops[t] {
            case .lit:
                let s = g.literals[Int(g.a[t])]
                a[r] = literalIndex[s] ?? {
                    literals.append(s)
                    literalIndex[s] = Int32(literals.count - 1)
                    return Int32(literals.count - 1)
                }()
            case .class:
                let s = g.classSources[Int(g.a[t])]
                a[r] = classIndex[s] ?? {
                    classes.append(s)
                    classIndex[s] = Int32(classes.count - 1)
                    return Int32(classes.count - 1)
                }()
            case .nt:
                // resolved again by name: the composed table's production
                a[r] = position[g.names[Int(g.a[t])]]!
                b[r] = g.b[t]
            case .xmlnt:
                a[r] = g.a[t]
            case .opt, .star, .plus:
                a[r] = copy(g, Int(g.a[t]))
            case .seq, .alt:
                let children = g.children(t).map { copy(g, Int($0)) }
                a[r] = Int32(kids.count)
                b[r] = Int32(children.count)
                kids.append(contentsOf: children)
            case .diff:
                let x = copy(g, Int(g.a[t]))
                let y = copy(g, Int(g.b[t]))
                a[r] = x
                b[r] = y
            }
            return Int32(r)
        }
        var roots: [Int32] = []
        for (g, i) in chosen { roots.append(copy(g, Int(g.roots[i]))) }
        return Grammar(
            key: key,
            numbers: chosen.map { $0.0.numbers[$0.1] },
            names: chosen.map { $0.0.names[$0.1] },
            ids: chosen.map { $0.0.ids[$0.1] },
            explicitWhitespace: chosen.map { $0.0.explicitWhitespace[$0.1] },
            notes: chosen.map { $0.0.notes[$0.1] },
            rhs: chosen.map { $0.0.rhs[$0.1] },
            roots: roots,
            ops: ops, a: a, b: b, kids: kids,
            literals: literals,
            classSources: classes,
            // the XPath 4.0 draft's A.4 (notes.lisp RESERVED-FUNCTION-NAME-P
            // under :XPATH-31 and :4.0)
            reservedFunctionNames: delta.reservedFunctionNames,
            // A.2.2's classes and the note catalogue are the REC's: the XPath
            // 4.0 mode reads with PARSE-XPATH-31's notes
            terminalClasses: base.terminalClasses,
            noteCatalogue: base.noteCatalogue,
            overrides: base.overrides,
            adopted: delta.adopted)
    }

    /// Is production I the XPath 4.0 draft's (adopted or draft-only)?
    public func isDraft(_ i: Int) -> Bool { ids[i].hasPrefix("prod-xpath40-") }
}
