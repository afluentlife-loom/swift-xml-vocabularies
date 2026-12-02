/// XML 1.0 §2.3 [4] NameStartChar and [4a] NameChar, and their NCName
/// forms (Namespaces in XML §3: the colon removed) — the CL engine's
/// src/vocab/xml-names.lisp, which notes.lisp asks.
enum XMLNames {
    static let nameStartRanges: [(UInt32, UInt32)] = [
        (0x3A, 0x3A), (0x41, 0x5A), (0x5F, 0x5F), (0x61, 0x7A),
        (0xC0, 0xD6), (0xD8, 0xF6), (0xF8, 0x2FF), (0x370, 0x37D),
        (0x37F, 0x1FFF), (0x200C, 0x200D), (0x2070, 0x218F), (0x2C00, 0x2FEF),
        (0x3001, 0xD7FF), (0xF900, 0xFDCF), (0xFDF0, 0xFFFD), (0x10000, 0xEFFFF),
    ]

    static let nameExtraRanges: [(UInt32, UInt32)] = [
        (0x2D, 0x2E), (0x30, 0x39), (0xB7, 0xB7), (0x300, 0x36F), (0x203F, 0x2040),
    ]

    @inline(__always)
    static func inRanges(_ c: UInt32, _ ranges: [(UInt32, UInt32)]) -> Bool {
        for (lo, hi) in ranges where lo <= c && c <= hi { return true }
        return false
    }

    static func isNameStartChar(_ c: UInt32) -> Bool {
        if c < 0x80 {
            return (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x5F || c == 0x3A
        }
        return inRanges(c, nameStartRanges)
    }

    static func isNameChar(_ c: UInt32) -> Bool {
        if c < 0x80 {
            return (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)
                || c == 0x5F || c == 0x3A || c == 0x2D || c == 0x2E
        }
        return inRanges(c, nameStartRanges) || inRanges(c, nameExtraRanges)
    }

    static func isNCNameStartChar(_ c: UInt32) -> Bool { c != 0x3A && isNameStartChar(c) }

    static func isNCNameChar(_ c: UInt32) -> Bool { c != 0x3A && isNameChar(c) }
}
