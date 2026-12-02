import Foundation
import XDM

/// JSON text — RFC 7159 as F&O 3.1 §17.5 reads it — THE ONE OWNER of the
/// JSON lexical rules: the grammar (strict, and what `liberal` admits), the
/// string escapes in both directions, and which characters XML can hold.
/// fn:json-to-xml and fn:xml-to-json read it, and fn:parse-json is to: none
/// of them has a JSON rule of its own.
public enum JSONText {

    /// A parsed JSON value. A string is already in the form the caller asked
    /// for (`StringPolicy`); a number keeps its lexical form, which
    /// fn:json-to-xml keeps and fn:parse-json would cast.
    public indirect enum Value {
        case object([(key: JSONString, value: Value)])
        case array([Value])
        case string(JSONString)
        case number(String)
        case boolean(Bool)
        case null
    }

    /// A JSON string as the caller receives it: TEXT, and whether TEXT holds
    /// a backslash escape (only ever true under `.escaped`).
    public struct JSONString: Equatable {
        public let text: String
        public let hasEscape: Bool
    }

    /// How a string's characters reach the result — the `escape` and
    /// `fallback` options of F&O 3.1 §17.5.3.
    public enum StringPolicy {
        /// escape=false: "All characters in the input that are valid in the
        /// version of XML supported by the implementation ... are represented
        /// as unescaped characters"; any other goes to FALLBACK as its escape
        /// sequence, by default replaced by U+FFFD.
        case unescaped(fallback: ((String) throws -> String)?)
        /// escape=true: the special characters (`isSpecial`) as JSON escape
        /// sequences, "a two-character escape sequence where available ...
        /// or a six-character escape sequence otherwise", whether or not
        /// they were escaped in the input; every other character as itself.
        case escaped
    }

    /// The deviations `liberal: true()` admits. Implementation-defined
    /// (§17.5.3: "some popular extensions include allowing quotes on keys to
    /// be omitted, allowing a comma to appear after the last item in an
    /// array, allowing leading zeroes in numbers, and allowing control
    /// characters such as tab and newline to be present in unescaped form")
    /// — those four, and THIS is the one list.
    public struct Extensions: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let unquotedKeys = Extensions(rawValue: 1)
        public static let trailingCommas = Extensions(rawValue: 2)
        public static let leadingZeros = Extensions(rawValue: 4)
        public static let controlCharacters = Extensions(rawValue: 8)
        public static let liberal: Extensions = [.unquotedKeys, .trailingCommas,
                                                 .leadingZeros, .controlCharacters]
    }

    // MARK: - Characters

    /// XML 1.0 §2.2's Char production — the characters "valid in the version
    /// of XML supported by the implementation". The one place to change if
    /// the port claims XML 1.1.
    public static func isXMLCharacter(_ code: UInt32) -> Bool {
        code == 0x9 || code == 0xA || code == 0xD
            || (0x20...0xD7FF).contains(code) || (0xE000...0xFFFD).contains(code)
            || (0x10000...0x10FFFF).contains(code)
    }

    /// §17.5.3, escape=true: "all codepoints in the range x00 to x1F or x7F
    /// to x9F; all codepoints that do not represent characters that are
    /// valid in the version of XML supported by the processor, including
    /// codepoints representing unpaired surrogates; the backslash character
    /// itself (x5C)."
    public static func isSpecial(_ code: UInt32) -> Bool {
        code <= 0x1F || (0x7F...0x9F).contains(code) || code == 0x5C || !isXMLCharacter(code)
    }

    /// A codepoint's JSON escape: the two-character form where JSON has one,
    /// else `\uHHHH` in upper case (a surrogate pair above the BMP).
    public static func escapeSequence(_ code: UInt32) -> String {
        switch code {
        case 0x22: return "\\\""
        case 0x5C: return "\\\\"
        case 0x08: return "\\b"
        case 0x0C: return "\\f"
        case 0x0A: return "\\n"
        case 0x0D: return "\\r"
        case 0x09: return "\\t"
        case 0x10000...:
            let v = code - 0x10000
            return String(format: "\\u%04X\\u%04X", 0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF))
        default: return String(format: "\\u%04X", code)
        }
    }

    // MARK: - Parsing

    /// Parse TEXT, a JSON-text: "an optional byte order mark (which is
    /// ignored) followed by a string that conforms to the grammar of
    /// JSON-text in [RFC 7159]" — any value at the top, not only an object
    /// or array. FOJS0001 for anything else, naming the offset.
    public static func parse(_ text: String, extensions: Extensions = [],
                             strings: StringPolicy) throws -> Value {
        var parser = Parser(scalars: Array(text.unicodeScalars), extensions: extensions,
                            strings: strings)
        if parser.peek == 0xFEFF { parser.index += 1 }
        parser.skipWhitespace()
        let value = try parser.value()
        parser.skipWhitespace()
        guard parser.index == parser.scalars.count else {
            throw parser.error("unexpected content after the JSON value")
        }
        return value
    }

    private struct Parser {
        let scalars: [Unicode.Scalar]
        let extensions: Extensions
        let strings: StringPolicy
        var index = 0

        init(scalars: [Unicode.Scalar], extensions: Extensions, strings: StringPolicy) {
            self.scalars = scalars
            self.extensions = extensions
            self.strings = strings
        }

        var peek: UInt32? { index < scalars.count ? scalars[index].value : nil }

        func error(_ message: String) -> XDMError {
            XDMError(.FOJS0001, "JSON syntax error at offset \(index): \(message)")
        }

        /// RFC 7159 §2: "ws = *( %x20 / %x09 / %x0A / %x0D )".
        mutating func skipWhitespace() {
            while let code = peek, code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D {
                index += 1
            }
        }

        mutating func expect(_ code: UInt32, _ what: String) throws {
            guard peek == code else { throw error("expected \(what)") }
            index += 1
        }

        mutating func value() throws -> Value {
            guard let code = peek else { throw error("expected a value, found the end") }
            switch code {
            case 0x7B: return try object()
            case 0x5B: return try array()
            case 0x22: return .string(try string())
            case 0x2D, 0x30...0x39: return .number(try number())
            default:
                for (word, value) in [("true", Value.boolean(true)), ("false", .boolean(false)),
                                      ("null", .null)] where matches(word) {
                    index += word.unicodeScalars.count
                    return value
                }
                throw error("expected a value")
            }
        }

        func matches(_ word: String) -> Bool {
            let wanted = Array(word.unicodeScalars)
            guard index + wanted.count <= scalars.count else { return false }
            return Array(scalars[index..<index + wanted.count]) == wanted
        }

        /// A comma-separated list between OPEN and CLOSE; ITEM reads one.
        mutating func list(close: UInt32, _ item: (inout Parser) throws -> Void) throws {
            index += 1
            skipWhitespace()
            if peek == close { index += 1; return }
            while true {
                try item(&self)
                skipWhitespace()
                if peek == close { index += 1; return }
                try expect(0x2C, "',' or the end of the list")
                skipWhitespace()
                if peek == close, extensions.contains(.trailingCommas) { index += 1; return }
            }
        }

        mutating func object() throws -> Value {
            var members: [(key: JSONString, value: Value)] = []
            try list(close: 0x7D) { parser in
                let key = try parser.key()
                parser.skipWhitespace()
                try parser.expect(0x3A, "':'")
                parser.skipWhitespace()
                members.append((key, try parser.value()))
            }
            return .object(members)
        }

        mutating func key() throws -> JSONString {
            if peek == 0x22 { return try string() }
            guard extensions.contains(.unquotedKeys) else { throw error("expected a quoted key") }
            let start = index
            while let code = peek, code == 0x5F || code == 0x24
                    || Character(Unicode.Scalar(code)!).isLetter
                    || Character(Unicode.Scalar(code)!).isNumber {
                index += 1
            }
            guard index > start else { throw error("expected a key") }
            return try rendered(scalars[start..<index].map { .character($0.value, escape: nil) })
        }

        mutating func array() throws -> Value {
            var members: [Value] = []
            try list(close: 0x5D) { parser in members.append(try parser.value()) }
            return .array(members)
        }

        /// RFC 7159 §6: "number = [ minus ] int [ frac ] [ exp ]", "int = zero /
        /// ( digit1-9 *DIGIT )" — the lexical form, kept.
        mutating func number() throws -> String {
            let start = index
            if peek == 0x2D { index += 1 }
            guard let first = peek, (0x30...0x39).contains(first) else { throw error("expected a digit") }
            index += 1
            if first == 0x30, let next = peek, (0x30...0x39).contains(next),
               !extensions.contains(.leadingZeros) {
                throw error("a number may not have a leading zero")
            }
            if first != 0x30 || extensions.contains(.leadingZeros) { digits() }
            if peek == 0x2E {
                index += 1
                guard digits() > 0 else { throw error("expected a digit after '.'") }
            }
            if peek == 0x65 || peek == 0x45 {
                index += 1
                if peek == 0x2B || peek == 0x2D { index += 1 }
                guard digits() > 0 else { throw error("expected a digit in the exponent") }
            }
            return String(String.UnicodeScalarView(scalars[start..<index]))
        }

        @discardableResult
        mutating func digits() -> Int {
            let start = index
            while let code = peek, (0x30...0x39).contains(code) { index += 1 }
            return index - start
        }

        /// One character of a JSON string, as read: CODE (a surrogate when
        /// unpaired), and the escape sequence it was written as, if any.
        enum Unit {
            case character(UInt32, escape: String?)
        }

        mutating func string() throws -> JSONString {
            index += 1
            var units: [Unit] = []
            while true {
                guard let code = peek else { throw error("unterminated string") }
                index += 1
                switch code {
                case 0x22:
                    return try rendered(units)
                case 0x5C:
                    units.append(try escape())
                case 0x00...0x1F where !extensions.contains(.controlCharacters):
                    throw error("an unescaped control character in a string")
                default:
                    units.append(.character(code, escape: nil))
                }
            }
        }

        /// After a backslash: RFC 7159 §7's escapes. A high surrogate
        /// followed by an escaped low one is one character; either alone is
        /// an unpaired surrogate, kept as its codepoint for the policy.
        mutating func escape() throws -> Unit {
            guard let code = peek else { throw error("unterminated escape") }
            index += 1
            let simple: [UInt32: UInt32] = [0x22: 0x22, 0x5C: 0x5C, 0x2F: 0x2F, 0x62: 0x08,
                                            0x66: 0x0C, 0x6E: 0x0A, 0x72: 0x0D, 0x74: 0x09]
            if let decoded = simple[code] {
                return .character(decoded, escape: "\\" + String(Unicode.Scalar(code)!))
            }
            guard code == 0x75 else { throw error("an invalid escape sequence") }
            let (high, written) = try hex4()
            if (0xD800...0xDBFF).contains(high), matches("\\u") {
                let mark = index
                index += 2
                let (low, lowWritten) = try hex4()
                if (0xDC00...0xDFFF).contains(low) {
                    return .character(0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00),
                                      escape: "\\u" + written + "\\u" + lowWritten)
                }
                index = mark
            }
            return .character(high, escape: "\\u" + written)
        }

        mutating func hex4() throws -> (UInt32, String) {
            guard index + 4 <= scalars.count else { throw error("\\u needs four hex digits") }
            let written = String(String.UnicodeScalarView(scalars[index..<index + 4]))
            guard written.allSatisfy(\.isHexDigit), let value = UInt32(written, radix: 16) else {
                throw error("\\u needs four hex digits")
            }
            index += 4
            return (value, written)
        }

        /// UNITS under the caller's `StringPolicy`.
        func rendered(_ units: [Unit]) throws -> JSONString {
            var text = ""
            var hasEscape = false
            for case .character(let code, let written) in units {
                switch strings {
                case .unescaped(let fallback):
                    if isXMLCharacter(code), let scalar = Unicode.Scalar(code) {
                        text.unicodeScalars.append(scalar)
                    } else {
                        let sequence = written ?? escapeSequence(code)
                        text += try fallback?(sequence) ?? "\u{FFFD}"
                    }
                case .escaped:
                    if isSpecial(code) {
                        text += escapeSequence(code)
                        hasEscape = true
                    } else if let scalar = Unicode.Scalar(code) {
                        text.unicodeScalars.append(scalar)
                    }
                }
            }
            return JSONString(text: text, hasEscape: hasEscape)
        }
    }

    // MARK: - Writing (fn:xml-to-json)

    /// A string or key for fn:xml-to-json (F&O 3.1 §17.5.4, "Strings are
    /// escaped as follows"). ESCAPED is `escaped="true"` / `escaped-key="true"`:
    /// "any valid JSON escape sequence present in the string is copied
    /// unchanged to the output; any invalid JSON escape sequence results in a
    /// dynamic error [err:FOJS0007]; any unescaped occurrence of quotation
    /// mark, backspace, form-feed, newline, carriage return, tab, or solidus
    /// is replaced by \", \b, \f, \n, \r, \t, or \/ respectively; any other
    /// codepoint in the range 1-31 or 127-159 is replaced by an escape in the
    /// form \uHHHH". Otherwise: "any occurrence of backslash is replaced by
    /// \\; any occurrence of quotation mark, backspace, form-feed, newline,
    /// carriage return, or tab is replaced by ...; any other codepoint in the
    /// range 1-31 or 127-159 is replaced by an escape in the form \uHHHH".
    public static func written(_ string: String, escaped: Bool) throws -> String {
        var out = ""
        let scalars = Array(string.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let code = scalars[index].value
            index += 1
            switch code {
            case 0x5C:
                guard escaped else { out += "\\\\"; continue }
                guard index < scalars.count else {
                    throw XDMError(.FOJS0007, "a backslash ends the escaped string \"\(string)\"")
                }
                let next = scalars[index]
                if "\"\\/bfnrt".unicodeScalars.contains(next) {
                    out += "\\" + String(next)
                    index += 1
                } else if next == "u", index + 5 <= scalars.count,
                          scalars[index + 1..<index + 5].allSatisfy({ Character($0).isHexDigit }) {
                    out += "\\" + String(String.UnicodeScalarView(scalars[index..<index + 5]))
                    index += 5
                } else {
                    throw XDMError(.FOJS0007, "an invalid JSON escape sequence in \"\(string)\"")
                }
            case 0x2F:
                // F&O 3.1 §17.5.4 escapes the solidus whether or not the
                // string is marked escaped, as the CL engine does (4.0
                // makes it an option, escape-solidus, default true):
                // xml-to-json-017; plan-0026 S4.
                out += "\\/"
            case 0x22, 0x08, 0x0C, 0x0A, 0x0D, 0x09:
                out += escapeSequence(code)
            case 0x01...0x1F, 0x7F...0x9F:
                out += String(format: "\\u%04X", code)
            default:
                out.unicodeScalars.append(scalars[index - 1])
            }
        }
        return out
    }
}
