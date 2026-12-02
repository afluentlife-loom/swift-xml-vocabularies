import Foundation

/// cl plan-0491: the reader's IR written as an XQueryX 3.1 document — the
/// port of the CL engine's emitter (src/xquery/xqueryx-emit.lisp EMIT-XQUERYX)
/// and of the XQuery Update Facility's replace expression as XQUF 3.0
/// Appendix E.1 spells it (src/xquery-update/xqueryx.lisp EMIT-REPLACE), so
/// this port's parse of a text can be held to the XQueryX the CL engine
/// exports for it (the update export's `xqueryx', cl plan-0496) by canonical
/// XML rather than by its own IR.
///
/// One writer per IR head, as CL's DEFINE-XQX-EMIT; a head with no writer
/// is `XQueryXUnsupported' naming it, never a guessed element. The text is
/// CL's to the byte where CL's is deterministic (element order, the one
/// xmlns:xqxuf on the outermost update element); a double's lexical form
/// follows SBCL's printer, the one place the two may spell a value apart.
public enum XQueryXWriter {
    public static let namespace = "http://www.w3.org/2005/XQueryX"
    /// XQUF 3.0 Appendix E.1's target namespace, written with the prefix xqxuf.
    public static let updateNamespace = "http://www.w3.org/2007/xquery-update-10"

    /// IR (XQueryReader.read's first value) as an XQueryX document's text;
    /// NAMESPACES its second value, the prolog's namespace declarations.
    public static func write(_ ir: Sx, namespaces: [(String, String)]) throws -> String {
        var w = Writer()
        w.out += "<xqx:module xmlns:xqx=\"\(namespace)\">"
        var ir = ir
        if ir.head == "language-version", ir.items.count == 3 {
            w.element("versionDecl") { $0.text("version", "4.0") }
            ir = ir.items[2]
        }
        if ir.head == "module" {
            try w.libraryModule(ir, namespaces)
        } else {
            try w.mainModule(ir, namespaces)
        }
        w.out += "</xqx:module>"
        return w.out
    }
}

/// A head (or a shape) the writer has no element for.
public struct XQueryXUnsupported: Error, CustomStringConvertible {
    public let head: String
    public var description: String { "XQueryX emit: no emitter for the IR head \(head)" }
}

/// cl plan-0516: a form XQUF 3.0 Appendix E.1 gives no spelling, refused by
/// name as CL's REFUSE-NO-STANDARD-SPELLING refuses it (plan-0501).
public struct XQueryXNoStandardSpelling: Error, CustomStringConvertible {
    public let reason: String
    public var description: String { "no-standard-spelling: \(reason)" }
}

struct Writer {
    var out = ""
    /// Inside an update element that declares xqxuf (CALL-WITH-XQXUF).
    var updateDeclared = false

    static func unsupported(_ what: String) -> XQueryXUnsupported { XQueryXUnsupported(head: what) }

    // MARK: - Writing

    static func escape(_ s: String, attribute: Bool = false) -> String {
        var r = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += attribute ? "&quot;" : "\""
            case "\r": r += "&#xD;"
            case "\t" where attribute: r += "&#x9;"
            case "\n" where attribute: r += "&#xA;"
            default: r.unicodeScalars.append(c)
            }
        }
        return r
    }

    /// An empty element.
    mutating func element(_ name: String, _ attributes: [(String, String?)] = []) {
        element(name, attributes) { _ in }
    }

    mutating func element(_ name: String, _ attributes: [(String, String?)] = [],
                          _ body: (inout Writer) throws -> Void) rethrows {
        out += "<xqx:" + name
        for (local, value) in attributes {
            if let value { out += " xqx:\(local)=\"\(Self.escape(value, attribute: true))\"" }
        }
        out += ">"
        try body(&self)
        out += "</xqx:" + name + ">"
    }

    mutating func text(_ name: String, _ text: String, _ attributes: [(String, String?)] = []) {
        element(name, attributes) { $0.out += Self.escape(text) }
    }

    mutating func update(_ name: String, _ body: (inout Writer) throws -> Void) rethrows {
        out += "<xqxuf:" + name
        let declared = updateDeclared
        if !declared { out += " xmlns:xqxuf=\"\(XQueryXWriter.updateNamespace)\"" }
        out += ">"
        updateDeclared = true
        try body(&self)
        updateDeclared = declared
        out += "</xqxuf:" + name + ">"
    }

    mutating func wrapped(_ name: String, _ form: Sx) throws {
        try element(name) { try $0.expr(form) }
    }

    mutating func updateWrapped(_ name: String, _ form: Sx) throws {
        try update(name) { try $0.expr(form) }
    }

    // MARK: - Names

    /// A variable's name: its local name, its namespace as xqx:URI
    /// (EMIT-SYMBOL-NAME); a lexical string with its prefix.
    mutating func variableName(_ element: String, _ name: Sx) throws {
        switch name {
        case .variable(let uri, let local):
            text(element, local, [("URI", uri.isEmpty ? nil : uri)])
        case .str(let s):
            if let colon = s.firstIndex(of: ":"), !s.hasPrefix("Q{") {
                text(element, String(s[s.index(after: colon)...]), [("prefix", String(s[..<colon]))])
            } else {
                text(element, s)
            }
        default: throw Self.unsupported("variable name")
        }
    }

    /// A function name: a bare string, (:qfunc PREFIX LOCAL) or (:qfunc
    /// (:uri U) LOCAL).
    mutating func functionName(_ element: String, _ name: Sx) throws {
        if case .str(let s) = name { return text(element, s) }
        let q = name.items
        guard name.head == "qfunc", q.count == 3, case .str(let local) = q[2] else {
            throw Self.unsupported("function-name")
        }
        if q[1].head == "uri", let uri = q[1].items.last?.string {
            text(element, local, [("URI", uri)])
        } else {
            text(element, local, [("prefix", q[1].string)])
        }
    }

    /// A type name, (PREFIX LOCAL): PREFIX a string, (:uri U) or NIL.
    mutating func typeName(_ element: String, _ prefix: Sx, _ local: Sx) throws {
        guard case .str(let l) = local else { throw Self.unsupported("type name") }
        if prefix.head == "uri", let uri = prefix.items.last?.string {
            text(element, l, [("URI", uri)])
        } else {
            let p = prefix.string
            text(element, l, [("prefix", (p?.isEmpty ?? true) ? nil : p)])
        }
    }

    // MARK: - Expressions

    static let binaryOps: [String: String] = [
        "eq": "eqOp", "ne": "neOp", "lt": "ltOp", "le": "leOp", "gt": "gtOp", "ge": "geOp",
        "=": "equalOp", "/=": "notEqualOp", "<": "lessThanOp", "<=": "lessThanOrEqualOp",
        ">": "greaterThanOp", ">=": "greaterThanOrEqualOp",
        "is": "isOp", "precedes": "nodeBeforeOp", "follows": "nodeAfterOp",
        "+": "addOp", "-": "subtractOp", "*": "multiplyOp", "div": "divOp", "idiv": "idivOp", "mod": "modOp",
        "union": "unionOp", "intersect": "intersectOp", "except": "exceptOp", "and": "andOp", "or": "orOp",
        "string-concat": "stringConcatenateOp", "to": "rangeSequenceExpr", "simple-map": "simpleMapExpr",
    ]

    static let axes: [String] = [
        "child", "descendant", "attribute", "self", "descendant-or-self", "following-sibling", "following",
        "parent", "ancestor", "preceding-sibling", "preceding", "ancestor-or-self", "namespace",
    ]

    static let kindTests: [String: String] = [
        "node": "anyKindTest", "text": "textTest", "comment": "commentTest",
        "namespace-node": "namespaceTest", "item": "anyItemType", "empty-sequence": "voidSequenceType",
    ]

    /// The computed attribute or namespace constructor's plist shape, not an
    /// axis step (EVAL::AXIS-HEAD-CONSTRUCTOR-P).
    static func isConstructor(_ f: Sx) -> Bool {
        guard let h = f.head, h == "attribute" || h == "namespace", f.items.count > 1,
              case .kw(let k) = f.items[1] else { return false }
        return ["name", "prefix", "prefix-expr", "namespace", "uri", "value"].contains(k)
    }

    mutating func expr(_ f: Sx) throws {
        guard let h = f.head else { throw Self.unsupported(f.isNil ? "nil" : "\(f)") }
        let a = Array(f.items.dropFirst())
        if let op = Self.binaryOps[h], a.count == 2 {
            return try element(op) { w in
                switch op {
                case "rangeSequenceExpr":
                    try w.wrapped("startExpr", a[0]); try w.wrapped("endExpr", a[1])
                case "simpleMapExpr":
                    try w.asPath(a[0]); try w.asPath(a[1])
                default:
                    try w.wrapped("firstOperand", a[0]); try w.wrapped("secondOperand", a[1])
                }
            }
        }
        if Self.axes.contains(h) {
            if Self.isConstructor(f) { return try computedConstructor(h, f) }
            return try element("pathExpr") { try $0.step(f) }
        }
        switch h {
        case "literal":
            guard case .str(let s)? = a.first else { throw Self.unsupported("literal") }
            element("stringConstantExpr") { $0.text("value", s) }
        case "number":
            switch a.first {
            case .int(let d)?: element("integerConstantExpr") { $0.text("value", d) }
            case .dec(let d)?: element("decimalConstantExpr") { $0.text("value", d) }
            case .dbl(let d)?: element("doubleConstantExpr") { $0.text("value", Self.doubleLexical(d)) }
            default: throw Self.unsupported("number")
            }
        case "variable":
            try element("varRef") { try $0.variableName("name", a.first ?? .nil) }
        case "context-item":
            element("contextItemExpr")
        case "sequence":
            try element("sequenceExpr") { w in
                for m in a { try w.expr(m) }
                // ONE member: written beside an empty sequence (CL's reason:
                // SEQUENCEEXPR collapses a one-child sequenceExpr)
                if a.count == 1 { w.element("sequenceExpr") }
            }
        case "placeholder":
            element("argumentPlaceholder")
        case "call":
            try element("functionCallExpr") { w in
                try w.functionName("functionName", a.first ?? .nil)
                try w.arguments(Array(a.dropFirst()))
            }
        case "named-fn-ref":
            guard a.count == 2, case .int(let n) = a[1] else { throw Self.unsupported("named-fn-ref") }
            try element("namedFunctionRef") { w in
                try w.functionName("functionName", a[0])
                w.element("integerConstantExpr") { $0.text("value", n) }
            }
        case "neg":
            try element("unaryMinusOp") { try $0.wrapped("operand", a[0]) }
        case "pos":
            try element("unaryPlusOp") { try $0.wrapped("operand", a[0]) }
        case "if":
            guard a.count == 3 else { throw Self.unsupported("if") }
            try element("ifThenElseExpr") { w in
                try w.wrapped("ifClause", a[0]); try w.wrapped("thenClause", a[1]); try w.wrapped("elseClause", a[2])
            }
        case "filter":
            try filterForm(f)
        case "path":
            try element("pathExpr") { w in
                var steps = a
                if let first = steps.first, first.head == "root", first.items.count == 2, first.items[1] == .kw("node") {
                    w.element("rootExpr")
                    steps.removeFirst()
                }
                for s in steps { try w.step(s) }
            }
        case "map-ctor":
            try element("mapConstructor") { w in
                for e in a {
                    guard case .pair(let k, let v) = e else { throw Self.unsupported("map-ctor") }
                    try w.element("mapConstructorEntry") { try $0.wrapped("mapKeyExpr", k); try $0.wrapped("mapValueExpr", v) }
                }
            }
        case "square-array":
            try element("arrayConstructor") { w in
                try w.element("squareArray") { for m in a { try $0.wrapped("arrayElem", m) } }
            }
        case "curly-array":
            try element("arrayConstructor") { w in
                try w.element("curlyArray") { if let m = a.first, !m.isNil { try $0.wrapped("arrayElem", m) } }
            }
        case "some", "every":
            try element("quantifiedExpr") { w in
                w.text("quantifier", h)
                for b in a.first?.items ?? [] { try w.quantifiedBinding(b) }
                try w.wrapped("predicateExpr", a.count > 1 ? a[1] : .nil)
            }
        case "inline-fn":
            try inlineFunction(a)
        case "instance-of":
            try element("instanceOfExpr") { try $0.wrapped("argExpr", a[0]); try $0.sequenceType("sequenceType", a[1]) }
        case "treat":
            try element("treatExpr") { try $0.wrapped("argExpr", a[0]); try $0.sequenceType("sequenceType", a[1]) }
        case "cast":
            try element("castExpr") { try $0.wrapped("argExpr", a[0]); try $0.singleType(a[1]) }
        case "castable":
            try element("castableExpr") { try $0.wrapped("argExpr", a[0]); try $0.singleType(a[1]) }
        case "element":
            try elementConstructor(f)
        case "text":
            try element("computedTextConstructor") { try $0.wrapped("argExpr", a.first ?? .nil) }
        case "comment":
            try element("computedCommentConstructor") { try $0.wrapped("argExpr", a.first ?? .nil) }
        case "document":
            let content = f.getf(1, "content")?.items ?? []
            if content.count > 1 { throw Self.unsupported("document several") }
            try element("computedDocumentConstructor") { try $0.wrapped("argExpr", content.first ?? .form("sequence")) }
        case "pi":
            let target = f.getf(1, "target") ?? .nil
            try element("computedPIConstructor") { w in
                if case .str(let t) = target { w.text("piTarget", t) } else { try w.wrapped("piTargetExpr", target) }
                try w.wrapped("piValueExpr", f.getf(1, "data") ?? .nil)
            }
        case "typeswitch":
            try typeswitch(a)
        case "switch":
            try element("switchExpr") { w in
                try w.wrapped("argExpr", a[0])
                for c in a.dropFirst() {
                    let ca = Array(c.items.dropFirst())
                    switch c.head {
                    case "case":
                        try w.element("switchExprCaseClause") { w in
                            for v in ca[0].items { try w.wrapped("switchCaseExpr", v) }
                            try w.wrapped("resultExpr", ca[1])
                        }
                    case "default":
                        try w.element("switchExprDefaultClause") { try $0.wrapped("resultExpr", ca[0]) }
                    default: throw Self.unsupported("switch clause")
                    }
                }
            }
        case "try":
            if a.dropFirst().contains(where: { $0.head == "finally" }) { throw Self.unsupported("finally") }
            try element("tryCatchExpr") { w in
                try w.wrapped("tryClause", a[0])
                for c in a.dropFirst() {
                    let ca = Array(c.items.dropFirst())
                    try w.element("catchClause") { w in
                        try w.element("catchErrorList") { w in for t in ca[0].items { try w.catchNameTest(t) } }
                        try w.wrapped("catchExpr", ca[1])
                    }
                }
            }
        case "extension":
            try element("extensionExpr") { w in
                for name in a.first?.items ?? [] {
                    try w.element("pragma") { w in
                        guard case .str(let n) = name else { throw Self.unsupported("pragma-name") }
                        if n.hasPrefix("Q{"), let close = n.firstIndex(of: "}") {
                            w.text("pragmaName", String(n[n.index(after: close)...]),
                                   [("URI", String(n[n.index(n.startIndex, offsetBy: 2)..<close]))])
                        } else {
                            w.qnameText("pragmaName", n)
                        }
                        w.element("pragmaContents")
                    }
                }
                if a.count > 1, !a[1].isNil { try w.wrapped("argExpr", a[1]) }
            }
        case "flwor":
            // copy modify and transform with are FLWORs in the IR (cl
            // plan-0516, copyModifyIR): written as theirs
            if try copyModify(a) { return }
            try element("flworExpr") { w in for c in a { try w.flworClause(c) } }
        case "for", "let":
            try element("flworExpr") { w in
                try w.element(h == "for" ? "forClause" : "letClause") { w in
                    for b in a.first?.items ?? [] {
                        let bi = Array(b.items.dropFirst())
                        let type = b.getf(3, "type")
                        if b.getf(3, "over") != nil { throw Self.unsupported("for over") }
                        if h == "for" {
                            try w.forItem(bi[0], bi[1], at: nil, type: type, allowingEmpty: false)
                        } else {
                            try w.letItem(bi[0], bi[1], type: type)
                        }
                    }
                }
                try w.wrapped("returnClause", a.count > 1 ? a[1] : .nil)
            }
        case "xquf-replace-value", "xquf-replace-node":
            // XQUF 3.0 §5.3's replace expression as Appendix E.1's
            // replaceExpr: the empty replaceValue for `replace value of node'
            guard a.count == 2 else { throw Self.unsupported(h) }
            try update("replaceExpr") { w in
                if h == "xquf-replace-value" { w.update("replaceValue") { _ in } }
                try w.updateWrapped("targetExpr", a[0])
                try w.updateWrapped("replacementExpr", a[1])
            }
        default:
            throw Self.unsupported(h)
        }
    }

    /// COPY-MODIFY-PARTS (cl plan-0516): (BINDINGS, MODIFY, RETURN) when the
    /// FLWOR whose clauses are CLAUSES is copyModifyIR's — let clauses over
    /// (:xquf-copy S) returning (:xquf-modify VARS M R), VARS the clauses'
    /// variables; nil for any other FLWOR.
    static func copyModifyParts(_ clauses: [Sx]) -> (bindings: [(Sx, Sx)], modify: Sx, result: Sx)? {
        guard clauses.count >= 2, let ret = clauses.last, ret.head == "return", ret.items.count == 2 else { return nil }
        let lets = clauses.dropLast()
        guard lets.allSatisfy({ $0.head == "let" && $0.items.count == 4 && $0.items[2] == .kw("=")
                                && $0.items[3].head == "xquf-copy" && $0.items[3].items.count == 2 }) else { return nil }
        let m = ret.items[1]
        guard m.head == "xquf-modify", m.items.count == 4,
              m.items[1] == .listOrNil(lets.map { .form("variable", [$0.items[1]]) }) else { return nil }
        return (lets.map { ($0.items[1], $0.items[3].items[1]) }, m.items[2], m.items[3])
    }

    /// Is F written as an element of Appendix E.1's xqxuf:expr substitution
    /// group (XQXUF-EXPRESSION-P)?
    static func isUpdateExpression(_ f: Sx) -> Bool {
        if ["xquf-insert", "xquf-delete", "xquf-replace-node", "xquf-replace-value", "xquf-rename",
            "xquf-invoke-updating"].contains(f.head ?? "") { return true }
        return f.head == "flwor" && copyModifyParts(Array(f.items.dropFirst())) != nil
    }

    /// EMIT-COPY-MODIFY (cl plan-0516): the FLWOR CLAUSES written as
    /// Appendix E.1's transformWithExpr (XQUF 3.0 §5.7) or copyModifyExpr
    /// (XQUF 3.0 §5.6), true; false, nothing written, for any other FLWOR.
    /// A transform with whose modify is not one xqxuf:expr is refused
    /// no-standard-spelling.
    mutating func copyModify(_ clauses: [Sx]) throws -> Bool {
        guard let (bindings, modify, result) = Self.copyModifyParts(clauses) else { return false }
        if bindings.count == 1 {
            let operand = bindings[0].1
            let u: Sx? = modify.head == "xquf-focus" && modify.items.count == 3 ? modify.items[2] : nil
            if Sx.list([.kw("flwor")] + clauses) == transformWithIR(operand, u) {
                if let u, !Self.isUpdateExpression(u) {
                    throw XQueryXNoStandardSpelling(reason: "transform with whose modify is :\(u.head ?? "?"), not one update expression: XQUF 3.0 Appendix E.1's transformWithExpr holds a pathExpr and at most one xqxuf:expr")
                }
                try update("transformWithExpr") { w in
                    try w.asPath(operand)
                    if let u { try w.expr(u) }
                }
                return true
            }
        }
        try update("copyModifyExpr") { w in
            try w.update("transformCopies") { w in
                for (variable, source) in bindings {
                    try w.update("transformCopy") { w in
                        try w.expr(.form("variable", [variable]))
                        try w.updateWrapped("copySource", source)
                    }
                }
            }
            try w.updateWrapped("modifyExpr", modify)
            try w.updateWrapped("returnExpr", result)
        }
        return true
    }

    mutating func arguments(_ args: [Sx]) throws {
        if args.isEmpty { return }
        try element("arguments") { for x in args { try $0.expr(x) } }
    }

    /// SBCL's printed double, its exponent marker `E' (EMIT-DOUBLE-LEXICAL).
    static func doubleLexical(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x > 0 ? "INF" : "-INF" }
        let m = abs(x)
        if m == 0 || (m >= 1e-3 && m < 1e7) {
            var s = "\(x)"
            if !s.contains(".") { s += ".0" }
            return s + "E0"
        }
        let e = Int(floor(log10(m)))
        var mantissa = x / pow(10, Double(e))
        if abs(mantissa) >= 10 { mantissa /= 10 }
        var s = "\(mantissa)"
        if !s.contains(".") { s += ".0" }
        return s + "E\(e)"
    }

    // MARK: - Postfix and paths

    static let primaryHeads: Set<String> = [
        "literal", "number", "variable", "context-item", "call", "sequence", "element", "text", "document",
        "comment", "pi", "named-fn-ref", "inline-fn", "map-ctor", "square-array", "curly-array",
    ]

    static func isPrimary(_ f: Sx) -> Bool {
        guard let h = f.head else { return false }
        if primaryHeads.contains(h) { return true }
        if h == "attribute" || h == "namespace" { return isConstructor(f) }
        if h == "filter", f.items.last?.head == "dynamic-call" { return true }
        return false
    }

    mutating func primary(_ f: Sx) throws {
        if Self.isPrimary(f) { return try expr(f) }
        try element("sequenceExpr") { try $0.expr(f) }
    }

    mutating func asPath(_ f: Sx) throws {
        if let h = f.head, h == "path" || (Self.axes.contains(h) && !Self.isConstructor(f))
            || (h == "filter" && !Self.isPrimary(f)) {
            return try expr(f)
        }
        try element("pathExpr") { w in
            try w.element("stepExpr") { w in try w.element("filterExpr") { try $0.primary(f) } }
        }
    }

    mutating func postfix(_ p: Sx) throws {
        switch p.head {
        case "dynamic-call":
            try element("arguments") { for x in p.items.dropFirst() { try $0.expr(x) } }
        case "lookup-op":
            try element("lookup") { try $0.lookupKey(p.items.count > 1 ? p.items[1] : .nil) }
        default:
            try element("predicate") { try $0.expr(p) }
        }
    }

    mutating func lookupKey(_ key: Sx) throws {
        switch key {
        case .star: element("star")
        case .int(let d): element("integerConstantExpr") { $0.text("value", d) }
        case .str(let s): text("NCName", s)
        default:
            guard key.head == "paren", key.items.count == 2 else { throw Self.unsupported("lookup-key") }
            try element("sequenceExpr") { try $0.expr(key.items[1]) }
        }
    }

    mutating func filterForm(_ f: Sx) throws {
        let base = f.items.count > 1 ? f.items[1] : .nil
        let postfixes = Array(f.items.dropFirst(2))
        let cut = postfixes.lastIndex { $0.head == "dynamic-call" }
        if let cut, cut == postfixes.count - 1 {
            let pre = Array(postfixes[..<cut])
            let k = (pre.lastIndex { $0.head == "dynamic-call" || $0.head == "lookup-op" } ?? -1) + 1
            let chain = Array(pre[..<k]), predicates = Array(pre[k...])
            try element("dynamicFunctionInvocationExpr") { w in
                try w.element("functionItem") { try $0.primary(chain.isEmpty ? base : .list([.kw("filter"), base] + chain)) }
                if !predicates.isEmpty { try w.element("predicates") { for p in predicates { try $0.expr(p) } } }
                try w.element("arguments") { for x in postfixes[cut].items.dropFirst() { try $0.expr(x) } }
            }
        } else {
            try element("pathExpr") { try $0.filterStep(f) }
        }
    }

    mutating func filterStep(_ f: Sx) throws {
        let isFilter = f.head == "filter" && !Self.isPrimary(f)
        let postfixes = isFilter ? Array(f.items.dropFirst(2)) : []
        let cut = postfixes.lastIndex { $0.head == "dynamic-call" }
        let base: Sx
        if !isFilter {
            base = f
        } else if let cut {
            base = .list([.kw("filter"), f.items[1]] + postfixes[...cut])
        } else {
            base = f.items[1]
        }
        let tail = cut.map { Array(postfixes[($0 + 1)...]) } ?? postfixes
        try element("stepExpr") { w in
            try w.element("filterExpr") { try $0.primary(base) }
            for p in tail { try w.postfix(p) }
        }
    }

    mutating func step(_ s: Sx) throws {
        if let h = s.head, Self.axes.contains(h), !Self.isConstructor(s) {
            let a = Array(s.items.dropFirst())
            return try element("stepExpr") { w in
                w.text("xpathAxis", h)
                try w.nodeTest(a.first ?? .nil)
                if a.count > 1 { try w.element("predicates") { for p in a.dropFirst() { try $0.expr(p) } } }
            }
        }
        try filterStep(s)
    }

    mutating func nodeTest(_ t: Sx) throws {
        switch t {
        case .kw("node"): element("anyKindTest")
        case .star: element("Wildcard")
        case .str(let s): text("nameTest", s)
        default:
            switch t.head {
            case "kind-test": try kindTest(t)
            case "qname", "qname-uri": try eqnameElement("nameTest", t)
            case "namespace", "namespace-uri", "wildcard-local": try wildcard(t)
            default: throw Self.unsupported("node test \(t.head ?? "?")")
            }
        }
    }

    mutating func wildcard(_ t: Sx) throws {
        guard t.items.count == 2, case .str(let s) = t.items[1] else { throw Self.unsupported("wildcard") }
        element("Wildcard") { w in
            switch t.head {
            case "namespace": w.text("NCName", s); w.element("star")
            case "namespace-uri": w.text("uri", s); w.element("star")
            default: w.element("star"); w.text("NCName", s)
            }
        }
    }

    mutating func eqnameElement(_ element: String, _ name: Sx) throws {
        if case .str(let s) = name { return text(element, s) }
        let q = name.items
        switch name.head {
        case "qname":
            guard q.count == 3, case .str(let l) = q[2] else { throw Self.unsupported("eqname") }
            text(element, l, [("prefix", q[1].string)])
        case "qname-uri":
            guard q.count == 3, case .str(let l) = q[2] else { throw Self.unsupported("eqname") }
            text(element, l, [("URI", q[1].string)])
        default:
            guard case .str(let l)? = q.first else { throw Self.unsupported("eqname") }
            text(element, l)
        }
    }

    mutating func kindTestName(_ element: String, _ name: Sx) throws {
        try self.element(element) { w in
            if name == .star { w.element("star") } else { try w.eqnameElement("QName", name) }
        }
    }

    mutating func kindTest(_ t: Sx) throws {
        let a = Array(t.items.dropFirst())
        guard case .kw(let kind)? = a.first else { throw Self.unsupported("kind-test") }
        switch kind {
        case "element", "attribute":
            try element(kind == "element" ? "elementTest" : "attributeTest") { w in
                if a.count > 1, !a[1].isNil { try w.kindTestName(kind == "element" ? "elementName" : "attributeName", a[1]) }
                if a.count > 2, !a[2].isNil { try w.eqnameElement("typeName", a[2]) }
                if a.count > 3, !a[3].isNil { w.element("nillable") }
            }
        case "processing-instruction":
            element("piTest") { w in if a.count > 1, case .str(let s) = a[1] { w.text("piTarget", s) } }
        case "document-node":
            try element("documentTest") { w in if a.count > 1, !a[1].isNil { try w.nodeTest(a[1]) } }
        case "schema-element": try eqnameElement("schemaElementTest", a.count > 1 ? a[1] : .nil)
        case "schema-attribute": try eqnameElement("schemaAttributeTest", a.count > 1 ? a[1] : .nil)
        default:
            guard let name = Self.kindTests[kind], a.count == 1 else { throw Self.unsupported("kind-test \(kind)") }
            element(name)
        }
    }

    // MARK: - Types

    mutating func itemType(_ item: Sx) throws {
        switch item.head {
        case "atomic-type":
            let q = item.items
            guard q.count == 3 else { throw Self.unsupported("atomic-type") }
            try typeName("atomicType", q[1], q[2])
        case "kind-test" where item.items.count == 2 && item.items[1] == .kw("item"):
            element("anyItemType")
        case "kind-test":
            try kindTest(item)
        default:
            throw Self.unsupported("item-type \(item.head ?? "?")")
        }
    }

    mutating func sequenceType(_ element: String, _ type: Sx) throws {
        let a = Array(type.items.dropFirst())
        guard let item = a.first else { throw Self.unsupported("seq-type") }
        try self.element(element) { w in
            if item.items.count == 2, item.head == "kind-test", item.items[1] == .kw("empty-sequence") {
                w.element("voidSequenceType")
                return
            }
            try w.itemType(item)
            if a.count > 1, case .kw(let occurrence) = a[1] { w.text("occurrenceIndicator", occurrence) }
        }
    }

    mutating func singleType(_ type: Sx) throws {
        let a = Array(type.items.dropFirst())
        guard let t = a.first, t.head == "atomic-type", t.items.count == 3 else { throw Self.unsupported("cast-target") }
        try element("singleType") { w in
            try w.typeName("atomicType", t.items[1], t.items[2])
            if a.count > 1, a[1] == .kw("optional") { w.element("optional") }
        }
    }

    // MARK: - Constructors

    mutating func qnameText(_ element: String, _ name: String) {
        if let colon = name.firstIndex(of: ":") {
            text(element, String(name[name.index(after: colon)...]), [("prefix", String(name[..<colon]))])
        } else {
            text(element, name)
        }
    }

    /// The parts an attribute value was built from (ATTRIBUTE-VALUE-PARTS):
    /// strings, and enclosed expressions.
    static func attributeValueParts(_ v: Sx) throws -> [Sx] {
        switch v.head {
        case "string-concat":
            return try attributeValueParts(v.items[1]) + attributeValueParts(v.items[2])
        case "literal":
            guard case .str(let s)? = v.items.dropFirst().first else { throw unsupported("attribute-value") }
            return s.isEmpty ? [] : [.str(s)]
        case "call":
            let q = v.items
            if q.count == 4, q[1] == .list([.kw("qfunc"), .list([.kw("uri"), .str("http://www.w3.org/2005/xpath-functions")]), .str("string-join")]),
               q[3] == .list([.kw("literal"), .str(" ")]) {
                return [q[2]]
            }
            throw unsupported("attribute-value call")
        default:
            throw unsupported("attribute-value \(v.head ?? "?")")
        }
    }

    mutating func directAttribute(_ attribute: Sx) throws {
        let parts = try Self.attributeValueParts(attribute.getf(1, "value") ?? .nil)
        guard case .str(let name)? = attribute.getf(1, "name") else { throw Self.unsupported("attribute name") }
        try element("attributeConstructor") { w in
            w.qnameText("attributeName", name)
            if parts.allSatisfy({ $0.string != nil }) {
                w.text("attributeValue", parts.compactMap(\.string).joined())
            } else {
                try w.element("attributeValueExpr") { w in
                    for p in parts {
                        if let s = p.string { w.element("stringConstantExpr") { $0.text("value", s) } } else { try w.expr(p) }
                    }
                }
            }
        }
    }

    mutating func computedName(_ name: Sx, _ namespace: Sx?) throws {
        if case .str(let s) = name, let ns = namespace?.string {
            text("tagName", s, [("URI", ns)])
        } else if case .str(let s) = name {
            qnameText("tagName", s)
        } else {
            try wrapped("tagNameExpr", name)
        }
    }

    mutating func elementConstructor(_ f: Sx) throws {
        let name = f.getf(1, "name") ?? .nil
        let namespace = f.getf(1, "namespace").flatMap { $0.isNil ? nil : $0 }
        let namespaces = f.getf(1, "namespaces")?.items ?? []
        let attrs = f.getf(1, "attrs")?.items ?? []
        let content = f.getf(1, "content")?.items ?? []
        if case .str(let n) = name, namespace == nil {
            try element("elementConstructor") { w in
                w.qnameText("tagName", n)
                if !namespaces.isEmpty || !attrs.isEmpty {
                    try w.element("attributeList") { w in
                        for b in namespaces {
                            guard case .pair(let p, let u) = b else { throw Self.unsupported("namespace declaration") }
                            w.element("namespaceDeclaration") { w in
                                if let p = p.string, !p.isEmpty { w.text("prefix", p) }
                                w.text("uri", u.string ?? "")
                            }
                        }
                        for a in attrs { try w.directAttribute(a) }
                    }
                }
                if !content.isEmpty { try w.element("elementContent") { for c in content { try $0.expr(c) } } }
            }
        } else {
            if !namespaces.isEmpty || !attrs.isEmpty || content.count > 1 { throw Self.unsupported("element computed-with-direct-parts") }
            try element("computedElementConstructor") { w in
                try w.computedName(name, namespace)
                if let c = content.first { try w.wrapped("contentExpr", c) }
            }
        }
    }

    mutating func computedConstructor(_ h: String, _ f: Sx) throws {
        if h == "attribute" {
            try element("computedAttributeConstructor") { w in
                try w.computedName(f.getf(1, "name") ?? .nil, f.getf(1, "namespace").flatMap { $0.isNil ? nil : $0 })
                try w.wrapped("valueExpr", f.getf(1, "value") ?? .nil)
            }
        } else {
            try element("computedNamespaceConstructor") { w in
                if let p = f.getf(1, "prefix"), let s = p.string { w.text("prefix", s) }
                else if let p = f.getf(1, "prefix-expr") { try w.wrapped("prefixExpr", p) }
                try w.wrapped("URIExpr", f.getf(1, "uri") ?? .nil)
            }
        }
    }

    // MARK: - typeswitch, try, inline functions, quantifiers

    mutating func typeswitch(_ a: [Sx]) throws {
        try element("typeswitchExpr") { w in
            try w.wrapped("argExpr", a[0])
            for clause in a.dropFirst() {
                var rest = Array(clause.items.dropFirst())
                var name: Sx?
                if rest.first == .kw("as") { name = rest[1]; rest = Array(rest.dropFirst(2)) }
                switch clause.head {
                case "case":
                    try w.element("typeswitchExprCaseClause") { w in
                        if let name { try w.variableName("variableBinding", name) }
                        let type = rest[0]
                        if type.head == "type-union" {
                            try w.element("sequenceTypeUnion") { w in
                                for m in type.items.dropFirst() { try w.sequenceType("sequenceType", m) }
                            }
                        } else {
                            try w.sequenceType("sequenceType", type)
                        }
                        try w.wrapped("resultExpr", rest[1])
                    }
                case "default":
                    try w.element("typeswitchExprDefaultClause") { w in
                        if let name { try w.variableName("variableBinding", name) }
                        try w.wrapped("resultExpr", rest[0])
                    }
                default: throw Self.unsupported("typeswitch clause")
                }
            }
        }
    }

    mutating func catchNameTest(_ t: Sx) throws {
        if t == .kw("wildcard") || t.head == "wildcard" { return element("Wildcard") }
        let q = Array(t.items.dropFirst())
        guard q.count == 2 else { throw Self.unsupported("catch name test") }
        let prefix = q[0], local = q[1]
        if local == .kw("any"), prefix.head == "uri" {
            element("Wildcard") { w in w.text("uri", prefix.items.last?.string ?? ""); w.element("star") }
        } else if local == .kw("any") {
            element("Wildcard") { w in w.text("NCName", prefix.string ?? ""); w.element("star") }
        } else if prefix == .kw("any") {
            element("Wildcard") { w in w.element("star"); w.text("NCName", local.string ?? "") }
        } else if prefix.head == "uri" {
            text("nameTest", local.string ?? "", [("URI", prefix.items.last?.string)])
        } else {
            text("nameTest", local.string ?? "", [("prefix", prefix.string)])
        }
    }

    mutating func inlineFunction(_ a: [Sx]) throws {
        guard a.count >= 3 else { throw Self.unsupported("inline-fn") }
        let opts = Sx.list([.kw("opts")] + a.dropFirst(3))
        try element("inlineFunctionExpr") { w in
            try w.declarationAnnotations(opts, skip: 1)
            try w.element("paramList") { w in
                for p in a[0].items {
                    let pi = p.items
                    try w.element("param") { w in
                        try w.variableName("varName", pi.count > 1 ? pi[1] : .nil)
                        if pi.count > 2, !pi[2].isNil { try w.sequenceType("typeDeclaration", pi[2]) }
                    }
                }
            }
            if !a[1].isNil { try w.sequenceType("typeDeclaration", a[1]) }
            try w.wrapped("functionBody", a[2])
        }
    }

    mutating func quantifiedBinding(_ b: Sx) throws {
        let bi = Array(b.items.dropFirst())
        try element("quantifiedExprInClause") { w in
            try w.element("typedVariableBinding") { w in
                try w.variableName("varName", bi[0])
                if let t = b.getf(3, "type") { try w.sequenceType("typeDeclaration", t) }
            }
            try w.wrapped("sourceExpr", bi[1])
        }
    }

    /// The <annotation> children for a declaration whose plist (after
    /// SKIP items) is OPTS (EMIT-DECLARATION-ANNOTATIONS).
    mutating func declarationAnnotations(_ opts: Sx, skip: Int) throws {
        if let annotations = opts.getf(skip, "annotations"), !annotations.isNil {
            for a in annotations.items {
                // ((URI . LOCAL) VALUE …)
                guard case .pair(.str(let uri), .str(let local))? = a.items.first else {
                    throw Self.unsupported("annotation")
                }
                try element("annotation") { w in
                    w.text("annotationName", local, [("URI", uri == "http://www.w3.org/2012/xquery" ? nil : uri)])
                    let values = Array(a.items.dropFirst())
                    if !values.isEmpty {
                        try w.element("arguments") { w in
                            for v in values {
                                guard v.head == "literal" || v.head == "number" else { throw Self.unsupported("annotation constant") }
                                try w.expr(v)
                            }
                        }
                    }
                }
            }
        } else if let p = opts.getf(skip, "private"), !p.isNil {
            element("annotation") { $0.text("annotationName", "private") }
        }
    }

    // MARK: - FLWOR

    mutating func typedBinding(_ name: Sx, _ type: Sx?) throws {
        try element("typedVariableBinding") { w in
            try w.variableName("varName", name)
            if let type, !type.isNil { try w.sequenceType("typeDeclaration", type) }
        }
    }

    mutating func forItem(_ name: Sx, _ e: Sx, at: Sx?, type: Sx?, allowingEmpty: Bool) throws {
        try element("forClauseItem") { w in
            try w.typedBinding(name, type)
            if allowingEmpty { w.element("allowingEmpty") }
            if let at, !at.isNil { try w.variableName("positionalVariableBinding", at) }
            try w.wrapped("forExpr", e)
        }
    }

    mutating func letItem(_ name: Sx, _ e: Sx, type: Sx?) throws {
        try element("letClauseItem") { w in
            try w.typedBinding(name, type)
            try w.wrapped("letExpr", e)
        }
    }

    mutating func flworClause(_ c: Sx) throws {
        let a = Array(c.items.dropFirst())
        switch c.head {
        case "for":
            if c.getf(2, "over") != nil { throw Self.unsupported("for over") }
            try element("forClause") { w in
                try w.forItem(a[0], c.getf(2, "in") ?? .nil, at: c.getf(2, "at"), type: c.getf(2, "type"),
                              allowingEmpty: !(c.getf(2, "allowing-empty")?.isNil ?? true))
            }
        case "let":
            try element("letClause") { try $0.letItem(a[0], c.getf(2, "=") ?? .nil, type: c.getf(2, "type")) }
        case "where":
            try wrapped("whereClause", a[0])
        case "count":
            try element("countClause") { w in try w.element("varRef") { try $0.variableName("name", a[0]) } }
        case "return":
            try wrapped("returnClause", a[0])
        case "order-by":
            try element("orderByClause") { w in for spec in a { try w.orderSpec(spec) } }
        case "group-by":
            try element("groupByClause") { w in
                for key in a {
                    try w.element("groupingSpec") { w in
                        if key.head == nil, case .list(let ki) = key {
                            try w.variableName("varName", ki[0])
                            if key.getf(1, "type") != nil { throw Self.unsupported("group-by typed key") }
                            if let coll = key.getf(1, "collation")?.string { w.text("collation", coll) }
                        } else {
                            try w.variableName("varName", key)
                        }
                    }
                }
            }
        default:
            throw Self.unsupported("flwor-clause \(c.head ?? "?")")
        }
    }

    mutating func orderSpec(_ spec: Sx) throws {
        let s = spec.items
        guard let e = s.first else { throw Self.unsupported("order spec") }
        let descending = s.count > 1 && s[1] == .kw("desc")
        let empty = spec.getf(2, "empty")
        let collation = spec.getf(2, "collation")?.string
        try element("orderBySpec") { w in
            try w.wrapped("orderByExpr", e)
            if descending || empty != nil || collation != nil {
                w.element("orderModifier") { w in
                    if descending { w.text("orderingKind", "descending") }
                    if case .kw(let k)? = empty { w.text("emptyOrderingMode", "empty \(k)") }
                    if let collation { w.text("collation", collation) }
                }
            }
        }
    }

    // MARK: - Modules

    static let outerStamps: Set<String> = ["prolog-namespaces", "serialization-parameters", "construction-mode", "import-schemas"]
    static let innerStamps: Set<String> = ["static-base-uri", "default-collation", "default-order-empty",
                                           "element-namespace-fixed", "default-element-namespace",
                                           "decimal-formats", "copy-namespaces"]

    /// FORM without the stamps of HEADS around it, and each stamp's value.
    static func peel(_ heads: Set<String>, _ form: Sx) -> (Sx, [String: Sx]) {
        var form = form
        var settings: [String: Sx] = [:]
        while let h = form.head, heads.contains(h), form.items.count == 3 {
            if settings[h] == nil { settings[h] = form.items[1] }
            form = form.items[2]
        }
        return (form, settings)
    }

    /// A declaration's expression without the module's inner stamps, which
    /// must be the body's (STRIP-INNER-STAMPS).
    static func strip(_ form: Sx, _ settings: [String: Sx]) throws -> Sx {
        let (core, own) = peel(innerStamps, form)
        guard own == settings else { throw unsupported("stamps declaration-differs") }
        return core
    }

    mutating func mainModule(_ ir: Sx, _ namespaces: [(String, String)]) throws {
        let (core, outer) = Self.peel(Self.outerStamps, ir)
        let isModule = core.head == "main-module"
        let prolog = isModule ? (core.getf(1, "prolog")?.items ?? []) : []
        let (body, inner) = Self.peel(Self.innerStamps, isModule ? (core.getf(1, "body") ?? .nil) : core)
        try element("mainModule") { w in
            try w.prologElement(prolog, namespaces, outer, inner)
            try w.wrapped("queryBody", body)
        }
    }

    mutating func libraryModule(_ ir: Sx, _ namespaces: [(String, String)]) throws {
        let prolog = ir.getf(1, "prolog")?.items ?? []
        var inner: [String: Sx] = [:]
        for d in prolog {
            let form: Sx?
            switch d.head {
            case "function": form = d.getf(2, "body")
            case "variable": form = d.getf(2, "=") ?? d.getf(2, "external")
            default: form = nil
            }
            if let form, !form.isNil { inner = Self.peel(Self.innerStamps, form).1; break }
        }
        try element("libraryModule") { w in
            w.element("moduleDecl") { w in
                w.text("prefix", ir.getf(1, "prefix")?.string ?? "")
                w.text("uri", ir.getf(1, "uri")?.string ?? "")
            }
            try w.prologElement(prolog, namespaces, [:], inner)
        }
    }

    static let serializationNamespace = "http://www.w3.org/2010/xslt-xquery-serialization"

    mutating func prologElement(_ prolog: [Sx], _ namespaces: [(String, String)],
                                _ outer: [String: Sx], _ inner: [String: Sx]) throws {
        // PROLOG-NAMESPACE-PLAN
        let schemas = outer["import-schemas"]?.items ?? []
        let schemaURIs = schemas.compactMap { s -> String? in
            if case .pair(let u, _) = s { return u.string }
            return s.items.first?.string
        }
        let den = inner["default-element-namespace"]?.string
        let denByImport = den.map { d in schemaURIs.contains(d) && !namespaces.contains { $0.1 == d } } ?? false
        var claimed: [(String, String)] = []
        for u in schemaURIs { if let b = namespaces.first(where: { $0.1 == u }) { claimed.append(b) } }
        for d in prolog where d.head == "import-module" {
            let di = d.items
            if di.count > 2, let p = di[1].string, let u = di[2].string { claimed.append((p, u)) }
        }
        var declared = namespaces.filter { b in !claimed.contains { $0 == b } }
        let bound = namespaces.first { $0.1 == Self.serializationNamespace }
        let outputPrefix = bound?.0 ?? "output"
        if outer["serialization-parameters"] != nil, bound == nil {
            declared.append((outputPrefix, Self.serializationNamespace))
        }
        let hasInner = Self.innerStamps.contains { inner[$0] != nil }
        guard !prolog.isEmpty || !declared.isEmpty || !outer.isEmpty || hasInner else { return }
        try element("prolog") { w in
            for (p, u) in declared {
                w.element("namespaceDecl") { w in w.text("prefix", p); w.text("uri", u) }
            }
            try w.setters(outer, inner, denByImport)
            // the schema and module imports
            for s in schemas {
                let uri: String, locations: [Sx]
                switch s {
                case .pair(let u, let l): uri = u.string ?? ""; locations = l.items
                default: uri = s.items.first?.string ?? ""; locations = Array(s.items.dropFirst())
                }
                w.element("schemaImport") { w in
                    if let b = namespaces.first(where: { $0.1 == uri }) {
                        w.text("namespacePrefix", b.0)
                    } else if uri == den {
                        w.element("defaultElementNamespace")
                    }
                    w.text("targetNamespace", uri)
                    for l in locations { if let l = l.string { w.text("targetLocation", l) } }
                }
            }
            for d in prolog where d.head == "import-module" {
                let di = d.items
                w.element("moduleImport") { w in
                    if di.count > 1, let p = di[1].string { w.text("namespacePrefix", p) }
                    w.text("targetNamespace", di.count > 2 ? di[2].string ?? "" : "")
                    for l in (di.count > 3 ? di[3].items : []) { if let l = l.string { w.text("targetLocation", l) } }
                }
            }
            for d in prolog where d.head != "import-module" { try w.partTwo(d, inner) }
            for p in outer["serialization-parameters"]?.items ?? [] {
                guard case .pair(let l, let v) = p, let local = l.string else { throw Self.unsupported("output option") }
                w.element("optionDecl") { w in
                    w.text("optionName", local, [("prefix", outputPrefix)])
                    w.text("optionContents", v.string ?? "")
                }
            }
        }
    }

    mutating func setters(_ outer: [String: Sx], _ inner: [String: Sx], _ denByImport: Bool) throws {
        if inner["element-namespace-fixed"] != nil { throw Self.unsupported("element-namespace-fixed") }
        if let den = inner["default-element-namespace"]?.string, !denByImport {
            element("defaultNamespaceDecl") { w in
                w.text("defaultNamespaceCategory", "element")
                w.text("uri", den)
            }
        }
        if let base = inner["static-base-uri"]?.string { text("baseUriDecl", base) }
        if case .kw(let mode)? = outer["construction-mode"] { text("constructionDecl", mode) }
        if let copy = inner["copy-namespaces"], copy.items.count == 2,
           case .kw(let preserve) = copy.items[0], case .kw(let inherit) = copy.items[1] {
            element("copyNamespacesDecl") { w in
                w.text("preserveMode", preserve)
                w.text("inheritMode", inherit)
            }
        }
        if case .kw(let empty)? = inner["default-order-empty"] { text("emptyOrderingDecl", "empty \(empty)") }
        if let collation = inner["default-collation"]?.string { text("defaultCollationDecl", collation) }
        if let formats = inner["decimal-formats"], !formats.isNil {
            // decimal formats: not met by the slice's texts
            throw Self.unsupported("decimal-formats")
        }
    }

    mutating func partTwo(_ d: Sx, _ inner: [String: Sx]) throws {
        switch d.head {
        case "function":
            let di = d.items
            if d.getf(2, "public") != nil { throw Self.unsupported("function annotations") }
            try element("functionDecl") { w in
                try w.declarationAnnotations(d, skip: 2)
                let q = di[1].items
                guard q.count == 2 else { throw Self.unsupported("function name") }
                try w.typeName("functionName", q[0], q[1])
                try w.element("paramList") { w in
                    for p in d.getf(2, "params")?.items ?? [] {
                        try w.element("param") { w in
                            if case .list(let pi) = p {
                                try w.variableName("varName", pi[0])
                                if let t = p.getf(1, "type") { try w.sequenceType("typeDeclaration", t) }
                            } else {
                                try w.variableName("varName", p)
                            }
                        }
                    }
                }
                if let rt = d.getf(2, "return-type"), !rt.isNil { try w.sequenceType("typeDeclaration", rt) }
                if let body = d.getf(2, "body"), !body.isNil {
                    try w.wrapped("functionBody", try Self.strip(body, inner))
                } else {
                    w.element("externalDefinition")
                }
            }
        case "variable":
            if d.getf(2, "public") != nil { throw Self.unsupported("variable annotations") }
            let name = d.items[1]
            let external = d.items.dropFirst(2).contains(.kw("external"))
            try element("varDecl") { w in
                try w.declarationAnnotations(d, skip: 2)
                try w.variableName("varName", name)
                if let t = d.getf(2, "type"), !t.isNil { try w.sequenceType("typeDeclaration", t) }
                if external {
                    try w.element("external") { w in
                        if let v = d.getf(2, "external"), !v.isNil { try w.wrapped("varValue", try Self.strip(v, inner)) }
                    }
                } else {
                    try w.wrapped("varValue", try Self.strip(d.getf(2, "=") ?? .nil, inner))
                }
            }
        case "context-item-decl":
            if d.getf(1, "context-value") != nil { throw Self.unsupported("context-item-decl context-value") }
            let external = d.items.dropFirst().contains(.kw("external"))
            let value = d.getf(1, "value")
            try element("contextItemDecl") { w in
                if let t = d.getf(1, "type"), t.items.count > 1 {
                    try w.element("contextItemType") { try $0.itemType(t.items[1]) }
                }
                if external {
                    try w.element("external") { w in
                        if let value, !value.isNil { try w.wrapped("varValue", try Self.strip(value, inner)) }
                    }
                } else {
                    try w.wrapped("varValue", try Self.strip(value ?? .nil, inner))
                }
            }
        default:
            throw Self.unsupported("prolog \(d.head ?? "?")")
        }
    }
}
