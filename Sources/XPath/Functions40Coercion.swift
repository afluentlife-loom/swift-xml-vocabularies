import Foundation
import XDM

/// plan-0100 S4: the door into function coercion for XPath 4.0's own fn:,
/// map: and array: rows (map: and array: since plan-0115 S2). The CL engine coerces a built-in's arguments by its declared
/// signature (CHECK-FN-VALUE, one of cl plan-0089 S1's doors), so a callback
/// is coerced to the function type F&O 4.0 declares for it before the body
/// runs; this port's 4.0 rows call a callback as it is (Functions40.call),
/// and a 3.1 row kept under 4.0 converts its arguments by Coercion.convert,
/// whose function step (2c) is the other door. Here each fn:, map: and
/// array: row builtins40 registers is given, at the arity it is registered at, the
/// parameters F&O 4.0 declares a function test, and a function item, map or
/// array supplied at one of them is held to it by DisjointCoercion.refuse
/// before the body is called; and a compiled-regex-record's replace holds
/// its $r to the record field's declared choice (recordFieldArguments,
/// since plan-0117 with every field's every argument).
/// Since plan-0133 the rows convert their arguments by F&O 4.0's declared
/// signature (declaredArguments40), whose function coercion does the doors'
/// refusal (Coercion.convert, 2c), and the doors are gone; what stays here is
/// the reading of a choice-typed function parameter and the refusal the
/// record fields' function items use (Functions40RecordFields).
extension Functions40 {
    /// A parameter whose declared type is a function test, or a choice with
    /// one or more: its position, the typed function tests, and whether an
    /// alternative that is not a function test comes first.
    struct FunctionParameter {
        let position: Int
        let tests: [(parameters: [SequenceType], result: SequenceType)]
        let otherFirst: Bool
    }

    /// The function-typed parameters F&O 4.0 declares for PREFIX:LOCAL at
    /// ARITY (fn:, map: or array:), read as declared40 reads them, from the export's F&O 4.0 index
    /// (plan-0109 S3): a parameter declared a function test (`fn(…) as R',
    /// `(fn(…) as R)?'). A row the index leaves out has no door: of the ones
    /// this port's own reader made doors, transitive-closure#2 and update#2
    /// and #3, whose node() is a GNode (cl plan-0105 S3), measured to move
    /// no qt4 case. A parameter declared a CHOICE with a function test among
    /// its alternatives, which the index leaves out as `choice-type'
    /// (fn:replace#3 and #4's $replacement, `(xs:string | fn($match as
    /// xs:untypedAtomic, …) as item()?)?'), is read as written from the
    /// catalogue's text, as the record field's is (recordFieldParameters):
    /// the CL engine's %FN-40-CHECKABLE-TYPE reads such a choice since cl
    /// plan-0107 S2, so lower-case#1 and upper-case#1, whose xs:string? is
    /// disjoint from xs:untypedAtomic, are refused there, FOTY0013, and
    /// fn-replace-117, fn-replace-270 and fo-test-fn-replace-011 are booked
    /// against the draft (plan-0115 S1). Every other choice stays the body's.
    static func functionParameters(_ local: String, arity: Int, prefix: String = "fn") -> [FunctionParameter] {
        let key = "\(prefix):\(local)#\(arity)"
        guard let s = FunctionSignaturesFO40.table[key] else {
            guard prefix == "fn", FunctionSignaturesFO40.leftOut[key]?.contains("choice-type") == true,
                  let s = FunctionSignatures40.all.first(where: { s in
                      s.namespace == fnNamespace && s.localName == local && s.parameters.count >= arity
                          && (s.parameters.firstIndex { $0.defaultValue != nil } ?? s.parameters.count) <= arity
                  }) else { return [] }
            return s.parameters.prefix(arity).enumerated().compactMap { position, p in
                p.type.contains("|") ? functionParameter(position, p.type) : nil
            }
        }
        // since cl plan-0218 (emitter version 5) the index carries the choice
        // too, read as the catalogue's text is (functionParameter)
        return s.parameters.enumerated().compactMap { position, p in functionParameter(position, p.itemType) }
    }

    /// A declared type TEXT read as a door, nil when it names no function
    /// test or is not read; a map keyed by a choice (`map((xs:integer |
    /// xs:string), xs:untypedAtomic)', fn:replace's $groups), which
    /// SequenceType has no case for, is read as keyed by xs:anyAtomicType —
    /// a wider type, which can only make a pair overlap, never refuse.
    static func functionParameter(_ position: Int, _ text: String) -> FunctionParameter? {
        guard text.contains("fn(") || text.contains("function(") else { return nil }
        var text = text
        if let choiceKey = try? NSRegularExpression(pattern: #"map\(\([^()]*\)\s*,"#) {
            text = choiceKey.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                      withTemplate: "map(xs:anyAtomicType,")
        }
        guard let type = declaredType(text) else { return nil }
        return functionParameter(position, type.itemType)
    }

    /// A declared item type read as a door: a function test, or a choice with
    /// one or more among its alternatives; nil for any other.
    static func functionParameter(_ position: Int, _ type: SequenceType.ItemType) -> FunctionParameter? {
        let alternatives: [SequenceType.ItemType]
        if case .choice(let a) = type { alternatives = a } else { alternatives = [type] }
        var tests: [(parameters: [SequenceType], result: SequenceType)] = []
        var otherFirst = false
        for (i, a) in alternatives.enumerated() {
            if case .function(.typed(let parameters, let result)) = a {
                tests.append((parameters, result))
            } else if i == 0 {
                otherFirst = true
            }
        }
        return tests.isEmpty ? nil : FunctionParameter(position: position, tests: tests, otherFirst: otherFirst)
    }

    /// The prefix the export's index keys a door namespace by.
    static let doorPrefixes = [fnNamespace: "fn", MapArrayLibrary.mapNamespace: "map",
                               MapArrayLibrary.arrayNamespace: "array"]

    /// The namespaces F&O 4.0 declares functions in, by the prefix its index
    /// keys them with (plan-0133: every row in one converts by its declared
    /// signature).
    static let declaredPrefixes = [fnNamespace: "fn", MapArrayLibrary.mapNamespace: "map",
                                   MapArrayLibrary.arrayNamespace: "array", MathLibrary.namespace: "math",
                                   Constructors.namespaceURI: "xs"]

    /// F&O 4.0's declared signature of PREFIX:LOCAL at ARITY as a built-in's
    /// argument policy reads it (plan-0133), nil when F&O 4.0 declares none
    /// there: the export's index (FunctionSignaturesFO40, the CL engine's 4.0
    /// static context, parsed by its own 4.0 grammar), every parameter as it
    /// declares it — since cl plan-0234 a JNode type too (David's decision
    /// 351; read item() until then, cl plan-0218) and a built-in record's
    /// function fields (decision 350; map(*) until then); for a key the index
    /// leaves out, each parameter as this port reads the draft's text
    /// (parameterType40). The result is item()*: an argument policy does not
    /// read it.
    static func declaredArguments40(_ prefix: String, _ local: String, arity: Int) -> FunctionSignature? {
        if let s = Functions40.fo40Signature(prefix, local, arity: arity) {
            return FunctionSignature(parameters: s.parameters, result: s.result)
        }
        guard FunctionSignaturesFO40.leftOut["\(prefix):\(local)#\(arity)"] != nil,
              let namespace = declaredPrefixes.first(where: { $0.value == prefix })?.key,
              let s = FunctionSignatures40.all.first(where: { s in
                  s.namespace == namespace && s.localName == local && s.parameters.count >= arity
                      && !s.parameters.contains { $0.name == "parameter-name" }
                      && (s.parameters.firstIndex { $0.defaultValue != nil } ?? s.parameters.count) <= arity
              }) else { return nil }
        return FunctionSignature(parameters: s.parameters.prefix(arity).map { parameterType40($0.type) },
                                 result: SequenceType(.anyItem, .zeroOrMore))
    }

    /// A parameter type the export's index leaves out, as the draft writes it
    /// (FunctionSignatures40): read as a record field's is
    /// (BuiltInRecords.readType: an enumeration, a built-in record's name, a
    /// map keyed by a choice read keyed by xs:anyAtomicType), a choice
    /// alternative by alternative; a type still not read (a JNode type,
    /// `jnode()?') is item() with its occurrence, which is wider, so the
    /// conversion refuses nothing the draft accepts (plan-0133 S1 lists the
    /// 13 parameters; three remain so).
    ///
    /// A record-typed parameter is read as the record it names, its FUNCTION
    /// fields coerced as declared (David's decision 350, cl plan-0234; until
    /// then map(*) with its occurrence, plan-0115 Q2's record-field half
    /// undecided).
    static func parameterType40(_ text: String) -> SequenceType {
        let text = text.replacingOccurrences(of: " ...", with: "").trimmingCharacters(in: .whitespaces)
        if let read = BuiltInRecords.readType(text) {
            return read
        }
        if text.hasPrefix("("), let close = text.lastIndex(of: ")") {
            let suffix = String(text[text.index(after: close)...])
            var depth = 0, parts: [String] = [], current = ""
            for c in text[text.index(after: text.startIndex)..<close] {
                if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                if c == "|" && depth == 0 { parts.append(current); current = "" } else { current.append(c) }
            }
            parts.append(current)
            let alternatives = parts.map { BuiltInRecords.readType($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count > 1, alternatives.allSatisfy({ $0?.occurrence == .one }) {
                return SequenceType(.choice(alternatives.map { $0!.itemType }), BuiltInRecords.occurrence(suffix))
            }
        }
        let suffix = text.last.map(String.init).flatMap { ["?", "*", "+"].contains($0) ? $0 : nil } ?? ""
        return SequenceType(.anyItem, BuiltInRecords.occurrence(suffix))
    }

    /// ITEM against one parameter's function tests: refused when every one
    /// refuses it. Against a choice the item is coerced to each alternative
    /// in turn and "The error code used in the event of failure should be
    /// the error code arising from the first unsuccessful matching attempt"
    /// (spec:xpath-40#id-item-coercion-rules “Item Coercion Rules”): a function item or map against a first
    /// alternative that is an atomic type is atomized, FOTY0013, as the CL
    /// engine answers fn-regex-032. An array, which atomizes to its members,
    /// is not judged against such a choice.
    static func refuse(_ item: Item, _ door: FunctionParameter, _ space: FunctionSpace) throws {
        switch item {
        case .function, .map: break
        case .array where !door.otherFirst: break
        default: return
        }
        var first: XDMError?
        for test in door.tests {
            do {
                try DisjointCoercion.refuse(item, parameters: test.parameters, result: test.result, in: space)
                return
            } catch let e as XDMError {
                if first == nil { first = e }
            }
        }
        guard let first else { return }
        if door.otherFirst {
            throw XDMError(.FOTY0013, "function coercion: a function item is not atomized to the choice's first "
                           + "alternative, and \(first.message)")
        }
        throw first
    }
}
