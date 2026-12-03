import Foundation
import XDM
import XPath
import XQueryParser

extension XPathLanguage {
    /// The grammar this language's text is read with (plan-0051): the XPath
    /// 3.1 REC's, or the XPath 4.0 mode generated from the 4.0 grammar
    /// (plan-0046 S5). XQueryParser depends on nothing, so the mapping
    /// lives here, where the parser and the language meet.
    public var mode: Mode {
        switch self {
        case .xpath31: return .xpath
        case .xpath40: return .xpath40
        }
    }
}

/// An XPath expression compiled from its text in one language, 3.1 or 4.0
/// (plan-0051): the host's route from XPath 4.0 text to a value.
///
/// The language is chosen once, here, and everything follows from it: the
/// text is read in its grammar (`XPathLanguage.mode`), function names
/// resolve in its static context's functions (`XPathLanguage.functions`;
/// spec:xpath-40#static_context “Static Context”, "Statically known function definitions"), and the
/// expression is evaluated with it set on the environment, which selects
/// the function space and the regex dialect together
/// (`XPathEnvironment.language`). So a 4.0 expression cannot run with 3.1's
/// functions or regexes, nor a 3.1 one with 4.0's.
///
///     let e = try XPathExpression.compile("(1 to 5) -> sum(.)", language: .xpath40)
///     let r = try e.evaluate(XPathEnvironment())
///
/// XPath 3.1, the default, reads the same text as the XPath 3.1 REC does;
/// a host that runs XPath 3.1 through `XPathQuery` keeps exactly what it
/// had.
public final class XPathExpression {
    public let language: XPathLanguage
    let body: XPathIR
    let namespaces: [(String, String)]
    let defaultElementNamespace: String

    init(language: XPathLanguage, body: XPathIR, namespaces: [(String, String)], defaultElementNamespace: String) {
        self.language = language
        self.body = body
        self.namespaces = namespaces
        self.defaultElementNamespace = defaultElementNamespace
    }

    /// TEXT compiled in LANGUAGE, with NAMESPACES (prefix → URI) beside the
    /// predeclared ones and DEFAULT-ELEMENT-NAMESPACE ("" none) in its
    /// static context. A syntax or static error is the XDMError the
    /// expression raises (XPST0003, XPST0017, …); a form this evaluator does
    /// not build is XQueryNotSupported. Read on the parser's stack
    /// (XQueryReader.onParserStack), from any thread.
    public static func compile(_ text: String, language: XPathLanguage = .xpath31,
                               namespaces: [(String, String)] = [], defaultElementNamespace: String = "",
                               xml11: Bool = false) throws -> XPathExpression {
        let result: Result<XPathExpression, Error> = XQueryReader.onParserStack {
            Result {
                try XQueryModule.translatingParserErrors {
                    try compileHere(text, language: language, namespaces: namespaces,
                                    defaultElementNamespace: defaultElementNamespace, xml11: xml11)
                }
            }
        }
        return try result.get()
    }

    static func compileHere(_ text: String, language: XPathLanguage, namespaces: [(String, String)],
                            defaultElementNamespace: String, xml11: Bool) throws -> XPathExpression {
        let host = namespaces.filter { !$0.0.isEmpty }
        let (ir, _) = try XQueryReader.readHere(text, mode: language.mode, xml11: xml11)
        var statics = Statics(namespaces: host + implicitNamespaces, defaultElementNamespace: defaultElementNamespace)
        // the wire carries what evaluation needs beyond the exporter's:
        // a binding's declared type and its :over (plan-0046 S6)
        statics.marksWrittenNames = true
        let json = try statics.ir(ir)
        let module = ModuleContext(staticNamespaces: (host + implicitNamespaces).map { ($0.0, $0.1) },
                                   defaultElementNamespace: defaultElementNamespace, xml11: xml11,
                                   moduleNamespace: nil)
        module.language = language
        let body = try WireDecoder(module: module).decode(json)
        return XPathExpression(language: language, body: body, namespaces: host,
                               defaultElementNamespace: defaultElementNamespace)
    }

    /// The expression evaluated in ENV, the host's dynamic context (its
    /// variables, context item, documents, collations…), run in this
    /// expression's language: when ENV's `language` is another, it is set
    /// to this one, which selects the function space and regex dialect
    /// with it; when it is this one, ENV's function space is kept (a host's
    /// own space built on the language's).
    public func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var env = env
        if env.language != language { env.language = language }
        for (prefix, uri) in namespaces where env.staticNamespaces[prefix] == nil {
            env.staticNamespaces[prefix] = uri
        }
        if !defaultElementNamespace.isEmpty, env.staticNamespaces[""] == nil {
            env.staticNamespaces[""] = defaultElementNamespace
        }
        return try XPathEvaluator.eval(body, env)
    }
}

extension WireDecoder {
    /// XPath 4.0's bindings with what the wire carries beside the value
    /// (plan-0046 S6): each binding's declared type, read by the one reader
    /// (`declaredType': a name that is not a type is XPST0051 here, when the
    /// expression is read — plan-0135), and its `:over', `:value' and
    /// `:value-type'; built by WireTypes.bindingForm, which the test
    /// harness's decoder builds them with too.
    func bindings40(_ head: String, _ list: [JSON], _ bodyNode: JSON) throws -> XPathIR {
        var bindings: [WireBinding] = []
        for entry in list {
            guard Self.head(entry) == "binding", case let parts = Self.args(entry), parts.count >= 2,
                  let name = parts[0].string else {
                throw Self.unsupported("binding")
            }
            var b = WireBinding(name: try Self.bindingName(name), value: try decode(parts[1]))
            var i = 2
            while i + 1 < parts.count {
                let raw = parts[i + 1]
                switch Self.keyword(parts[i]) {
                case "type": b.type = try declaredType(raw)
                case "value-type": b.valueType = try declaredType(raw)
                case "over": b.over = Self.head(raw)
                case "value": b.valueName = try raw.string.map(Self.bindingName)
                default: break
                }
                i += 2
            }
            bindings.append(b)
        }
        return WireTypes.bindingForm(head, bindings, body: try decode(bodyNode))
    }
}

/// One XPath 4.0 binding as a decoder reads it off the wire (plan-0135):
/// its name, its value, its declared type, and for `for member', `for key',
/// `for value' and `for key … value …' what it ranges over and the value's
/// own name and type.
public struct WireBinding {
    public var name: String
    public var value: XPathIR
    public var type: SequenceType?
    public var over: String?
    public var valueName: String?
    public var valueType: SequenceType?

    public init(name: String, value: XPathIR, type: SequenceType? = nil, over: String? = nil,
                valueName: String? = nil, valueType: SequenceType? = nil) {
        self.name = name; self.value = value; self.type = type
        self.over = over; self.valueName = valueName; self.valueType = valueType
    }
}

/// The one reader of a wire sequence type, and the one builder of XPath 4.0's
/// binding forms, for every decoder of the wire (plan-0135): WireDecoder's,
/// and the test harness's (Tests/XPathTests/QT3Bridge.swift), which read the
/// type rule twice until plan-0135 and the qt4 run with a copy of the
/// binding forms.
public enum WireTypes {
    /// NODE, a wire `(:seq-type …)' as JSONSerialization reads it, read in
    /// LANGUAGE as WireDecoder reads one: a name that is no type in scope is
    /// carried as .staticallyInvalid, which a declaration refuses
    /// (declaredType) and an `instance of' raises when evaluated.
    public static func sequenceType(_ node: Any, language: XPathLanguage) throws -> SequenceType {
        try decoder(language).sequenceType(JSON(foundation: node))
    }

    /// NODE as a DECLARED type (a binding's, a parameter's): its names must
    /// be types, XPST0051 now.
    public static func declaredType(_ node: Any, language: XPathLanguage) throws -> SequenceType? {
        try decoder(language).declaredType(JSON(foundation: node))
    }

    /// NODE, a wire `(:atomic-type …)', as an item type: the type-name rule.
    public static func atomicItemType(_ node: Any, language: XPathLanguage) throws -> SequenceType.ItemType {
        try decoder(language).atomicItemType(JSON(foundation: node))
    }

    /// NODE, a cast's target as an item type before a cast's own rule: in
    /// LANGUAGE 4.0 a choice, an enumeration, a record type, an array or map
    /// test; else an atomic type.
    public static func castItemType(_ node: Any, language: XPathLanguage) throws -> SequenceType.ItemType {
        try decoder(language).castItemType(JSON(foundation: node))
    }

    /// `(:jnode-type key type)'s two parts.
    public static func jnodeTypeParts(_ arguments: [Any]) throws -> (JNodeKey, SequenceType?) {
        try decoder(.xpath40).jnodeTypeParts(arguments.map { JSON(foundation: $0) })
    }

    private static func decoder(_ language: XPathLanguage) -> WireDecoder {
        let module = ModuleContext(staticNamespaces: [], defaultElementNamespace: "", xml11: false,
                                   moduleNamespace: nil)
        module.language = language
        return WireDecoder(module: module)
    }

    /// XPath 4.0's for, let, some and every over BINDINGS, in the IR the
    /// evaluator has: each binding's declared type carried by the binding
    /// itself (XPathIR.Binding.type), which the engine applies — a let's to
    /// its whole value, a for's, some's or every's to each item (XPath 4.0
    /// spec:xpath-40#id-flwor-expressions “For and Let Expressions”, spec:xpath-40#id-quantified-expressions “Quantified Expressions”: "converted to the declared type by applying the coercion
    /// rules"). Until plan-0135 the value went through a call of
    /// `(fn($x as T) { $x })', and a type the decoder could not read was
    /// dropped. `for member $m in A' ("The value of the binding collection
    /// must be a sequence of zero or more arrays … with the range variable
    /// bound to that member"), `for key $k in M', `for value $v in M', `for
    /// key $k value $v in M' over the entries of each map — written over
    /// array:size, array:get, map:keys and map:get, nested in binding order.
    ///
    /// NOT DECIDED (plan-0100 Q2): a binding declared a map, array or
    /// function test is read — an unknown name inside is XPST0051 — and NOT
    /// coerced, as before this plan; whether XPath 4.0's typed let and for
    /// coerce over those types is David's question.
    public static func bindingForm(_ head: String, _ bindings: [WireBinding], body: XPathIR) -> XPathIR {
        func applied(_ t: SequenceType?) -> SequenceType? {
            guard let t else { return nil }
            switch t.itemType {
            case .map, .array, .function: return nil
            default: return t
            }
        }
        func call(_ ns: String, _ local: String, _ args: [XPathIR]) -> XPathIR {
            .functionCall(FunctionSpace.builtins.resolve(namespace: ns, localName: local, arity: args.count)!, arguments: args)
        }
        if head == "let" {
            return .let(bindings.map { XPathIR.Binding(name: $0.name, value: $0.value, type: applied($0.type)) }, body)
        }
        var out = body
        for (n, b) in bindings.enumerated().reversed() {
            guard let over = b.over, head == "for" else {
                let binding = XPathIR.Binding(name: b.name, value: b.value, type: applied(b.type))
                switch head {
                case "for": out = .for([binding], out)
                case "some": out = .some([binding], out)
                default: out = .every([binding], out)
                }
                continue
            }
            let collection = "Q{urn:cl-xml-vocabularies:implicit}collection\(n)"
            let position = "Q{urn:cl-xml-vocabularies:implicit}position\(n)"
            let key = "Q{urn:cl-xml-vocabularies:implicit}key\(n)"
            let arrayNS = MapArrayLibrary.arrayNamespace, mapNS = MapArrayLibrary.mapNamespace
            switch over {
            case "members":
                let member = call(arrayNS, "get", [.variable(collection), .variable(position)])
                out = .for([XPathIR.Binding(name: collection, value: b.value)],
                           .for([XPathIR.Binding(name: position, value: .range(.integer(1), call(arrayNS, "size", [.variable(collection)])))],
                                .let([XPathIR.Binding(name: b.name, value: member, type: applied(b.type))], out)))
            case "keys":
                out = .for([XPathIR.Binding(name: collection, value: b.value)],
                           .for([XPathIR.Binding(name: b.name, value: call(mapNS, "keys", [.variable(collection)]),
                                                 type: applied(b.type))], out))
            default:
                // "values" binds the value only; "entries" the key and the value
                let valueName = over == "values" ? b.name : (b.valueName ?? b.name)
                let valueType = over == "values" ? b.type : b.valueType
                let keyName = over == "values" ? key : b.name
                let value = call(mapNS, "get", [.variable(collection), .variable(keyName)])
                let keys = call(mapNS, "keys", [.variable(collection)])
                out = .for([XPathIR.Binding(name: collection, value: b.value)],
                           .for([XPathIR.Binding(name: keyName, value: keys, type: over == "values" ? nil : applied(b.type))],
                                .let([XPathIR.Binding(name: valueName, value: value, type: applied(valueType))], out)))
            }
        }
        return out
    }
}

/// spec:xpath-40#id-map-constructors “Map Constructors” with a keyless entry (plan-0051): "A
/// single instance of ExprSingle without colon is evaluated to a sequence.
/// Each item in the sequence must be a map … A type error is raised
/// [err:XPTY0004] if any item after conversion is not a map. Each contained
/// MapConstructorEntry thus delivers zero or more maps, and the result of the
/// map constructor is a new map obtained by merging these component maps, in
/// order"; "If two or more entries have the same key value then a dynamic
/// error is raised [err:XQDY0137]". A keyed entry: "A type error is raised
/// [err:XPTY0004] if the result of the first expression (after atomization) is
/// not a single atomic item." Built only when an entry is keyless; a map
/// constructor whose entries all have keys stays XPathIR's own.
final class MapConstructor40: XPathExtensionExpression {
    /// A keyed entry (key, value), or a keyless one (nil, expression).
    let entries: [(key: XPathIR?, value: XPathIR)]

    init(_ entries: [(key: XPathIR?, value: XPathIR)]) { self.entries = entries }

    var name: String { "map-constructor-40" }
    var children: [XPathIR] { entries.flatMap { [$0.key, $0.value].compactMap { $0 } } }
    var freeVariables: Set<String> { children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) } }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var result = XDMMap()
        func add(_ key: AtomicValue, _ value: XDMSequence) throws {
            guard !result.contains(key) else {
                throw XDMError(.XQDY0137, "two entries of a map constructor have the same key \(Item.atomic(key).stringValue)")
            }
            result = result.put(key, value)
        }
        for entry in entries {
            if let keyIR = entry.key {
                let key = try XPathEvaluator.eval(keyIR, env).atomized()
                guard key.count == 1 else { throw XDMError(.XPTY0004, "a map key is not a single atomic item") }
                try add(key[0], try XPathEvaluator.eval(entry.value, env))
            } else {
                // spec:xpath-40#id-map-constructors “Map Constructors”: "Each item in the sequence must be a
                // map, or a JNode that is converted to maps as follows: If a
                // JNode has a ·jkey·, it is replaced by a single-entry map,
                // using its ·jkey· and ·jvalue· properties. Otherwise, it is
                // replaced by its ·jvalue·, which must be a sequence of maps"
                // (plan-0053)
                let items = try XPathEvaluator.eval(entry.value, env).flatMap { item -> XDMSequence in
                    guard case .jnode(let j) = item else { return [item] }
                    if let key = j.key { return [.map(XDMMap([(key, j.value)]))] }
                    return j.value
                }
                for item in items {
                    guard case .map(let m) = item else {
                        throw XDMError(.XPTY0004, "a keyless entry of a map constructor is not a map")
                    }
                    for (k, v) in m.entries { try add(k.value, v) }
                }
            }
        }
        return [.map(result)]
    }
}

extension JSON {
    /// A wire node as Foundation's JSONSerialization reads it (the test
    /// harness's form; plan-0135, WireTypes), as the parser's own JSON: a
    /// dictionary's members in key order — every reader of the wire asks by
    /// key — and a number by its decimal text.
    init(foundation value: Any) {
        switch value {
        case let s as String:
            self = .string(s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else {
                self = .number(n.stringValue)
            }
        case let a as [Any]:
            self = .array(a.map { JSON(foundation: $0) })
        case let d as [String: Any]:
            self = .object(d.keys.sorted().map { ($0, JSON(foundation: d[$0]!)) })
        default:
            self = .null
        }
    }
}
