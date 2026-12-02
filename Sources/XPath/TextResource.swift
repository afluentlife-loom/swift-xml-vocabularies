import Foundation
import XDM

/// A text resource as its host retrieved it (F&O 3.1 §14.6, the
/// "available text resources" of the dynamic context): the BYTES, and
/// whatever EXTERNAL information came with them — a media type, a
/// charset (an HTTP Content-Type would supply both; a file supplies
/// neither). Encoding is decided from these, once, by `decode`.
public struct TextResource: Sendable {
    public var bytes: [UInt8]
    /// The resource's media type, if the host knows it (`text/xml`, …).
    public var mediaType: String?
    /// External encoding information, if the host has it.
    public var encoding: String?

    public init(bytes: [UInt8], mediaType: String? = nil, encoding: String? = nil) {
        self.bytes = bytes
        self.mediaType = mediaType
        self.encoding = encoding
    }

    /// How a URI becomes a text resource: nil when there is none.
    public typealias Loader = @Sendable (String) throws -> TextResource?

    /// A ready-made loader for `file:` URIs (any other scheme: nil). The
    /// file carries no external encoding information; its media type is
    /// application/xml when its name ends `.xml` (an implementation-
    /// defined mapping, as F&O leaves it), else unknown.
    public static let fileLoader: Loader = { uri in
        guard uri.lowercased().hasPrefix("file:"), let url = URL(string: uri), url.isFileURL,
              let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return TextResource(bytes: [UInt8](data),
                            mediaType: url.pathExtension.lowercased() == "xml" ? "application/xml" : nil)
    }

    // MARK: - Decoding

    /// The resource as a string, F&O 3.1 §14.6.5: "The encoding of the
    /// external resource is determined as follows: external encoding
    /// information is used if available, otherwise if the media type of
    /// the resource is text/xml or application/xml ..., or if it matches
    /// the conventions text/*+xml or application/*+xml ..., then the
    /// encoding is recognized as specified in [XML 1.0], otherwise the
    /// value of the $encoding argument is used if present, otherwise the
    /// processor may use implementation-defined heuristics to determine
    /// the likely encoding, otherwise UTF-8 is assumed."
    ///
    /// The heuristic here is the byte order mark (UTF-8, UTF-16 BE/LE); a
    /// leading BOM is not part of the text. FOUT1190: an encoding not
    /// recognised, octets that do not decode, or characters XML does not
    /// permit. FOUT1200: no $encoding, nothing to infer it from, and the
    /// bytes are not UTF-8.
    ///
    /// XMLCHARACTERS false skips the last check, for fn:json-doc, whose
    /// text is JSON's to judge: an unescaped control character is
    /// FOJS0001 there, not FOUT1190 (QT3 JSONTestSuite n_*; plan-0038 S6).
    public func decode(requested: String?, xmlCharacters: Bool = true) throws -> String {
        let (encoding, inferred) = try chooseEncoding(requested: requested)
        let body = Self.strippingBOM(bytes, for: encoding)
        guard let text = String(bytes: body, encoding: encoding) else {
            if !inferred && requested == nil {
                throw XDMError(.FOUT1200, "the resource is not UTF-8 and no encoding was given "
                               + "or could be inferred")
            }
            throw XDMError(.FOUT1190, "the resource does not decode as \(Self.name(of: encoding))")
        }
        if xmlCharacters, let bad = text.unicodeScalars.first(where: { !Self.isXMLCharacter($0) }) {
            throw XDMError(.FOUT1190, "the resource contains U+\(String(bad.value, radix: 16, uppercase: true)), "
                           + "which is not an XML character")
        }
        return text
    }

    /// The encoding, and whether it came from the resource itself (external
    /// information, the XML rules, or a BOM) rather than the default.
    private func chooseEncoding(requested: String?) throws -> (String.Encoding, Bool) {
        // FOUT1190 for an $encoding this processor does not know, even when
        // external information decides (fn-unparsed-text-036: "123").
        if let requested { _ = try Self.encoding(named: requested) }
        if let external = encoding {
            // "utf-16" names no byte order: the mark decides, else big-endian.
            let named = try Self.encoding(named: external)
            if named == .utf16BigEndian, external.lowercased() == "utf-16", let bom = byteOrderMark {
                return (bom, true)
            }
            return (named, true)
        }
        if let type = mediaType?.lowercased().split(separator: ";").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces),
           type == "text/xml" || type == "application/xml"
            || (type.hasPrefix("text/") || type.hasPrefix("application/")) && type.hasSuffix("+xml") {
            return (try xmlEncoding(), true)
        }
        if let requested { return (try Self.encoding(named: requested), true) }
        if let bom = byteOrderMark { return (bom, true) }
        return (.utf8, false)
    }

    /// XML 1.0 Appendix F: a byte order mark, else the encoding
    /// declaration's name, else UTF-8.
    private func xmlEncoding() throws -> String.Encoding {
        if let bom = byteOrderMark { return bom }
        let head = String(decoding: bytes.prefix(200), as: UTF8.self)
        guard head.hasPrefix("<?xml"), let end = head.range(of: "?>") else { return .utf8 }
        let declaration = head[..<end.lowerBound]
        guard let at = declaration.range(of: "encoding") else { return .utf8 }
        let rest = declaration[at.upperBound...].drop { $0 == " " || $0 == "=" || $0 == "\t" }
        guard let quote = rest.first, quote == "\"" || quote == "'" else { return .utf8 }
        let name = rest.dropFirst().prefix { $0 != quote }
        return try Self.encoding(named: String(name))
    }

    private var byteOrderMark: String.Encoding? {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return .utf8 }
        if bytes.starts(with: [0xFE, 0xFF]) { return .utf16BigEndian }
        if bytes.starts(with: [0xFF, 0xFE]) { return .utf16LittleEndian }
        return nil
    }

    private static func strippingBOM(_ bytes: [UInt8], for encoding: String.Encoding) -> ArraySlice<UInt8> {
        switch encoding {
        case .utf8 where bytes.starts(with: [0xEF, 0xBB, 0xBF]): return bytes.dropFirst(3)
        case .utf16BigEndian where bytes.starts(with: [0xFE, 0xFF]),
             .utf16LittleEndian where bytes.starts(with: [0xFF, 0xFE]):
            return bytes.dropFirst(2)
        default: return bytes[...]
        }
    }

    /// An encoding name as an XML declaration writes it (case-insensitive);
    /// FOUT1190 for one this processor does not support. "The only values
    /// which every implementation is required to recognize are utf-8 and
    /// utf-16" — UTF-16 without a BOM is read big-endian.
    static func encoding(named name: String) throws -> String.Encoding {
        switch name.trimmingCharacters(in: .whitespaces).lowercased() {
        case "utf-8", "utf8": return .utf8
        case "utf-16": return .utf16BigEndian
        case "utf-16be": return .utf16BigEndian
        case "utf-16le": return .utf16LittleEndian
        case "iso-8859-1", "latin1", "iso_8859-1": return .isoLatin1
        case "us-ascii", "ascii": return .ascii
        case "windows-1252", "cp1252": return .windowsCP1252
        default:
            throw XDMError(.FOUT1190, "the encoding \(name) is not supported")
        }
    }

    private static func name(of encoding: String.Encoding) -> String {
        switch encoding {
        case .utf8: return "UTF-8"
        case .utf16BigEndian: return "UTF-16BE"
        case .utf16LittleEndian: return "UTF-16LE"
        case .isoLatin1: return "ISO-8859-1"
        case .ascii: return "US-ASCII"
        case .windowsCP1252: return "windows-1252"
        default: return "\(encoding)"
        }
    }

    /// XML 1.0 §2.2 Char.
    static func isXMLCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
        default: return false
        }
    }
}
