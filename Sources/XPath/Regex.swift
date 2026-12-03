import Foundation
import Heddle
import XDM

/// XPath regular expressions — F&O §5.6.1 over XSD Part 2 Appendix F.
///
/// THE CENTRAL DESIGN DECISION, carried from the CL engine's 2026-08-12
/// arc, where 190 conformance failures were one missing idea: **the
/// pattern grammar is validated HERE, never by the matcher.**
///
/// XPath's regex dialect is not ICU's and not PCRE's. Measured, not
/// assumed:
///
///     ICU  \w  vs  "_"      -> true      XSD says NO (Pc is punctuation)
///     ICU  \s  vs  U+00A0   -> true      XSD says NO (\s is [ \t\n\r])
///
/// Handing a pattern to NSRegularExpression and reporting what it says
/// therefore answers a different language's question. `[\w\-\.]+@.*`
/// matched `first_last@seznam.cz` in the CL engine for years for exactly
/// this reason. Every construct is translated explicitly below, and
/// anything XPath does not have — `A`, `\x41`, `\077`, `\A`, `\Z`,
/// `\b`, `(?i:…)` — is refused rather than passed through to a host
/// library that would happily accept it.
public enum XPathRegex {

    // MARK: - Dialect tiers

    /// XPath's regex grammar grew, and the W3C suite states where by
    /// shipping the same 979 patterns for XSLT 2.0 and 3.0 and
    /// disagreeing about exactly 38 — all of them `(?:…)`.
    ///
    /// THE DEFAULT IS THE MAXIMUM: restricting is opt-in, so nothing
    /// loses a feature by accident. Not inferred from a stylesheet's
    /// @version — XSLT 3.0 puts only version 1.0 into backwards
    /// compatible mode, so this is a processor-level choice.
    public enum Dialect: Int, Sendable, CaseIterable {
        case xpath20 = 0
        case maximal = 1
        /// F&O 4.0's (plan-0046 S6): heddle's 4.0 tier, word boundaries,
        /// lookaround, named groups and the `c' flag's comments. Chosen by
        /// the host (XPathEnvironment.regexDialect), never inferred.
        case xpath40 = 2

        func allows(_ feature: Feature) -> Bool { rawValue >= feature.since.rawValue }
    }

    /// Constructs that do not exist at every spec level. One case today;
    /// an enum rather than a scattered version test so the set can be
    /// enumerated, and so adding one forces every switch to consider it.
    public enum Feature: Sendable, CaseIterable {
        case nonCapturingGroups   // (?:…), XPath 3.0

        /// Exhaustive by construction: a new feature will not compile
        /// until its spec level is stated. That is the whole reason
        /// this is an enum and not a version comparison at the seam.
        var since: Dialect {
            switch self {
            case .nonCapturingGroups: return .maximal
            }
        }

        var syntax: String {
            switch self {
            case .nonCapturingGroups: return "(?:…)"
            }
        }
    }

    // MARK: - Flags

    public struct Flags: Sendable {
        public var caseInsensitive = false
        public var multiline = false
        public var dotAll = false
        public var extended = false
        public var literal = false
        /// c (spec:fn-40#flags “Flags”): `#…#' comments
        public var comments = false

        /// No flags. Separate from the parsing initialiser because
        /// that one throws, and a throwing call cannot be a default
        /// argument.
        public init() {}

        /// F&O §5.6.1. An unknown flag is FORX0001 — a DIFFERENT error
        /// from a bad pattern, and it must not be swallowed as one.
        public init(parsing text: String?, dialect: Dialect = .maximal) throws {
            for character in text ?? "" {
                switch character {
                case "c" where dialect == .xpath40: comments = true
                case "i": caseInsensitive = true
                case "m": multiline = true
                case "s": dotAll = true
                case "x": extended = true
                case "q": literal = true
                default:
                    throw XDMError(.FORX0001, "invalid regular-expression flag '\(character)'")
                }
            }
        }
    }

    // MARK: - Compilation

    /// Which engine matches: heddle's own, ported (swift-heddle 0.1.0), the
    /// CL engine's answers and faster than ICU on most of the regex
    /// baseline; or ICU through `NSRegularExpression`, chosen once per
    /// process by SWIFT_XPATH_REGEX_ENGINE=icu, for comparing the two.
    public enum Engine: Sendable { case icu, heddle }

    public static let engine: Engine =
        ProcessInfo.processInfo.environment["SWIFT_XPATH_REGEX_ENGINE"] == "icu" ? .icu : .heddle

    public struct Compiled: @unchecked Sendable {
        /// The ICU regex; nil when heddle's engine compiled this.
        public let regex: NSRegularExpression?
        /// heddle's; nil when ICU's did.
        let heddle: Heddle.XPathRegex?
        public let groupCount: Int
        public let source: String
        /// The q flag: the pattern is a string, and so is fn:replace's
        /// replacement (F&O §5.6.4: "$ and \ are treated as ordinary
        /// characters").
        public var literal = false

        init(regex: NSRegularExpression, groupCount: Int, source: String) {
            self.regex = regex
            self.heddle = nil
            self.groupCount = groupCount
            self.source = source
        }

        init(heddle: Heddle.XPathRegex, source: String) {
            self.regex = nil
            self.heddle = heddle
            self.groupCount = heddle.groupCount
            self.source = source
        }
    }

    /// UNICODE is the database `\p{…}`, `\P{…}`, `\d` and `\w` answer
    /// from (`UnicodeClassRewrite`, on heddle's path). CACHE, when given,
    /// keeps what this compiles for the next call with the same pattern.
    public static func compile(pattern: String,
                               flags: Flags = Flags(),
                               dialect: Dialect = .maximal,
                               unicode: UnicodeDatabase = .shipped,
                               cache: RegexCache? = nil) throws -> Compiled {
        guard let cache else {
            return try compileUncached(pattern: pattern, flags: flags, dialect: dialect, unicode: unicode)
        }
        let key = RegexCache.Key(pattern: pattern, flags: flags, dialect: dialect, unicode: unicode.version)
        if let hit = cache.lookup(key) { return hit }
        let compiled = try compileUncached(pattern: pattern, flags: flags, dialect: dialect, unicode: unicode)
        cache.store(compiled, for: key)
        return compiled
    }

    private static func compileUncached(pattern: String, flags: Flags, dialect: Dialect,
                                        unicode: UnicodeDatabase) throws -> Compiled {
        var compiled = try compileWith(engine, pattern: pattern, flags: flags, dialect: dialect,
                                       unicode: unicode)
        compiled.literal = flags.literal
        return compiled
    }

    private static func compileWith(_ engine: Engine, pattern: String, flags: Flags,
                                    dialect: Dialect, unicode: UnicodeDatabase) throws -> Compiled {
        // heddle is Swift throughout: no Objective-C, so no pool
        if engine == .heddle {
            return try compileWithHeddle(pattern: pattern, flags: flags, dialect: dialect, unicode: unicode)
        }
        return try drained { try compileUndrained(pattern: pattern, flags: flags, dialect: dialect) }
    }

    /// Every call into NSRegularExpression — compiling here, matching in
    /// `Compiled`'s primitives — is made inside its own autorelease pool:
    /// the one place that choice is made.
    ///
    /// Building a regex and running one both go through Objective-C,
    /// and the temporaries are AUTORELEASED: they live until the
    /// enclosing pool drains. A command-line process, or any thread a
    /// caller runs a transform on, may have no pool at all, so they lived
    /// until exit. Measured 2026-10-14: `matches()` compiles per call,
    /// and 20,000 calls kept ~36 MB that contains() in the same shape did
    /// not; on the 3 MB benchmark workload one evaluation of a pattern
    /// calling `matches()` per paragraph kept ~13 MB, and the pattern
    /// benchmark's (mistaken) 1,001 evaluations reached 11 GB. A pool
    /// costs a push and a pop beside an ICU compile or match. What is
    /// returned is retained by Swift, so it outlives the pool.
    ///
    /// Without the Objective-C runtime (swift-corelibs-foundation on
    /// Linux) nothing is autoreleased and there is no pool to drain.
    static func drained<T>(_ body: () throws -> T) rethrows -> T {
        #if canImport(ObjectiveC)
        try autoreleasepool(invoking: body)
        #else
        try body()
        #endif
    }

    private static func compileUndrained(pattern: String, flags: Flags,
                                         dialect: Dialect) throws -> Compiled {
        // The q flag makes the whole pattern literal, so there is no
        // grammar to check and nothing to translate.
        if flags.literal {
            let quoted = NSRegularExpression.escapedPattern(for: pattern)
            return Compiled(regex: try build(quoted, flags), groupCount: 0, source: pattern)
        }
        var parser = PatternParser(pattern: flags.extended ? stripExtendedWhitespace(pattern) : pattern,
                                   dialect: dialect)
        let translated = try parser.parse()
        return Compiled(regex: try build(translated, flags),
                        groupCount: parser.groupCount,
                        source: pattern)
    }

    /// heddle parses the pattern itself: the dialect's grammar is its
    /// parser's, as in the CL engine. Its refusals are err:FORX0002.
    private static func compileWithHeddle(pattern: String, flags: Flags,
                                          dialect: Dialect, unicode: UnicodeDatabase) throws -> Compiled {
        var options = XPathRegexFlags()
        options.caseInsensitive = flags.caseInsensitive
        options.multiline = flags.multiline
        options.dotAll = flags.dotAll
        options.extended = flags.extended
        options.literal = flags.literal
        options.comments = flags.comments
        // The categories and blocks from the run's database, not heddle's
        // own tables: the rewrite has already done x's stripping when it
        // reports so.
        let rewritten = try UnicodeClassRewrite.rewrite(pattern, flags: flags, unicode: unicode)
        if rewritten.stripped { options.extended = false }
        do {
            // This is an XPath 3.1 engine: its widest syntax is F&O 3.1's,
            // heddle's 3.0 tier, as the CL engine parses under 3.1
            // (+REGEX-DIALECT-BY-LANGUAGE-VERSION+). heddle's own maximum
            // admits 4.0's constructs, and refuses 3.1's `^?`.
            let regex = try Heddle.XPathRegex(rewritten.pattern, flags: options,
                                              dialect: dialect == .xpath20 ? .xpath20
                                                  : dialect == .xpath40 ? .xpath40 : .xpath30)
            return Compiled(heddle: regex, source: pattern)
        } catch let error as HeddleError {
            throw XDMError(.FORX0002, "invalid regular expression: \(error)")
        }
    }

    private static func build(_ translated: String, _ flags: Flags) throws -> NSRegularExpression {
        var options: NSRegularExpression.Options = []
        if flags.caseInsensitive { options.insert(.caseInsensitive) }
        if flags.multiline { options.insert(.anchorsMatchLines) }
        if flags.dotAll { options.insert(.dotMatchesLineSeparators) }
        do {
            return try NSRegularExpression(pattern: translated, options: options)
        } catch {
            // The grammar check above should have caught anything
            // invalid. Reaching here means the TRANSLATION produced
            // something ICU rejects, which is this file's bug, not the
            // caller's — but it is still an invalid pattern from the
            // caller's point of view, so the spec code is right.
            throw XDMError(.FORX0002, "invalid regular expression: \(error.localizedDescription)")
        }
    }

    /// x flag: whitespace is removed before parsing (F&O §5.6.1).
    ///
    /// Including whitespace that FOLLOWS a backslash. XPath has no `\ `
    /// escape for it to have been, so `hello\ sworld` is `hello\sworld`
    /// — the backslash binds to the `s` across the removed space. The CL
    /// engine kept the pair and matched a literal space instead.
    static func stripExtendedWhitespace(_ pattern: String) -> String {
        var out = ""
        let characters = Array(pattern)
        var index = 0
        var inClass = false
        while index < characters.count {
            let character = characters[index]
            if character == "\\", index + 1 < characters.count {
                let next = characters[index + 1]
                out.append(character)
                if !next.isRegexWhitespace { out.append(next) }
                index += 2
                continue
            }
            if character == "[" { inClass = true }
            if character == "]" { inClass = false }
            if !inClass, character.isRegexWhitespace { index += 1; continue }
            if !inClass, character == "#" {
                while index < characters.count, characters[index] != "\n" { index += 1 }
                continue
            }
            out.append(character)
            index += 1
        }
        return out
    }
}

private extension Character {
    var isRegexWhitespace: Bool { self == " " || self == "\t" || self == "\n" || self == "\r" }
}

/// Compiled patterns, kept for the next call with the same pattern, flags,
/// dialect and Unicode version. A pattern held in a variable is compiled
/// by every fn:matches call that reads it, and unicode-90's 63,454 calls
/// on one `\w` spent their time compiling the same class body again.
///
/// Owned by whoever runs the evaluation (a `Transformer` makes one, as it
/// makes its `KeyIndex`) and reached through `XPathEnvironment.regexCache`,
/// rather than held in a global: shared mutable state belongs to the run
/// that owns it. Locked, because one transformer may run on several
/// threads at once; bounded, because patterns can be computed.
public final class RegexCache: @unchecked Sendable {
    struct Key: Hashable {
        let pattern: String
        let flags: String
        let dialect: Int
        let unicode: UnicodeVersion

        init(pattern: String, flags: XPathRegex.Flags, dialect: XPathRegex.Dialect, unicode: UnicodeVersion) {
            self.pattern = pattern
            self.flags = [flags.caseInsensitive, flags.multiline, flags.dotAll, flags.extended, flags.literal]
                .map { $0 ? "1" : "0" }.joined()
            self.dialect = dialect.rawValue
            self.unicode = unicode
        }
    }

    private let lock = NSLock()
    private var entries: [Key: XPathRegex.Compiled] = [:]
    private let capacity: Int

    public init(capacity: Int = 256) { self.capacity = capacity }

    func lookup(_ key: Key) -> XPathRegex.Compiled? {
        lock.lock(); defer { lock.unlock() }
        return entries[key]
    }

    func store(_ compiled: XPathRegex.Compiled, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        if entries.count >= capacity { entries.removeAll(keepingCapacity: true) }
        entries[key] = compiled
    }
}
