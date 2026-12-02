// Validation by DERIVATIVES: James Clark, "An algorithm for RELAX NG
// validation" (https://relaxng.org/jclark/derivative.html), as the CL
// engine's patterns.lisp implements it. The pattern that remains after
// matching a node is computed from the pattern before it, so an instance
// validates when the pattern left after its root element is NULLABLE.
// CX is the element supplying the namespace context (QName datatypes).

extension PatternBuilder {

    func textDeriv(_ cx: any RelaxNGNamespaceContext, _ p: Pattern, _ s: String) -> Pattern {
        switch p.kind {
        case .choice(let a, let b):
            return choice(textDeriv(cx, a, s), textDeriv(cx, b, s))
        case .interleave(let a, let b):
            return choice(interleave(textDeriv(cx, a, s), b), interleave(a, textDeriv(cx, b, s)))
        case .group(let a, let b):
            let q = group(textDeriv(cx, a, s), b)
            return a.nullable ? choice(q, textDeriv(cx, b, s)) : q
        case .after(let a, let b):
            return after(textDeriv(cx, a, s), b)
        // group(textDeriv p s, choice(OneOrMore p, Empty)) — the ONEORMORE,
        // not its body: with the body a repeated token matched at most twice
        // (spectest case 281, "x x x x")
        case .oneOrMore(let a):
            return group(textDeriv(cx, a, s), choice(p, empty))
        case .text:
            return text
        case .value(let dt, let v, let vcx):
            return dt.equal(v, vcx, s, cx) ? empty : notAllowed
        case .data(let dt):
            return dt.allows(s, context: cx) ? empty : notAllowed
        case .dataExcept(let dt, let except):
            return dt.allows(s, context: cx) && !textDeriv(cx, except, s).nullable ? empty : notAllowed
        case .list(let a):
            return listDeriv(cx, a, splitWhitespace(s)).nullable ? empty : notAllowed
        case .empty, .notAllowed, .attribute, .element:
            return notAllowed
        }
    }

    private func listDeriv(_ cx: any RelaxNGNamespaceContext, _ p: Pattern, _ tokens: [String]) -> Pattern {
        tokens.reduce(p) { textDeriv(cx, $0, $1) }
    }

    /// Apply F to the second argument of every AFTER in P (a choice of afters).
    private func applyAfter(_ p: Pattern, _ f: (Pattern) -> Pattern) -> Pattern {
        switch p.kind {
        case .after(let a, let b): return after(a, f(b))
        case .choice(let a, let b): return choice(applyAfter(a, f), applyAfter(b, f))
        case .notAllowed: return notAllowed
        default: preconditionFailure("applyAfter over a pattern that is not a choice of afters")
        }
    }

    func startTagOpenDeriv(_ p: Pattern, _ ns: String, _ local: String) -> Pattern {
        switch p.kind {
        case .choice(let a, let b):
            return choice(startTagOpenDeriv(a, ns, local), startTagOpenDeriv(b, ns, local))
        case .element(let nc):
            return nc.contains(ns: ns, local: local) ? after(p.content!, empty) : notAllowed
        case .interleave(let a, let b):
            return choice(applyAfter(startTagOpenDeriv(a, ns, local)) { interleave($0, b) },
                          applyAfter(startTagOpenDeriv(b, ns, local)) { interleave(a, $0) })
        case .oneOrMore(let a):
            return applyAfter(startTagOpenDeriv(a, ns, local)) { group($0, choice(p, empty)) }
        case .group(let a, let b):
            let x = applyAfter(startTagOpenDeriv(a, ns, local)) { group($0, b) }
            return a.nullable ? choice(x, startTagOpenDeriv(b, ns, local)) : x
        case .after(let a, let b):
            return applyAfter(startTagOpenDeriv(a, ns, local)) { after($0, b) }
        case .empty, .notAllowed, .text, .attribute, .list, .data, .dataExcept, .value:
            return notAllowed
        }
    }

    /// An attribute's value S against its pattern P: whitespace also matches
    /// a nullable pattern (an empty attribute value where empty is allowed).
    private func valueMatch(_ cx: any RelaxNGNamespaceContext, _ p: Pattern, _ s: String) -> Bool {
        (p.nullable && isWhitespace(s)) || textDeriv(cx, p, s).nullable
    }

    func attDeriv(_ cx: any RelaxNGNamespaceContext, _ p: Pattern,
                  _ ns: String, _ local: String, _ value: String) -> Pattern {
        switch p.kind {
        case .after(let a, let b):
            return after(attDeriv(cx, a, ns, local, value), b)
        case .choice(let a, let b):
            return choice(attDeriv(cx, a, ns, local, value), attDeriv(cx, b, ns, local, value))
        case .group(let a, let b):
            return choice(group(attDeriv(cx, a, ns, local, value), b), group(a, attDeriv(cx, b, ns, local, value)))
        case .interleave(let a, let b):
            return choice(interleave(attDeriv(cx, a, ns, local, value), b),
                          interleave(a, attDeriv(cx, b, ns, local, value)))
        case .oneOrMore(let a):
            return group(attDeriv(cx, a, ns, local, value), choice(p, empty))
        case .attribute(let nc, let content):
            return nc.contains(ns: ns, local: local) && valueMatch(cx, content, value) ? empty : notAllowed
        case .empty, .notAllowed, .text, .element, .list, .data, .dataExcept, .value:
            return notAllowed
        }
    }

    func startTagCloseDeriv(_ p: Pattern) -> Pattern {
        switch p.kind {
        case .after(let a, let b): return after(startTagCloseDeriv(a), b)
        case .choice(let a, let b): return choice(startTagCloseDeriv(a), startTagCloseDeriv(b))
        case .group(let a, let b): return group(startTagCloseDeriv(a), startTagCloseDeriv(b))
        case .interleave(let a, let b): return interleave(startTagCloseDeriv(a), startTagCloseDeriv(b))
        case .oneOrMore(let a): return oneOrMore(startTagCloseDeriv(a))
        case .attribute: return notAllowed
        case .empty, .notAllowed, .text, .element, .list, .data, .dataExcept, .value: return p
        }
    }

    func endTagDeriv(_ p: Pattern) -> Pattern {
        switch p.kind {
        case .choice(let a, let b): return choice(endTagDeriv(a), endTagDeriv(b))
        case .after(let a, let b): return a.nullable ? b : notAllowed
        default: return notAllowed
        }
    }
}
