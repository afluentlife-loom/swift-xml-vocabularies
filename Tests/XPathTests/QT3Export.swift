import Foundation
import XCTest

/// One QT3 export as tools/emit-qt3-cases.lisp writes it.
///
/// Version 1 was a bare array of cases, with no environments. Version 2
/// (plan-0014 S2) is an object — format, version, subset, corpus,
/// documents, environments, cases — whose IR carries RESOLVED names and
/// whose cases name an environment. Both are read here, so every reader
/// of the exports (the conformance run, the closure differential, the
/// parser differential) sees the same cases.
struct QT3Export {
    let version: Int
    let subset: String
    let cases: [[String: Any]]
    /// Path under the corpus → the file's bytes.
    let documents: [String: Data]
    /// Environment id → its JSON object.
    let environments: [String: [String: Any]]
    /// Where the corpus lives as far as the export's URIs say.
    let virtualRoot: String
    /// The run's environment variables, name → value: the header's
    /// "environment-variables" (cl plan-0231, decision 375), the constant
    /// the CL driver binds for every case; none when the export has no such
    /// member (cl plan-0249).
    var environmentVariables: [String: String] = [:]

    /// The tag an integer past 38 digits is carried under (`exactIntegers`).
    static let bigIntegerTag = "\u{1}integer:"

    /// JSONSerialization reads a JSON number into an NSDecimalNumber, 38
    /// digits: a 54-digit integer literal came back rounded, and a case
    /// could be judged on a value its expression never had (QT3
    /// numberformat64; plan-0026 S5 — plan-0014 H3's warning that a wrong
    /// decode is counted, and can pass). So an integer token outside a
    /// string with more digits than that is rewritten, before parsing, as
    /// a string carrying `bigIntegerTag` and its digits, which the
    /// bridge's integer and arity decodes read exactly.
    static func exactIntegers(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out = [UInt8](), i = 0, inString = false
        out.reserveCapacity(bytes.count)
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                out.append(b)
                if b == UInt8(ascii: "\\"), i + 1 < bytes.count { out.append(bytes[i + 1]); i += 2; continue }
                if b == UInt8(ascii: "\"") { inString = false }
                i += 1
                continue
            }
            if b == UInt8(ascii: "\"") { inString = true; out.append(b); i += 1; continue }
            if b == UInt8(ascii: "-") || (b >= 0x30 && b <= 0x39) {
                var j = i
                while j < bytes.count, "-+.eE0123456789".utf8.contains(bytes[j]) { j += 1 }
                let token = bytes[i..<j]
                let isInteger = !token.contains { $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E") }
                let significant = token.drop { $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "0") }.count
                if isInteger, significant > 38 {
                    out.append(contentsOf: Array("\"\\u0001integer:".utf8)); out.append(contentsOf: token); out.append(UInt8(ascii: "\""))
                } else {
                    out.append(contentsOf: token)
                }
                i = j
                continue
            }
            out.append(b)
            i += 1
        }
        return Data(out)
    }

    static func load(_ resource: String) throws -> QT3Export {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "json") else {
            throw XCTSkip("\(resource).json is not in the test bundle")
        }
        return try load(url: url, resource: resource)
    }

    /// An export at URL: the XPath exports, or (plan-0038) the XQuery one,
    /// format "qt3-xquery-cases" version 4, whose rows are version-3 cases
    /// with the module's members beside them.
    static func load(url: URL, resource: String) throws -> QT3Export {
        let json = try JSONSerialization.jsonObject(with: exactIntegers(Data(contentsOf: url)))
        if let cases = json as? [[String: Any]] {
            return QT3Export(version: 1, subset: "hand", cases: cases, documents: [:],
                             environments: [:], virtualRoot: "")
        }
        // cl plan-0490 (decision 791): the update export keeps its own
        // header, format "xquf-cases" version 1 (cl plan-0443), and its rows
        // ARE the XQuery form's version-4 rows with `verdict', `updates',
        // `after' and `steps' beside them (cl plan-0489 F3): read as version
        // 4. Version 2 (cl plan-0496, decision 808) adds `xqueryx' and
        // `steps-xqueryx' to a row, the expected parse: read as version 4 too
        // (cl plan-0491). Version 3 (cl plan-0548, decisions 906, 907) adds
        // to a row's `settings' the revalidation mode its main module declares
        // none of (the default, skip), and to each library module its own
        // `settings': read as version 4 too
        guard let object = json as? [String: Any],
              ["qt3-ir-cases", "qt3-xquery-cases", "xquf-cases"].contains(object["format"] as? String),
              let declared = object["version"] as? Int,
              let cases = object["cases"] as? [[String: Any]] else {
            throw NSError(domain: "QT3Export", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(resource).json is not a QT3 export"])
        }
        let version = object["format"] as? String == "xquf-cases" && (1...3).contains(declared) ? 4 : declared
        var documents: [String: Data] = [:]
        for (path, value) in object["documents"] as? [String: Any] ?? [:] {
            if let entry = value as? [String: Any], let text = entry["base64"] as? String,
               let data = Data(base64Encoded: text) {
                documents[path] = data
            }
        }
        return QT3Export(version: version,
                         subset: object["subset"] as? String ?? "?",
                         cases: cases,
                         documents: documents,
                         environments: object["environments"] as? [String: [String: Any]] ?? [:],
                         virtualRoot: object["virtual-root"] as? String ?? "",
                         environmentVariables: object["environment-variables"] as? [String: String] ?? [:])
    }
}
