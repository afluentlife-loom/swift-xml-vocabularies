import Foundation
import XDM

/// A half-open range of the source, in UTF-16 offsets.
///
/// UTF-16 rather than bytes or Characters because that is what AppKit,
/// TextKit and NSRange speak. A parser meant to sit under an editor
/// should hand out the offsets the editor already uses, not ones it
/// has to convert on every diagnostic.
public struct SourceSpan: Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    public var length: Int { end - start }
    public func extended(to other: SourceSpan) -> SourceSpan {
        SourceSpan(start: Swift.min(start, other.start), end: Swift.max(end, other.end))
    }
}

/// Whitespace and comments — everything between tokens.
///
/// Carried ON the tokens rather than discarded, because an editor
/// needs every byte of the source accounted for: reformatting,
/// comment-preserving rewrites and round-tripping all fail the moment
/// the tree cannot reproduce its own input. The evaluator ignores it
/// entirely; that is the point of attaching rather than interleaving.
public struct Trivia: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case whitespace
        case comment          // (: … :) — and these NEST
    }
    public let kind: Kind
    public let span: SourceSpan
    public let text: String
}

public struct Token: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case name(String)             // NCName or prefixed QName
        case integerLiteral(String)
        case decimalLiteral(String)
        case doubleLiteral(String)
        case stringLiteral(String)    // already unescaped
        case variable(String)         // $name, without the sigil
        case punctuation(String)      // operators and delimiters alike
        case endOfInput
    }

    public let kind: Kind
    public let span: SourceSpan
    /// The source text exactly as written, including quotes for a
    /// string literal — so the token can reproduce itself.
    public let text: String
    public let leadingTrivia: [Trivia]

    /// The spelling used to look this token up in the operator table.
    /// A name token can BE an operator: `div`, `and`, `to` and friends
    /// are ordinary NCNames that only become operators by position,
    /// which is the whole difficulty of lexing XPath.
    public var spelling: String {
        switch kind {
        case .name(let name):        return name
        case .punctuation(let text): return text
        default:                     return ""
        }
    }
}

/// A parse failure, structured.
///
/// The fields exist because a message cannot be improved after the
/// fact if the information was never captured. "syntax error at 42"
/// leaves a human — or a model asked to phrase it — nothing to work
/// with, so the parser records what it FOUND, what would have been
/// valid, and which construct was open at the time. Prose is then a
/// formatting problem.
public struct ParseDiagnostic: Error, Equatable, Sendable {
    public let span: SourceSpan
    public let found: String
    /// What the parser would have accepted here. Empty when the
    /// failure is not a token-choice failure.
    public let expected: [String]
    /// Every construct open at the failure, outermost first, each with
    /// the span where it OPENED.
    ///
    /// This is a call stack in grammar terms, and reporting all of it
    /// rather than the innermost frame is what turns "unexpected end
    /// of input" into "in the argument list to f, in a predicate, in a
    /// parenthesised expression". Each frame has a span, so an editor
    /// can offer to jump to any of them.
    public let frames: [Frame]

    public struct Frame: Equatable, Sendable {
        public let name: String
        public let span: SourceSpan
        public init(name: String, span: SourceSpan) {
            self.name = name
            self.span = span
        }
    }

    /// The innermost frame — what most callers want.
    public var context: String? { frames.last?.name }
    public var contextSpan: SourceSpan? { frames.last?.span }
    /// The spec error code, where one applies. XPST0003 is the static
    /// grammar error.
    public let code: ErrorCode

    public init(span: SourceSpan, found: String, expected: [String] = [],
                frames: [Frame] = [],
                code: ErrorCode = ErrorCode("XPST0003")) {
        self.span = span
        self.found = found
        self.expected = expected
        self.frames = frames
        self.code = code
    }

    /// Convenience for the lexer, which has no construct stack beyond
    /// the one thing it is scanning.
    public init(span: SourceSpan, found: String, expected: [String] = [],
                context: String, contextSpan: SourceSpan,
                code: ErrorCode = ErrorCode("XPST0003")) {
        self.init(span: span, found: found, expected: expected,
                  frames: [Frame(name: context, span: contextSpan)], code: code)
    }

    /// One sentence, built from the parts. Deliberately plain: the
    /// value is in the STRUCTURE above, which a richer presenter — or
    /// a model — can render better than this can.
    public var message: String {
        var text = "unexpected \(found)"
        if !expected.isEmpty {
            let list = expected.count == 1
                ? expected[0]
                : expected.dropLast().joined(separator: ", ") + " or " + expected[expected.count - 1]
            text += ", expected \(list)"
        }
        if !frames.isEmpty {
            // Innermost first — that is the order a reader wants to
            // work outwards from.
            let trail = frames.reversed()
                .map { "\($0.name) starting at \($0.span.start)" }
                .joined(separator: ", in ")
            text += " (in \(trail))"
        }
        return text
    }
}

/// The lexer.
///
/// XPath's lexical structure is genuinely context-sensitive and this
/// does NOT try to resolve that here: `*` is a wildcard, a multiply
/// operator and an occurrence indicator; `div` is an NCName until the
/// position says otherwise. Every one of those arrives as a plain
/// name or punctuation token and the PARSER decides, because only the
/// parser knows whether an operator is expected next. Deciding in the
/// lexer is the classic XPath mistake — it is how `*` as an occurrence
/// indicator got lost in the CL engine earlier this month.
public struct XPathLexer {
    private let scalars: [Character]
    private var index = 0

    public init(_ source: String) {
        // UTF-16 offsets are what spans report, so the scan carries an
        // offset alongside the index rather than converting later.
        self.scalars = Array(source)
    }

    private var offset = 0

    private var current: Character? { index < scalars.count ? scalars[index] : nil }

    private func peek(_ ahead: Int) -> Character? {
        index + ahead < scalars.count ? scalars[index + ahead] : nil
    }

    private mutating func advance() -> Character? {
        guard index < scalars.count else { return nil }
        let character = scalars[index]
        index += 1
        offset += character.utf16.count
        return character
    }

    // MARK: - Trivia

    private mutating func scanTrivia() throws -> [Trivia] {
        var trivia: [Trivia] = []
        while let character = current {
            if isXMLSpace(character) {
                let start = offset
                var text = ""
                while let c = current, isXMLSpace(c) { text.append(c); _ = advance() }
                trivia.append(Trivia(kind: .whitespace,
                                     span: SourceSpan(start: start, end: offset), text: text))
            } else if character == "(", peek(1) == ":" {
                trivia.append(try scanComment())
            } else {
                break
            }
        }
        return trivia
    }

    /// `(: … :)`, and they NEST — `(: a (: b :) c :)` is one comment.
    /// A non-nesting scan ends it at the first `:)`, leaving `c :)` to
    /// be parsed as code, which produces a baffling error a long way
    /// from the actual mistake.
    private mutating func scanComment() throws -> Trivia {
        let start = offset
        var text = ""
        var depth = 0
        while true {
            guard let character = current else {
                throw ParseDiagnostic(span: SourceSpan(start: start, end: offset),
                                      found: "end of input",
                                      expected: [":)"],
                                      context: "comment", contextSpan:
                                        SourceSpan(start: start, end: start + 2))
            }
            if character == "(", peek(1) == ":" {
                depth += 1
                text.append(character); text.append(peek(1)!)
                _ = advance(); _ = advance()
            } else if character == ":", peek(1) == ")" {
                depth -= 1
                text.append(character); text.append(peek(1)!)
                _ = advance(); _ = advance()
                if depth == 0 { break }
            } else {
                text.append(character)
                _ = advance()
            }
        }
        return Trivia(kind: .comment, span: SourceSpan(start: start, end: offset), text: text)
    }

    // MARK: - Tokens

    public mutating func tokenize() throws -> [Token] {
        var tokens: [Token] = []
        while true {
            let leading = try scanTrivia()
            let token = try scanToken(leading: leading)
            tokens.append(token)
            if case .endOfInput = token.kind { break }
        }
        return tokens
    }

    private mutating func scanToken(leading: [Trivia]) throws -> Token {
        let start = offset
        guard let character = current else {
            return Token(kind: .endOfInput, span: SourceSpan(start: start, end: start),
                         text: "", leadingTrivia: leading)
        }

        if character == "$" {
            _ = advance()
            // VarRef ::= "$" EQName (XPath 3.0): the URI-qualified form
            // `$Q{uri}local` too, which lexed as `$Q` `{` … until
            // 2026-09-15 (the CL pinned streams).
            let name = (current == "Q" && peek(1) == "{" ? scanURIQualifiedName() : nil) ?? scanName()
            guard !name.isEmpty else {
                throw ParseDiagnostic(span: SourceSpan(start: start, end: offset),
                                      found: "$", expected: ["a variable name"])
            }
            return Token(kind: .variable(name),
                         span: SourceSpan(start: start, end: offset),
                         text: "$" + name, leadingTrivia: leading)
        }

        if character == "\"" || character == "'" {
            return try scanString(quote: character, start: start, leading: leading)
        }

        if isDigit(character) || (character == "." && (peek(1).map(isDigit) ?? false)) {
            return scanNumber(start: start, leading: leading)
        }

        // XPath 3.0 EQName — `Q{uri}local`, the URI-qualified form.
        //
        // Scanned HERE, at the character level, because the URI is
        // arbitrary text: `Q{http://example.com}a` contains `//`, `:`
        // and `.`, all of which are punctuation to this lexer. Left to
        // the ordinary name scan it would come back as `Q`, and the
        // `{` would start a map constructor.
        //
        // It is returned as ONE `.name` token carrying the braces,
        // matching how this lexer already treats `prefix:local` — one
        // token, split by the parser — rather than adding a token kind
        // whose only consumer is the same split.
        if character == "Q", peek(1) == "{", let name = scanURIQualifiedName() {
            return Token(kind: .name(name), span: SourceSpan(start: start, end: offset),
                         text: name, leadingTrivia: leading)
        }

        if isNameStart(character) {
            let name = scanName()
            return Token(kind: .name(name), span: SourceSpan(start: start, end: offset),
                         text: name, leadingTrivia: leading)
        }

        // Punctuation, longest match first — `<<` before `<`, `//`
        // before `/`, `!=` before `!`. Getting this order wrong turns
        // `a << b` into a comparison against a negative.
        for candidate in Self.punctuation {
            if matches(candidate) {
                for _ in candidate { _ = advance() }
                return Token(kind: .punctuation(candidate),
                             span: SourceSpan(start: start, end: offset),
                             text: candidate, leadingTrivia: leading)
            }
        }

        _ = advance()
        throw ParseDiagnostic(span: SourceSpan(start: start, end: offset),
                              found: "'\(character)'",
                              expected: ["an expression"])
    }

    /// Longest first. The order IS the disambiguation.
    static let punctuation = [
        "!=", "<=", ">=", "<<", ">>", "||", "//", "=>", "::", ":=", "$", "?", "#",
        "(", ")", "[", "]", "{", "}", ",", ".", "..", "@", "/", "|",
        "+", "-", "*", "=", "<", ">", "!", ":",
    ].sorted { $0.count > $1.count }

    private func matches(_ text: String) -> Bool {
        for (n, character) in text.enumerated() where peek(n) != character { return false }
        return true
    }

    /// XML 1.0 §2.3 [4] NameStartChar minus `:` (an NCName), the ranges
    /// verbatim — the same table the CL engine's xml-names.lisp holds.
    ///
    /// Not `Character.isLetter`, which this replaced on 2026-09-15 when
    /// the CL lexer's pinned token streams were run through this one
    /// (LexerPinnedStreamTests): `isLetter` is Unicode's answer, and the
    /// two differ in both directions. [#x37F-#x1FFF] contains U+0660-0669,
    /// so `١` (ARABIC-INDIC DIGIT ONE) IS a name start — while `²`
    /// (U+00B2) is in no range and is not, though `isLetter` is false
    /// for both and `isNumber` true for both.
    private static let nameStartRanges: [ClosedRange<UInt32>] = [
        0x41...0x5A, 0x5F...0x5F, 0x61...0x7A, 0xC0...0xD6, 0xD8...0xF6,
        0xF8...0x2FF, 0x370...0x37D, 0x37F...0x1FFF, 0x200C...0x200D,
        0x2070...0x218F, 0x2C00...0x2FEF, 0x3001...0xD7FF, 0xF900...0xFDCF,
        0xFDF0...0xFFFD, 0x10000...0xEFFFF,
    ]

    /// [4a] NameChar minus NameStartChar: `-`, `.`, ASCII `[0-9]`, #xB7,
    /// the combining block and the two undertie characters.
    private static let nameExtraRanges: [ClosedRange<UInt32>] = [
        0x2D...0x2D, 0x2E...0x2E, 0x30...0x39, 0xB7...0xB7,
        0x300...0x36F, 0x203F...0x2040,
    ]

    private static func inRanges(_ scalar: Unicode.Scalar, _ ranges: [ClosedRange<UInt32>]) -> Bool {
        ranges.contains { $0.contains(scalar.value) }
    }

    /// A `Character` is a grapheme cluster; `e` + COMBINING ACUTE is one
    /// Character of two scalars, so every scalar is asked.
    private func isNameStart(_ c: Character) -> Bool {
        guard let first = c.unicodeScalars.first else { return false }
        return Self.inRanges(first, Self.nameStartRanges)
            && c.unicodeScalars.dropFirst().allSatisfy {
                Self.inRanges($0, Self.nameStartRanges) || Self.inRanges($0, Self.nameExtraRanges)
            }
    }

    private func isNameChar(_ c: Character) -> Bool {
        !c.unicodeScalars.isEmpty && c.unicodeScalars.allSatisfy {
            Self.inRanges($0, Self.nameStartRanges) || Self.inRanges($0, Self.nameExtraRanges)
        }
    }

    /// XPath's Digits are `[0-9]` (A.2.1) — not `Character.isNumber`,
    /// which admits every Unicode Nd and more: `١٢٣` lexed as ONE integer
    /// literal here until 2026-09-15, and it is an NCName.
    private func isDigit(_ c: Character) -> Bool {
        ("0"..."9").contains(c)
    }

    /// XPath's inter-token whitespace is XML S — space, tab, CR, LF
    /// (A.2.4.1 → XML [3]) — not `Character.isWhitespace`, which admitted
    /// a form feed and U+00A0. `"\r\n"` is one Character in Swift.
    private func isXMLSpace(_ c: Character) -> Bool {
        c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\r\n"
    }

    /// An NCName, or a prefixed QName. The colon is consumed only when
    /// a name follows it — `a:b` is one token but `a::b` is a name, an
    /// axis separator and a name, and `map:{...}` is not a QName
    /// either.
    private mutating func scanName() -> String {
        var text = ""
        while let c = current, isNameChar(c) { text.append(c); _ = advance() }
        if current == ":", peek(1) != ":", let after = peek(1), isNameStart(after) {
            text.append(":")
            _ = advance()
            while let c = current, isNameChar(c) { text.append(c); _ = advance() }
        }
        return text
    }

    /// `Q{uri}local` or `Q{uri}*`, returned with the braces intact — or
    /// nil, with nothing consumed, when the text is not one:
    /// BracedURILiteral ::= "Q" "{" [^{}]* "}", followed by an NCName or
    /// `*`. `Q{urn:x}` alone and `Q{u{v}x` were accepted as names until
    /// 2026-09-15; the CL lexer (and the grammar) read them as the name
    /// `Q` followed by punctuation, and now so does this one — the
    /// parser then reports the `{` where it stands.
    private mutating func scanURIQualifiedName() -> String? {
        let save = (index, offset)
        var text = ""
        text.append(advance()!)                     // Q
        text.append(advance()!)                     // {
        while let c = current, c != "}", c != "{" { text.append(c); _ = advance() }
        guard current == "}" else { (index, offset) = save; return nil }
        text.append(advance()!)                     // }
        if current == "*" { text.append(advance()!); return text }
        guard let first = current, isNameStart(first) else { (index, offset) = save; return nil }
        while let c = current, isNameChar(c) { text.append(c); _ = advance() }
        return text
    }

    private mutating func scanString(quote: Character, start: Int,
                                     leading: [Trivia]) throws -> Token {
        _ = advance()
        var value = ""
        var raw = String(quote)
        while true {
            guard let character = current else {
                throw ParseDiagnostic(span: SourceSpan(start: start, end: offset),
                                      found: "end of input",
                                      expected: ["\(quote) to close the string"],
                                      context: "string literal",
                                      contextSpan: SourceSpan(start: start, end: start + 1))
            }
            if character == quote {
                // A doubled quote is an escaped quote, not the end —
                // XPath has no backslash escapes at all.
                if peek(1) == quote {
                    value.append(quote); raw.append(quote); raw.append(quote)
                    _ = advance(); _ = advance()
                    continue
                }
                raw.append(quote)
                _ = advance()
                break
            }
            value.append(character); raw.append(character)
            _ = advance()
        }
        return Token(kind: .stringLiteral(value),
                     span: SourceSpan(start: start, end: offset),
                     text: raw, leadingTrivia: leading)
    }

    /// Integer, decimal or double — and which one is a TYPE decision,
    /// not a formatting one. `1` is xs:integer, `1.0` is xs:decimal and
    /// `1e0` is xs:double, and they are three different values that
    /// compare and print differently.
    private mutating func scanNumber(start: Int, leading: [Trivia]) -> Token {
        var text = ""
        var isDecimal = false
        var isDouble = false
        while let c = current, isDigit(c) { text.append(c); _ = advance() }
        if current == "." {
            // A trailing dot is legal: `1.` is an xs:decimal — and it is
            // taken WHATEVER follows, because A.2.4.1 tokenizes by the
            // longest possible match: `1..2` is `1.` `.2`, `1.e5` is one
            // double. Until 2026-09-15 the dot was taken only at the end
            // of the input (`peek(1)?.isNumber ?? true`), so `1. ` and
            // `1.e5` came apart (the CL pinned streams).
            isDecimal = true
            text.append("."); _ = advance()
            while let c = current, isDigit(c) { text.append(c); _ = advance() }
        }
        if let c = current, c == "e" || c == "E" {
            let save = (index, offset)
            var exponent = String(c)
            _ = advance()
            if let sign = current, sign == "+" || sign == "-" {
                exponent.append(sign); _ = advance()
            }
            if let digit = current, isDigit(digit) {
                while let d = current, isDigit(d) { exponent.append(d); _ = advance() }
                text += exponent
                isDouble = true
            } else {
                // `1e` is not a double literal — it is the integer 1
                // followed by the name `e`, which is a perfectly good
                // expression in some positions. Back out.
                (index, offset) = save
            }
        }
        let kind: Token.Kind = isDouble ? .doubleLiteral(text)
            : (isDecimal ? .decimalLiteral(text) : .integerLiteral(text))
        return Token(kind: kind, span: SourceSpan(start: start, end: offset),
                     text: text, leadingTrivia: leading)
    }
}

public extension Array where Element == Token {
    /// Every byte back, in order — the losslessness property, stated
    /// as something testable rather than promised in a comment.
    var reconstructedSource: String {
        map { token in token.leadingTrivia.map(\.text).joined() + token.text }.joined()
    }
}
