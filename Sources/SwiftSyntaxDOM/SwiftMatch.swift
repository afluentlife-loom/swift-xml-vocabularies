// SwiftMatch.swift — the re-read check and identity: which node of the
// re-read tree each old node is. The port of %MATCH in the CL reference
// (src/swift-dom/editor.lisp), case for case and in the same order, so the
// two refuse the same edits for the same reason.

import CodeDOM

enum SwiftMatch {
    /// OLD index → NEW index for every node that survives, and the old nodes
    /// that contain the edit (ascending). Refuses unless every node outside
    /// the splice is found again (its range shifted past the splice, its tag
    /// and attributes), every node containing it is found by its start,
    /// shifted end and tag, every surviving node's parent is its old
    /// parent's counterpart (unless ALLOW-RESTRUCTURE), and every new node
    /// lies in the inserted text. KEEP's chain — it and its ancestors over
    /// exactly its range — is matched to the new nodes over exactly the
    /// inserted text, outermost first, while the tags agree; KEEP itself to
    /// the next.
    static func match(_ old: SwiftSnapshot, _ new: SwiftSnapshot, _ sp: Splice,
                      keep: Int?, keepTag: String?, allowRestructure: Bool)
        throws -> (map: [Int: Int], containing: [Int]) {
        let from = sp.from, to = sp.to
        let delta = sp.insert.count - (to - from)
        let lo = from, hi = from + sp.insert.count
        struct Key: Hashable { let start: Int, end: Int, tag: String }
        var byKey: [Key: [Int]] = [:]
        for k in new.elements.indices {
            byKey[Key(start: new.elements[k].start, end: new.elements[k].end, tag: new.elements[k].tag),
                  default: []].append(k)
        }
        var used = Set<Int>()
        var map: [Int: Int] = [:]
        var containing: [Int] = []
        var chain: [Int] = []

        func take(_ start: Int, _ end: Int, _ tag: String, _ accept: (Int) -> Bool = { _ in true }) -> Int? {
            guard let k = byKey[Key(start: start, end: end, tag: tag)]?
                .first(where: { !used.contains($0) && accept($0) }) else { return nil }
            used.insert(k)
            return k
        }
        func describe(_ s: SwiftSnapshot, _ i: Int) -> String {
            let e = s.elements[i]
            let name = s.attr(i, "name") ?? s.attr(i, "text") ?? s.attr(i, "value")
            let text = s.slice(e.start, min(e.end, e.start + 40))
            return "\(e.tag)\(name.map { "[\($0)]" } ?? "") «\(text)»"
        }
        func refuse(_ why: String) -> CodeEditRefusal {
            CodeEditRefusal(reason: .structureChanged, message: why)
        }
        func edgeMatch(_ o: Int, start: Int? = nil, end: Int? = nil) -> Int? {
            // a node at the edge of the edit, one end fixed, the other now in
            // the inserted text: it grew over what was inserted there, or
            // lost what was removed
            let k = new.elements.indices.first { k in
                guard !used.contains(k), new.elements[k].tag == old.elements[o].tag else { return false }
                if let start {
                    return new.elements[k].start == start && lo <= new.elements[k].end && new.elements[k].end <= hi
                }
                return new.elements[k].end == end! && lo <= new.elements[k].start && new.elements[k].start <= hi
            }
            if let k { used.insert(k) }
            return k
        }

        map[0] = 0
        used.insert(0)
        if let keep {
            let rs = old.elements[keep].start, re = old.elements[keep].end
            var a = keep
            while a > 0 && old.elements[a].start == rs && old.elements[a].end == re {
                chain.insert(a, at: 0)
                a = old.elements[a].parent
            }
        }
        for o in old.elements.indices where o > 0 && !chain.contains(o) {
            let rs = old.elements[o].start, re = old.elements[o].end
            let tag = old.elements[o].tag
            let same: (Int) -> Bool = { k in
                old.elements[o].attributes.elementsEqual(new.elements[k].attributes, by: ==)
            }
            func found(_ k: Int, _ changed: Bool = false) {
                map[o] = k
                if changed { containing.append(o) }
            }
            if rs == re && (rs == from || rs == to) {
                // an empty node at an edge of the splice: before it or after it
                if let k = (rs == from ? take(rs, re, tag, same) : nil)
                    ?? (rs == to ? take(rs + delta, re + delta, tag, same) : nil) {
                    found(k)
                }
            } else if re < from {
                guard let k = take(rs, re, tag, same) else {
                    throw refuse("\(describe(old, o)) outside the edit is not found again")
                }
                found(k)
            } else if rs > to {
                guard let k = take(rs + delta, re + delta, tag, same) else {
                    throw refuse("\(describe(old, o)) outside the edit is not found again")
                }
                found(k)
            } else if rs <= from && re >= to && (rs < from || re > to) && re != from && rs != to {
                // containing the edit (a node an insertion only touches does not)
                guard let k = take(rs, re + delta, tag) else {
                    throw refuse("\(describe(old, o)), which contains the edit, is not found again")
                }
                found(k, true)
            } else if rs < from {
                // reaching into the splice from before it, or touching it
                guard let k = (re == from ? take(rs, re, tag, same) : nil) ?? edgeMatch(o, start: rs) else {
                    throw refuse("\(describe(old, o)), at the edge of the edit, is not found again")
                }
                found(k, !(re == from && new.elements[k].end == re))
            } else if re > to {
                // reaching into it from after it, or touching it
                guard let k = (rs == to ? take(rs + delta, re + delta, tag, same) : nil)
                    ?? edgeMatch(o, end: re + delta) else {
                    throw refuse("\(describe(old, o)), at the edge of the edit, is not found again")
                }
                found(k, !(rs == to && new.elements[k].start == rs + delta))
            } else if rs == from && re == to && keep == nil {
                // exactly the edited text, with no node kept: it contains the
                // edit when it is found again
                if let k = take(rs, re + delta, tag) { found(k, true) }
            }
            // else inside the splice: retired
        }
        if let keep {
            var exact = new.elements.indices.filter {
                !used.contains($0) && new.elements[$0].start == lo && new.elements[$0].end == hi
            }
            for c in chain.dropLast() {
                guard let k = exact.first, new.elements[k].tag == old.elements[c].tag else { break }
                exact.removeFirst()
                used.insert(k)
                map[c] = k
                containing.append(c)
            }
            var k = exact.first
            if let found = k, let keepTag,
               new.elements[found].tag != keepTag
                || (keepTag == "token" && new.attr(found, "kind") != old.attr(keep, "kind")) {
                k = nil
            }
            guard let k else {
                throw CodeEditRefusal(reason: keepTag != nil ? .notAnAtom : .structureChanged, message:
                    "the new text does not read as one \(keepTag ?? "node") in the node's place")
            }
            used.insert(k)
            map[keep] = k
        }
        // the same nesting outside the edit (a node of KEEP's chain that was
        // not kept may be stepped over: KEEP took its place)
        if !allowRestructure {
            for (o, k) in map.sorted(by: { $0.key < $1.key }) where o > 0 {
                var a = old.elements[o].parent
                while map[a] == nil && chain.contains(a) { a = old.elements[a].parent }
                guard let want = map[a], want == new.elements[k].parent else {
                    throw refuse("\(describe(old, o)) is no longer where it was: the edit changes the nesting of existing code")
                }
            }
        }
        // nothing new outside the inserted text
        for k in new.elements.indices where !used.contains(k) {
            guard new.elements[k].start >= lo && new.elements[k].end <= hi else {
                throw refuse("\(describe(new, k)) appeared outside the inserted text")
            }
        }
        return (map, containing.sorted())
    }
}
