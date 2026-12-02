import Foundation
import XDM

/// The UCA collation family (F&O 3.1 §5.3.3): UTS #10 over CLDR root
/// (`UCATable`, UCA 16.0.0), with §5.3.3's parameters. A port of the CL
/// engine's src/collation/compare.lisp, element for element, so the two
/// agree: one codepoint's elements at a time (no contractions), implicit
/// weights for what the table does not list, NFD only under
/// normalization=yes. Until plan-0019 S3 a UCA URI was served by the
/// codepoint or ASCII case-blind collation, best effort.
public struct UCAParameters: Hashable, Sendable {
    public enum Alternate: Hashable, Sendable { case nonIgnorable, shifted, blanked }
    public enum MaxVariable: Hashable, Sendable { case space, punct, symbol, currency }
    public enum CaseFirst: Hashable, Sendable { case upper, lower }

    /// UTS #10 levels: 1 primary … 5 identical.
    public var strength = 3
    public var alternate = Alternate.nonIgnorable
    public var maxVariable = MaxVariable.punct
    public var caseFirst: CaseFirst?
    public var caseLevel = false
    public var numeric = false
    public var backwards = false
    public var normalization = false

    public init() {}
}

enum UCA {

    /// One collation element: the three weights and the variable flag
    /// (`[*…]` in the table).
    struct Element: Hashable {
        let p: UInt32, s: UInt32, t: UInt32
        let variable: Bool
    }

    static let table: [UInt32: [Element]] = {
        let bytes = [UInt8](Data(base64Encoded: UCATable.packed.filter { !$0.isWhitespace })!)
        var table: [UInt32: [Element]] = [:]
        table.reserveCapacity(UCATable.entryCount)
        var i = 0
        func u16(_ at: Int) -> UInt32 { UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 }
        while i < bytes.count {
            let cp = u16(i) | u16(i + 2) << 16
            let count = Int(bytes[i + 4])
            i += 5
            var elements: [Element] = []
            for _ in 0..<count {
                elements.append(Element(p: u16(i), s: u16(i + 2), t: u16(i + 4), variable: bytes[i + 6] == 1))
                i += 7
            }
            table[cp] = elements
        }
        return table
    }()

    /// UTS #10 §10.1.3: [AAAA.0020.0002][BBBB.0000.0000], AAAA = base +
    /// (cp >> 15), BBBB = (cp & 0x7FFF) | 0x8000; base FB40 for the core
    /// CJK ideographs, FB80 for the extension blocks, FBC0 otherwise.
    static func implicitElements(_ cp: UInt32) -> [Element] {
        let core = (0x4E00...0x9FFF).contains(cp) || (0xFA0E...0xFA29).contains(cp)
        let ext = (0x3400...0x4DBF).contains(cp) || (0x20000...0x2A6DF).contains(cp)
            || (0x2A700...0x2EBEF).contains(cp) || (0x30000...0x323AF).contains(cp)
        let base: UInt32 = core ? 0xFB40 : ext ? 0xFB80 : 0xFBC0
        return [Element(p: base + (cp >> 15), s: 0x20, t: 0x2, variable: false),
                Element(p: (cp & 0x7FFF) | 0x8000, s: 0, t: 0, variable: false)]
    }

    static func elements(_ cp: UInt32) -> [Element] { table[cp] ?? implicitElements(cp) }

    /// A unit of the element list: the element, the index of the scalar it
    /// came from, its position among that scalar's elements and how many
    /// that scalar has (what substring matching keeps a match on scalar
    /// boundaries with).
    struct Item { let weights: (p: UInt32, s: UInt32, t: UInt32, q: UInt32, upper: Bool)
                  let index: Int, end: Int, ordinal: Int, count: Int }

    static func isDigit(_ c: Unicode.Scalar) -> Bool { c.properties.numericType == .decimal }

    /// numeric=yes: a run of decimal digits compares by VALUE — leading
    /// zeros dropped, then the primary of DIGIT ZERO, that primary plus
    /// the number of significant digits, then each digit's own elements.
    static func numericRunElements(_ digits: [Unicode.Scalar]) -> [Element] {
        var stripped = Array(digits.drop { $0 == "0" })
        if stripped.isEmpty { stripped = ["0"] }
        let p0 = elements(0x30).first!.p
        return [Element(p: p0, s: 0x20, t: 0x2, variable: false),
                Element(p: p0 + UInt32(min(200, stripped.count)), s: 0x20, t: 0x2, variable: false)]
            + stripped.flatMap { elements($0.value) }
    }

    static func isVariable(_ c: Unicode.Scalar, _ e: Element, _ params: UCAParameters) -> Bool {
        let category = c.properties.generalCategory
        switch params.maxVariable {
        case .punct: return e.variable
        case .space:
            return e.variable && [.spaceSeparator, .lineSeparator, .paragraphSeparator, .control].contains(category)
        case .symbol:
            return e.variable || [.mathSymbol, .otherSymbol, .modifierSymbol].contains(category)
        case .currency:
            return e.variable || [.mathSymbol, .otherSymbol, .modifierSymbol, .currencySymbol].contains(category)
        }
    }

    /// The scalars the elements are computed from (NFD under
    /// normalization=yes).
    static func scalars(_ s: String, _ params: UCAParameters) -> [Unicode.Scalar] {
        Array((params.normalization ? UnicodeNormalizer.normalize(s, .nfd, .shipped) : s).unicodeScalars)
    }

    /// The elements of S with UTS #10 §4's alternate handling: blanked
    /// drops a variable element; shifted makes it [0.0.0.p] (and a
    /// completely ignorable one after it [0.0.0.0]) and gives every other
    /// element a quaternary FFFF, as non-ignorable does throughout.
    static func items(_ s: [Unicode.Scalar], _ params: UCAParameters) -> [Item] {
        var raw: [(Element, Int, Int, Int, Int)] = []
        var i = 0
        while i < s.count {
            if params.numeric, isDigit(s[i]) {
                var j = i
                while j < s.count, isDigit(s[j]) { j += 1 }
                let run = numericRunElements(Array(s[i..<j]))
                for (k, e) in run.enumerated() { raw.append((e, i, j, k, run.count)) }
                i = j
            } else {
                let es = elements(s[i].value)
                for (k, e) in es.enumerated() { raw.append((e, i, i + 1, k, es.count)) }
                i += 1
            }
        }
        let shifted = params.alternate == .shifted, blanked = params.alternate == .blanked
        var afterVariable = false
        var out: [Item] = []
        for (e, index, end, ordinal, count) in raw {
            let c = s[min(index, s.count - 1)]
            let variable = (shifted || blanked) && isVariable(c, e, params)
            let ignorable = e.p == 0 && e.s == 0 && e.t == 0
            if blanked && variable { continue }
            if shifted && variable {
                afterVariable = true
                out.append(Item(weights: (0, 0, 0, e.p, false), index: index, end: end, ordinal: ordinal, count: count))
            } else if shifted && afterVariable && ignorable {
                out.append(Item(weights: (0, 0, 0, 0, false), index: index, end: end, ordinal: ordinal, count: count))
            } else {
                afterVariable = false
                // DUCET/CLDR put case in the tertiary weight: 0008–000F upper.
                out.append(Item(weights: (e.p, e.s, e.t, 0xFFFF, e.t >= 0x08 && e.t < 0x10),
                                index: index, end: end, ordinal: ordinal, count: count))
            }
        }
        return out
    }

    /// The UTS #10 §7 sort key: level by level the non-zero weights, the
    /// levels separated by 0 (below every weight, so a prefix keys lower);
    /// the secondaries reversed under backwards=yes; a case level between
    /// secondary and tertiary under caseLevel=yes or a caseFirst; the
    /// quaternary at strength 4; the NFD codepoints, each + 1, at 5.
    static func sortKey(_ text: String, _ params: UCAParameters) -> [UInt32] {
        let units = items(scalars(text, params), params)
        var key: [UInt32] = []
        key.reserveCapacity(units.count * 4)
        key += units.map(\.weights.p).filter { $0 != 0 }
        if params.strength >= 2 {
            key.append(0)
            let secondaries = units.map(\.weights.s).filter { $0 != 0 }
            key += params.backwards ? secondaries.reversed() : secondaries
        }
        if params.caseLevel || params.caseFirst != nil {
            key.append(0)
            let upperFirst = params.caseFirst == .upper
            for u in units where u.weights.p != 0 {
                key.append(u.weights.upper ? (upperFirst ? 1 : 2) : (upperFirst ? 2 : 1))
            }
        }
        if params.strength >= 3 {
            key.append(0)
            key += units.map(\.weights.t).filter { $0 != 0 }
        }
        if params.strength >= 4 {
            key.append(0)
            key += units.map(\.weights.q).filter { $0 != 0 }
        }
        if params.strength >= 5 {
            key.append(0)
            key += UnicodeNormalizer.normalize(text, .nfd, .shipped).unicodeScalars.map { $0.value + 1 }
        }
        return key
    }

    // MARK: Substring matching (F&O 3.1 §5.3.6), over collation units

    struct Unit { let key: [UInt32]; let index: Int; let end: Int; let ordinal: Int; let count: Int }

    /// The units substring matching compares: each element's weights cut
    /// to the strength's levels (at most four), the all-zero ones dropped.
    static func matchUnits(_ s: [Unicode.Scalar], _ params: UCAParameters) -> [Unit] {
        let levels = min(4, params.strength)
        return items(s, params).compactMap { item in
            let w = item.weights
            let key = Array([w.p, w.s, w.t, w.q].prefix(levels))
            return key.allSatisfy({ $0 == 0 }) ? nil
                : Unit(key: key, index: item.index, end: item.end, ordinal: item.ordinal, count: item.count)
        }
    }

    /// Where NEEDLE's unit keys occur contiguously in HAY's, as a unit
    /// range, beginning on a scalar's first element and ending on one's
    /// last (half a scalar's expansion is not a match).
    static func find(_ hay: [Unit], _ needle: [Unit], fromEnd: Bool = false) -> Range<Int>? {
        let n = needle.count, m = hay.count
        if n == 0 { return fromEnd ? m..<m : 0..<0 }
        guard n <= m else { return nil }
        func matches(_ i: Int) -> Bool {
            hay[i].ordinal == 0 && hay[i + n - 1].ordinal == hay[i + n - 1].count - 1
                && (0..<n).allSatisfy { hay[i + $0].key == needle[$0].key }
        }
        let starts = fromEnd ? Array((0...(m - n)).reversed()) : Array(0...(m - n))
        return starts.first(where: matches).map { $0..<($0 + n) }
    }

    /// The scalar range of S a unit range covers: from its first unit's
    /// scalar to the end of its last's, so what follows the match is
    /// everything after the last matched character, ignorables included
    /// ("-fghi" after "--d-e-" in "abc--d-e-fghi", blanked).
    static func bounds(_ hay: [Unit], _ range: Range<Int>, _ s: [Unicode.Scalar]) -> Range<Int> {
        guard !range.isEmpty else {
            let at = range.lowerBound < hay.count ? hay[range.lowerBound].index : s.count
            return at..<at
        }
        return hay[range.lowerBound].index..<hay[range.upperBound - 1].end
    }
}
