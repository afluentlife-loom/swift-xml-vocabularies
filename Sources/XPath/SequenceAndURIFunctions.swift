import Foundation
import XDM

/// F&O 3.1 functions the library declared and did not implement, found
/// by the QT3 universe (plan-0014 S4): the sequence functions
/// fn:insert-before, fn:unordered and fn:trace, fn:contains-token, the
/// three URI escapers and fn:seconds-from-duration. Each answered
/// XPST0017 "declared and not implemented" — about 315 QT3 cases.
extension FunctionLibrary {

    static let sequenceAndURIFunctions: [FunctionEntry] = [
        // F&O 3.1 §14.1.5: a position below 1 inserts at the start, one past the
        // end appends. Compared before the subtraction, which Int.min would
        // overflow (cl plan-0333: qt4 fn-insert-before-008 trapped).
        FunctionEntry(localName: "insert-before", minArity: 3, maxArity: 3) { args, _ in
            guard case .number(let n)? = try args[1].singletonAtomic()?.primitive,
                  case .integer(let position) = n else {
                throw XDMError(.XPTY0004, "fn:insert-before: the position must be an xs:integer")
            }
            var out = args[0]
            let index = position < BigInt(1) ? 0 : min((position.intValue ?? Int.max) - 1, out.count)
            out.insert(contentsOf: args[2], at: index)
            return out
        },
        // F&O 3.1 §14.1.9: the order is implementation-dependent, and this
        // implementation keeps it.
        FunctionEntry(localName: "unordered", minArity: 1, maxArity: 1) { args, _ in
            args[0]
        },
        // F&O 3.1 §3.2.1: the value, unchanged; where the trace goes is the
        // implementation's, and here it goes nowhere.
        FunctionEntry(localName: "trace", minArity: 1, maxArity: 2) { args, _ in
            args[0]
        },
        // F&O 3.1 §5.3.9: does any whitespace-separated token of the input
        // strings equal the token, under the collation? A token of only
        // whitespace matches nothing.
        FunctionEntry(localName: "contains-token", minArity: 2, maxArity: 3) { args, env in
            let token = stringOrEmpty(args[1]).trimmingCharacters(in: xmlWhitespace)
            guard !token.isEmpty else { return [.atomic(.boolean(false))] }
            let collation = args.count > 2
                ? try Collation.resolve(stringOrEmpty(args[2]), base: env.staticBaseURI) : env.defaultCollation
            let wanted = collation.key(token)
            for input in try args[0].atomized() {
                for part in input.lexicalForm.split(whereSeparator: { $0.unicodeScalars.allSatisfy(xmlWhitespace.contains) })
                where collation.key(String(part)) == wanted {
                    return [.atomic(.boolean(true))]
                }
            }
            return [.atomic(.boolean(false))]
        },
        // F&O 3.1 §6.2: every character but the RFC 3986 unreserved set.
        FunctionEntry(localName: "encode-for-uri", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.string(percentEncode(stringOrEmpty(args[0])) { scalar in
                scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.~".unicodeScalars.contains(scalar))
            }))]
        },
        // F&O 3.1 §6.3: the characters a URI cannot hold — controls, space,
        // < > " { } | \ ^ `, and everything above #x7E.
        FunctionEntry(localName: "iri-to-uri", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.string(percentEncode(stringOrEmpty(args[0])) { scalar in
                scalar.value > 0x20 && scalar.value < 0x7F && !"<>\"{}|\\^`".unicodeScalars.contains(scalar)
            }))]
        },
        // F&O 3.1 §6.4: everything outside printable ASCII (#x20 to #x7E).
        FunctionEntry(localName: "escape-html-uri", minArity: 1, maxArity: 1) { args, _ in
            [.atomic(.string(percentEncode(stringOrEmpty(args[0])) { scalar in
                scalar.value >= 0x20 && scalar.value <= 0x7E
            }))]
        },
        // F&O 3.1 §8.3.6: the seconds component, fraction included, with the
        // duration's sign; the empty sequence for the empty sequence.
        FunctionEntry(localName: "seconds-from-duration", minArity: 1, maxArity: 1) { args, _ in
            guard let atom = try args[0].singletonAtomic() else { return [] }
            guard case .duration(let duration) = atom.primitive else {
                throw XDMError(.XPTY0004, "fn:seconds-from-duration expects an xs:duration")
            }
            let magnitude = duration.seconds < 0 ? -duration.seconds : duration.seconds
            var minutes = magnitude / 60
            var whole = Decimal()
            NSDecimalRound(&whole, &minutes, 0, .down)
            let seconds = magnitude - whole * 60
            return [.atomic(.number(.decimal(duration.isNegative ? -seconds : seconds)))]
        },
    ]

    private static let xmlWhitespace = CharacterSet(charactersIn: " \t\n\r")

    /// TEXT with every scalar KEEP refuses written as %XX over its
    /// UTF-8 octets, upper-case hex.
    private static func percentEncode(_ text: String, keep: (Unicode.Scalar) -> Bool) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if keep(scalar) {
                out.unicodeScalars.append(scalar)
            } else {
                for octet in String(scalar).utf8 { out += String(format: "%%%02X", octet) }
            }
        }
        return out
    }
}
