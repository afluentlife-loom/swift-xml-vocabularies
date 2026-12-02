import Foundation
import XDM
import XDMGenerated

/// Collation resolution, including the fallback rule.
///
/// The codepoint collation, the ASCII case-insensitive collation, and
/// the UCA family (F&O 3.1 §5.3.3) over CLDR root — `UCA`, a port of the
/// CL engine's comparator since plan-0019 S3. Before that a UCA URI was
/// served best effort by one of the other two.
///
/// THE FALLBACK RULE (F&O §5.3.3), which is the part that actually
/// needed getting right:
///
///   - `fallback=no` on a UCA URI means honour the requested
///     tailoring exactly or FAIL. An unknown keyword or value, or a
///     parameter this processor does not apply, makes that impossible,
///     so it raises FOCH0002.
///   - `fallback=yes`, or absent — **the default** — means make a
///     BEST EFFORT: an unknown parameter is ignored, a tailoring not
///     applied (`lang`: the tables are CLDR root, untailored) is
///     degraded.
///   - A URI that is not recognised AT ALL has no fallback licence.
///     FOCH0002, always.
///
/// Which parameters count as honoured is NOT decided here — it comes
/// from `CollationCapabilities`, generated from the CL engine, so the
/// two implementations cannot drift into different answers about what
/// `fallback=no` means.
public enum Collation: Equatable {
    case codepoint
    case htmlASCIICaseInsensitive
    case uca(UCAParameters)

    public static let codepointURI =
        "http://www.w3.org/2005/xpath-functions/collation/codepoint"
    public static let htmlASCIIURI =
        "http://www.w3.org/2005/xpath-functions/collation/html-ascii-case-insensitive"
    public static let ucaURI = "http://www.w3.org/2013/collation/UCA"
    /// The two conformance suites' declared case-blind collations (QT3's
    /// catalog, XSLT30TS's), provided as secondary-strength UCA, as the
    /// CL engine provides them (+TEST-SUITE-CASEBLIND-COLLATION-URIS+).
    public static let caseBlindURIs: Set<String> = [
        "http://www.w3.org/2010/09/qt-fots-catalog/collation/caseblind",
        "http://www.w3.org/xslts/collation/caseblind",
    ]

    /// How a collation was arrived at — worth reporting separately
    /// from the collation itself, because "we did what you asked" and
    /// "we did our best" are different claims.
    public enum Resolution: Equatable {
        case exact
        case bestEffort(unhonoured: [String])
    }

    /// URI resolved against BASE when it is relative (F&O 3.1 §5.3.5:
    /// "resolved against the base-URI from the static context";
    /// FOCH0002 when there is none).
    public static func resolve(_ uri: String?, base: String = "") throws -> Collation {
        try resolveWithStatus(uri, base: base).collation
    }

    public static func resolveWithStatus(
        _ uri: String?, base: String = ""
    ) throws -> (collation: Collation, resolution: Resolution) {
        guard var uri, !uri.isEmpty else { return (.codepoint, .exact) }
        if !URIReference.hasScheme(uri) {
            guard !base.isEmpty, let absolute = resolveURI(uri, against: base) else {
                throw XDMError(.FOCH0002, "the relative collation URI \(uri) has no base URI to resolve against")
            }
            uri = absolute
        }

        if uri == codepointURI { return (.codepoint, .exact) }
        if uri == htmlASCIIURI { return (.htmlASCIICaseInsensitive, .exact) }
        if caseBlindURIs.contains(uri) {
            var parameters = UCAParameters()
            parameters.strength = 2
            return (.uca(parameters), .bestEffort(unhonoured: []))
        }

        // Exactly the UCA family: the scheme and path, then nothing or a query.
        if uri == ucaURI || uri.hasPrefix(ucaURI + "?") {
            let pairs = queryPairs(of: uri)
            func value(_ keyword: String) -> String? { pairs.last { $0.0 == keyword }?.1 }
            let fallback = value("fallback") ?? "yes"
            let unrecognised = pairs.filter { keyword, value in
                guard let admitted = admittedValues[keyword] else { return true }
                return !(admitted.isEmpty || admitted.contains(value))
            }
            let unhonoured = pairs.filter { keyword, value in
                !CollationCapabilities.honoured.contains(keyword)
                    && !(keyword == "version" && value == UCATable.version)
            }
            if fallback == "no" {
                if !unrecognised.isEmpty {
                    throw XDMError(.FOCH0002, "fallback=no, and "
                        + unrecognised.map { "\($0.0)=\($0.1)" }.joined(separator: ", ")
                        + " not defined by F&O §5.3.3")
                }
                if !unhonoured.isEmpty {
                    throw XDMError(.FOCH0002, "fallback=no, and these UCA parameters are not honoured: "
                        + unhonoured.map(\.0).joined(separator: ", "))
                }
            }
            var parameters = UCAParameters()
            switch value("strength") {
            case "primary", "1": parameters.strength = 1
            case "secondary", "2": parameters.strength = 2
            case "quaternary", "4": parameters.strength = 4
            case "identical", "5": parameters.strength = 5
            default: parameters.strength = 3
            }
            switch value("alternate") {
            case "shifted": parameters.alternate = .shifted
            case "blanked": parameters.alternate = .blanked
            default: break
            }
            switch value("maxVariable") {
            case "space": parameters.maxVariable = .space
            case "symbol": parameters.maxVariable = .symbol
            case "currency": parameters.maxVariable = .currency
            default: break
            }
            switch value("caseFirst") {
            case "upper": parameters.caseFirst = .upper
            case "lower": parameters.caseFirst = .lower
            default: break
            }
            parameters.caseLevel = value("caseLevel") == "yes"
            parameters.numeric = value("numeric") == "yes"
            parameters.backwards = value("backwards") == "yes"
            parameters.normalization = value("normalization") == "yes"
            let inexact = (unrecognised + unhonoured).map(\.0)
            return (.uca(parameters), inexact.isEmpty ? .exact : .bestEffort(unhonoured: inexact))
        }

        throw XDMError(.FOCH0002, "unrecognised collation URI: \(uri)")
    }

    /// F&O 3.1 §5.3.3's parameter table, keyword → admitted values (empty
    /// for the three whose value space it leaves open), as the CL engine
    /// transcribes it (+UCA-PARAMETER-VALUES+).
    static let admittedValues: [String: Set<String>] = [
        "fallback": ["yes", "no"], "lang": [], "version": [],
        "strength": ["primary", "secondary", "tertiary", "quaternary", "identical", "1", "2", "3", "4", "5"],
        "maxVariable": ["space", "punct", "symbol", "currency"],
        "alternate": ["non-ignorable", "shifted", "blanked"],
        "backwards": ["yes", "no"], "normalization": ["yes", "no"], "caseLevel": ["yes", "no"],
        "caseFirst": ["upper", "lower"], "numeric": ["yes", "no"], "reorder": [],
    ]

    /// The query's keyword=value pairs, in order (§5.3.3: "If two query
    /// parameters use the same keyword then the last one wins").
    static func queryPairs(of uri: String) -> [(String, String)] {
        guard let mark = uri.firstIndex(of: "?") else { return [] }
        let query = uri[uri.index(after: mark)...]
        return query.split(separator: ";").compactMap { slice -> (String, String)? in
            let piece = String(slice)
            guard let equals = piece.firstIndex(of: "=") else { return nil }
            return (String(piece[..<equals]), String(piece[piece.index(after: equals)...]))
        }
    }

    static func queryParameters(of uri: String) -> [String: String] {
        var out: [String: String] = [:]
        for (keyword, value) in queryPairs(of: uri) { out[keyword] = value }
        return out
    }

    // MARK: - Comparison

    static func asciiFold(_ text: String) -> String {
        String(text.map { character in
            character.isASCII ? Character(character.lowercased()) : character
        })
    }

    /// The collation's SORT KEY: a sequence whose lexicographic order and
    /// equality are the collation's (F&O 3.1 §5.3.8). For codepoint the
    /// scalars, for the ASCII collation the folded scalars.
    func sortKey(_ text: String) -> [UInt32] {
        switch self {
        case .codepoint: return text.unicodeScalars.map(\.value)
        case .htmlASCIICaseInsensitive: return Self.asciiFold(text).unicodeScalars.map(\.value)
        case .uca(let parameters): return UCA.sortKey(text, parameters)
        }
    }

    /// A string equal for equal strings under the collation, for hashing
    /// (SameKeyIndex, grouping; and xsl:key's index, plan-0028 S3).
    public func key(_ text: String) -> String {
        switch self {
        case .codepoint:
            return text
        case .htmlASCIICaseInsensitive:
            return Self.asciiFold(text)
        case .uca(let parameters):
            return UCA.sortKey(text, parameters).map { String($0, radix: 16) }.joined(separator: ".")
        }
    }

    /// Are A and B equal under this collation? The codepoint collation by
    /// scalars: Swift's String `==` is canonical equivalence, under which
    /// U+212B ANGSTROM SIGN equals U+00C5 (fn-normalize-unicode2args-4;
    /// plan-0026 S4).
    func equal(_ a: String, _ b: String) -> Bool {
        if case .codepoint = self { return a.unicodeScalars.elementsEqual(b.unicodeScalars) }
        return key(a) == key(b)
    }

    /// Codepoint order, by scalar values: Swift's String `<` orders the
    /// NFC forms, which is not the codepoint collation.
    static func codepointOrder(_ a: String, _ b: String) -> ComparisonResult {
        var x = a.unicodeScalars.makeIterator(), y = b.unicodeScalars.makeIterator()
        while true {
            switch (x.next(), y.next()) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedAscending
            case (_, nil): return .orderedDescending
            case (let p?, let q?) where p != q: return p.value < q.value ? .orderedAscending : .orderedDescending
            default: continue
            }
        }
    }

    func compare(_ a: String, _ b: String) -> Int {
        let x = sortKey(a), y = sortKey(b)
        if x == y { return 0 }
        return x.lexicographicallyPrecedes(y) ? -1 : 1
    }

    /// fn:collation-key's octets: three per sort-key element, big-endian,
    /// as the CL engine's COLLATION-KEY-OCTETS writes them.
    func keyOctets(_ text: String) -> [UInt8] {
        sortKey(text).flatMap { [UInt8($0 >> 16 & 0xFF), UInt8($0 >> 8 & 0xFF), UInt8($0 & 0xFF)] }
    }

    func contains(_ haystack: String, _ needle: String) -> Bool {
        guard case .uca(let p) = self else { return needle.isEmpty || key(haystack).contains(key(needle)) }
        return UCA.find(UCA.matchUnits(UCA.scalars(haystack, p), p), UCA.matchUnits(UCA.scalars(needle, p), p)) != nil
    }

    func hasPrefix(_ haystack: String, _ prefix: String) -> Bool {
        guard case .uca(let p) = self else { return prefix.isEmpty || key(haystack).hasPrefix(key(prefix)) }
        return UCA.find(UCA.matchUnits(UCA.scalars(haystack, p), p),
                        UCA.matchUnits(UCA.scalars(prefix, p), p))?.lowerBound == 0
    }

    func hasSuffix(_ haystack: String, _ suffix: String) -> Bool {
        guard case .uca(let p) = self else { return suffix.isEmpty || key(haystack).hasSuffix(key(suffix)) }
        let hay = UCA.matchUnits(UCA.scalars(haystack, p), p)
        return UCA.find(hay, UCA.matchUnits(UCA.scalars(suffix, p), p), fromEnd: true)?.upperBound == hay.count
    }

    func split(_ haystack: String, around needle: String) -> (before: String, after: String)? {
        if case .uca(let p) = self {
            let scalars = UCA.scalars(haystack, p)
            let hay = UCA.matchUnits(scalars, p)
            guard let hit = UCA.find(hay, UCA.matchUnits(UCA.scalars(needle, p), p)) else { return nil }
            let range = UCA.bounds(hay, hit, scalars)
            func text(_ part: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(part)) }
            return (text(scalars[..<range.lowerBound]), text(scalars[range.upperBound...]))
        }
        guard !needle.isEmpty else { return nil }
        let hayKey = Array(key(haystack))
        let needleKey = Array(key(needle))
        guard needleKey.count <= hayKey.count else { return nil }

        let original = Array(haystack)
        for start in 0...(hayKey.count - needleKey.count) {
            if Array(hayKey[start..<(start + needleKey.count)]) == needleKey {
                return (String(original[..<start]),
                        String(original[(start + needleKey.count)...]))
            }
        }
        return nil
    }
}
