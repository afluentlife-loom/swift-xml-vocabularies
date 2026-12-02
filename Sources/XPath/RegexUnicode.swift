import Foundation
import XDM

/// XML NameStartChar / NameChar, verbatim from the XML 1.0 5th edition
/// grammar.
///
/// `\i` is defined as that production, NOT as Unicode `\p{L}`. The two
/// differ in both directions — `\p{L}` admits letters outside these
/// ranges and omits `_` and `:` — and approximating it as `\p{L}_:` is
/// what the CL engine did until the XSLT30TS regex-classes set said
/// otherwise.
///
/// Held as DATA so the predicate and the class body share one
/// definition. An approximation written twice is two things to keep in
/// step, and the CL engine had it written out by hand at five sites.
public enum XMLNameChars {
    static let startRanges: [ClosedRange<UInt32>] = [
        0x3A...0x3A, 0x41...0x5A, 0x5F...0x5F, 0x61...0x7A,
        0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2FF,
        0x370...0x37D, 0x37F...0x1FFF, 0x200C...0x200D,
        0x2070...0x218F, 0x2C00...0x2FEF, 0x3001...0xD7FF,
        0xF900...0xFDCF, 0xFDF0...0xFFFD, 0x10000...0xEFFFF,
    ]

    /// What NameChar adds: '-' '.' digits, and the combining/extender
    /// ranges.
    static let extraRanges: [ClosedRange<UInt32>] = [
        0x2D...0x2E, 0x30...0x39, 0xB7...0xB7,
        0x300...0x36F, 0x203F...0x2040,
    ]

    static let startClassBody = body(startRanges)
    static let nameClassBody = body(startRanges + extraRanges)

    static func isNameStart(_ scalar: Unicode.Scalar) -> Bool {
        startRanges.contains { $0.contains(scalar.value) }
    }

    static func isNameChar(_ scalar: Unicode.Scalar) -> Bool {
        isNameStart(scalar) || extraRanges.contains { $0.contains(scalar.value) }
    }

    /// Namespaces 1.0 [4] NCName: `Name - (Char* ':' Char*)`, by these
    /// same ranges.
    public static func isNCName(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first != ":", isNameStart(first) else {
            return false
        }
        return text.unicodeScalars.dropFirst().allSatisfy { $0 != ":" && isNameChar($0) }
    }

    private static func body(_ ranges: [ClosedRange<UInt32>]) -> String {
        ranges.map { range in
            range.lowerBound == range.upperBound
                ? String(format: "\\x{%X}", range.lowerBound)
                : String(format: "\\x{%X}-\\x{%X}", range.lowerBound, range.upperBound)
        }.joined()
    }
}

/// `\p{…}` names: Unicode general categories and XSD block names.
///
/// Validated by CONSTRUCTING the matcher, so acceptance and execution
/// cannot disagree — a validator written beside the matcher instead of
/// through it rejected 183 valid patterns in the CL engine on its first
/// draft.
enum UnicodeProperties {
    /// The one-or-two-letter general categories. XSD Appendix F allows
    /// a bare initial (`\p{L}`) as well as the full pair.
    private static let categories: Set<String> = [
        "C", "Cc", "Cf", "Co", "Cn", "Cs",
        "L", "Lu", "Ll", "Lt", "Lm", "Lo",
        "M", "Mn", "Mc", "Me",
        "N", "Nd", "Nl", "No",
        "P", "Pc", "Pd", "Ps", "Pe", "Pi", "Pf", "Po",
        "S", "Sm", "Sc", "Sk", "So",
        "Z", "Zs", "Zl", "Zp",
    ]

    /// XSD Appendix F names PrivateUse as ALL THREE private-use ranges,
    /// where modern Unicode splits them into three named blocks. Both
    /// spellings have to work: carrying only the BMP range made
    /// `\p{IsPrivateUse}` miss every supplementary private-use
    /// character in the CL engine.
    private static let blocks: [String: String] = [
        "PrivateUse": "\\x{E000}-\\x{F8FF}\\x{F0000}-\\x{FFFFD}\\x{100000}-\\x{10FFFD}",
        "PrivateUseArea": "\\x{E000}-\\x{F8FF}",
        "SupplementaryPrivateUseAreaA": "\\x{F0000}-\\x{FFFFD}",
        "SupplementaryPrivateUseAreaB": "\\x{100000}-\\x{10FFFD}",
    ]

    /// Class content for NAME, or nil if Unicode has no such property.
    /// `\p{Is}` (nothing after the prefix), `\p{IsaA0-a9}` and
    /// `\p{klsak}` are refused here rather than reaching ICU.
    static func classBody(for name: String) -> String? {
        if categories.contains(name) { return "\\p{\(name)}" }
        guard name.hasPrefix("Is"), name.count > 2 else { return nil }
        let block = String(name.dropFirst(2))
        let key = block.filter { $0 != "-" && $0 != "_" }
        if let explicit = blocks[key] { return explicit }
        // ICU spells block membership `\p{InBasicLatin}`. Names it does
        // not know are rejected when the pattern is built, which is one
        // layer later than ideal but still a refusal rather than a
        // silent empty match.
        return "\\p{In\(key)}"
    }
}

/// `\p{…}`, `\P{…}`, `\d`, `\D`, `\w` and `\W` answered from the run's
/// `UnicodeDatabase`, by rewriting each into the code-point ranges it
/// names before heddle reads the pattern.
///
/// WHY A REWRITE: heddle (the matcher, a package of its own) carries its
/// own tables, cl-unicode's — Unicode 13 — and has no seam to be handed
/// another. Expanding the escapes here puts the version on this side of
/// the boundary, where `XPathEnvironment.unicode` chooses it, without a
/// heddle release. The better door is a property provider in heddle
/// itself; when it exists this type becomes that provider and the
/// rewrite goes.
///
/// What is left to heddle, deliberately, and so still at its version:
/// - the `i` flag. heddle folds a literal range's ends but not a
///   property's set, so expanding a property under `i` would change what
///   it matches. Under `i` the pattern goes through untouched.
/// - an escape that is a range END inside a class (`[a-\p{L}]`,
///   `[\p{L}-z]`): an error either way, and left for heddle to refuse.
/// - a name that is neither a general category nor an `Is` block name
///   (`\p{Lx}`): heddle refuses it.
///
/// An `Is` name the database has no block for is refused HERE
/// (FORX0002), not passed on: heddle would answer from its own blocks,
/// and then a 9.0.0 run would accept a 10.0 block.
enum UnicodeClassRewrite {
    /// The general categories XSD 1.1 Part 2 Appendix G names, a bare
    /// major class included.
    static let categories: Set<String> = [
        "C", "Cc", "Cf", "Co", "Cn", "Cs",
        "L", "Lu", "Ll", "Lt", "Lm", "Lo",
        "M", "Mn", "Mc", "Me",
        "N", "Nd", "Nl", "No",
        "P", "Pc", "Pd", "Ps", "Pe", "Pi", "Pf", "Po",
        "S", "Sm", "Sc", "Sk", "So",
        "Z", "Zs", "Zl", "Zp",
    ]

    /// XSD 1.0 Appendix F block names Unicode has since renamed or split,
    /// by the loose key: `IsGreek` is today's Greek and Coptic,
    /// `IsCombiningMarksforSymbols` is Combining Diacritical Marks for
    /// Symbols, and `IsPrivateUse` is ALL THREE private-use ranges.
    static let legacyBlocks: [String: [ClosedRange<UInt32>]] = [
        "greek": [0x370...0x3FF],
        "combiningmarksforsymbols": [0x20D0...0x20FF],
        "privateuse": [0xE000...0xF8FF, 0xF0000...0xFFFFD, 0x100000...0x10FFFD],
    ]

    /// PATTERN with every rewritable escape expanded, and whether the x
    /// flag's whitespace has already been removed (heddle's own rule,
    /// applied first so that the class bodies written here — which may
    /// hold a space — are not stripped in turn).
    static func rewrite(_ pattern: String, flags: XPathRegex.Flags,
                        unicode: UnicodeDatabase) throws -> (pattern: String, stripped: Bool) {
        if flags.literal || flags.caseInsensitive { return (pattern, false) }
        var p = Array(pattern.unicodeScalars)
        if flags.extended { p = stripExtendedWhitespace(p) }
        guard p.contains("\\") else { return (String(String.UnicodeScalarView(p)), flags.extended) }
        var out = String.UnicodeScalarView()
        var depth = 0
        var i = 0
        func at(_ k: Int) -> Unicode.Scalar? { k < p.count ? p[k] : nil }
        while i < p.count {
            let c = p[i]
            if c == "\\", let next = at(i + 1) {
                var end = i + 2
                var ranges: [ClosedRange<UInt32>]?
                switch next {
                case "p", "P":
                    if at(i + 2) == "{", let close = p[(i + 3)...].firstIndex(of: "}") {
                        end = close + 1
                        ranges = try resolve(String(String.UnicodeScalarView(p[(i + 3)..<close])), unicode)
                        if next == "P" { ranges = ranges.map(complement) }
                    }
                case "d": ranges = unicode.categoryRanges("Nd")
                case "D": ranges = unicode.categoryRanges("Nd").map(complement)
                case "w": ranges = word(unicode)
                case "W": ranges = complement(word(unicode))
                default: break
                }
                // a range end inside a class stays as written
                let rangeEnd = depth > 0
                    && ((i > 0 && p[i - 1] == "-" && !(i > 1 && p[i - 2] == "\\"))
                        || (at(end) == "-" && at(end + 1) != "["))
                if let ranges, !rangeEnd, let body = classBody(ranges) {
                    if depth == 0 { out.append("[") }
                    out.append(contentsOf: body.unicodeScalars)
                    if depth == 0 { out.append("]") }
                } else {
                    out.append(contentsOf: p[i..<end])
                }
                i = end
                continue
            }
            if c == "[" { depth += 1 } else if c == "]", depth > 0 { depth -= 1 }
            out.append(c)
            i += 1
        }
        return (String(out), flags.extended)
    }

    /// The ranges NAME names: a general category, or `Is` + a block of
    /// this database (or an XSD 1.0 name for one). Nil for a name to leave
    /// to heddle.
    private static func resolve(_ name: String, _ unicode: UnicodeDatabase) throws -> [ClosedRange<UInt32>]? {
        if categories.contains(name) { return unicode.categoryRanges(name) }
        guard name.hasPrefix("Is"), name.count > 2 else { return nil }
        let block = String(name.dropFirst(2))
        if let found = unicode.block(named: block) { return found.ranges }
        if let legacy = legacyBlocks[UnicodeDatabase.looseName(block)] { return legacy }
        // a name heddle's grammar refuses anyway is left to it
        guard block.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic
                                                               || ("0"..."9").contains($0) || $0 == "-") })
        else { return nil }
        throw XDMError(.FORX0002, "\\p{\(name)}: Unicode \(unicode.version) has no block named \(block)")
    }

    /// XSD's `\w`: `[#x0000-#x10FFFF]-[\p{P}\p{Z}\p{C}]`.
    private static func word(_ unicode: UnicodeDatabase) -> [ClosedRange<UInt32>] {
        complement(union(["P", "Z", "C"].flatMap { unicode.categoryRanges($0) ?? [] }))
    }

    static func union(_ ranges: [ClosedRange<UInt32>]) -> [ClosedRange<UInt32>] {
        var merged: [ClosedRange<UInt32>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    static func complement(_ ranges: [ClosedRange<UInt32>]) -> [ClosedRange<UInt32>] {
        var out: [ClosedRange<UInt32>] = []
        var next: UInt32 = 0
        for range in union(ranges) {
            if range.lowerBound > next { out.append(next...(range.lowerBound - 1)) }
            next = range.upperBound + 1
        }
        if next <= 0x10FFFF { out.append(next...0x10FFFF) }
        return out
    }

    /// The ranges as class content, the surrogates (which no string holds)
    /// left out; nil when nothing is left.
    private static func classBody(_ ranges: [ClosedRange<UInt32>]) -> String? {
        var body = String.UnicodeScalarView()
        for range in ranges {
            var pieces: [ClosedRange<UInt32>] = []
            if range.lowerBound <= 0xD7FF { pieces.append(range.lowerBound...min(range.upperBound, 0xD7FF)) }
            if range.upperBound >= 0xE000 { pieces.append(max(range.lowerBound, 0xE000)...range.upperBound) }
            for piece in pieces {
                append(piece.lowerBound, to: &body)
                if piece.upperBound != piece.lowerBound {
                    body.append("-")
                    append(piece.upperBound, to: &body)
                }
            }
        }
        return body.isEmpty ? nil : String(body)
    }

    /// One class character: the class metacharacters escaped, and tab,
    /// newline and return as their escapes.
    private static func append(_ code: UInt32, to body: inout String.UnicodeScalarView) {
        switch code {
        case 0x09: body.append(contentsOf: "\\t".unicodeScalars)
        case 0x0A: body.append(contentsOf: "\\n".unicodeScalars)
        case 0x0D: body.append(contentsOf: "\\r".unicodeScalars)
        case 0x5C, 0x5B, 0x5D, 0x2D, 0x5E:
            body.append("\\")
            body.append(Unicode.Scalar(code)!)
        default: body.append(Unicode.Scalar(code)!)
        }
    }

    /// heddle's x-flag rule (its Parser.stripExtendedWhitespace), so that
    /// the pattern heddle would have read is the one rewritten: whitespace
    /// outside a class goes, and a backslash before it binds to what
    /// follows.
    static func stripExtendedWhitespace(_ p: [Unicode.Scalar]) -> [Unicode.Scalar] {
        func white(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" }
        var out: [Unicode.Scalar] = []
        var i = 0
        var inClass = false
        while i < p.count {
            let c = p[i]
            if c == "\\", i + 1 < p.count, !white(p[i + 1]) {
                out.append(c); out.append(p[i + 1]); i += 2
            } else if c == "\\", i + 1 < p.count, !inClass {
                out.append(c); i += 2
            } else if c == "[", !inClass {
                inClass = true; out.append(c); i += 1
            } else if c == "]", inClass {
                inClass = false; out.append(c); i += 1
            } else if !inClass, white(c) {
                i += 1
            } else {
                out.append(c); i += 1
            }
        }
        return out
    }
}
