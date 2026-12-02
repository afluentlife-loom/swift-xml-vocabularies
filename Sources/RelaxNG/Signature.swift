import XDM


// Canonical forms of a schema, for comparing two that should mean the same
// thing — the compact syntax's translation against the XML schema the
// compact suite pairs it with. The CL engine's schema-signature and its
// compact driver's parse-signature.

extension NameClass {
    var signature: String {
        switch self {
        case .anyName: return "(anyName)"
        case .anyNameExcept(let x): return "(anyName \(x.signature))"
        case .name(let ns, let local): return "(name \"\(ns)\" \"\(local)\")"
        case .nsName(let ns): return "(nsName \"\(ns)\")"
        case .nsNameExcept(let ns, let x): return "(nsName \"\(ns)\" \(x.signature))"
        case .choice(let a, let b): return "(choice \(a.signature) \(b.signature))"
        }
    }
}

private func params(_ ps: [RelaxNGParameter]) -> String {
    "(" + ps.map { "(\"\($0.name)\" \"\($0.value)\")" }.joined(separator: " ") + ")"
}

extension Compiler {
    /// The SIMPLIFIED schema at ROOT as one canonical string: two schemas
    /// with equal signatures mean the same thing — element defines renamed
    /// in first-reached order, datatypes as (library name), params sorted.
    /// Blind to annotations, which simplification drops (§4.1).
    func signature(_ root: any XDMNode, base: String = "") throws -> String {
        let (start, simplifier) = try simplify(root, base: base)
        let defines = Dictionary(uniqueKeysWithValues: simplifier.elements)
        var names: [String: String] = [:]
        var order: [String] = []
        func canon(_ p: IR) -> String {
            switch p {
            case .ref(let name):
                if names[name] == nil {
                    names[name] = "E\(names.count + 1)"
                    order.append(name)
                }
                return "(ref \(names[name]!))"
            case .data(let dt, let ps, let except):
                return "(data \"\(dt.library)\" \(dt.name) \(params(ps.sorted { $0.name < $1.name })) "
                    + (except.map(canon) ?? "nil") + ")"
            case .value(let dt, let v, let cx):
                return "(value \"\(dt.library)\" \(dt.name) \"\(v)\" \"\(cx.defaultNamespace)\")"
            case .group(let a, let b): return "(group \(canon(a)) \(canon(b)))"
            case .interleave(let a, let b): return "(interleave \(canon(a)) \(canon(b)))"
            case .choice(let a, let b): return "(choice \(canon(a)) \(canon(b)))"
            case .oneOrMore(let a): return "(oneOrMore \(canon(a)))"
            case .list(let a): return "(list \(canon(a)))"
            case .attribute(let nc, let a): return "(attribute \(nc.signature) \(canon(a)))"
            case .element(_, let nc, let a): return "(element \(nc.signature) \(canon(a)))"
            case .empty: return "(empty)"
            case .text: return "(text)"
            case .notAllowed: return "(notAllowed)"
            case .parentRef, .grammar: preconditionFailure("simplification leaves none")
            }
        }
        var out = "(start \(canon(start)) :defines"
        var k = 0
        while k < order.count {
            let name = order[k]
            k += 1
            guard let e = defines[name] else { continue }
            out += " (\(names[name]!) \(e.nameClass.signature) \(canon(e.content)))"
        }
        return out + ")"
    }

    /// The PARSED schema at ROOT (§3 and §4.1–§4.15 applied, before §4.17):
    /// a weaker canonical form, for syntax cases that are not correct
    /// schemas (`foo` alone, an undefined ref) and so have no signature.
    func parseSignature(_ root: any XDMNode) throws -> String {
        func describe(_ p: IR) -> String {
            switch p {
            case .ref(let name): return "(ref \(name))"
            case .parentRef(let name): return "(parentRef \(name))"
            case .data(let dt, let ps, let except):
                return "(data \"\(dt.library)\" \(dt.name) \(params(ps)) " + (except.map(describe) ?? "nil") + ")"
            case .value(let dt, let v, let cx):
                return "(value \"\(dt.library)\" \(dt.name) \"\(v)\" \"\(cx.defaultNamespace)\")"
            case .group(let a, let b): return "(group \(describe(a)) \(describe(b)))"
            case .interleave(let a, let b): return "(interleave \(describe(a)) \(describe(b)))"
            case .choice(let a, let b): return "(choice \(describe(a)) \(describe(b)))"
            case .oneOrMore(let a): return "(oneOrMore \(describe(a)))"
            case .list(let a): return "(list \(describe(a)))"
            case .attribute(let nc, let a): return "(attribute \(nc.signature) \(describe(a)))"
            case .element(_, let nc, let a): return "(element \(nc.signature) \(describe(a)))"
            case .empty: return "(empty)"
            case .text: return "(text)"
            case .notAllowed: return "(notAllowed)"
            case .grammar(let components):
                return "(grammar" + components.map { c -> String in
                    switch c {
                    case .start(let combine, let p): return " (start \(combine ?? "nil") \(describe(p)))"
                    case .define(let name, let combine, let p):
                        return " (define \(name) \(combine ?? "nil") \(describe(p)))"
                    }
                }.joined() + ")"
            }
        }
        return describe(try SchemaParser(libraries: libraries, resolver: resolver)
            .pattern(root, Inherited(ns: "", datatypeLibrary: "", base: "")))
    }
}
