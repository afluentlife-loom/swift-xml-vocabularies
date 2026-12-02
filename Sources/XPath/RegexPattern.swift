import Foundation
import XDM

/// The XPath regex grammar: XSD Part 2 Appendix F as extended by F&O
/// §5.6.1. Validates and translates to ICU in ONE pass — a pattern this
/// refuses never reaches NSRegularExpression, and a pattern it accepts
/// is rewritten so ICU answers XPath's question rather than its own.
///
/// Every rule here was earned by a conformance failure in the CL engine
/// on 2026-08-12; each covers a family rather than a case.
struct PatternParser {
    private let characters: [Character]
    private var index = 0
    private let dialect: XPathRegex.Dialect

    /// Groups whose closing paren has been consumed. A backreference is
    /// legal only to a CLOSED group, which is one rule doing three jobs:
    /// forward references (`\1(abc)`), self-references (`(a\1?)`), and
    /// every octal escape — XPath has no `\077`, and it fails here as
    /// "no group 77" rather than being read as a character.
    private var closedGroups: Set<Int> = []
    private(set) var groupCount = 0

    init(pattern: String, dialect: XPathRegex.Dialect) {
        self.characters = Array(pattern)
        self.dialect = dialect
    }

    // MARK: - Escapes

    /// The COMPLETE set of `\c` escapes XPath has: XSD SingleCharEsc
    /// plus `\$`, because `$` is a metacharacter here.
    ///
    /// A whitelist, and that is the point. A fallback that treats any
    /// unrecognised `\c` as the literal `c` silently accepts `A` as
    /// a literal `u` followed by `0041`. Perl escapes XPath does not
    /// have — `\u \x \o`, the anchors `\A \Z \z`, the word boundaries
    /// `\b \B` — must all be refused, and a whitelist refuses the ones
    /// nobody thought of too.
    private static let singleCharEscapes: Set<Character> =
        ["n", "r", "t", "\\", "|", ".", "?", "*", "+", "(", ")", "{", "}", "-", "[", "]", "^", "$"]

    /// Multi-character escapes, translated to ICU explicitly because
    /// ICU's own `\w`, `\s` and `\d` mean different sets.
    /// `positive` ones union into a character class correctly;
    /// `complement` ones cannot, and are handled by rewriting the class
    /// as an alternation (see `translateClass`).
    private enum MultiCharEscape {
        case positive(String)     // usable as class content
        case complement(String)   // a full `[^…]` matcher, not class content

        static func of(_ character: Character) -> MultiCharEscape? {
            switch character {
            case "d": return .positive("\\p{Nd}")
            case "D": return .complement("[^\\p{Nd}]")
            // XSD's \s is EXACTLY these four. ICU's \s also matches
            // U+00A0 and friends — measured, and the reason this is
            // spelled out rather than passed through.
            case "s": return .positive(" \\t\\n\\r")
            case "S": return .complement("[^ \\t\\n\\r]")
            // XSD's \w is the complement of P ∪ Z ∪ C, which EXCLUDES
            // `_` (it is \p{Pc}). ICU's \w includes it.
            case "w": return .complement("[^\\p{P}\\p{Z}\\p{C}]")
            case "W": return .positive("\\p{P}\\p{Z}\\p{C}")
            case "i": return .positive(XMLNameChars.startClassBody)
            case "I": return .complement("[^\(XMLNameChars.startClassBody)]")
            case "c": return .positive(XMLNameChars.nameClassBody)
            case "C": return .complement("[^\(XMLNameChars.nameClassBody)]")
            default: return nil
            }
        }
    }

    // MARK: - Entry

    mutating func parse() throws -> String {
        let translated = try parseAlternation()
        if index < characters.count {
            throw error("unexpected '\(characters[index])'")
        }
        return translated
    }

    private func error(_ message: String) -> XDMError {
        XDMError(.FORX0002, "invalid regular expression at position \(index): \(message)")
    }

    // MARK: - Grammar

    private mutating func parseAlternation() throws -> String {
        var branches = [try parseBranch()]
        while peek() == "|" {
            advance()
            branches.append(try parseBranch())
        }
        return branches.count == 1 ? branches[0] : branches.joined(separator: "|")
    }

    private mutating func parseBranch() throws -> String {
        var out = ""
        while let character = peek(), character != "|", character != ")" {
            out += try parsePiece()
        }
        return out
    }

    private mutating func parsePiece() throws -> String {
        let atom = try parseAtom()
        guard let character = peek(), "*+?{".contains(character) else { return atom }
        return atom + (try parseQuantifier())
    }

    private mutating func parseAtom() throws -> String {
        guard let character = peek() else { throw error("unexpected end of pattern") }
        switch character {
        case ".", "^", "$":
            advance(); return String(character)
        case "\\":
            return try parseEscape()
        case "[":
            return try parseClass()
        case "(":
            advance()
            if peek() == "?" {
                advance()
                guard peek() == ":" else {
                    throw error("'(?' is not a valid group; XPath has only (?:")
                }
                guard dialect.allows(.nonCapturingGroups) else {
                    throw error("\(XPathRegex.Feature.nonCapturingGroups.syntax) requires XPath 3.0")
                }
                advance()
                let body = try parseAlternation()
                try expect(")")
                return "(?:" + body + ")"
            }
            groupCount += 1
            let mine = groupCount
            let body = try parseAlternation()
            try expect(")")
            closedGroups.insert(mine)
            return "(" + body + ")"
        case ")", "|", "{", "}", "]", "*", "+", "?":
            throw error("unexpected '\(character)'")
        default:
            advance()
            return NSRegularExpression.escapedPattern(for: String(character))
        }
    }

    private mutating func parseQuantifier() throws -> String {
        let character = advance()!
        var out: String
        switch character {
        case "*", "+", "?":
            out = String(character)
        case "{":
            let minimum = try parseInteger()
            if peek() == "}" {
                advance(); out = "{\(minimum)}"
            } else if peek() == "," {
                advance()
                if let next = peek(), next.isNumber {
                    let maximum = try parseInteger()
                    // {n,m} with m < n is FORX0002 — a{2,1}, (ab){2,0}.
                    guard maximum >= minimum else {
                        throw error("quantifier {\(minimum),\(maximum)} has its bounds reversed")
                    }
                    try expect("}"); out = "{\(minimum),\(maximum)}"
                } else {
                    try expect("}"); out = "{\(minimum),}"
                }
            } else {
                throw error("malformed quantifier")
            }
        default:
            throw error("malformed quantifier")
        }
        if peek() == "?" { advance(); out += "?" }   // reluctant
        return out
    }

    private mutating func parseInteger() throws -> Int {
        var digits = ""
        while let character = peek(), character.isNumber { digits.append(character); advance() }
        guard let value = Int(digits) else { throw error("expected an integer") }
        return value
    }

    // MARK: - Escapes

    private mutating func parseEscape() throws -> String {
        advance()   // the backslash
        guard let character = advance() else { throw error("pattern ends with a backslash") }

        if let escape = MultiCharEscape.of(character) {
            switch escape {
            case .positive(let body): return "[\(body)]"
            case .complement(let full): return full
            }
        }
        if character == "p" || character == "P" {
            return try parseProperty(negated: character == "P")
        }
        if let digit = character.wholeNumberValue, character.isNumber {
            // Digits are consumed greedily, but only while they still
            // name a CLOSED group. `\176` with two groups is
            // backreference 1 followed by the literals "76"; `\77` in
            // the same pattern is an error because even `\7` names
            // nothing.
            var value = digit
            guard closedGroups.contains(value) else {
                throw error("\\\(value) does not refer to a completed group")
            }
            while let next = peek(), let nextDigit = next.wholeNumberValue, next.isNumber,
                  closedGroups.contains(value * 10 + nextDigit) {
                value = value * 10 + nextDigit
                advance()
            }
            // The digits we did NOT consume are literals, and writing
            // them straight after the reference would re-form the
            // number we just declined: `\1` + "76" is the text `\176`,
            // which ICU reads back as backreference 176. An empty
            // non-capturing group separates them without matching
            // anything. This hazard exists only because we TRANSLATE;
            // an engine that forwards the original pattern never meets
            // it, and so never has to notice.
            let followedByDigit = peek()?.isNumber ?? false
            return "\\\(value)" + (followedByDigit ? "(?:)" : "")
        }
        guard Self.singleCharEscapes.contains(character) else {
            throw error("'\\\(character)' is not an escape XPath regex has")
        }
        return NSRegularExpression.escapedPattern(for: String(character))
    }

    private mutating func parseProperty(negated: Bool) throws -> String {
        try expect("{")
        var name = ""
        while let character = peek(), character != "}" { name.append(character); advance() }
        try expect("}")
        name = name.filter { $0 != " " }
        guard let body = UnicodeProperties.classBody(for: name) else {
            throw error("no such Unicode property \"\(name)\"")
        }
        return negated ? "[^\(body)]" : "[\(body)]"
    }

    // MARK: - Character classes

    private mutating func parseClass() throws -> String {
        advance()   // '['
        let negated = peek() == "^"
        if negated { advance() }

        var members = ""                 // class content, ICU-ready
        var complements: [String] = []   // matchers that cannot go in a class
        var isEmpty = true
        var subtracted: String? = nil

        while let character = peek(), character != "]" {
            // charClassSub: `-[` opens the subtracted class.
            if character == "-", peekAhead(1) == "[" {
                guard !isEmpty else { throw error("nothing to subtract from") }
                advance()
                subtracted = try parseClass()
                break
            }
            // An unescaped `[` inside a class is how POSIX
            // `[[:alpha:]]` syntax — which XPath does not have — sneaks
            // past. There is no `]`-as-first-char special case either:
            // that is Perl, XSD requires `\]`.
            if character == "[" { throw error("unescaped '[' inside a character class") }

            if character == "\\" {
                advance()
                guard let escaped = advance() else { throw error("class ends with a backslash") }
                if let escape = MultiCharEscape.of(escaped) {
                    switch escape {
                    case .positive(let body): members += body
                    case .complement(let full): complements.append(full)
                    }
                    isEmpty = false
                    continue
                }
                if escaped == "p" || escaped == "P" {
                    let property = try parseProperty(negated: escaped == "P")
                    if escaped == "P" { complements.append(property) } else {
                        members += String(property.dropFirst().dropLast())
                    }
                    isEmpty = false
                    continue
                }
                guard Self.singleCharEscapes.contains(escaped) else {
                    throw error("'\\\(escaped)' is not an escape XPath regex has")
                }
                members += try classAtomOrRange(startingWith: escaped)
                isEmpty = false
                continue
            }
            advance()
            members += try classAtomOrRange(startingWith: character)
            isEmpty = false
        }
        // posCharGroup needs at least one member: `a[]b` is FORX0002,
        // and the same rule catches `[a-f-[]]`.
        guard !isEmpty else { throw error("empty character class") }
        try expect("]")

        var body = "[" + (negated ? "^" : "") + members + "]"
        if let subtracted { body = "(?!\(subtracted))" + body }

        // A class matches EXACTLY ONE character, so a union of
        // single-character matchers is equivalent to it. That is what
        // makes complement escapes expressible inside one at all:
        //   [abc\w]  -> (?:[abc]|[^\p{P}\p{Z}\p{C}])
        //   [^abc\w] -> (?:(?![abc])(?![^\p{P}…])[\s\S])
        guard !complements.isEmpty else { return body }
        if negated {
            let refusals = ([members.isEmpty ? nil : "(?![\(members)])"] + complements.map { "(?!\($0))" })
                .compactMap { $0 }.joined()
            return "(?:" + refusals + "[\\s\\S])"
        }
        let branches = (members.isEmpty ? [] : ["[\(members)]"]) + complements
        return "(?:" + branches.joined(separator: "|") + ")"
    }

    /// One class member, or a range if a `-` follows that is not the
    /// trailing literal and not the start of a subtraction.
    private mutating func classAtomOrRange(startingWith first: Character) throws -> String {
        guard peek() == "-", let next = peekAhead(1), next != "]", next != "[" else {
            return escapeForClass(first)
        }
        advance()   // '-'
        var last: Character
        if peek() == "\\" {
            advance()
            guard let escaped = advance() else { throw error("class ends with a backslash") }
            // A multi-character escape cannot END a range: [a-\d],
            // [f-\p{Lu}], [5-\D].
            if MultiCharEscape.of(escaped) != nil || escaped == "p" || escaped == "P" {
                throw error("a multi-character escape cannot end a range")
            }
            guard Self.singleCharEscapes.contains(escaped) else {
                throw error("'\\\(escaped)' is not an escape XPath regex has")
            }
            last = escaped
        } else {
            guard let character = advance() else { throw error("unterminated range") }
            last = character
        }
        // XSD F.1: the end must not precede the start. `[>-=]`, `[a-;]`,
        // `[a-\[]` and `a[b-a]` are all this one rule.
        guard last >= first else {
            throw error("range \(first)-\(last) runs backwards")
        }
        return escapeForClass(first) + "-" + escapeForClass(last)
    }

    private func escapeForClass(_ character: Character) -> String {
        "\\^]-[".contains(character) ? "\\" + String(character) : String(character)
    }

    // MARK: - Cursor

    private func peek() -> Character? { index < characters.count ? characters[index] : nil }
    private func peekAhead(_ n: Int) -> Character? {
        index + n < characters.count ? characters[index + n] : nil
    }
    @discardableResult private mutating func advance() -> Character? {
        guard index < characters.count else { return nil }
        defer { index += 1 }
        return characters[index]
    }
    private mutating func expect(_ character: Character) throws {
        guard advance() == character else { throw error("expected '\(character)'") }
    }
}
