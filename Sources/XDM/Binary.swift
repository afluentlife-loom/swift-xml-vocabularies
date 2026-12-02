/// xs:hexBinary and xs:base64Binary: lexical validation, canonical
/// forms, and the octets behind them (XSD 1.1 Part 2 §3.3.15–16).
///
/// The values stay carried as annotated strings
/// (`.derived(.string(canonical), type:)`), but the string is now the
/// CANONICAL form — upper-case hex, base64 without whitespace — so two
/// equal octet sequences carry one string and the casts between the two
/// types go through the octets rather than reinterpreting one type's
/// text as the other's (plan-0019 S2: `xs:hexBinary(xs:base64Binary
/// ("AA=="))` answered "AA==").
public enum XSDBinary {

    static let base64Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".unicodeScalars)
    static let base64Index: [Unicode.Scalar: UInt8] = {
        var table: [Unicode.Scalar: UInt8] = [:]
        for (i, c) in base64Alphabet.enumerated() { table[c] = UInt8(i) }
        return table
    }()

    static func isXMLWhitespace(_ c: Unicode.Scalar) -> Bool {
        c == " " || c == "\t" || c == "\n" || c == "\r"
    }

    /// The octets of a hexBinary lexical form, or nil when it is not one:
    /// an even number of hex digits, in either case, with leading and
    /// trailing whitespace collapsed away (the type's whiteSpace facet).
    public static func hexOctets(_ text: String) -> [UInt8]? {
        let digits = Array(text.unicodeScalars.drop(while: isXMLWhitespace)
            .reversed().drop(while: isXMLWhitespace).reversed())
        guard digits.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(digits.count / 2)
        var i = 0
        while i < digits.count {
            guard let hi = hexValue(digits[i]), let lo = hexValue(digits[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }

    static func hexValue(_ c: Unicode.Scalar) -> UInt8? {
        switch c {
        case "0"..."9": return UInt8(c.value - 48)
        case "A"..."F": return UInt8(c.value - 55)
        case "a"..."f": return UInt8(c.value - 87)
        default: return nil
        }
    }

    /// The octets of a base64Binary lexical form, or nil when it is not
    /// one. Whitespace anywhere is dropped first (the lexical space puts
    /// single spaces between the characters, and the whiteSpace facet
    /// collapses the rest); what remains is groups of four, padding only
    /// at the end, and the bits a padded group leaves over are zero — the
    /// grammar's B16 and B04 productions, so "Ay==" and "AP9=" are not
    /// base64 at all.
    public static func base64Octets(_ text: String) -> [UInt8]? {
        let chars = text.unicodeScalars.filter { !isXMLWhitespace($0) }
        guard chars.count % 4 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 4 * 3)
        var index = chars.startIndex
        while index < chars.endIndex {
            let group = Array(chars[index..<chars.index(index, offsetBy: 4)])
            index = chars.index(index, offsetBy: 4)
            let last = index == chars.endIndex
            let padding = group.reversed().prefix(while: { $0 == "=" }).count
            guard padding <= 2, padding == 0 || last else { return nil }
            var values: [UInt8] = []
            for c in group.prefix(4 - padding) {
                guard let v = base64Index[c] else { return nil }
                values.append(v)
            }
            switch padding {
            case 0:
                out.append(values[0] << 2 | values[1] >> 4)
                out.append(values[1] << 4 | values[2] >> 2)
                out.append(values[2] << 6 | values[3])
            case 1:
                guard values[2] & 0b11 == 0 else { return nil }
                out.append(values[0] << 2 | values[1] >> 4)
                out.append(values[1] << 4 | values[2] >> 2)
            default:
                guard values[1] & 0b1111 == 0 else { return nil }
                out.append(values[0] << 2 | values[1] >> 4)
            }
        }
        return out
    }

    /// The canonical hexBinary form: upper-case digits.
    public static func hexCanonical(_ octets: [UInt8]) -> String {
        let digits = Array("0123456789ABCDEF".unicodeScalars)
        var scalars = String.UnicodeScalarView()
        for b in octets {
            scalars.append(digits[Int(b >> 4)])
            scalars.append(digits[Int(b & 0xF)])
        }
        return String(scalars)
    }

    /// The canonical base64Binary form: no whitespace, `=` padding.
    public static func base64Canonical(_ octets: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        var i = 0
        while i < octets.count {
            let b0 = octets[i]
            let b1 = i + 1 < octets.count ? octets[i + 1] : 0
            let b2 = i + 2 < octets.count ? octets[i + 2] : 0
            scalars.append(base64Alphabet[Int(b0 >> 2)])
            scalars.append(base64Alphabet[Int((b0 & 0b11) << 4 | b1 >> 4)])
            scalars.append(i + 1 < octets.count ? base64Alphabet[Int((b1 & 0xF) << 2 | b2 >> 6)] : "=")
            scalars.append(i + 2 < octets.count ? base64Alphabet[Int(b2 & 0x3F)] : "=")
            i += 3
        }
        return String(scalars)
    }

    /// The octets of a binary VALUE (its canonical string and its type),
    /// or nil for any other atomic.
    public static func octets(of value: AtomicValue) -> [UInt8]? {
        guard case .derived(let base, let type) = value, case .string(let text) = base else { return nil }
        switch type {
        case "hexBinary": return hexOctets(text)
        case "base64Binary": return base64Octets(text)
        default: return nil
        }
    }
}
