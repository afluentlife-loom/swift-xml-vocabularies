import Foundation
import XDM

/// fn:parse-ietf-date (F&O 3.1 §9.8.4): the date formats of RFC 822,
/// 850, 1036 and asctime, to an xs:dateTime. Declared and not
/// implemented until plan-0019 S3 (116 QT3 cases).
extension FunctionLibrary {

    static let ietfDateFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "parse-ietf-date", minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            return [.atomic(.dateTime(try IETFDate.parse(Item.atomic(atom).stringValue)))]
        },
    ]
}

/// The §9.8.4.3 grammar, scanned by hand:
///
///     input     ::= S? (dayname ","? S)? ((datespec S time) | asctime) S?
///     datespec  ::= daynum dsep monthname dsep year
///     asctime   ::= monthname dsep daynum S time S year
///     dsep      ::= S | (S? "-" S?)
///     time      ::= hours ":" minutes (":" seconds)? (S? timezone)?
///     timezone  ::= tzname | tzoffset (S? "(" S? tzname S? ")")?
///     tzoffset  ::= ("+"|"-") hours ":"? minutes?
///
/// Names are case-blind. The scanned fields are written as an xs:dateTime
/// lexical form and validated by DateTimeLexer, so the day-in-month,
/// 24:00:00 and timezone-range rules are the dateTime's own.
enum IETFDate {

    static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun",
                       "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months = ["jan", "feb", "mar", "apr", "may", "jun",
                         "jul", "aug", "sep", "oct", "nov", "dec"]
    /// Minutes east of UTC.
    static let zones: [String: Int] = [
        "ut": 0, "utc": 0, "gmt": 0, "est": -300, "edt": -240, "cst": -360, "cdt": -300,
        "mst": -420, "mdt": -360, "pst": -480, "pdt": -420,
    ]

    struct Failure: Error {}

    struct Scanner {
        let s: [Unicode.Scalar]
        var i = 0

        var peek: Unicode.Scalar? { i < s.count ? s[i] : nil }
        var atEnd: Bool { i >= s.count }

        static func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" }
        static func isDigit(_ c: Unicode.Scalar) -> Bool { ("0"..."9").contains(c) }
        static func isLetter(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("A"..."Z").contains(c) }

        /// S?: true when at least one space was skipped.
        @discardableResult mutating func spaces() -> Bool {
            let start = i
            while let c = peek, Self.isSpace(c) { i += 1 }
            return i > start
        }
        mutating func requireSpaces() throws { guard spaces() else { throw Failure() } }
        mutating func take(_ c: Unicode.Scalar) -> Bool {
            guard peek == c else { return false }
            i += 1
            return true
        }
        mutating func run(_ predicate: (Unicode.Scalar) -> Bool) -> String {
            var out = String.UnicodeScalarView()
            while let c = peek, predicate(c) { out.append(c); i += 1 }
            return String(out)
        }
        mutating func digits(_ allowed: ClosedRange<Int>) throws -> String {
            let d = run(Self.isDigit)
            guard allowed.contains(d.count) else { throw Failure() }
            return d
        }
        mutating func word() -> String { run(Self.isLetter).lowercased() }

        mutating func dsep() throws {
            let spaced = spaces()
            if take("-") { spaces() } else if !spaced { throw Failure() }
        }
        mutating func monthName() throws -> Int {
            guard let m = IETFDate.months.firstIndex(of: word()) else { throw Failure() }
            return m + 1
        }
        mutating func year() throws -> Int {
            let d = run(Self.isDigit)
            switch d.count {
            case 2: return 1900 + Int(d)!
            case 4: return Int(d)!
            default: throw Failure()
            }
        }

        /// hours ":" minutes (":" seconds)? — then the timezone, if one
        /// follows (after optional spaces; otherwise the spaces are left
        /// for the asctime year).
        mutating func time() throws -> (h: Int, m: Int, s: String, tz: Int) {
            let h = Int(try digits(1...2))!
            guard take(":") else { throw Failure() }
            let m = Int(try digits(2...2))!
            var seconds = "00"
            if take(":") {
                seconds = try digits(2...2)
                if take(".") { seconds += "." + (try digits(1...Int.max)) }
            }
            let before = i
            spaces()
            if let tz = try timezone() { return (h, m, seconds, tz) }
            i = before
            return (h, m, seconds, 0)
        }

        /// nil when no timezone starts here.
        mutating func timezone() throws -> Int? {
            if let c = peek, Self.isLetter(c) {
                guard let z = IETFDate.zones[word()] else { throw Failure() }
                return z
            }
            let negative: Bool
            if take("+") { negative = false } else if take("-") { negative = true } else { return nil }
            let run = try digits(1...4)
            var hours: Int, minutes = 0
            if take(":") {
                guard run.count <= 2 else { throw Failure() }
                hours = Int(run)!
                if let c = peek, Self.isDigit(c) { minutes = Int(try digits(2...2))! }
            } else if run.count <= 2 {
                hours = Int(run)!
            } else {
                hours = Int(run.dropLast(2))!
                minutes = Int(run.suffix(2))!
            }
            guard minutes <= 59 else { throw Failure() }
            // An optional "(tzname)" comment, which must name a zone.
            let before = i
            spaces()
            if take("(") {
                spaces()
                guard IETFDate.zones[word()] != nil else { throw Failure() }
                spaces()
                guard take(")") else { throw Failure() }
            } else {
                i = before
            }
            let offset = hours * 60 + minutes
            return negative ? -offset : offset
        }
    }

    static func parse(_ text: String) throws -> XSDDateTime {
        do {
            var p = Scanner(s: Array(text.unicodeScalars))
            p.spaces()
            // (dayname ","? S)? — or the month name of an asctime.
            let start = p.i
            if days.contains(p.word()) {
                _ = p.take(",")
                try p.requireSpaces()
            } else {
                p.i = start
            }
            let year: Int, month: Int, day: Int
            let time: (h: Int, m: Int, s: String, tz: Int)
            if let c = p.peek, Scanner.isDigit(c) {
                day = Int(try p.digits(1...2))!
                try p.dsep()
                month = try p.monthName()
                try p.dsep()
                year = try p.year()
                try p.requireSpaces()
                time = try p.time()
            } else {
                month = try p.monthName()
                try p.dsep()
                day = Int(try p.digits(1...2))!
                try p.requireSpaces()
                time = try p.time()
                try p.requireSpaces()
                year = try p.year()
            }
            p.spaces()
            guard p.atEnd else { throw Failure() }
            let tz = time.tz
            let zone = tz == 0 ? "Z"
                : String(format: "%@%02d:%02d", tz < 0 ? "-" : "+", abs(tz) / 60, abs(tz) % 60)
            let lexical = String(format: "%04d-%02d-%02dT%02d:%02d:", year, month, day, time.h, time.m)
                + time.s + zone
            guard let value = DateTimeLexer.parseDateTime(lexical) else { throw Failure() }
            return value
        } catch {
            throw XDMError(.FORG0010, "\"\(text)\" is not a date in a format fn:parse-ietf-date accepts")
        }
    }
}
