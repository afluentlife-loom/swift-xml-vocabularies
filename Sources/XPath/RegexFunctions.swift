import Foundation
import Heddle
import XDM

/// fn:matches, fn:replace, fn:tokenize — F&O §5.6.
///
/// All three compile through `XPathRegex`, which is the only place a
/// pattern is judged. None of them hands anything to ICU that the
/// grammar has not already accepted and rewritten.
extension FunctionLibrary {

    static let regexFunctions: [FunctionEntry] = [

        FunctionEntry(localName: "matches", minArity: 2, maxArity: 3) { args, env in
            let input = stringOrEmpty(args[0])
            let compiled = try compileRegex(args, patternIndex: 1, flagsIndex: 2, env)
            return [.atomic(.boolean(try compiled.isMatch(in: input)))]
        },

        FunctionEntry(localName: "replace", minArity: 3, maxArity: 4) { args, env in
            let input = stringOrEmpty(args[0])
            let compiled = try compileRegex(args, patternIndex: 1, flagsIndex: 3, env)
            // §5.6.4: a pattern that matches the empty string cannot
            // drive a replacement.
            if compiled.matchesEmptyString {
                throw XDMError(.FORX0003,
                               "pattern \"\(compiled.source)\" matches a zero-length string")
            }
            let replacement = args[2].isEmpty ? "" : stringOrEmpty(args[2])
            return [.atomic(.string(try compiled.replacingAll(in: input, with: replacement)))]
        },

        FunctionEntry(localName: "tokenize", minArity: 1, maxArity: 3) { args, env in
            let input = stringOrEmpty(args[0])
            if input.isEmpty { return [] }
            // 1-arg form: split on XML whitespace after trimming, and
            // drop nothing else. It is NOT the 2-arg form with a
            // default pattern — that would keep leading/trailing empties.
            guard args.count > 1 else {
                let trimmed = input.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
                if trimmed.isEmpty { return [] }
                return trimmed.split(whereSeparator: { " \t\n\r".contains($0) })
                    .map { .atomic(.string(String($0))) }
            }
            let compiled = try compileRegex(args, patternIndex: 1, flagsIndex: 2, env)
            if compiled.matchesEmptyString {
                throw XDMError(.FORX0003,
                               "pattern \"\(compiled.source)\" matches a zero-length string")
            }
            return try compiled.splitting(input).map { .atomic(.string($0)) }
        },
    ]

    static func compileRegex(_ args: [[Item]],
                                     patternIndex: Int,
                                     flagsIndex: Int,
                                     _ env: XPathEnvironment) throws -> XPathRegex.Compiled {
        let pattern = stringOrEmpty(args[patternIndex])
        let flagText = args.count > flagsIndex ? stringOrEmpty(args[flagsIndex]) : nil
        return try XPathRegex.compile(pattern: pattern,
                                      flags: try XPathRegex.Flags(parsing: flagText, dialect: env.regexDialect),
                                      dialect: env.regexDialect,
                                      unicode: env.unicode,
                                      cache: env.regexCache)
    }
}

// MARK: - Matching over Swift strings

/// A match as the functions read it, whichever engine found it: the match
/// at index 0, group N at index N, nil for a group that took no part.
struct RegexMatch {
    let groups: [Range<String.Index>?]
    var range: Range<String.Index> { groups[0]! }
}

extension XPathRegex.Compiled {

    /// True when the pattern matches a zero-length string — err:FORX0003
    /// for fn:replace and fn:tokenize, and for xsl:analyze-string,
    /// which is why this is public.
    public var matchesEmptyString: Bool {
        if let heddle { return (try? heddle.matches("")) ?? false }
        return drained { regex!.firstMatch(in: "", options: [], range: NSRange(location: 0, length: 0)) != nil }
    }

    /// heddle's errors as the spec's codes: the step limit is err:XPDY0130,
    /// as the CL engine re-signals it; a bad replacement err:FORX0004.
    private func spec<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch HeddleError.backtrackLimitExceeded(let limit) {
            throw XDMError(.XPDY0130, "regular expression \"\(source)\" exceeded the backtracking step limit of \(limit)")
        } catch HeddleError.invalidReplacement(let message) {
            throw XDMError(.FORX0004, message)
        }
    }

    func isMatch(in input: String) throws -> Bool {
        if let heddle { return try spec { try heddle.matches(input) } }
        return drained { regex!.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) != nil }
    }

    func allMatches(in input: String) throws -> [RegexMatch] {
        if let heddle {
            return try spec { try heddle.allMatches(in: input) }.map { m in
                RegexMatch(groups: (0...m.groupCount).map { m.group($0, in: input) })
            }
        }
        return drained { regex!.matches(in: input, range: NSRange(input.startIndex..., in: input)) }.compactMap { match in
            guard Range(match.range, in: input) != nil else { return nil }
            return RegexMatch(groups: (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: input) })
        }
    }

    /// ICU's calls inside an autorelease pool (XPathRegex.drained); heddle's,
    /// Swift throughout, need none.
    private func drained<T>(_ body: () -> T) -> T { XPathRegex.drained(body) }

    func splitting(_ input: String) throws -> [String] {
        var tokens: [String] = []
        var cursor = input.startIndex
        for match in try allMatches(in: input) {
            tokens.append(String(input[cursor..<match.range.lowerBound]))
            cursor = match.range.upperBound
        }
        // XPath keeps the trailing token even when empty: tokenize("a,",
        // ",") is ("a", ""). Dropping it is the classic split() bug.
        tokens.append(String(input[cursor...]))
        return tokens
    }

    func replacingAll(in input: String, with replacementText: String) throws -> String {
        // Under q the replacement is a string too: its $ and \ are
        // characters, which escaping them says to either engine's parser.
        let replacementText = literal
            ? replacementText.replacingOccurrences(of: "\\", with: "\\\\")
                             .replacingOccurrences(of: "$", with: "\\$")
            : replacementText
        // heddle reads the replacement as the CL engine does
        if let heddle { return try spec { try heddle.replace(in: input, with: replacementText) } }
        let replacement = try ReplacementString(replacementText, groupCount: groupCount)
        var out = ""
        var cursor = input.startIndex
        for match in try allMatches(in: input) {
            out += input[cursor..<match.range.lowerBound]
            out += replacement.expanded(match: match, in: input)
            cursor = match.range.upperBound
        }
        out += input[cursor...]
        return out
    }
}

// MARK: - The replacement string

/// F&O §5.6.4 makes the replacement a CHECKED input, not free text.
///
/// `$` must be followed by a digit and `\` by `\` or `$`; anything else
/// is err:FORX0004. The CL engine accepted both as literals — the same
/// answer-instead-of-refuse shape its pattern parser had, one layer up.
struct ReplacementString {
    private enum Part {
        case literal(String)
        case group(Int)
    }
    private let parts: [Part]

    init(_ text: String, groupCount: Int) throws {
        var parts: [Part] = []
        var literal = ""
        var characters = Array(text)[...]

        func flush() {
            if !literal.isEmpty { parts.append(.literal(literal)); literal = "" }
        }

        while let character = characters.first {
            characters = characters.dropFirst()
            switch character {
            case "\\":
                guard let next = characters.first, next == "\\" || next == "$" else {
                    throw XDMError(.FORX0004,
                                   "'\\' must be followed by '\\' or '$' in a replacement string")
                }
                characters = characters.dropFirst()
                literal.append(next)
            case "$":
                guard let first = characters.first, first.isNumber else {
                    throw XDMError(.FORX0004,
                                   "'$' must be followed by a digit in a replacement string")
                }
                // Digits are taken greedily but only while they still
                // name a real group, so $12 with three groups is group 1
                // followed by the literal "2".
                var value = first.wholeNumberValue!
                characters = characters.dropFirst()
                while let next = characters.first, let digit = next.wholeNumberValue, next.isNumber,
                      value * 10 + digit <= groupCount {
                    value = value * 10 + digit
                    characters = characters.dropFirst()
                }
                if value >= 1 && value <= groupCount {
                    flush()
                    parts.append(.group(value))
                }
                // A reference to a group that does not exist is
                // replaced by a ZERO-LENGTH STRING — it is not left
                // standing as text. `#$5#` against a two-group pattern
                // is `##`.
            default:
                literal.append(character)
            }
        }
        flush()
        self.parts = parts
    }

    func expanded(match: RegexMatch, in input: String) -> String {
        var out = ""
        for part in parts {
            switch part {
            case .literal(let text):
                out += text
            case .group(let index):
                guard index < match.groups.count, let range = match.groups[index] else { continue }
                out += input[range]
            }
        }
        return out
    }
}

// MARK: - Analysis

extension XPathRegex.Compiled {

    /// One piece of an analysed string: matched or not, with the
    /// captured groups when it is.
    ///
    /// A struct rather than a tuple of parallel arrays because the
    /// three travel together — `xsl:analyze-string` needs to know, for
    /// each piece in order, which body to run and what
    /// `fn:regex-group` should answer inside it.
    public struct Piece {
        public let text: String
        public let matched: Bool
        /// Group 0 is the whole match; a group that did not
        /// participate is "" rather than missing, so `regex-group(n)`
        /// can index without testing.
        public let groups: [String]
    }

    /// Split INPUT into matching and non-matching pieces, in order and
    /// covering the whole string (XSLT 3.0 §17.1).
    ///
    /// Non-matching pieces are the GAPS, computed here rather than by
    /// a second pass, so the two cannot disagree about where a match
    /// ended.
    public func analyze(_ input: String) throws -> [Piece] {
        var pieces: [Piece] = []
        var cursor = input.startIndex
        for match in try allMatches(in: input) {
            let range = match.range
            if cursor < range.lowerBound {
                pieces.append(Piece(text: String(input[cursor..<range.lowerBound]),
                                    matched: false, groups: []))
            }
            var groups: [String] = []
            for groupRange in match.groups {
                groups.append(groupRange.map { String(input[$0]) } ?? "")
            }
            pieces.append(Piece(text: String(input[range]), matched: true, groups: groups))
            cursor = range.upperBound
        }
        if cursor < input.endIndex {
            pieces.append(Piece(text: String(input[cursor...]), matched: false, groups: []))
        }
        return pieces
    }
}
