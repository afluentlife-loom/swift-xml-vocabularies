/// A RELAX NG name class (§4.16, semantics §6.1): the CL engine's
/// `(:any-name)`, `(:name NS LOCAL)` … lists, as a value.
indirect enum NameClass: Hashable, Sendable {
    case anyName
    case anyNameExcept(NameClass)
    case name(ns: String, local: String)
    case nsName(String)
    case nsNameExcept(String, NameClass)
    case choice(NameClass, NameClass)

    /// §6.1: does this class contain the name {ns}local?
    func contains(ns: String, local: String) -> Bool {
        switch self {
        case .anyName: return true
        case .anyNameExcept(let x): return !x.contains(ns: ns, local: local)
        case .name(let n, let l): return n == ns && l == local
        case .nsName(let n): return n == ns
        case .nsNameExcept(let n, let x): return n == ns && !x.contains(ns: ns, local: local)
        case .choice(let a, let b): return a.contains(ns: ns, local: local) || b.contains(ns: ns, local: local)
        }
    }

    /// §7.3: anyName or nsName anywhere outside an except — a class with
    /// infinitely many names.
    var isInfinite: Bool {
        switch self {
        case .anyName, .anyNameExcept, .nsName, .nsNameExcept: return true
        case .name: return false
        case .choice(let a, let b): return a.isInfinite || b.isInfinite
        }
    }

    enum Kind { case anyName, nsName }

    /// Does the class mention one of KINDS (as a constructor, at any depth)?
    /// §4.16's except rules.
    func mentions(_ kinds: Set<Kind>) -> Bool {
        switch self {
        case .anyName: return kinds.contains(.anyName)
        case .anyNameExcept(let x): return kinds.contains(.anyName) || x.mentions(kinds)
        case .nsName: return kinds.contains(.nsName)
        case .nsNameExcept(_, let x): return kinds.contains(.nsName) || x.mentions(kinds)
        case .name: return false
        case .choice(let a, let b): return a.mentions(kinds) || b.mentions(kinds)
        }
    }

    /// §7.3/§7.4: do A and B share a name? Tested on representative names:
    /// every name either mentions, and for each wildcard a name no schema
    /// writes (U+0001), as the CL engine does.
    static func overlap(_ a: NameClass, _ b: NameClass) -> Bool {
        let unlikely = "\u{1}"
        var candidates: [(String, String)] = []
        func collect(_ nc: NameClass) {
            switch nc {
            case .name(let n, let l): candidates.append((n, l))
            case .nsName(let n): candidates.append((n, unlikely))
            case .nsNameExcept(let n, let x): candidates.append((n, unlikely)); collect(x)
            case .anyName: candidates.append((unlikely, unlikely))
            case .anyNameExcept(let x): candidates.append((unlikely, unlikely)); collect(x)
            case .choice(let x, let y): collect(x); collect(y)
            }
        }
        collect(a)
        collect(b)
        return candidates.contains { a.contains(ns: $0.0, local: $0.1) && b.contains(ns: $0.0, local: $0.1) }
    }
}
