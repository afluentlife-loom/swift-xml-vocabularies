import Foundation
import XDM

/// `fn:json-to-xml` — F&O 3.1 §17.5.3, onto the XML representation of
/// JSON (§17.4.2). The JSON itself is `JSONText`'s; this is the options and
/// the tree.
enum JSONToXML {

    /// §17.5.3's `duplicates`.
    enum Duplicates: String {
        case reject, useFirst = "use-first", retain
    }

    /// The options as F&O 3.1 §17.5.3 defines them, read from OPTIONS under
    /// the option parameter conventions.
    struct Options {
        var extensions: JSONText.Extensions = []
        var strings: JSONText.StringPolicy = .unescaped(fallback: nil)
        var duplicates: Duplicates = .retain

        init(_ options: OptionMap) throws {
            if try options.boolean("liberal") == true { extensions = .liberal }
            // "validate ... Default: Implementation-defined": false, the only
            // value this processor can honour. "An error is raised
            // [err:FOJS0004] if the value of the validate option is true and
            // the processor does not support schema validation or typed data."
            if try options.boolean("validate") == true {
                throw XDMError(ErrorCode("FOJS0004"),
                    "fn:json-to-xml: validate=true needs schema validation, which this processor lacks")
            }
            let escape = try options.boolean("escape") ?? false
            let fallback = try options.function("fallback", arity: 1)
            // "It is an error to supply the fallback option if the escape
            // option is present with the value true."
            if escape, fallback != nil {
                throw XDMError(.FOJS0005, "fn:json-to-xml: fallback with escape=true")
            }
            if escape {
                strings = .escaped
            } else if let fallback {
                strings = .unescaped(fallback: { sequence in
                    let result = try fallback.invoke([[.atomic(.string(sequence))]])
                    guard result.count == 1, case .atomic(let atom) = result[0],
                          case .string(let text) = atom else {
                        throw XDMError(.XPTY0004, "fn:json-to-xml: the fallback must return one xs:string")
                    }
                    return text
                })
            }
            if let value = try options.string("duplicates") {
                guard let policy = Duplicates(rawValue: value) else {
                    throw XDMError(.FOJS0005, "fn:json-to-xml: duplicates=\"\(value)\"")
                }
                duplicates = policy
            }
        }
    }

    static let fn = "http://www.w3.org/2005/xpath-functions"

    /// The document node §17.5.3 returns: "whose only child is the element
    /// node representing the outermost construct in the JSON text".
    static func convert(_ text: String, _ options: Options) throws -> TreeNode {
        let value = try JSONText.parse(text, extensions: options.extensions,
                                       strings: options.strings)
        let document = TreeNode(kind: .document)
        let root = try element(for: value, key: nil, options)
        root.namespaceDeclarations[""] = fn
        document.appendChild(root)
        document.sealDocumentOrder()
        return document
    }

    private static func element(for value: JSONText.Value, key: JSONText.JSONString?,
                                _ options: Options) throws -> TreeNode {
        func make(_ name: String, _ content: String? = nil) -> TreeNode {
            let node = TreeNode(kind: .element, name: QName(namespaceURI: fn, localName: name))
            if let content, !content.isEmpty { node.appendChild(TreeNode(kind: .text, content: content)) }
            return node
        }
        let node: TreeNode
        switch value {
        case .null: node = make("null")
        case .boolean(let flag): node = make("boolean", flag ? "true" : "false")
        case .number(let lexical): node = make("number", lexical)
        case .string(let string):
            node = make("string", string.text)
            if string.hasEscape { node.addAttribute(attribute("escaped", "true")) }
        case .array(let members):
            node = make("array")
            for member in members { node.appendChild(try element(for: member, key: nil, options)) }
        case .object(let members):
            node = make("map")
            // "compared using the Unicode codepoint collation, after
            // expanding escape sequences, unless the escape option is set to
            // true, in which case keys are compared in escaped form" — which
            // is the form the key already has.
            var seen: Set<String> = []
            for (memberKey, member) in members {
                if !seen.insert(memberKey.text).inserted {
                    switch options.duplicates {
                    case .reject:
                        throw XDMError(.FOJS0003, "fn:json-to-xml: duplicate key \"\(memberKey.text)\"")
                    case .useFirst: continue
                    case .retain: break
                    }
                }
                node.appendChild(try element(for: member, key: memberKey, options))
            }
        }
        if let key {
            node.addAttribute(attribute("key", key.text))
            if key.hasEscape { node.addAttribute(attribute("escaped-key", "true")) }
        }
        return node
    }

    private static func attribute(_ name: String, _ value: String) -> TreeNode {
        TreeNode(kind: .attribute, name: QName(localName: name), content: value)
    }
}

/// An `$options` map read under F&O 3.1's option parameter conventions
/// (§1.5): an entry "whose key is defined" is converted to the option's
/// required type by the function conversion rules — a type error, XPTY0004,
/// when it does not convert; entries with other keys are ignored; an absent
/// entry is the option's default. Whether a converted VALUE is permitted is
/// the function's own question (FOJS0005 for the JSON functions).
struct OptionMap {
    let map: XDMMap?

    /// No options: every option its default. Computed, not a stored static:
    /// XDMMap is not Sendable, so neither is OptionMap, and a value this
    /// cheap is built where it is asked for (cl plan-0243).
    static var none: OptionMap { OptionMap(map: nil) }

    private init(map: XDMMap?) { self.map = map }

    init(_ argument: XDMSequence?) throws {
        guard let argument, let first = argument.first else { map = nil; return }
        guard argument.count == 1, case .map(let map) = first else {
            throw XDMError(.XPTY0004, "the options argument must be a single map")
        }
        self.map = map
    }

    private func atom(_ key: String, _ type: String) throws -> AtomicValue? {
        guard let value = map?.get(.string(key)) else { return nil }
        let atoms = try value.atomized()
        guard atoms.count == 1 else {
            throw XDMError(.XPTY0004, "option \(key) must be a single xs:\(type)")
        }
        return atoms[0]
    }

    func boolean(_ key: String) throws -> Bool? {
        switch try atom(key, "boolean") {
        case nil: return nil
        case .boolean(let flag)?: return flag
        case .untypedAtomic(let text)?:
            switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "true", "1": return true
            case "false", "0": return false
            default: throw XDMError(.FORG0001, "option \(key): \"\(text)\" is not an xs:boolean")
            }
        default: throw XDMError(.XPTY0004, "option \(key) must be an xs:boolean")
        }
    }

    func string(_ key: String) throws -> String? {
        switch try atom(key, "string") {
        case nil: return nil
        case .string(let text)?, .untypedAtomic(let text)?: return text
        case .anyURI(let text)?: return text
        default: throw XDMError(.XPTY0004, "option \(key) must be an xs:string")
        }
    }

    /// An option declared a function of ARITY parameters (the fallback
    /// is function(xs:string) as xs:string): another arity is XPTY0004,
    /// as function coercion has it (json-doc-error-026: concat#2;
    /// plan-0026 S4).
    func function(_ key: String, arity: Int) throws -> XDMFunction? {
        guard let value = map?.get(.string(key)) else { return nil }
        guard value.count == 1, case .function(let function) = value[0] else {
            throw XDMError(.XPTY0004, "option \(key) must be a function item")
        }
        guard function.arity == arity else {
            throw XDMError(.XPTY0004, "option \(key) must be a function of arity \(arity), not \(function.arity)")
        }
        return function
    }
}
