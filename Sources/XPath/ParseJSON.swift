import Foundation
import XDM

/// fn:parse-json and fn:json-doc (F&O 3.1 §17.5.1, §17.5.2): JSON text
/// to maps and arrays, through JSONText, the one owner of the JSON
/// lexical rules. Declared and not implemented until plan-0014 S4
/// (2026-10-26), where about 200 QT3 cases raised XPST0017 for them.
extension FunctionLibrary {

    static let jsonFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "parse-json", minArity: 1, maxArity: 2) { args, _ in
            // "If $json-text is an empty sequence, the function returns
            // the empty sequence."
            guard let text = try args[0].singletonAtomic() else { return [] }
            return try ParseJSON.parse(Item.atomic(text).stringValue,
                                       try ParseJSON.Options(try OptionMap(args.count > 1 ? args[1] : nil)))
        },
        FunctionEntry(localName: "json-doc", minArity: 1, maxArity: 2) { args, env in
            // "fn:parse-json(fn:unparsed-text($href), $options)", with
            // unparsed-text's own errors for a resource it cannot read.
            guard let text = try unparsedText([args[0]], env, xmlCharacters: false) else { return [] }
            return try ParseJSON.parse(text,
                                       try ParseJSON.Options(try OptionMap(args.count > 1 ? args[1] : nil)))
        },
    ]
}

enum ParseJSON {

    enum Duplicates: String {
        case reject, useFirst = "use-first", useLast = "use-last"
    }

    struct Options {
        var extensions: JSONText.Extensions = []
        var strings: JSONText.StringPolicy = .unescaped(fallback: nil)
        /// "Default: use-first" (§17.5.1).
        var duplicates: Duplicates = .useFirst

        init(_ options: OptionMap) throws {
            if try options.boolean("liberal") == true { extensions = .liberal }
            let escape = try options.boolean("escape") ?? false
            let fallback = try options.function("fallback", arity: 1)
            if escape, fallback != nil {
                throw XDMError(.FOJS0005, "fn:parse-json: fallback with escape=true")
            }
            if escape {
                strings = .escaped
            } else if let fallback {
                strings = .unescaped(fallback: { sequence in
                    let result = try fallback.invoke([[.atomic(.string(sequence))]])
                    guard result.count == 1, case .atomic(let atom) = result[0],
                          case .string(let text) = atom.primitive else {
                        throw XDMError(.XPTY0004, "fn:parse-json: the fallback must return one xs:string")
                    }
                    return text
                })
            }
            if let value = try options.string("duplicates") {
                guard let policy = Duplicates(rawValue: value) else {
                    throw XDMError(.FOJS0005, "fn:parse-json: duplicates=\"\(value)\"")
                }
                duplicates = policy
            }
        }
    }

    static func parse(_ text: String, _ options: Options) throws -> XDMSequence {
        try value(try JSONText.parse(text, extensions: options.extensions, strings: options.strings),
                  options)
    }

    /// An object is a map, an array an array, a string xs:string, a
    /// number xs:double, true and false xs:boolean, and null the empty
    /// sequence (§17.5.1).
    private static func value(_ json: JSONText.Value, _ options: Options) throws -> XDMSequence {
        switch json {
        case .null:
            return []
        case .boolean(let flag):
            return [.atomic(.boolean(flag))]
        case .string(let string):
            return [.atomic(.string(string.text))]
        case .number(let lexical):
            return [.atomic(.number(.double(Double(lexical) ?? .nan)))]
        case .array(let members):
            return [.array(XDMArray(try members.map { try value($0, options) }))]
        case .object(let entries):
            var map = XDMMap()
            for entry in entries {
                let key = AtomicValue.string(entry.key.text)
                if map.contains(key) {
                    switch options.duplicates {
                    case .reject:
                        throw XDMError(ErrorCode("FOJS0003"),
                                       "fn:parse-json: duplicate key \"\(entry.key.text)\"")
                    case .useFirst: continue
                    case .useLast: break
                    }
                }
                map = map.put(key, try value(entry.value, options))
            }
            return [.map(map)]
        }
    }
}
