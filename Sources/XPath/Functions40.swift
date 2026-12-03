import Foundation
import XDM

/// XPath 4.0's function library (plan-0046 S6): the functions F&O 4.0 adds
/// and the arities it adds to 3.1's, each with the sentence of the F&O 4.0
/// draft (13 October 2026) it implements. They live in a space of their own,
/// `builtins40` — the 3.1 built-ins extended with these rows, which answer
/// first for their name and arity — so a 3.1 host, and every 3.1 run, sees
/// exactly what it saw before (a 3.1 case that expects XPST0017 for a 4.0
/// function keeps it).
extension FunctionSpace {
    public static let builtins40: FunctionSpace = {
        var builder = Builder(extending: .builtins)
        // the F&O 4.0-only rows of the emitted table, which the 3.1 space
        // hides (plan-0065 S4)
        builder.showLanguage40()
        for row in Functions40.allRows {
            do {
                // its arguments converted by F&O 4.0's declared signature, a
                // callback held to its declared function type among them
                // (plan-0133, below; plan-0100 S4's door until then)
                try builder.registerLanguage40(namespace: row.namespace, localName: row.localName,
                                               arity: row.arity, row.implementation)
            } catch {
                preconditionFailure("XPath 4.0 function \(row.localName): \(error)")
            }
        }
        // F&O 4.0's signatures for the F&O 3.1 functions it keeps (plan-0053
        // S5): a 3.1 row whose arguments its 3.1 signature converts gets a
        // 4.0 row with the same body and F&O 4.0's declared parameter types
        // ("$collation as xs:string? (:default-on-empty:)", "$positions as
        // xs:integer*", …), where every one of them is a type the sequence-
        // type parser reads; a function 4.0 already redefines keeps its row.
        // And since plan-0094 S1 the signature a function test reads under
        // 4.0 is F&O 4.0's (declared40), as the CL engine's (cl plan-0085
        // S3, plan-0087 S2), or none: the 750c870b export gives 123 more 3.1
        // rows their F&O 3.1 signature, and `$collation as xs:string' would
        // answer `contains(collation := ?) instance of function(…,
        // xs:string?) as …' false (qt4 Keywords-fn-contains-1 and fifteen
        // more), where the row answered by arity before
        let redefined = Set(Functions40.allRows.map { "\($0.namespace) \($0.localName)" })
        let base = FunctionSpace.builtins
        for (index, name) in base.namesColumn.enumerated() {
            guard name.namespaceURI == fnNamespace, !redefined.contains("\(name.namespaceURI) \(name.localName)"),
                  case .fixed(let arity) = base.aritiesColumn[index] else { continue }
            let declared = Functions40.declared40(name.localName, arity: arity)
            if case .declared(let signature) = declared { builder.declare40(index, signature) }
            guard case .arguments(let old) = base.policiesColumn[index],
                  let body = base.implementationsColumn[index],
                  let new = Functions40.signature40(name.localName, arity: arity, result: old.result),
                  new.parameters != old.parameters else { continue }
            do {
                try builder.registerLanguage40(namespace: name.namespaceURI, localName: name.localName,
                                               arity: arity, arguments: new,
                                               declared: builder.declaredSignature(index), body)
            } catch {
                preconditionFailure("XPath 4.0 signature for \(name.localName)#\(arity): \(error)")
            }
        }
        // And since plan-0122 S2 (plan-0115 Q2) the map: and array: 3.1 rows
        // 4.0 keeps, by the same rule (a name 4.0 redefines keeps its row): 25
        // rows, each .raw in 3.1 (its body checks by hand), get a 4.0 row with
        // the same body, its arguments converted to F&O 4.0's declared types
        // and declared as F&O 4.0 declares it, both read from the export's
        // index, which declared40 and the door read (the sequence-type parser
        // signature40 reads with does not read `fn($member as …)'). The CL
        // engine converts them so: array:subarray([1,2,3],
        // xs:untypedAtomic('2')) is [2, 3], array:sort(['b','a'], 1) XPTY0004.
        // A function-typed parameter is coerced to its declared type with the
        // rest (plan-0133; held to a door, keptMapArrayRow, until then).
        // And since plan-0128 (plan-0122 Q1) array:fold-left, fold-right and
        // for-each-pair take a 4.0 body there (Functions40.keptBodies40),
        // which calls the callback as the 4.0 rows do: a lower arity given
        // its arguments' prefix, for-each-pair's $pos passed
        for (index, name) in base.namesColumn.enumerated() {
            guard let prefix = Functions40.doorPrefixes[name.namespaceURI], prefix != "fn",
                  !redefined.contains("\(name.namespaceURI) \(name.localName)"),
                  case .fixed(let arity) = base.aritiesColumn[index],
                  let body = base.implementationsColumn[index],
                  let declared = Functions40.fo40Signature(prefix, name.localName, arity: arity)
            else { continue }
            builder.declare40(index, declared)
            do {
                try builder.registerLanguage40(namespace: name.namespaceURI, localName: name.localName,
                                               arity: arity, arguments: declared, declared: declared,
                                               Functions40.keptBodies40["\(prefix):\(name.localName)#\(arity)"] ?? body)
            } catch {
                preconditionFailure("XPath 4.0 signature for \(prefix):\(name.localName)#\(arity): \(error)")
            }
        }
        // plan-0133: every row of the space in a namespace F&O 4.0 declares
        // functions in converts its arguments by F&O 4.0's declared signature
        // (declaredArguments40) — the 4.0 rows, which took their arguments as
        // evaluated (each body converting by hand, a callback held to its
        // declared type by a door, plan-0100 S4 and plan-0122 S2), and the 3.1
        // rows 4.0 reaches as they are (map:get#2 and array:get#2, which
        // plan-0129 left .raw, the math: and xs: rows). A row F&O 4.0 does not
        // declare keeps the 3.1 declaration it has.
        let space = builder.build()
        for index in 0..<space.count {
            let name = space.namesColumn[index]
            guard let prefix = Functions40.declaredPrefixes[name.namespaceURI] else { continue }
            switch space.aritiesColumn[index] {
            case .fixed(let arity):
                if let declared = Functions40.declaredArguments40(prefix, name.localName, arity: arity) {
                    builder.convertArguments(index, .arguments(declared))
                }
            case .variadic:
                if let rule = FunctionSignaturesFO40.variadic["\(prefix):\(name.localName)"] {
                    builder.convertArguments(index, .variadicArguments(rule))
                }
            }
        }
        return builder.build()
    }()

    /// Is ID one of XPath 4.0's rows (not a 3.1 built-in)?
    public func isLanguage40(_ id: FunctionID) -> Bool {
        tier(of: id) == .host && FunctionSpace.reservedNamespaces.contains(name(of: id).namespaceURI)
    }
}

enum Functions40 {
    /// Every row builtins40 registers, in registration order.
    static var allRows: [Row] {
        rows + sequenceRows + moreRows + mapRows + arrayRows + positionalRows + deepEqualRows
            + dateRows + elementMapRows + uriRows + csvRows + smallRows + regexRows + pathRows
            + jnodeRows + minMaxRows + unparsedTextRows + schemaTypeRows + updateRows
    }

    /// F&O 4.0's declared signature of the fn: function LOCAL at ARITY,
    /// its parameter types parsed by the sequence-type parser, or nil when
    /// F&O 4.0 states none at that arity or one of its types does not parse
    /// (plan-0053 S5). RESULT is carried over: an `.arguments' policy does
    /// not check it.
    static func signature40(_ local: String, arity: Int, result: SequenceType) -> FunctionSignature? {
        guard let s = FunctionSignatures40.all.first(where: { s in
            // not the notation section's template, `function-name($parameter-name
            // as parameter-type)'
            s.namespace == fnNamespace && s.localName == local && s.parameters.count >= arity
                && !s.parameters.contains { $0.name == "parameter-name" }
                && (s.parameters.firstIndex { $0.defaultValue != nil } ?? s.parameters.count) <= arity
        }) else { return nil }
        let types = s.parameters.prefix(arity).map { p in
            try? XPathParser.parseSequenceType(p.type, namespaces: ["xs": "http://www.w3.org/2001/XMLSchema"],
                                               functions: FunctionSpace.builtins)
        }
        guard types.allSatisfy({ $0 != nil }) else { return nil }
        let parameters = types.map { $0! }
        guard !parameters.contains(where: { if case .staticallyInvalid = $0.itemType { return true }; return false })
        else { return nil }
        return FunctionSignature(parameters: parameters, result: result)
    }

    /// What a function test reads under 4.0 for an fn: function at an
    /// arity (plan-0094 S1).
    enum Declared40 {
        /// F&O 4.0 declares none at that arity: the 3.1 row's signature stands.
        case notDeclared
        /// F&O 4.0's declared parameter and result types, or nil — the arity
        /// alone — when one of them is a type SequenceType has no case for (a
        /// record type's name), never F&O 3.1's in its place.
        case declared(FunctionSignature?)
    }

    /// F&O 4.0's declared signature of PREFIX:LOCAL at ARITY from the CL
    /// export's index (FunctionSignaturesFO40), with each parameter and the
    /// result the draft declares xnode() read as .xnode. The frozen index
    /// renders xnode() as .node(nil), which under 4.0 is also .gnode (emitter
    /// version 5), so it cannot tell them apart; the draft's own text
    /// (FunctionSignatures40, read by declaredType) can. Since cl plan-0355
    /// (decision 580): until then fn:idref#2 was no instance of
    /// `function(xs:string*, xnode()) as xnode()*' (qt4tests
    /// Keywords-fn-idref-1) and fn:name#1 one of `function(node()?) as
    /// xs:string'.
    static func fo40Signature(_ prefix: String, _ local: String, arity: Int) -> FunctionSignature? {
        guard let s = FunctionSignaturesFO40.signature("\(prefix):\(local)", arity: arity) else { return nil }
        guard let namespace = declaredPrefixes.first(where: { $0.value == prefix })?.key,
              let text = FunctionSignatures40.all.first(where: { t in
                  t.namespace == namespace && t.localName == local && t.parameters.count >= arity
                      && (t.parameters.firstIndex { $0.defaultValue != nil } ?? t.parameters.count) <= arity
              }),
              text.returns.contains("xnode()") || text.parameters.prefix(arity).contains(where: { $0.type.contains("xnode()") })
        else { return s }
        func read(_ declared: SequenceType, _ written: String) -> SequenceType {
            guard written.contains("xnode()"), declaredType(written) == xnodeRead(declared) else { return declared }
            return xnodeRead(declared)
        }
        return FunctionSignature(parameters: zip(s.parameters, text.parameters.prefix(arity)).map { read($0, $1.type) },
                                 result: read(s.result, text.returns))
    }

    /// Since plan-0109 S3 (cl plan-0096 Q4) read from the CL export's F&O 4.0
    /// index, FunctionSignaturesFO40, as cl plan-0105 left it: a key in
    /// `table' (or its variadic rule, fn:concat) the declared types; a key in
    /// `leftOut' declared with a type no case renders (a choice, a record, an
    /// enumeration, a JNode, a GNode), the arity alone; a key in neither not
    /// declared. Measured against this port's own reading of the draft
    /// (FunctionSignatures40 through declaredType): agreeing on every one of
    /// the 296 rows both read, and over the qt4 universe won 0 lost 0.
    static func declared40(_ local: String, arity: Int) -> Declared40 {
        if let s = fo40Signature("fn", local, arity: arity) { return .declared(s) }
        if FunctionSignaturesFO40.leftOut["fn:\(local)#\(arity)"] != nil { return .declared(nil) }
        return .notDeclared
    }

    /// An F&O 4.0 declared type as the sequence-type parser reads it, with
    /// the 4.0 spellings it does not: `xnode()', the node kinds of XDM 3.1
    /// (spec:xpath-40#id-generalized-node-types “Generalized Node Types”, `node() is equivalent to the choice type jnode()
    /// | xnode()'), read as .xnode (as node() until cl plan-0355); a function
    /// type `fn(…)' with its parameters named, `fn($item as item()) as
    /// xs:boolean' (spec:xpath-40#id-function-test “Function Types”), as
    /// `function(item()) as xs:boolean'; and a choice `(A | B)?' of item
    /// types (spec:xpath-40#id-choice-item-types “Choice Item Types”), or one item type parenthesised, `(fn(…) as R)?'. Nil
    /// for anything else it does not read, a name the
    /// spine does not know included (requireKnownType), and for the empty
    /// return type tools/fo40-signatures.py writes for a prototype with no
    /// parameters.
    static func declaredType(_ text: String) -> SequenceType? {
        let type = declaredTypeReadAsNode(text)
        // since cl plan-0355 (decision 580) a text whose only node() is an
        // xnode() reads it back as .xnode — an XNode of any kind and no
        // JNode — not node(), which under 4.0 is a GNode; no F&O 4.0 type
        // text names both
        guard text.contains("xnode()"),
              text.replacingOccurrences(of: "xnode()", with: "").range(of: #"(?<![A-Za-z0-9_.-])node\(\)"#, options: .regularExpression) == nil
        else { return type }
        return type.map(xnodeRead)
    }

    /// TYPE with each node() — what declaredTypeReadAsNode read an xnode() as
    /// — the XNode type .xnode, at any depth.
    static func xnodeRead(_ type: SequenceType) -> SequenceType {
        func item(_ t: SequenceType.ItemType) -> SequenceType.ItemType {
            switch t {
            case .node(nil): return .xnode
            case .choice(let alternatives): return .choice(alternatives.map(item))
            case .function(.typed(let parameters, let result)):
                return .function(.typed(parameters: parameters.map(xnodeRead), result: xnodeRead(result)))
            case .array(let member?): return .array(xnodeRead(member))
            case .map(let key, let value?): return .map(key: key, value: xnodeRead(value))
            case .mapKeyed(let key, let value): return .mapKeyed(key: item(key), value: xnodeRead(value))
            case .record(let fields?):
                return .record(fields.map { SequenceType.RecordField(name: $0.name, type: xnodeRead($0.type)) })
            default: return t
            }
        }
        return SequenceType(item(type.itemType), type.occurrence)
    }

    /// The reading declaredType makes of TEXT with an xnode() read as node().
    private static func declaredTypeReadAsNode(_ text: String) -> SequenceType? {
        var text = text.replacingOccurrences(of: "xnode()", with: "node()")
        // spec:xpath-40#node-types “Node Types”: `document-node(N)' is document-node(element(N))
        // (csv-to-xml's `document-node(fn:csv)?'); the 3.1 parser reads a name
        // only inside element(…), and skipped this one (plan-0109 S2, cl
        // plan-0105 Q3). A wildcard, `(*:html)' or `(fn:*)', stays the bare kind.
        if let document = try? NSRegularExpression(
            pattern: #"document-node\(\s*((?:Q\{[^}]*\})?[A-Za-z_][A-Za-z0-9_.-]*(?::[A-Za-z_][A-Za-z0-9_.-]*)?)\s*\)"#) {
            text = document.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                     withTemplate: "document-node(element($1))")
        }
        if let named = try? NSRegularExpression(pattern: #"\$[A-Za-z_][A-Za-z0-9_.-]*\s+as\s+"#) {
            text = named.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        if let fn = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_:.-])fn\("#) {
            text = fn.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "function(")
        }
        func parse(_ t: String) -> SequenceType? {
            guard let type = try? XPathParser.parseSequenceType(t, namespaces: declaredTypeNamespaces,
                                                                functions: FunctionSpace.builtins),
                  (try? type.requireKnownType()) != nil else { return nil }
            if case .staticallyInvalid = type.itemType { return nil }
            return type
        }
        if text.hasPrefix("("), let close = text.lastIndex(of: ")") {
            let suffix = text[text.index(after: close)...]
            let occurrence: SequenceType.Occurrence? = ["": .one, "?": .optional, "*": .zeroOrMore, "+": .oneOrMore][String(suffix)]
            var depth = 0, parts: [String] = [], current = ""
            for c in text[text.index(after: text.startIndex)..<close] {
                if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                if c == "|" && depth == 0 { parts.append(current); current = "" } else { current.append(c) }
            }
            parts.append(current)
            guard let occurrence else { return parse(text) }
            // one alternative: a parenthesised item type, `(fn(…) as R)?'
            // (fn:every's, fn:sort#3's $predicate and $key: plan-0100 S4; the
            // nine rows plan-0100 S2 found the export's index read and this
            // reader did not)
            if parts.count == 1 {
                guard let inner = parse(parts[0].trimmingCharacters(in: .whitespaces)), inner.occurrence == .one
                else { return nil }
                return SequenceType(inner.itemType, occurrence)
            }
            let alternatives = parts.compactMap { parse($0.trimmingCharacters(in: .whitespaces)) }
            guard alternatives.count == parts.count, alternatives.allSatisfy({ $0.occurrence == .one }) else { return nil }
            return SequenceType(.choice(alternatives.map(\.itemType)), occurrence)
        }
        return parse(text)
    }

    /// The prefixes F&O 4.0's declared types are written with.
    static let declaredTypeNamespaces: [String: String] = [
        "xs": "http://www.w3.org/2001/XMLSchema", "fn": fnNamespace,
        "map": "http://www.w3.org/2005/xpath-functions/map",
        "array": "http://www.w3.org/2005/xpath-functions/array",
        // fn:serialize#2's `element(output:serialization-parameters)' (plan-0133)
        "output": "http://www.w3.org/2010/xslt-xquery-serialization",
    ]

    struct Row {
        let namespace: String
        let localName: String
        let arity: FunctionSpace.Arity
        let implementation: FunctionImplementation
    }

    static func fn(_ local: String, _ arity: Int, _ body: @escaping FunctionImplementation) -> [Row] {
        [Row(namespace: fnNamespace, localName: local, arity: .fixed(arity), implementation: body)]
    }

    /// A codepoint the environment's XML version permits — the repertoire
    /// fn:codepoints-to-string accepts (PERMITTED-CODEPOINT-P).
    static func permitted(_ code: Int, _ env: XPathEnvironment) -> Bool {
        ((0x1...0xD7FF).contains(code) || (0xE000...0xFFFD).contains(code) || (0x10000...0x10FFFF).contains(code))
            && (env.xmlVersion != "1.0" || code >= 0x20 || code == 0x9 || code == 0xA || code == 0xD)
    }

    static let rows: [Row] = [
        // spec:fn-40#func-char “fn:char”: "The supplied value of $value must be one
        // of the following: A Unicode codepoint, supplied as an integer. …
        // An HTML5 character reference name … A backslash-escape sequence
        // from the set \n …, \r …, \t …, \b …, or \f …"; "A dynamic error
        // is raised [err:FOCH0005] if $value is not a valid representation of
        // a permitted character or sequence of permitted characters." The
        // draft of 28 October 2026 (cl plan-0080) declares (xs:string |
        // xs:integer) and adds: "This includes the case where $value is an
        // integer that is zero or negative" — FOCH0005, where 13 October's
        // xs:positiveInteger made it XPTY0004 (plan-0082 S3).
        fn("char", 1) { args, env in
            guard args[0].count == 1, case .atomic(let atom) = args[0][0] else {
                throw XDMError(.XPTY0004, "fn:char: $value is (xs:string | xs:integer)")
            }
            switch atom.primitive {
            case .number(.integer(let n)):
                guard let code = n.intValue, code >= 1, permitted(code, env),
                      let scalar = Unicode.Scalar(UInt32(code)) else {
                    throw XDMError(ErrorCode("FOCH0005"), "fn:char: \(n) is not a permitted character")
                }
                return [.atomic(.string(String(scalar)))]
            case .string(let s), .untypedAtomic(let s), .anyURI(let s):
                let escapes: [String: UInt32] = ["\\n": 10, "\\r": 13, "\\t": 9, "\\b": 8, "\\f": 12]
                guard let codes = escapes[s].map({ [$0] }) ?? HTML5CharacterReferences.table[s] else {
                    throw XDMError(ErrorCode("FOCH0005"), "fn:char: \"\(s)\" is not a character reference name")
                }
                var out = String.UnicodeScalarView()
                for c in codes {
                    guard permitted(Int(c), env), let scalar = Unicode.Scalar(c) else {
                        throw XDMError(ErrorCode("FOCH0005"), "fn:char: \"\(s)\" names a character that is not permitted")
                    }
                    out.append(scalar)
                }
                return [.atomic(.string(String(out)))]
            default:
                throw XDMError(.XPTY0004, "fn:char: $value is (xs:string | xs:positiveInteger)")
            }
        },
        // spec:fn-40#func-graphemes “fn:graphemes”: "Each string in the sequence contains
        // one or more characters that collectively constitute a single
        // extended grapheme cluster, as defined by [UAX #29]. If $value is a
        // zero-length string or the empty sequence, the function returns the
        // empty sequence." A Swift Character IS an extended grapheme cluster.
        fn("graphemes", 1) { args, _ in
            FunctionLibrary.stringOrEmpty(args[0]).map { .atomic(.string(String($0))) }
        },
    ].flatMap { $0 }
}

extension FunctionSignatures40 {
    /// The F&O 4.0 signature of a function, the one with the most parameters
    /// where the draft states two (fn:function-name, array:get), or nil.
    static func signature(_ namespace: String, _ localName: String) -> Signature? {
        all.filter { $0.namespace == namespace && $0.localName == localName }
            .max { $0.parameters.count < $1.parameters.count }
    }

    /// A static call's arguments bound to its function's parameters (XPath
    /// 4.0 spec:xpath-40#id-eval-static-function-call “Evaluating Static Function Calls”, plan-0046 S6): the
    /// POSITIONAL arguments in order, then each keyword argument "matched to
    /// parameters (whether required or optional) in FD by comparing the
    /// keyword used in FC with the parameter name declared in FD"; "Each
    /// keyword must match the name of a declared parameter [err:XPST0017],
    /// and this must be one that has not already been matched to a positional
    /// argument"; "If any required parameter has not been matched to any
    /// argument in FC … [err:XPST0017] If any optional parameter has not been
    /// matched …, then the parameter is matched to the default value
    /// expression for that parameter in FD" — evaluated "in the dynamic
    /// context of the function call", so its IR stands in the call. An
    /// optional parameter AFTER the last one supplied is left off, so the
    /// call keeps the arity it was written with and a 3.1 implementation of
    /// that arity still answers it. Nil when the function has no F&O 4.0
    /// signature (the call is left as written).
    package static func bind(namespace: String, localName: String, positional: [XPathIR],
                            keywords: [(String, XPathIR)],
                            resolve: (String, String, Int) throws -> FunctionID) throws -> [XPathIR]? {
        // positional arguments alone leave no gap to fill: the call stands
        guard !keywords.isEmpty else { return nil }
        guard let sig = signature(namespace, localName) else {
            throw XDMError(.XPST0017, "Q{\(namespace)}\(localName) takes no keyword arguments here")
        }
        let params = sig.parameters
        let name = "Q{\(namespace)}\(localName)"
        guard positional.count + keywords.count <= params.count else {
            throw XDMError(.XPST0017, "\(name) has \(params.count) parameters; the call supplies \(positional.count + keywords.count)")
        }
        var bound = [XPathIR?](repeating: nil, count: params.count)
        for (i, a) in positional.enumerated() { bound[i] = a }
        for (keyword, value) in keywords {
            guard let i = params.firstIndex(where: { $0.name == keyword }) else {
                throw XDMError(.XPST0017, "\(name) has no parameter $\(keyword)")
            }
            guard bound[i] == nil else {
                throw XDMError(.XPST0017, "\(name)'s parameter $\(keyword) is supplied twice")
            }
            bound[i] = value
        }
        let last = bound.lastIndex { $0 != nil } ?? -1
        var out: [XPathIR] = []
        for i in 0..<params.count {
            if let b = bound[i] {
                out.append(b)
            } else if let text = params[i].defaultValue {
                guard i < last else { break }
                out.append(try defaultIR(text, resolve))
            } else {
                throw XDMError(.XPST0017, "\(name)'s required parameter $\(params[i].name) is not supplied")
            }
        }
        return out
    }

    /// The IR of a default value expression as the draft writes it: the
    /// closed set its signatures use (`.', `()', `{}', a numeric or string
    /// literal, fn:default-collation(), fn:implicit-timezone(), fn:string(.),
    /// and the function references fn:data#1, fn:deep-equal#2,
    /// fn:identity#1, fn:boolean#1).
    static func defaultIR(_ text: String, _ resolve: (String, String, Int) throws -> FunctionID) throws -> XPathIR {
        switch text {
        case ".": return .contextItem
        case "()": return .emptySequence
        case "{}": return .mapConstructor([])
        case "fn:default-collation()": return .functionCall(try resolve(fnNamespace, "default-collation", 0), arguments: [])
        case "fn:implicit-timezone()": return .functionCall(try resolve(fnNamespace, "implicit-timezone", 0), arguments: [])
        case "fn:string(.)": return .functionCall(try resolve(fnNamespace, "string", 1), arguments: [.contextItem])
        default: break
        }
        if text.hasPrefix("fn:"), let hash = text.firstIndex(of: "#"), let arity = Int(text[text.index(after: hash)...]) {
            let local = String(text[text.index(text.startIndex, offsetBy: 3)..<hash])
            return .namedFunctionRef(try resolve(fnNamespace, local, arity), arity: arity)
        }
        if let n = Int64(text) { return .integer(n) }
        if text.count >= 2, let q = text.first, q == "\"" || q == "'", text.last == q {
            return .literal(String(text.dropFirst().dropLast()))
        }
        throw XDMError(.XPST0017, "the default value \(text) is not one this processor reads")
    }
}

// MARK: - F&O 4.0 sequences and higher-order functions

extension Functions40 {
    /// One row per arity of MIN...MAX, sharing BODY (an omitted optional
    /// argument is a shorter argument list).
    static func fn(_ local: String, _ arities: ClosedRange<Int>, _ body: @escaping FunctionImplementation) -> [Row] {
        arities.map { Row(namespace: fnNamespace, localName: local, arity: .fixed($0), implementation: body) }
    }

    /// An xs:integer argument as an Int (nil for the empty sequence).
    static func integer(_ s: XDMSequence, _ who: String) throws -> Int? {
        guard let atom = try s.singletonAtomic() else { return nil }
        switch atom.primitive {
        case .number(.integer(let n)):
            guard let i = n.intValue else { throw XDMError(ErrorCode("FOAR0002"), "\(who): \(n) is too large") }
            return i
        case .untypedAtomic(let text):
            guard let i = Int(text.xmlWhitespaceTrimmed) else { throw XDMError(.FORG0001, "\(who): \"\(text)\" is not an integer") }
            return i
        default:
            throw XDMError(.XPTY0004, "\(who): an xs:integer is required")
        }
    }

    /// A callback called with the first `arity' of ARGS: XPath 4.0's
    /// function coercion lets a function of LOWER arity stand where more
    /// arguments are supplied ("the supplied function … is wrapped in a
    /// function that discards the additional arguments", spec:xpath-40#id-function-coercion “Function Coercion” Function
    /// Coercion); a function needing more is XPTY0004. ARGS as they are when
    /// the arity is theirs (no copy: plan-0128 S2, +5% on a fold of 100,000
    /// members with one).
    static func call(_ f: XDMFunction, _ args: [XDMSequence], _ who: String) throws -> XDMSequence {
        guard f.arity <= args.count else {
            throw XDMError(.XPTY0004, "\(who): the function takes \(f.arity) arguments, at most \(args.count) are supplied")
        }
        return try f.invoke(f.arity == args.count ? args : Array(args.prefix(f.arity)))
    }

    /// A predicate callback's answer, `xs:boolean?': () is false.
    static func verdict(_ f: XDMFunction, _ args: [XDMSequence], _ who: String) throws -> Bool {
        let v = try call(f, args, who)
        if v.isEmpty { return false }
        guard let b = try FunctionLibrary.booleanVerdict(v) else {
            throw XDMError(.XPTY0004, "\(who): the predicate must return xs:boolean?")
        }
        return b
    }

    static func function(_ s: XDMSequence, _ who: String) throws -> XDMFunction? {
        s.isEmpty ? nil : try FunctionLibrary.requireFunction(s, who)
    }

    static func integerItem(_ i: Int) -> Item { .atomic(.number(.integer(BigInt(i)))) }

    /// fn:slice's algebra (spec:fn-40#func-slice “fn:slice”), shared with array:slice:
    /// "$S … $E … $STEP" resolved, a negative step defined on the reversed
    /// input with all three negated.
    static func slice<T>(_ items: [T], _ start: Int?, _ end: Int?, _ step: Int?) -> [T] {
        let n = items.count
        guard n > 0 else { return [] }
        let start = start ?? 0, end = end ?? 0, step = step ?? 0
        let s = start == 0 && step < 0 ? n : start == 0 ? 1 : start < 0 ? n + start + 1 : start
        let e = end == 0 && step < 0 ? 1 : end == 0 ? n : end < 0 ? n + end + 1 : end
        let st = step == 0 ? (e >= s ? 1 : -1) : step
        // -s and -e cannot overflow (each is at least Int.min + 2); -st can,
        // and a step of Int.min takes what Int.max does, the first item
        // alone (cl plan-0333)
        if st < 0 { return slice(Array(items.reversed()), -s, -e, st == Int.min ? Int.max : -st) }
        var out: [T] = []
        for (i, item) in items.enumerated() {
            let pos = i + 1
            if pos >= s && pos <= e && (pos - s) % st == 0 { out.append(item) }
        }
        return out
    }

    /// fn:deep-equal of two items, each a one-item sequence.
    static func deepEqualItems(_ a: Item, _ b: Item, _ env: XPathEnvironment) throws -> Bool {
        try FunctionLibrary.deepEqual([a], [b], env.defaultCollation)
    }

    static let sequenceRows: [Row] = [
        // spec:fn-40#func-identity “fn:identity”: "Returns its argument value."
        fn("identity", 1) { args, _ in args[0] },
        // spec:fn-40#func-void “fn:void”: "Absorbs the argument."
        fn("void", 0...1) { _, _ in [] },
        // spec:fn-40#func-foot “fn:foot”: "Returns the last item in a sequence."
        fn("foot", 1) { args, _ in args[0].last.map { [$0] } ?? [] },
        // spec:fn-40#func-trunk “fn:trunk”: "Returns all but the last item in a sequence."
        fn("trunk", 1) { args, _ in Array(args[0].dropLast()) },
        // spec:fn-40#func-items-at “fn:items-at”: "Returns the items at the positions in $at, in
        // the order of $at"; a position out of range is ignored.
        fn("items-at", 2) { args, _ in
            var out: XDMSequence = []
            for atom in try args[1].atomized() {
                guard case .number(.integer(let n)) = atom.primitive else {
                    throw XDMError(.XPTY0004, "fn:items-at: $at is xs:integer*")
                }
                if let i = n.intValue, i >= 1, i <= args[0].count { out.append(args[0][i - 1]) }
            }
            return out
        },
        // spec:fn-40#func-replicate “fn:replicate”: "$count copies of $input"; $count is
        // xs:nonNegativeInteger.
        fn("replicate", 2) { args, _ in
            guard let n = try integer(args[1], "fn:replicate"), n >= 0 else {
                throw XDMError(.XPTY0004, "fn:replicate: $count is xs:nonNegativeInteger")
            }
            var out: XDMSequence = []
            for _ in 0..<n { out += args[0] }
            return out
        },
        // spec:fn-40#func-insert-separator “fn:insert-separator”: $separator between adjacent items.
        fn("insert-separator", 2) { args, _ in
            guard !args[1].isEmpty, args[0].count > 1 else { return args[0] }
            var out: XDMSequence = []
            for (i, item) in args[0].enumerated() {
                if i > 0 { out += args[1] }
                out.append(item)
            }
            return out
        },
        // spec:fn-40#func-slice “fn:slice”
        fn("slice", 1...4) { args, _ in
            slice(args[0], try args.count > 1 ? integer(args[1], "fn:slice") : nil,
                  try args.count > 2 ? integer(args[2], "fn:slice") : nil,
                  try args.count > 3 ? integer(args[3], "fn:slice") : nil)
        },
        // spec:fn-40#func-is-NaN “fn:is-NaN”: "Returns true if the argument is the xs:float or
        // xs:double value NaN."
        fn("is-NaN", 1) { args, _ in
            let atoms = try args[0].atomized()
            guard atoms.count == 1, let atom = atoms.first else {
                throw XDMError(.XPTY0004, "fn:is-NaN: $value is xs:anyAtomicType")
            }
            switch atom.primitive {
            case .number(.double(let d)): return [.atomic(.boolean(d.isNaN))]
            case .number(.float(let f)): return [.atomic(.boolean(f.isNaN))]
            default: return [.atomic(.boolean(false))]
            }
        },
        // spec:fn-40#func-characters “fn:characters”: "Splits the supplied string into a sequence
        // of single-character strings."
        fn("characters", 1) { args, _ in
            FunctionLibrary.stringOrEmpty(args[0]).unicodeScalars.map { .atomic(.string(String($0))) }
        },
        // spec:fn-40#func-round “fn:round”: "$precision as xs:integer? (:default-on-empty:)
        // := 0", and "$mode … := 'half-to-ceiling'", one of nine rounding
        // rules; a $mode outside the enumeration fails its declared type,
        // XPTY0004
        fn("round", 1...3) { args, _ in
            guard let n = try FunctionLibrary.optionalNumber(args[0]) else { return [] }
            var precision = 0.0
            if args.count > 1, let p = try FunctionLibrary.optionalNumber(args[1]) {
                guard case .integer(let i) = p else { throw XDMError(.XPTY0004, "fn:round: $precision is xs:integer") }
                precision = i.doubleValue
            }
            var mode = "half-to-ceiling"
            if args.count > 2, let m = try args[2].singletonAtomic() {
                let text: String
                switch m.primitive {
                case .string(let s), .untypedAtomic(let s), .anyURI(let s): text = s
                default: throw XDMError(.XPTY0004, "fn:round: $mode is a rounding mode name")
                }
                let modes = ["floor", "ceiling", "toward-zero", "away-from-zero", "half-to-floor", "half-to-ceiling",
                             "half-toward-zero", "half-away-from-zero", "half-to-even"]
                guard modes.contains(text) else { throw XDMError(.XPTY0004, "fn:round: \"\(text)\" is not a rounding mode") }
                mode = text
            }
            return [.atomic(.number(FunctionLibrary.roundHalfTowardPositiveInfinity(n, precision: precision, mode: mode)))]
        },
        // spec:fn-40#func-round-half-to-even “fn:round-half-to-even”: "$precision as xs:integer?
        // (:default-on-empty:) := 0"
        fn("round-half-to-even", 1...2) { args, _ in
            guard let n = try FunctionLibrary.optionalNumber(args[0]) else { return [] }
            var precision = 0.0
            if args.count > 1, let p = try FunctionLibrary.optionalNumber(args[1]) {
                guard case .integer(let i) = p else { throw XDMError(.XPTY0004, "fn:round-half-to-even: $precision is xs:integer") }
                precision = i.doubleValue
            }
            return [.atomic(.number(FunctionLibrary.roundHalfTowardPositiveInfinity(n, precision: precision, halfToEven: true)))]
        },
        // spec:fn-40#func-op “fn:op”: "The result of calling fn:op("⊙") … is the function
        // represented by the XPath expression: fn($x, $y) { $x ⊙ $y }"; "A
        // type error is raised [err:XPTY0004] if the supplied argument is not
        // one of the supported operators."
        fn("op", 1) { args, env in
            let name = FunctionLibrary.stringOrEmpty(args[0])
            guard let body = XPathIR.binary40(name, .variable("x"), .variable("y")) else {
                throw XDMError(.XPTY0004, "fn:op: \"\(name)\" is not an operator")
            }
            return [.function(XDMFunction(name: nil, arity: 2) { a in
                var scope = env
                scope.variables["x"] = a[0]
                scope.variables["y"] = a[1]
                return try XPathEvaluator.eval(body, scope)
            })]
        },
        // spec:fn-40#func-index-where “fn:index-where”: positions for which the predicate is true
        fn("index-where", 2) { args, _ in
            let p = try FunctionLibrary.requireFunction(args[1], "fn:index-where")
            var out: XDMSequence = []
            for (i, item) in args[0].enumerated() where try verdict(p, [[item], [integerItem(i + 1)]], "fn:index-where") {
                out.append(integerItem(i + 1))
            }
            return out
        },
        // spec:fn-40#func-take-while “fn:take-while”
        fn("take-while", 2) { args, _ in
            let p = try FunctionLibrary.requireFunction(args[1], "fn:take-while")
            var out: XDMSequence = []
            for (i, item) in args[0].enumerated() {
                guard try verdict(p, [[item], [integerItem(i + 1)]], "fn:take-while") else { break }
                out.append(item)
            }
            return out
        },
        // spec:fn-40#func-drop-while “fn:drop-while”
        fn("drop-while", 2) { args, _ in
            let p = try FunctionLibrary.requireFunction(args[1], "fn:drop-while")
            for (i, item) in args[0].enumerated() where !(try verdict(p, [[item], [integerItem(i + 1)]], "fn:drop-while")) {
                return Array(args[0][i...])
            }
            return []
        },
        // spec:fn-40#func-do-until “fn:do-until”
        fn("do-until", 3) { args, _ in
            let action = try FunctionLibrary.requireFunction(args[1], "fn:do-until")
            let p = try FunctionLibrary.requireFunction(args[2], "fn:do-until")
            var input = args[0]
            var pos = 1
            while true {
                input = try call(action, [input, [integerItem(pos)]], "fn:do-until")
                if try verdict(p, [input, [integerItem(pos)]], "fn:do-until") { return input }
                pos += 1
            }
        },
        // spec:fn-40#func-while-do “fn:while-do”
        fn("while-do", 3) { args, _ in
            let p = try FunctionLibrary.requireFunction(args[1], "fn:while-do")
            let action = try FunctionLibrary.requireFunction(args[2], "fn:while-do")
            var input = args[0]
            var pos = 1
            while try verdict(p, [input, [integerItem(pos)]], "fn:while-do") {
                input = try call(action, [input, [integerItem(pos)]], "fn:while-do")
                pos += 1
            }
            return input
        },
        // spec:fn-40#func-partition “fn:partition”: runs, each an array
        fn("partition", 2) { args, _ in
            let split = try FunctionLibrary.requireFunction(args[1], "fn:partition")
            var runs: XDMSequence = []
            var current: XDMSequence = []
            for (i, item) in args[0].enumerated() {
                if current.isEmpty {
                    current = [item]
                } else if try verdict(split, [current, [item], [integerItem(i + 1)]], "fn:partition") {
                    runs.append(.array(XDMArray(current.map { [$0] })))
                    current = [item]
                } else {
                    current.append(item)
                }
            }
            if !current.isEmpty { runs.append(.array(XDMArray(current.map { [$0] }))) }
            return runs
        },
        // spec:fn-40#func-scan “fn:scan”: every intermediate accumulator, each a
        // one-member array
        fn("scan", 3) { args, _ in
            let action = try FunctionLibrary.requireFunction(args[2], "fn:scan")
            var acc = args[1]
            var out: XDMSequence = [.array(XDMArray([acc]))]
            for (i, item) in args[0].enumerated() {
                acc = try call(action, [acc, [item], [integerItem(i + 1)]], "fn:scan")
                out.append(.array(XDMArray([acc])))
            }
            return out
        },
        // spec:fn-40#func-every “fn:every” / spec:fn-40#func-some “fn:some”, the default predicate
        // fn:boolean#1
        fn("every", 1...2) { args, _ in
            let p = args.count > 1 ? try function(args[1], "fn:every") : nil
            for (i, item) in args[0].enumerated() {
                let ok = try p.map { try verdict($0, [[item], [integerItem(i + 1)]], "fn:every") }
                    ?? XDMSequence([item]).effectiveBooleanValue()
                if !ok { return [.atomic(.boolean(false))] }
            }
            return [.atomic(.boolean(true))]
        },
        fn("some", 1...2) { args, _ in
            let p = args.count > 1 ? try function(args[1], "fn:some") : nil
            for (i, item) in args[0].enumerated() {
                let ok = try p.map { try verdict($0, [[item], [integerItem(i + 1)]], "fn:some") }
                    ?? XDMSequence([item]).effectiveBooleanValue()
                if ok { return [.atomic(.boolean(true))] }
            }
            return [.atomic(.boolean(false))]
        },
        // spec:fn-40#func-all-equal “fn:all-equal”: "fn:count(fn:distinct-values($values,
        // $collation)) le 1"; spec:fn-40#func-all-different “fn:all-different”: "… eq fn:count($values)"
        fn("all-equal", 1...2) { args, env in
            var seen = SameKeyIndex(collation: try FunctionLibrary.collation(args, at: 1, env))
            var distinct = 0
            for atom in try args[0].atomized() where seen.insert(atom) { distinct += 1 }
            return [.atomic(.boolean(distinct <= 1))]
        },
        fn("all-different", 1...2) { args, env in
            var seen = SameKeyIndex(collation: try FunctionLibrary.collation(args, at: 1, env))
            for atom in try args[0].atomized() where !seen.insert(atom) { return [.atomic(.boolean(false))] }
            return [.atomic(.boolean(true))]
        },
        // spec:fn-40#func-duplicate-values “fn:duplicate-values”: "those items in $values that are
        // contextually equal to exactly one item appearing earlier"
        fn("duplicate-values", 1...2) { args, env in
            let collation = try FunctionLibrary.collation(args, at: 1, env)
            var seen = SameKeyIndex(collation: collation)
            var duplicated = SameKeyIndex(collation: collation)
            var out: XDMSequence = []
            for atom in try args[0].atomized() where !seen.insert(atom) {
                if duplicated.insert(atom) { out.append(.atomic(atom)) }
            }
            return out
        },
        // spec:fn-40#func-starts-with-subsequence “fn:starts-with-subsequence” and its kin: the subsequence predicates, $compare
        // defaulting to fn:deep-equal#2
        fn("starts-with-subsequence", 2...3) { args, env in
            [.atomic(.boolean(try subsequenceAt(args, env, "fn:starts-with-subsequence") { n, m in [0] }))]
        },
        fn("ends-with-subsequence", 2...3) { args, env in
            [.atomic(.boolean(try subsequenceAt(args, env, "fn:ends-with-subsequence") { n, m in [n - m] }))]
        },
        fn("contains-subsequence", 2...3) { args, env in
            [.atomic(.boolean(try subsequenceAt(args, env, "fn:contains-subsequence") { n, m in Array(0...(n - m)) }))]
        },
    ].flatMap { $0 }

    /// Does $subsequence match $input at one of the offsets OFFSETS(n, m)
    /// gives, item by item under $compare (fn:deep-equal#2 by default)?
    static func subsequenceAt(_ args: [XDMSequence], _ env: XPathEnvironment, _ who: String,
                              _ offsets: (Int, Int) -> [Int]) throws -> Bool {
        let input = args[0], sub = args[1]
        guard input.count >= sub.count else { return false }
        let compare = args.count > 2 ? try function(args[2], who) : nil
        for offset in offsets(input.count, sub.count) {
            var all = true
            for j in 0..<sub.count {
                let a = input[offset + j], b = sub[j]
                let same = try compare.map { try verdict($0, [[a], [b]], who) } ?? deepEqualItems(a, b, env)
                if !same { all = false; break }
            }
            if all { return true }
        }
        return false
    }
}

// MARK: - the binary operators by name (fn:op, XPath 4.0's node comparisons)

extension XPathIR {
    static func call40(_ local: String, _ args: [XPathIR]) -> XPathIR {
        .functionCall(FunctionSpace.builtins.resolve(namespace: fnNamespace, localName: local, arity: args.count)!,
                      arguments: args)
    }

    /// `A ⊙ B' for one of XPath 4.0's binary operators, by the name fn:op
    /// takes (spec:fn-40#func-op “fn:op”: "," "and" "or" "+" "-" "*" "div" "idiv" "mod" "="
    /// "<" "<=" ">" ">=" "!=" "eq" "lt" "le" "gt" "ge" "ne" "<<" ">>"
    /// "precedes" "follows" "precedes-or-is" "follows-or-is" "is" "is-not"
    /// "||" "|" "union" "except" "intersect" "to" "otherwise"); nil for
    /// another name. The node comparisons XPath 4.0 adds are what XPath 4.0
    /// spec:xpath-40#id-node-comparisons “GNode Comparisons” defines them as over the two 3.1 ones — "is-not" true when
    /// the two nodes are not the same node, "precedes-or-is" when the first
    /// precedes or is the second — each () when an operand is (); and
    /// `otherwise' its operand unless that is empty (spec:xpath-40#id-otherwise “Otherwise Expressions”).
    public static func binary40(_ op: String, _ a: XPathIR, _ b: XPathIR) -> XPathIR? {
        switch op {
        case ",": return .sequence([a, b])
        case "and": return .and(a, b)
        case "or": return .or(a, b)
        case "+": return .add(a, b)
        case "-": return .subtract(a, b)
        case "*": return .multiply(a, b)
        case "div": return .divide(a, b)
        case "idiv": return .integerDivide(a, b)
        case "mod": return .modulo(a, b)
        case "=": return .generalEqual(a, b)
        case "!=": return .generalNotEqual(a, b)
        case "<": return .generalLessThan(a, b)
        case "<=": return .generalLessOrEqual(a, b)
        case ">": return .generalGreaterThan(a, b)
        case ">=": return .generalGreaterOrEqual(a, b)
        case "eq": return .valueEqual(a, b)
        case "ne": return .valueNotEqual(a, b)
        case "lt": return .valueLessThan(a, b)
        case "le": return .valueLessOrEqual(a, b)
        case "gt": return .valueGreaterThan(a, b)
        case "ge": return .valueGreaterOrEqual(a, b)
        case "<<", "precedes": return .nodePrecedes(a, b)
        case ">>", "follows": return .nodeFollows(a, b)
        case "is": return .nodeIs(a, b)
        case "||": return .stringConcat(a, b)
        case "|", "union": return .union(a, b)
        case "except": return .except(a, b)
        case "intersect": return .intersect(a, b)
        case "to": return .range(a, b)
        case "otherwise":
            let x = Binding(name: implicitA, value: a)
            return .let([x], .if(call40("exists", [.variable(implicitA)]), .variable(implicitA), b))
        case "is-not", "precedes-or-is", "follows-or-is":
            let (va, vb) = (XPathIR.variable(implicitA), XPathIR.variable(implicitB))
            let test: XPathIR
            switch op {
            case "is-not": test = call40("not", [.nodeIs(va, vb)])
            case "precedes-or-is": test = .or(.nodePrecedes(va, vb), .nodeIs(va, vb))
            default: test = .or(.nodeFollows(va, vb), .nodeIs(va, vb))
            }
            return .let([Binding(name: implicitA, value: a), Binding(name: implicitB, value: b)],
                        .if(.or(call40("empty", [va]), call40("empty", [vb])), .emptySequence, test))
        default: return nil
        }
    }

    static let implicitA = "Q{urn:cl-xml-vocabularies:implicit}a"
    static let implicitB = "Q{urn:cl-xml-vocabularies:implicit}b"
}
