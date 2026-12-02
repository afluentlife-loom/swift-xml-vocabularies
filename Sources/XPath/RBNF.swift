import Foundation

/// CLDR rule-based number format (plan-0026 S4): number words for
/// fn:format-integer's $language in every language CLDR has rules for,
/// interpreted over CLDR's own data (CLDRRBNF.generated.swift) rather than
/// written by hand per language.
///
/// A port of the CL engine's src/fn/rbnf.lisp, function by function (the
/// Lisp name is given with each), and of its rule-set choice
/// (RBNF-RULE-SET-FOR); the semantics are ICU's RuleBasedNumberFormat,
/// which the CL engine follows (nfrule.cpp, nfsubs.cpp, nfrs.cpp). Rust's
/// plan-0025 S3 is the same port (crates/xdm/src/rbnf.rs). Integers only,
/// and within Int: a larger number is spelled in digits by the caller.
public enum CLDRRBNF {

    // MARK: - Plural rules (PLURAL-CATEGORY)

    private struct PluralRule { let category: String; let tokens: [String] }

    private static let pluralRules: [String: [PluralRule]] = {
        var table: [String: [PluralRule]] = [:]
        for (type, locales, text) in plurals {
            let rules = text.split(separator: "\u{1d}").map { record -> PluralRule in
                let parts = record.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)
                let condition = parts.count > 1 ? parts[1].split(separator: "@", maxSplits: 1,
                                                                  omittingEmptySubsequences: false).first ?? "" : ""
                return PluralRule(category: String(parts[0]),
                                  tokens: condition.split(separator: " ").map(String.init))
            }
            for locale in locales.split(separator: " ") { table[type + "|" + locale] = rules }
        }
        return table
    }()

    /// %PLURAL-RANGE-LIST-P
    private static func inRangeList(_ value: Int, _ list: String) -> Bool {
        list.split(separator: ",").contains { item in
            if let dots = item.range(of: "..") {
                guard let low = Int(item[..<dots.lowerBound]), let high = Int(item[dots.upperBound...]) else { return false }
                return low <= value && value <= high
            }
            return Int(item) == value
        }
    }

    /// %PLURAL-RELATION-P: OPERAND [% M] (= | !=) LIST; of an integer, n
    /// and i are the number and v, w, f, t, c, e are 0.
    private static func relationHolds(_ tokens: ArraySlice<String>, _ n: Int) -> Bool {
        var rest = tokens
        guard let operand = rest.first else { return false }
        rest.removeFirst()
        var value = ["n", "i"].contains(operand) ? abs(n) : 0
        if rest.first == "%", rest.count > 1 {
            rest.removeFirst()
            value %= Int(rest.removeFirst()) ?? 1
        }
        guard let op = rest.first else { return false }
        rest.removeFirst()
        let inside = inRangeList(value, rest.first ?? "")
        return op == "=" ? inside : !inside
    }

    /// %PLURAL-CONDITION-P: `or' binds looser than `and'; the empty
    /// condition holds.
    private static func conditionHolds(_ tokens: [String], _ n: Int) -> Bool {
        if tokens.isEmpty { return true }
        return tokens.split(separator: "or").contains { conjunction in
            conjunction.split(separator: "and").allSatisfy { relationHolds($0, n) }
        }
    }

    static func pluralCategory(_ n: Int, type: String, locale: String) -> String {
        let rules = pluralRules[type + "|" + locale] ?? pluralRules[type + "|" + language(of: locale)]
            ?? pluralRules[type + "|root"] ?? []
        return rules.first { conditionHolds($0.tokens, n) }?.category ?? "other"
    }

    /// %LOCALE-LANGUAGE
    static func language(of locale: String) -> String {
        String(locale.prefix { $0 != "_" })
    }

    // MARK: - Rules

    indirect enum Target { case owning, ruleSet(String), pattern(String) }

    enum Segment {
        case text(String)
        case multiplier(Target), modulus(Target), same(Target), predecessor
        case plural(type: String, forms: [(String, String)])
    }

    /// RBNF-RULE: BASE (nil for `-x'), DIVISOR radix^exponent, the BODY,
    /// and the index of the rule before it in its set (`>>>').
    struct Rule {
        var base: Int?
        var divisor: Int = 1
        var body: [Segment]
        var predecessor: Int?
    }

    final class RuleSet {
        let name: String
        let rules: [Rule]
        let negative: Rule?
        let isPrivate: Bool
        init(name: String, rules: [Rule], negative: Rule?, isPrivate: Bool) {
            self.name = name; self.rules = rules; self.negative = negative; self.isPrivate = isPrivate
        }
    }

    /// %RBNF-EXPONENT: ICU's NFRule::expectedExponent, in integers.
    static func exponent(_ base: Int, _ radix: Int) -> Int {
        guard base >= 1 else { return 0 }
        var e = 0, power = radix
        while power <= base {
            e += 1
            let (next, overflow) = power.multipliedReportingOverflow(by: radix)
            if overflow { break }
            power = next
        }
        return e
    }

    /// %RBNF-SUBSTITUTION-TARGET
    static func target(_ descriptor: String) -> Target {
        if descriptor.isEmpty { return .owning }
        if descriptor.hasPrefix("%") { return .ruleSet(String(descriptor.drop { $0 == "%" })) }
        return .pattern(descriptor)
    }

    /// %RBNF-PARSE-BODY: ← and → are CLDR's spelling of ICU's < and >;
    /// `→→→' the remainder through the preceding rule; `=…=' the number;
    /// `$(type,cat{…}…)$' a plural.
    /// By scalars, not Characters: a mark followed by a combining
    /// character is one Swift Character (Gujarati `=#,##0=્ઠા').
    static func parseBody(_ text: String) -> [Segment] {
        let s = Array(text.unicodeScalars)
        var segments: [Segment] = [], literal = String.UnicodeScalarView(), i = 0
        func flush() { if !literal.isEmpty { segments.append(.text(String(literal))); literal = .init() } }
        func string(_ slice: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(slice)) }
        while i < s.count {
            let c = s[i]
            if c == "$", i + 1 < s.count, s[i + 1] == "(", let plural = parsePlural(s, i) {
                flush()
                segments.append(plural.segment)
                i = plural.end
            } else if c == "←" || c == "→" || c == "=", let close = s[(i + 1)...].firstIndex(of: c) {
                // (a mark with no closing mark is text: the parse is total,
                // where the CL reader signals and the cell is an error)
                flush()
                let descriptor = string(s[(i + 1)..<close])
                let triple = c == "→" && descriptor.isEmpty && close + 1 < s.count && s[close + 1] == "→"
                switch c {
                case "←": segments.append(.multiplier(target(descriptor)))
                case "→": segments.append(triple ? .predecessor : .modulus(target(descriptor)))
                default: segments.append(.same(target(descriptor)))
                }
                // ICU reads a doubled closing mark as part of the token for
                // `>>>' and a numerator's `<%name<<' only.
                i = close + ((triple || (c == "←" && close + 1 < s.count && s[close + 1] == "←")) ? 2 : 1)
            } else {
                literal.append(c)
                i += 1
            }
        }
        flush()
        return segments
    }

    /// %RBNF-PARSE-PLURAL: the `$(type,cat{…}cat{…})$' at START, or nil
    /// when it is not one.
    static func parsePlural(_ s: [Unicode.Scalar], _ start: Int) -> (segment: Segment, end: Int)? {
        func string(_ slice: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(slice)) }
        guard let comma = s[start...].firstIndex(of: ",") else { return nil }
        var close = comma
        while close + 1 < s.count, !(s[close] == ")" && s[close + 1] == "$") { close += 1 }
        guard close + 1 < s.count else { return nil }
        var forms: [(String, String)] = []
        var j = comma + 1
        while j < close {
            guard let open = s[j..<close].firstIndex(of: "{"), let end = s[open..<close].firstIndex(of: "}") else { return nil }
            forms.append((string(s[j..<open]).trimmingCharacters(in: .whitespaces), string(s[(open + 1)..<end])))
            j = end + 1
        }
        return (.plural(type: string(s[(start + 2)..<comma]), forms: forms), close + 2)
    }

    /// %RBNF-STRIP-BODY: the trailing `;' dropped, then one leading
    /// apostrophe (' or ‘).
    static func stripBody(_ text: String) -> String {
        var body = Substring(text)
        while let last = body.last, last == " " || last == "\n" || last == "\t" { body.removeLast() }
        if body.last == ";" { body.removeLast() }
        if let first = body.first, first == "'" || first == "\u{2018}" { body.removeFirst() }
        return String(body)
    }

    /// %RBNF-SPLIT-BRACKETS: (without, with) for a body with `[…]'.
    static func splitBrackets(_ text: String) -> (without: String, with: String)? {
        let body = Array(text.unicodeScalars)
        func string(_ parts: ArraySlice<Unicode.Scalar>...) -> String {
            String(String.UnicodeScalarView(parts.joined()))
        }
        guard let open = body.firstIndex(of: "["), let close = body.firstIndex(of: "]"), open < close else { return nil }
        let inside = body[(open + 1)..<close]
        let before = body[..<open], after = body[(close + 1)...]
        if let bar = inside.firstIndex(of: "|") {
            return (string(before, inside[(bar + 1)...], after), string(before, inside[..<bar], after))
        }
        return (string(before, after), string(before, inside, after))
    }

    /// %RBNF-READ-RULE-SET: the integer rules and `-x'.
    static func readRuleSet(name: String, isPrivate: Bool, records: [(value: String, radix: String, text: String)]) -> RuleSet {
        var rules: [Rule] = [], negative: Rule?, previous: Int?
        for record in records {
            let body = stripBody(record.text)
            if record.value == "-x" {
                // ICU: a negative rule's `>>' is the magnitude.
                negative = Rule(base: nil, body: parseBody(body).map {
                    if case .modulus(let t) = $0 { return .same(t) }
                    return $0
                })
                continue
            }
            let digits = record.value.filter { $0 != "," }
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let base = Int(digits) else { continue }
            let radix = Int(record.radix.filter { $0 != "," }) ?? 10
            var divisor = 1
            for _ in 0..<exponent(base, radix) { divisor *= radix }
            func add(_ base: Int, _ text: String) {
                rules.append(Rule(base: base, divisor: divisor, body: parseBody(text), predecessor: previous))
            }
            if let split = splitBrackets(body) {
                // ICU: split only when the base is positive and a multiple
                // of the divisor; at base 0 the bracket text is always there.
                if base > 0 && base % divisor == 0 {
                    add(base, split.without)
                    add(base + 1, split.with)
                } else {
                    add(base, split.with)
                }
            } else {
                add(base, body)
            }
            previous = rules.count - 1
        }
        return RuleSet(name: name, rules: rules, negative: negative, isPrivate: isPrivate)
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (sets: [String: RuleSet], order: [String])] = [:]

    /// RBNF-RULE-SETS: LOCALE's rule sets by name and in CLDR's document
    /// order, or nil where CLDR has none.
    static func ruleSets(_ locale: String) -> (sets: [String: RuleSet], order: [String])? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let cached = cache[locale] { return cached }
        guard let packed = locales[locale] else { return nil }
        var sets: [String: RuleSet] = [:], order: [String] = []
        for setText in packed.split(separator: "\u{1e}") {
            let pieces = setText.split(separator: "\u{1d}", omittingEmptySubsequences: false)
            let head = pieces[0].split(separator: "\u{1f}", omittingEmptySubsequences: false)
            let name = String(head[0])
            // lenient-parse holds collation rules for PARSING.
            if name == "lenient-parse" { continue }
            let records = pieces.dropFirst().map { rule -> (value: String, radix: String, text: String) in
                let f = rule.split(separator: "\u{1f}", maxSplits: 2, omittingEmptySubsequences: false)
                return (String(f[0]), String(f[1]), String(f[2]))
            }
            sets[name] = readRuleSet(name: name, isPrivate: head.count > 1 && head[1] == "private", records: records)
            order.append(name)
        }
        cache[locale] = (sets, order)
        return (sets, order)
    }

    // MARK: - Formatting

    struct RecursionLimit: Error {}

    /// %RBNF-FIND-RULE, with ICU's rollback (NFRule::shouldRollBack).
    static func findRule(_ set: RuleSet, _ n: Int) -> Rule? {
        guard let position = set.rules.lastIndex(where: { ($0.base ?? 0) <= n }) else { return nil }
        let rule = set.rules[position]
        let hasModulus = rule.body.contains {
            switch $0 { case .modulus, .predecessor: return true; default: return false }
        }
        if position > 0, hasModulus, n % rule.divisor == 0, (rule.base ?? 0) % rule.divisor != 0 {
            return set.rules[position - 1]
        }
        return rule
    }

    /// %NUMBER-SYMBOLS: the grouping separator and ten digits.
    static func symbols(_ locale: String) -> (group: String, digits: [Character]) {
        let entry = numberSymbols[locale] ?? numberSymbols[language(of: locale)] ?? numberSymbols["root"]
        return (entry?[0] ?? ",", Array(entry?[1] ?? "0123456789"))
    }

    /// %RBNF-PATTERN: N by a decimal pattern, in LOCALE's symbols.
    static func pattern(_ pattern: String, _ n: Int, _ locale: String) -> String {
        let (group, digits) = symbols(locale)
        let integer = pattern.prefix { $0 != "." }
        let commas = integer.indices.filter { integer[$0] == "," }.map { integer.distance(from: integer.startIndex, to: $0) }
        let primary = commas.last.map { integer.count - 1 - $0 }
        let secondary = commas.count > 1 ? commas[commas.count - 1] - commas[commas.count - 2] - 1 : primary
        var plain = String(n.magnitude)
        let zeros = max(1, integer.filter { $0 == "0" }.count)
        while plain.count < zeros { plain = "0" + plain }
        var grouped = plain
        if let primary, primary > 0 {
            // %GROUP-DIGITS
            var groups: [Substring] = [], end = plain.endIndex, size = primary
            while plain.distance(from: plain.startIndex, to: end) > size {
                let start = plain.index(end, offsetBy: -size)
                groups.insert(plain[start..<end], at: 0)
                end = start
                size = secondary ?? primary
            }
            groups.insert(plain[..<end], at: 0)
            grouped = groups.joined(separator: group)
        }
        return (n < 0 ? "-" : "") + String(grouped.map { c in c.wholeNumberValue.map { digits[$0] } ?? c })
    }

    /// %RBNF-FORMAT-WITH
    static func format(with target: Target, _ n: Int, _ set: RuleSet, _ locale: String, _ depth: Int) throws -> String {
        switch target {
        case .owning: return try format(n, set, locale, depth)
        case .ruleSet(let name):
            guard let named = ruleSets(locale)?.sets[name] else { throw RecursionLimit() }
            return try format(n, named, locale, depth)
        case .pattern(let p): return pattern(p, n, locale)
        }
    }

    /// %RBNF-APPLY-RULE
    static func apply(_ rule: Rule, _ n: Int, _ set: RuleSet, _ locale: String, _ depth: Int) throws -> String {
        var out = ""
        for segment in rule.body {
            switch segment {
            case .text(let s): out += s
            case .multiplier(let t): out += try format(with: t, n / rule.divisor, set, locale, depth)
            case .modulus(let t): out += try format(with: t, n % rule.divisor, set, locale, depth)
            case .same(let t): out += try format(with: t, n, set, locale, depth)
            case .predecessor:
                guard let p = rule.predecessor else { throw RecursionLimit() }
                out += try apply(set.rules[p], n % rule.divisor, set, locale, depth + 1)
            case .plural(let type, let forms):
                let category = pluralCategory(n / rule.divisor, type: type, locale: locale)
                out += forms.first { $0.0 == category }?.1 ?? forms.first { $0.0 == "other" }?.1 ?? ""
            }
        }
        return out
    }

    /// %RBNF-FORMAT: ICU's RECURSION_LIMIT is 64.
    static func format(_ n: Int, _ set: RuleSet, _ locale: String, _ depth: Int) throws -> String {
        guard depth <= 64 else { throw RecursionLimit() }
        if n < 0, let negative = set.negative {
            return try apply(negative, -n, set, locale, depth + 1)
        }
        guard let rule = findRule(set, abs(n)) else { throw RecursionLimit() }
        return try apply(rule, n, set, locale, depth + 1)
    }

    /// RBNF-FORMAT: N by LOCALE's rule set NAME, or nil.
    public static func format(_ n: Int, locale: String, ruleSet name: String) -> String? {
        guard let set = ruleSets(locale)?.sets[name] else { return nil }
        return try? format(n, set, locale, 0)
    }

    // MARK: - Choosing a locale and a rule set

    /// RBNF-LOCALE: the CLDR locale LANG falls back to (the tag, then its
    /// language) and a Saxon-style private-use code (`ru-x-som' → "som").
    public static func locale(for lang: String) -> (locale: String?, code: String?) {
        var subtags = lang.replacingOccurrences(of: "-", with: "_").split(separator: "_").map(String.init)
        guard !subtags.isEmpty else { return (nil, nil) }
        var code: String?
        if let x = subtags.firstIndex(where: { $0.lowercased() == "x" }) {
            code = x + 1 < subtags.count ? subtags[x + 1].lowercased() : nil
            subtags = Array(subtags[..<x])
        }
        guard let first = subtags.first else { return (nil, code) }
        let tag = ([first.lowercased()] + subtags.dropFirst().map { $0.count == 4 ? $0.capitalized : $0.uppercased() })
            .joined(separator: "_")
        let candidates = tag == language(of: tag) ? [tag] : [tag, language(of: tag)]
        return (candidates.first { ruleSets($0) != nil }, code)
    }

    /// RBNF-NAMED-SET
    static func namedSet(_ has: (String) -> String?, ordinal: Bool, detail: String?) -> String? {
        guard let detail, !detail.isEmpty else { return nil }
        if detail.hasPrefix("%") { return has(String(detail.drop { $0 == "%" })) }
        guard detail.count > 1, detail.hasPrefix("-") else { return nil }
        let kind = ordinal ? "spellout-ordinal" : "spellout-cardinal"
        if detail == "-a" { return has(kind + "-feminine") }
        if detail == "-o" { return has(kind + "-masculine") }
        if detail.count > 2 { return has(kind + "-" + String(detail.last!)) }
        return nil
    }

    /// RBNF-CODE-SET
    static func codeSet(_ has: (String) -> String?, locale: String, code: String?) -> String? {
        guard let code else { return nil }
        return ruleSets(locale)?.order.first { name in
            has(name) != nil && String(name.split(separator: "-").compactMap(\.first)) == code
        }
    }

    /// RBNF-DEFAULT-SET: Saxon's order.
    static func defaultSet(_ has: (String) -> String?, ordinal: Bool) -> String? {
        if ordinal, let set = ["spellout-ordinal-verbose", "spellout-ordinal", "spellout-ordinal-native",
                               "spellout-ordinal-neuter", "spellout-ordinal-feminine",
                               "spellout-ordinal-masculine"].lazy.compactMap(has).first {
            return set
        }
        return ["spellout-numbering", "spellout-cardinal-verbose", "spellout-cardinal",
                "spellout-cardinal-native", "spellout-cardinal-neuter", "spellout-cardinal-feminine",
                "spellout-cardinal-masculine"].lazy.compactMap(has).first
    }

    /// RBNF-RULE-SET-FOR: LOCALE's public rule set for a cardinal or an
    /// ordinal — named by DETAIL (an o(…)/c(…) string), by CODE, or the
    /// default; a %name the locale lacks falls back by the kind it says.
    public static func ruleSet(for locale: String, ordinal: Bool, detail: String?, code: String?) -> String? {
        guard let sets = ruleSets(locale)?.sets else { return nil }
        let has = { (name: String) -> String? in
            guard let set = sets[name], !set.isPrivate else { return nil }
            return name
        }
        if let named = namedSet(has, ordinal: ordinal, detail: detail) { return named }
        if let coded = codeSet(has, locale: locale, code: code) { return coded }
        let kind = detail.map { $0.hasPrefix("%") ? $0.contains("ordinal") : ordinal } ?? ordinal
        return defaultSet(has, ordinal: kind)
    }

    // MARK: - Casing (the CL engine's %UPCASE-WORDS, %TITLE-CASE-WORDS)

    /// Upper case by Unicode's full mapping, ß as SS.
    static func upcased(_ words: String) -> String {
        words.replacingOccurrences(of: "ß", with: "SS").uppercased()
    }

    /// The first letter of each space-separated word upper-cased.
    static func titleCased(_ words: String) -> String {
        var out = "", previous: Character = " "
        for c in words {
            // char-upcase: one character for one (ß stays ß here)
            let upper = String(c).uppercased()
            out += previous == " " && upper.count == 1 ? upper : String(c)
            previous = c
        }
        return out
    }
}
