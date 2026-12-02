import Foundation

/// How the scaffold reads a document entity's OCTETS as characters — the
/// one place the choice is made (XML 1.0 (Fifth Edition) §4.3.3, Character
/// Encoding in Entities, and Appendix F, Autodetection of Character
/// Encodings).
///
/// The scan works on UTF-8. What reaches it is the entity's characters as
/// UTF-8, starting at `start`: the encoding signature, if any, is not part
/// of the document's character data (§4.3.3: "the [byte order mark] is an
/// encoding signature, not part of either the markup or the character data
/// of the XML document").
enum XMLEntityDecoding {

    /// The UTF-8 byte order mark, EF BB BF (Appendix F.1).
    static let utf8Signature: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// The entity's octets as the scan reads them, and the offset its
    /// characters start at. A UTF-8 signature is skipped by offset, so a
    /// UTF-8 document is not copied; any other encoding is transcoded once.
    ///
    /// The encoding is the signature's (UTF-16 by its byte order mark,
    /// Appendix F.1), else the encoding declaration's (§4.3.3), else UTF-8.
    /// §4.3.3: "it is a fatal error for an entity including an encoding
    /// declaration to be presented to the XML processor in an encoding
    /// other than that named in the declaration", and an entity with no
    /// declaration and no signature MUST be UTF-8. So an encoding not in
    /// `encodings` is refused, and octets that are not the encoding they
    /// claim are refused: never read as something else.
    static func documentEntity(_ bytes: [UInt8]) throws -> (bytes: [UInt8], start: Int) {
        if bytes.starts(with: utf8Signature) {
            try checkDeclared(bytes, from: utf8Signature.count, is: "UTF-8")
            try requireUTF8(bytes, from: utf8Signature.count)
            return (bytes, utf8Signature.count)
        }
        if bytes.starts(with: [0xFE, 0xFF]) { return (try utf16(bytes.dropFirst(2), bigEndian: true), 0) }
        if bytes.starts(with: [0xFF, 0xFE]) { return (try utf16(bytes.dropFirst(2), bigEndian: false), 0) }
        if bytes.starts(with: [0x00, 0x3C, 0x00, 0x3F]) || bytes.starts(with: [0x3C, 0x00, 0x3F, 0x00]) {
            // §4.3.3: "Entities encoded in UTF-16 MUST ... begin with the
            // Byte Order Mark".
            throw refusal("UTF-16 without a byte order mark")
        }
        let declared = declaredEncoding(bytes) ?? "UTF-8"
        guard let encoding = encodings[declared.uppercased()] else {
            throw refusal("encoding \"\(declared)\" is not supported")
        }
        switch encoding {
        case .utf8: try requireUTF8(bytes, from: 0); return (bytes, 0)
        case .ascii: return (try ascii(bytes), 0)
        case .latin1: return (try latin1(bytes), 0)
        case .utf16: throw refusal("encoding \"UTF-16\" declared, without a byte order mark")
        }
    }

    /// An encoding this reader reads from an 8-bit start (UTF-16 is read
    /// by its signature, so as a declaration alone it is refused).
    enum Encoding: Sendable { case utf8, ascii, latin1, utf16 }

    /// THE ENCODINGS THIS READER READS, by the declaration's name in upper
    /// case — the one table to extend. §4.3.3: "All XML processors MUST
    /// accept the UTF-8 and UTF-16 encodings"; the rest are this reader's
    /// choice. UTF-16 is read by its signature (above), so here it is a
    /// declaration the signature did not back.
    static let encodings: [String: Encoding] = [
        "UTF-8": .utf8, "UTF8": .utf8,
        "US-ASCII": .ascii, "ASCII": .ascii,
        "ISO-8859-1": .latin1, "LATIN1": .latin1, "ISO_8859-1": .latin1, "ISO-IR-100": .latin1,
        "L1": .latin1, "IBM819": .latin1, "CP819": .latin1, "CSISOLATIN1": .latin1,
        "UTF-16": .utf16,
    ]

    static func refusal(_ what: String) -> XDMError {
        XDMError(.FODC0006, "scaffold: \(what) (XML 1.0 §4.3.3)")
    }

    static func ascii(_ bytes: [UInt8]) throws -> [UInt8] {
        if let k = bytes.firstIndex(where: { $0 >= 0x80 }) {
            throw refusal("octet \(bytes[k]) at \(k) is not US-ASCII")
        }
        return bytes
    }

    /// ISO-8859-1: each octet is the code point of the same value.
    static func latin1(_ bytes: [UInt8]) throws -> [UInt8] {
        guard bytes.contains(where: { $0 >= 0x80 }) else { return bytes }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + bytes.count / 8)
        for b in bytes {
            if b < 0x80 { out.append(b) }
            else { out.append(0xC0 | (b >> 6)); out.append(0x80 | (b & 0x3F)) }
        }
        return out
    }

    static func utf16(_ octets: ArraySlice<UInt8>, bigEndian: Bool) throws -> [UInt8] {
        guard octets.count % 2 == 0 else { throw refusal("UTF-16 with an odd number of octets") }
        var units: [UInt16] = []
        units.reserveCapacity(octets.count / 2)
        var k = octets.startIndex
        while k < octets.endIndex {
            let a = UInt16(octets[k]), b = UInt16(octets[k + 1])
            units.append(bigEndian ? a << 8 | b : b << 8 | a)
            k += 2
        }
        var out: [UInt8] = []
        out.reserveCapacity(units.count)
        let failed = transcode(units.makeIterator(), from: UTF16.self, to: UTF8.self,
                               stoppingOnError: true) { out.append($0) }
        if failed { throw refusal("ill-formed UTF-16") }
        try checkDeclared(out, from: 0, is: "UTF-16")
        return out
    }

    /// Octets from START are well-formed UTF-8 (the Unicode Standard,
    /// chapter 3, Table 3-7). ASCII, the common case, is one compare a byte.
    static func requireUTF8(_ bytes: [UInt8], from start: Int) throws {
        var k = start
        let n = bytes.count
        while k < n {
            let b = bytes[k]
            if b < 0x80 { k += 1; continue }
            let length: Int, low: UInt8, high: UInt8
            switch b {
            case 0xC2...0xDF: length = 2; low = 0x80; high = 0xBF
            case 0xE0: length = 3; low = 0xA0; high = 0xBF
            case 0xE1...0xEC, 0xEE...0xEF: length = 3; low = 0x80; high = 0xBF
            case 0xED: length = 3; low = 0x80; high = 0x9F
            case 0xF0: length = 4; low = 0x90; high = 0xBF
            case 0xF1...0xF3: length = 4; low = 0x80; high = 0xBF
            case 0xF4: length = 4; low = 0x80; high = 0x8F
            default: throw refusal("octet \(b) at \(k) is not UTF-8")
            }
            guard k + length <= n, (low...high).contains(bytes[k + 1]),
                  (2..<length).allSatisfy({ (0x80...0xBF).contains(bytes[k + $0]) }) else {
                throw refusal("ill-formed UTF-8 at \(k)")
            }
            k += length
        }
    }

    /// The encoding declaration's name (§4.3.3, EncodingDecl), from an XML
    /// declaration or a text declaration at the entity's start.
    static func declaredEncoding(_ bytes: [UInt8], from start: Int = 0) -> String? {
        let open = Array("<?xml".utf8)
        guard bytes.count >= start + 6, Array(bytes[start..<start + 5]) == open,
              [0x20, 0x09, 0x0A, 0x0D].contains(bytes[start + 5]) else { return nil }
        guard let close = (start..<bytes.count - 1).first(where: {
            bytes[$0] == UInt8(ascii: "?") && bytes[$0 + 1] == UInt8(ascii: ">") }) else { return nil }
        let declaration = String(decoding: bytes[start..<close], as: UTF8.self)
        guard let key = declaration.range(of: "encoding") else { return nil }
        var rest = declaration[key.upperBound...].drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard rest.first == "=" else { return nil }
        rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
        return String(rest.dropFirst().prefix { $0 != quote })
    }

    /// A declaration that contradicts the signature is the §4.3.3 fatal
    /// error ("UTF-16" declared on UTF-8, an 8-bit encoding behind a UTF-16
    /// signature).
    static func checkDeclared(_ utf8: [UInt8], from start: Int, is family: String) throws {
        guard let declared = declaredEncoding(utf8, from: start)?.uppercased() else { return }
        let fits = family == "UTF-16" ? declared.hasPrefix("UTF-16") || declared == "UTF16"
                                      : declared == "UTF-8" || declared == "UTF8"
        guard fits else { throw refusal("encoding \"\(declared)\" declared on a \(family) signature") }
    }

    /// An external parsed entity's octets as the content its reference
    /// includes (XML 1.0 §4.3.1, extParsedEnt ::= TextDecl? content): the
    /// signature and the text declaration are not part of it.
    static func externalParsedEntity(_ bytes: [UInt8]) throws -> [UInt8] {
        let (octets, start) = try documentEntity(bytes)
        var i = start
        let open = Array("<?xml".utf8)
        if octets.count >= i + 6, Array(octets[i..<i + 5]) == open,
           [0x20, 0x09, 0x0A, 0x0D].contains(octets[i + 5]) {
            while i + 1 < octets.count, !(octets[i] == UInt8(ascii: "?") && octets[i + 1] == UInt8(ascii: ">")) {
                i += 1
            }
            guard i + 1 < octets.count else {
                throw XDMError(.FODC0006, "scaffold: unterminated text declaration in an external entity")
            }
            i += 2
        }
        return Array(octets[i...])
    }
}
