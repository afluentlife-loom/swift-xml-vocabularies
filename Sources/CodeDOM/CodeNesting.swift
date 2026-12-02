// CodeNesting.swift — does an edit MOVE existing code? The engine's
// tools/lossless-edit.lisp NESTING-CHANGES, ported.
//
// A balanced edit that moves a delimiter reads, and the re-read check
// cannot see it when everything it moved lies inside the edit: replacing
// `(loop (incf a)))` with `(loop) (incf a))` takes the `incf` out of the
// loop. So the two texts of the edited form are compared by their LEAVES
// (tokens, strings, characters), aligned in order by their text (common
// prefix and suffix, a longest common subsequence between); an aligned
// leaf is an existing node, and its ANCESTOR CHAIN is its enclosing lists,
// each named by the first existing leaf it holds. A chain that differs is
// a nesting change. A leaf the alignment does not pair (a renamed symbol,
// an edited string, an inserted or deleted subform) is new or gone, never
// moved, so text edits pass.

enum CodeNesting {
    struct Leaf { let text: ArraySlice<Unicode.Scalar>; let start: Int; let chain: [Int] }

    /// %LEAVES: TEXT's leaves in order; a prefix (' #' ` , #+) is
    /// transparent, its marker neither a leaf nor a list.
    static func leaves(_ text: [Unicode.Scalar]) -> [Leaf] {
        var out: [Leaf] = []
        func walk(_ n: PNode, _ chain: [Int]) {
            if n.isComment { return }
            if n.kind == .list || n.kind == .vector {
                let chain = chain + [n.start]
                n.children.forEach { walk($0, chain) }
            } else if !n.children.isEmpty {
                n.children.forEach { walk($0, chain) }
            } else {
                out.append(Leaf(text: text[n.start..<min(n.end, text.count)], start: n.start, chain: chain))
            }
        }
        SourceParser.parse(text).forms.forEach { walk($0, []) }
        return out
    }

    /// The largest LCS table aligned (rows x columns of the changed
    /// middle); a middle this large is a rewrite, reported as such.
    static let maxCells = 4_000_000

    /// %ALIGN: the pairs (i, j) of an order-preserving alignment by text.
    static func align(_ a: [Leaf], _ b: [Leaf]) -> [(Int, Int)]? {
        let n = a.count, m = b.count
        var pre = 0
        while pre < min(n, m) && a[pre].text == b[pre].text { pre += 1 }
        var suf = 0
        while suf < min(n, m) - pre && a[n - 1 - suf].text == b[m - 1 - suf].text { suf += 1 }
        let a1 = pre, a2 = n - suf, b1 = pre, b2 = m - suf
        let rows = a2 - a1 + 1, cols = b2 - b1 + 1
        guard rows * cols <= maxCells else { return nil }
        var l = [Int](repeating: 0, count: rows * cols)
        for i in stride(from: rows - 2, through: 0, by: -1) {
            for j in stride(from: cols - 2, through: 0, by: -1) {
                l[i * cols + j] = a[a1 + i].text == b[b1 + j].text
                    ? l[(i + 1) * cols + j + 1] + 1
                    : max(l[(i + 1) * cols + j], l[i * cols + j + 1])
            }
        }
        var pairs = (0..<pre).map { ($0, $0) }
        var i = 0, j = 0
        while i < rows - 1 && j < cols - 1 {
            if a[a1 + i].text == b[b1 + j].text { pairs.append((a1 + i, b1 + j)); i += 1; j += 1 }
            else if l[(i + 1) * cols + j] >= l[i * cols + j + 1] { i += 1 }
            else { j += 1 }
        }
        pairs += (0..<suf).map { (a2 + $0, b2 + $0) }
        return pairs
    }

    /// NESTING-CHANGES: the existing leaves whose chain differs, as their
    /// text — empty when the edit keeps every existing node where it was;
    /// nil when the middle is too large to compare.
    static func changes(before: [Unicode.Scalar], after: [Unicode.Scalar]) -> [String]? {
        let a = leaves(before), b = leaves(after)
        guard let pairs = align(a, b) else { return nil }
        var ia: [Int: Int] = [:], ib: [Int: Int] = [:]
        for (k, (i, j)) in pairs.enumerated() { ia[a[i].start] = k; ib[b[j].start] = k }
        func names(_ leaves: [Leaf], _ index: [Int: Int]) -> [Int: Int] {
            var names: [Int: Int] = [:]
            for leaf in leaves {
                guard let k = index[leaf.start] else { continue }
                for start in leaf.chain where names[start] == nil { names[start] = k }
            }
            return names
        }
        let na = names(a, ia), nb = names(b, ib)
        return pairs.compactMap { i, j in
            let ca = a[i].chain.compactMap { na[$0] }, cb = b[j].chain.compactMap { nb[$0] }
            return ca == cb ? nil : String(String.UnicodeScalarView(a[i].text))
        }
    }
}
