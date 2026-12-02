import XDM

/// Unicode normalization (UAX #15) over a `UnicodeDatabase`, so the
/// version is the run's: fn:normalize-unicode (F&O 3.1 §5.4.6) reads it
/// through `XPathEnvironment.unicode`.
///
/// Decomposition and the composition pairs come from the database's
/// tables; Hangul syllables are composed and decomposed algorithmically
/// (The Unicode Standard §3.12), as UnicodeData does not list them.
public enum UnicodeNormalizer {
    public enum Form: String, Sendable, CaseIterable {
        case nfc = "NFC", nfd = "NFD", nfkc = "NFKC", nfkd = "NFKD"
        case fullyNormalized = "FULLY-NORMALIZED"
    }

    public static func normalize(_ text: String, _ form: Form, _ unicode: UnicodeDatabase) -> String {
        // every form leaves ASCII as it is
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        var scalars = text.unicodeScalars.map(\.value)
        if form == .fullyNormalized, let first = scalars.first, unicode.isComposing(first) {
            // F&O 3.1 §5.4.6: prepend a single space, then NFC
            scalars.insert(0x20, at: 0)
        }
        let compatibility = form == .nfkc || form == .nfkd
        var result = decompose(scalars, compatibility: compatibility, unicode)
        reorder(&result, unicode)
        if form != .nfd && form != .nfkd { result = compose(result, unicode) }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: result.compactMap(Unicode.Scalar.init))
        return String(out)
    }

    // MARK: - Hangul (The Unicode Standard §3.12)

    private static let sBase: UInt32 = 0xAC00, lBase: UInt32 = 0x1100
    private static let vBase: UInt32 = 0x1161, tBase: UInt32 = 0x11A7
    private static let lCount: UInt32 = 19, vCount: UInt32 = 21, tCount: UInt32 = 28
    private static let nCount = vCount * tCount, sCount = lCount * nCount

    // MARK: - The three steps

    private static func decompose(_ scalars: [UInt32], compatibility: Bool,
                                  _ unicode: UnicodeDatabase) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(scalars.count)
        func append(_ code: UInt32) {
            if code >= sBase, code < sBase + sCount {
                let index = code - sBase
                out.append(lBase + index / nCount)
                out.append(vBase + (index % nCount) / tCount)
                if index % tCount != 0 { out.append(tBase + index % tCount) }
                return
            }
            if let mapping = unicode.decomposition(code), compatibility || !mapping.compatibility {
                for part in mapping.scalars { append(part) }
                return
            }
            out.append(code)
        }
        for code in scalars { append(code) }
        return out
    }

    /// The canonical ordering algorithm: each run of nonzero combining
    /// classes sorted, stably, by class.
    private static func reorder(_ codes: inout [UInt32], _ unicode: UnicodeDatabase) {
        var start = 0
        while start < codes.count {
            guard unicode.combiningClass(codes[start]) != 0 else { start += 1; continue }
            var end = start
            while end < codes.count, unicode.combiningClass(codes[end]) != 0 { end += 1 }
            if end - start > 1 {
                let run = codes[start..<end].enumerated().sorted {
                    let a = unicode.combiningClass($0.element), b = unicode.combiningClass($1.element)
                    return a != b ? a < b : $0.offset < $1.offset
                }
                codes.replaceSubrange(start..<end, with: run.map(\.element))
            }
            start = end
        }
    }

    /// The canonical composition algorithm: each character joins the last
    /// starter when it is not blocked from it (no character between with
    /// class 0 or with a class >= its own) and the pair has a primary
    /// composite.
    private static func compose(_ codes: [UInt32], _ unicode: UnicodeDatabase) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(codes.count)
        var starter: Int?
        var lastClass: UInt8 = 0
        for code in codes {
            let ccc = unicode.combiningClass(code)
            if let s = starter {
                let adjacent = out.count - 1 == s
                if adjacent || (lastClass != 0 && lastClass < ccc),
                   let composite = composite(out[s], code, adjacent: adjacent, unicode) {
                    out[s] = composite
                    continue
                }
            }
            if ccc == 0 { starter = out.count }
            lastClass = ccc
            out.append(code)
        }
        return out
    }

    private static func composite(_ first: UInt32, _ second: UInt32, adjacent: Bool,
                                  _ unicode: UnicodeDatabase) -> UInt32? {
        if adjacent {
            if first >= lBase, first < lBase + lCount, second >= vBase, second < vBase + vCount {
                return sBase + ((first - lBase) * vCount + (second - vBase)) * tCount
            }
            if first >= sBase, first < sBase + sCount, (first - sBase) % tCount == 0,
               second > tBase, second < tBase + tCount {
                return first + (second - tBase)
            }
        }
        return unicode.composite(first, second)
    }
}

extension FunctionLibrary {
    /// fn:normalize-unicode (F&O 3.1 §5.4.6).
    static let normalizationFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "normalize-unicode", minArity: 1, maxArity: 2) { args, env in
            let text = stringOrEmpty(args[0])
            // "the value of the expression
            // fn:upper-case(fn:normalize-space($normalizationForm))"
            let requested = args.count > 1
                ? stringOrEmpty(args[1]).split(whereSeparator: { " \t\n\r".contains($0) })
                    .joined(separator: " ").uppercased()
                : "NFC"
            if requested.isEmpty { return [.atomic(.string(text))] }
            guard let form = UnicodeNormalizer.Form(rawValue: requested) else {
                throw XDMError(.FOCH0003, "unsupported normalization form \"\(requested)\"")
            }
            return [.atomic(.string(UnicodeNormalizer.normalize(text, form, env.unicode)))]
        },
    ]
}
