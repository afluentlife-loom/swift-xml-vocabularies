import Foundation
import XDM

/// spec:fn-40#func-deep-equal “fn:deep-equal” with its $options (plan-0046 S6): "The
/// $options argument defines additional parameters controlling how the
/// comparison is done … For backwards compatibility reasons, the $options
/// argument can also be set to a string containing a collation name."
struct DeepEqual40 {
    var collation: Collation
    var ordered = true
    var itemsEqual: XDMFunction?
    var whitespace = "preserve"
    var normalizationForm = ""
    var comments = false
    var processingInstructions = false
    var namespacePrefixes = false
    var inScopeNamespaces = false
    var mapOrder = false
    var ignoreEmptyEntries = false
    var timezones = false
    var typeAnnotations = false
    var unorderedElements: [QName] = []
    var unicode: UnicodeDatabase

    init(_ options: XDMSequence?, _ env: XPathEnvironment) throws {
        collation = env.defaultCollation
        unicode = env.unicode
        guard let options, let first = options.first else { return }
        func bool(_ v: XDMSequence, _ key: String) throws -> Bool {
            guard let a = try v.singletonAtomic(), case .boolean(let b) = a.primitive else {
                throw XDMError(.XPTY0004, "fn:deep-equal: the option \(key) is xs:boolean")
            }
            return b
        }
        if case .atomic(let a) = first {
            // "Supplying a string $S for this argument is equivalent to
            // supplying the map { 'collation': $S }"; anything else fails the
            // declared type (xs:string | map(*))?
            switch a.primitive {
            case .string, .anyURI, .untypedAtomic: break
            default: throw XDMError(.XPTY0004, "fn:deep-equal: $options is (xs:string | map(*))?")
            }
            collation = try Collation.resolve(a.lexicalForm, base: env.staticBaseURI)
            return
        }
        guard case .map(let m) = first else { throw XDMError(.XPTY0004, "fn:deep-equal: $options is (xs:string | map(*))?") }
        for (k, v) in m.entries {
            let key = k.value.lexicalForm
            switch key {
            case "collation":
                if let uri = FunctionLibrary.optionalString(v), !uri.isEmpty {
                    collation = try Collation.resolve(uri, base: env.staticBaseURI)
                }
            case "ordered": ordered = try bool(v, key)
            case "items-equal":
                if !v.isEmpty { itemsEqual = try FunctionLibrary.requireFunction(v, "fn:deep-equal") }
            case "whitespace":
                whitespace = FunctionLibrary.stringOrEmpty(v)
                guard ["preserve", "strip", "normalize"].contains(whitespace) else {
                    throw XDMError(.XPTY0004, "fn:deep-equal: whitespace is enum(\"preserve\", \"strip\", \"normalize\")")
                }
            case "normalization-form": normalizationForm = FunctionLibrary.stringOrEmpty(v)
            case "comments": comments = try bool(v, key)
            case "processing-instructions": processingInstructions = try bool(v, key)
            case "namespace-prefixes": namespacePrefixes = try bool(v, key)
            case "in-scope-namespaces": inScopeNamespaces = try bool(v, key)
            case "map-order": mapOrder = try bool(v, key)
            case "ignore-empty-entries": ignoreEmptyEntries = try bool(v, key)
            case "timezones": timezones = try bool(v, key)
            case "type-annotations": typeAnnotations = try bool(v, key)
            case "unordered-elements":
                unorderedElements = try v.map { item in
                    guard case .atomic(let a) = item, case .qName(let q) = a.primitive else {
                        throw XDMError(.XPTY0004, "fn:deep-equal: unordered-elements is xs:QName*")
                    }
                    return q
                }
            case "base-uri", "debug", "id-property", "idrefs-property", "nilled-property", "type-variety", "typed-values":
                _ = try bool(v, key)
            default: break
            }
        }
    }

    /// "The rules reference a function equal-strings": whitespace
    /// normalized when the option says normalize, then the normalization
    /// form, then the collation.
    func equalStrings(_ a: String, _ b: String) throws -> Bool {
        var (x, y) = (a, b)
        if whitespace == "normalize" {
            func collapse(_ s: String) -> String {
                s.unicodeScalars.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
                    .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
            }
            x = collapse(x)
            y = collapse(y)
        }
        if !normalizationForm.isEmpty {
            guard let form = UnicodeNormalizer.Form(rawValue: normalizationForm.uppercased()) else {
                throw XDMError(ErrorCode("FOCH0003"), "fn:deep-equal: normalization form \(normalizationForm)")
            }
            x = UnicodeNormalizer.normalize(x, form, unicode)
            y = UnicodeNormalizer.normalize(y, form, unicode)
        }
        return collation.equal(x, y)
    }

    func equal(_ a: XDMSequence, _ b: XDMSequence, top: Bool = false) throws -> Bool {
        guard a.count == b.count else { return false }
        if top && !ordered {
            // "every item in the sequence $input1 is deep-equal to an item at
            // some position in the sequence $input2, and vice versa"
            for x in a where !(try b.contains { try equal(x, $0) }) { return false }
            for y in b where !(try a.contains { try equal($0, y) }) { return false }
            return true
        }
        for (x, y) in zip(a, b) where !(try equal(x, y)) { return false }
        return true
    }

    func equal(_ a: Item, _ b: Item) throws -> Bool {
        // "The two items are first compared using the function supplied in the
        // items-equal option"
        if let f = itemsEqual {
            let v = try Functions40.call(f, [[a], [b]], "fn:deep-equal")
            if !v.isEmpty, let verdict = try FunctionLibrary.booleanVerdict(v) { return verdict }
        }
        switch (a, b) {
        case (.atomic(let x), .atomic(let y)): return try atomicEqual(x, y)
        case (.node(let x), .node(let y)): return try nodesEqual(x, y)
        case (.map(let x), .map(let y)):
            var xs = x.entries, ys = y.entries
            if ignoreEmptyEntries {
                xs = xs.filter { !$0.1.isEmpty }
                ys = ys.filter { !$0.1.isEmpty }
            }
            guard xs.count == ys.count else { return false }
            if mapOrder {
                for (p, q) in zip(xs, ys) {
                    guard p.0 == q.0, try equal(p.1, q.1) else { return false }
                }
                return true
            }
            for (k, v) in xs {
                guard let other = ys.first(where: { $0.0 == k }), try equal(v, other.1) else { return false }
            }
            return true
        case (.array(let x), .array(let y)):
            guard x.count == y.count else { return false }
            for (p, q) in zip(x.members, y.members) where !(try equal(p, q)) { return false }
            return true
        case (.function(let f), .function(let g)):
            // "other function items … compared for equivalence": the same
            // named function at the same arity
            return f.name != nil && f.name == g.name && f.arity == g.arity
        case (.jnode(let x), .jnode(let y)):
            // spec:fn-40#func-deep-equal “fn:deep-equal”: "$i1 is a JNode. $i2 is a JNode. The jvalue
            // property of $i1 is deep-equal to the jvalue property of $i2"
            // (plan-0053)
            return try x.isSameJNode(as: y) || equal(x.value, y.value)
        default:
            return false
        }
    }

    func atomicEqual(_ x: AtomicValue, _ y: AtomicValue) throws -> Bool {
        if typeAnnotations && x.xsdTypeName != y.xsdTypeName { return false }
        // "Atomic items of types xs:hexBinary and xs:base64Binary are now
        // mutually comparable"
        if let bx = XSDBinary.octets(of: x), let by = XSDBinary.octets(of: y) { return bx == by }
        func text(_ v: AtomicValue) -> String? {
            switch v.primitive {
            case .string(let s), .anyURI(let s), .untypedAtomic(let s): return s
            default: return nil
            }
        }
        if let s = text(x), let t = text(y) { return try equalStrings(s, t) }
        if case .qName(let p) = x.primitive, case .qName(let q) = y.primitive {
            return p.namespaceURI == q.namespaceURI && p.localName == q.localName
                && (!namespacePrefixes || p.prefix == q.prefix)
        }
        if timezones {
            func zone(_ v: AtomicValue) -> TimezoneOffset?? {
                switch v.primitive {
                case .dateTime(let d): return .some(d.timezone)
                case .date(let d): return .some(d.timezone)
                case .time(let d): return .some(d.timezone)
                case .gregorian(let d): return .some(d.timezone)
                default: return nil
                }
            }
            if let zx = zone(x), let zy = zone(y), zx != zy { return false }
        }
        return FunctionLibrary.distinctValuesEqual(x, y, collation)
    }

    /// A child as compared: a node, or a merged run of text.
    enum Child {
        case node(any XDMNode)
        case text(String)
    }

    func children(_ n: any XDMNode) -> [Child] {
        var kept: [any XDMNode] = []
        for c in n.children {
            switch c.nodeKind {
            case .comment where !comments: continue
            case .processingInstruction where !processingInstructions: continue
            default: kept.append(c)
            }
        }
        // "any text nodes either side of the comment or processing
        // instruction are now merged prior to comparison"; whitespace strip
        // and normalize "ignore text nodes consisting entirely of whitespace"
        var merged: [Child] = []
        var pending: String?
        func flush() {
            if let t = pending {
                if whitespace == "preserve" || !t.unicodeScalars.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" }) {
                    merged.append(.text(t))
                }
                pending = nil
            }
        }
        for c in kept {
            if c.nodeKind == .text {
                pending = (pending ?? "") + c.stringValue
            } else {
                flush()
                merged.append(.node(c))
            }
        }
        flush()
        return merged
    }

    func childEqual(_ a: Child, _ b: Child) throws -> Bool {
        switch (a, b) {
        case (.text(let x), .text(let y)): return try equalStrings(x, y)
        case (.node(let x), .node(let y)): return try nodesEqual(x, y)
        default: return false
        }
    }

    func nodesEqual(_ a: any XDMNode, _ b: any XDMNode) throws -> Bool {
        guard a.nodeKind == b.nodeKind else { return false }
        if a.nodeName != b.nodeName { return false }
        if namespacePrefixes, a.nodeName?.prefix != b.nodeName?.prefix { return false }
        switch a.nodeKind {
        case .text, .comment, .attribute, .processingInstruction, .namespace:
            return try equalStrings(a.stringValue, b.stringValue)
        case .element, .document:
            guard a.attributes.count == b.attributes.count else { return false }
            for x in a.attributes {
                guard let y = b.attributes.first(where: { $0.nodeName == x.nodeName }), try nodesEqual(x, y) else { return false }
            }
            if inScopeNamespaces, a.inScopeNamespaces != b.inScopeNamespaces { return false }
            let (left, right) = (children(a), children(b))
            guard left.count == right.count else { return false }
            if a.nodeKind == .element, let name = a.nodeName,
               unorderedElements.contains(where: { $0.namespaceURI == name.namespaceURI && $0.localName == name.localName }) {
                var unused = right
                for x in left {
                    guard let i = try unused.firstIndex(where: { try childEqual(x, $0) }) else { return false }
                    unused.remove(at: i)
                }
                return true
            }
            for (x, y) in zip(left, right) where !(try childEqual(x, y)) { return false }
            return true
        }
    }
}

extension Functions40 {
    static let deepEqualRows: [Row] = [
        // spec:fn-40#func-deep-equal “fn:deep-equal”($input1, $input2, $options := {})
        fn("deep-equal", 2...3) { args, env in
            let options = try DeepEqual40(args.count > 2 ? args[2] : nil, env)
            return boolean(try options.equal(args[0], args[1], top: true))
        },
    ].flatMap { $0 }
}
