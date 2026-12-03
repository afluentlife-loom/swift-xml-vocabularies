/// Parse tree to IR: a port of the CL reader's src/xquery/actions.lisp
/// (its XQuery 3.1 part, and the XPath 3.1 grammar's two actions of
/// plan-0031) and of the owners it builds through (src/xquery/ast.lisp,
/// src/parser/grammar.lisp). ONE PRODUCTION AT A TIME, keyed by name; a
/// production with one sub-production and no terminal of its own passes
/// through (the PASS-THROUGH RULE); anything else without an action is
/// refused by name, never guessed at.
///
/// The IR is the CL engine's, so Write.swift writes it as the export does
/// and the export is the oracle. Where a CL owner raises a static error
/// while the query is read, the same code is raised here (ReadError).
///
/// Rust's crates/xquery-parser (plan-0030), the first port, was read
/// beside actions.lisp; where the two differ, actions.lisp at 2a6f7bfc is
/// what this follows.

/// A static error the reader raises, or a production it has no action for
/// (code "unsupported").
/// cl plan-0490: the code of a refusal BY NAME of an XQuery Update Facility
/// 3.0 form (cl plan-0477 F4 (1)). The merged grammar reads each updating
/// form (GrammarGenerator.merge), and the reader refuses it with this code
/// and the form's name — never the grammar's generic XPST0003 — until the
/// evaluator is built; XQueryModule makes it XQueryNotSupported
/// `xquf-eval: NAME'.
public let xqufEval = "xquf-eval"

public struct ReadError: Error, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

let fnURI = "http://www.w3.org/2005/xpath-functions"
let xqueryNS = "http://www.w3.org/2012/xquery"

/// XPath's implicit bindings (DOM::+IMPLICIT-NAMESPACE-BINDINGS+).
public let implicitNamespaces: [(String, String)] = [
    ("xml", "http://www.w3.org/XML/1998/namespace"),
    ("xs", "http://www.w3.org/2001/XMLSchema"),
    ("fn", "http://www.w3.org/2005/xpath-functions"),
    ("math", "http://www.w3.org/2005/xpath-functions/math"),
    ("map", "http://www.w3.org/2005/xpath-functions/map"),
    ("array", "http://www.w3.org/2005/xpath-functions/array"),
    ("err", "http://www.w3.org/2005/xqt-errors"),
]

/// XQuery 3.1 §4.13's prefixes beyond XPath's (+XQUERY-PREDECLARED-NAMESPACES+).
public let xqueryPredeclaredNamespaces: [(String, String)] = [
    ("xsi", "http://www.w3.org/2001/XMLSchema-instance"),
    ("local", "http://www.w3.org/2005/xquery-local-functions"),
]

/// +XQX-PREDECLARED-NAMESPACES+ (XQuery 3.1 §2.1.1).
let xqxPredeclared: [(String, String)] = [
    ("xml", "http://www.w3.org/XML/1998/namespace"),
    ("xs", "http://www.w3.org/2001/XMLSchema"),
    ("xsi", "http://www.w3.org/2001/XMLSchema-instance"),
    ("fn", "http://www.w3.org/2005/xpath-functions"),
    ("math", "http://www.w3.org/2005/xpath-functions/math"),
    ("map", "http://www.w3.org/2005/xpath-functions/map"),
    ("array", "http://www.w3.org/2005/xpath-functions/array"),
    ("err", "http://www.w3.org/2005/xqt-errors"),
    ("local", "http://www.w3.org/2005/xquery-local-functions"),
]

let reservedNamespaces: Set<String> = [
    "http://www.w3.org/XML/1998/namespace",
    "http://www.w3.org/2001/XMLSchema",
    "http://www.w3.org/2001/XMLSchema-instance",
    "http://www.w3.org/2005/xpath-functions",
    "http://www.w3.org/2005/xpath-functions/math",
    "http://www.w3.org/2012/xquery",
    "http://www.w3.org/2005/xpath-functions/array",
    "http://www.w3.org/2005/xpath-functions/map",
]

func lookup(_ table: [(String, String)], _ key: String) -> String? {
    table.first { $0.0 == key }?.1
}

/// EQNAME-PARTS' answer.
enum Name {
    case local(String)
    case prefixed(String, String)
    case uri(String, String)
}

/// COLLAPSE-XML-WHITESPACE.
func collapseWhitespace(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    var pending = false, started = false
    for c in s.unicodeScalars {
        if Notes.isXMLSpace(c.value) {
            pending = started
        } else {
            if pending { out.append(" ") }
            pending = false
            started = true
            out.append(c)
        }
    }
    return String(out)
}

func splitColon(_ s: String) -> (String, String)? {
    guard let c = s.firstIndex(of: ":") else { return nil }
    return (String(s[..<c]), String(s[s.index(after: c)...]))
}

/// The reader's state: *SOURCE*, the mode, and the specials the module
/// actions bind.
final class Reader {
    let src: [UInt32]
    let mode: Mode
    /// *READER-NAMESPACES*
    var ns: [(String, String)] = []
    /// *BOUNDARY-SPACE-PRESERVE*
    var boundaryPreserve = false
    /// *DEFAULT-FUNCTION-NAMESPACE*
    var defaultFunctionNamespace: String?
    /// FN::*XML-CHARACTER-VERSION* is "1.1"
    var xml11 = false
    /// CK:*LANGUAGE-VERSION* is :4.0 in Mode.xquery (Peg.v40)
    var v40 = false

    init(_ src: [UInt32], mode: Mode) {
        self.src = src
        self.mode = mode
    }

    var xquery: Bool { mode == .xquery }

    func text(_ s: Int, _ e: Int) -> String {
        var v = String.UnicodeScalarView()
        for c in src[s..<e] { v.append(Unicode.Scalar(c) ?? "\u{FFFD}") }
        return String(v)
    }

    func text(_ n: PNode) -> String { text(n.start, n.end) }

    func opText(_ n: PNode) -> String { Notes.trimXMLSpace(text(n)) }

    func tokens(_ n: PNode) -> [String] {
        n.kids.compactMap { if case .token(let s, let e) = $0 { return text(s, e) } else { return nil } }
    }

    func hasToken(_ n: PNode, _ t: String) -> Bool { tokens(n).contains(t) }

    /// cl plan-0490: the name of the XQuery Update Facility 3.0 form N is,
    /// if it is one: XQUF 3.0 §2.2's basic updating expressions, the
    /// updating function call, copy modify, and a TransformWithExpr with its
    /// suffix (without one it is the level CastExpr reads through).
    func updatingForm(_ n: PNode) -> String? {
        switch n.name {
        case .InsertExpr: return "insert (XQUF 3.0 §5.1)"
        case .DeleteExpr: return "delete (XQUF 3.0 §5.2)"
        case .ReplaceExpr:
            return hasToken(n, "value") ? "replace value of node (XQUF 3.0 §5.3)" : "replace node (XQUF 3.0 §5.3)"
        case .RenameExpr: return "rename (XQUF 3.0 §5.4)"
        case .UpdatingFunctionCall: return "invoke updating (XQUF 3.0 §5.5)"
        case .CopyModifyExpr: return "copy modify (XQUF 3.0 §5.6)"
        case .TransformWithExpr where hasToken(n, "transform"): return "transform with (XQUF 3.0 §5.7)"
        default: return nil
        }
    }

    func unsupported<T>(_ n: PNode) throws -> T {
        throw ReadError("unsupported", "no s-xquery action for \(n.name.text) — \(text(n).prefix(80))")
    }

    func need(_ n: PNode?, _ what: ProductionName, in parent: PNode) throws -> PNode {
        guard let n else { throw ReadError("internal", "no \(what.text) under \(parent.name.text)") }
        return n
    }

    func child(_ n: PNode, _ name: ProductionName) throws -> PNode {
        try need(n.child(name), name, in: n)
    }

    // MARK: - TRANSFORM

    func transform(_ n: PNode) throws -> Sx {
        // the XPath 4.0 mode's readings first (Actions40.swift)
        if mode.is40, let ir = try transform40(n) { return ir }
        switch n.name {
        case .OrExpr: return try ladder(n, ["or": "or"])
        case .AndExpr: return try ladder(n, ["and": "and"])
        case .ComparisonExpr:
            return try ladder(n, ["=": "=", "!=": "/=", "<": "<", "<=": "<=", ">": ">", ">=": ">=",
                                  "eq": "eq", "ne": "ne", "lt": "lt", "le": "le", "gt": "gt", "ge": "ge",
                                  "is": "is", "<<": "precedes", ">>": "follows"])
        case .StringConcatExpr: return try ladder(n, ["||": "string-concat"])
        case .AdditiveExpr: return try ladder(n, ["+": "+", "-": "-"])
        case .MultiplicativeExpr: return try ladder(n, ["*": "*", "div": "div", "idiv": "idiv", "mod": "mod"])
        case .UnionExpr: return try ladder(n, ["union": "union", "|": "union"])
        case .IntersectExceptExpr: return try ladder(n, ["intersect": "intersect", "except": "except"])
        case .SimpleMapExpr: return try ladder(n, ["!": "simple-map"])
        case .RangeExpr: return try ladder(n, ["to": "to"])
        case .UnaryExpr:
            var e = try transform(n.subs[0])
            for op in tokens(n).reversed() {
                e = op == "-" ? .form("neg", [e]) : .form("pos", [e])
            }
            return e
        case .ArrowExpr: return try arrow(n)
        case .Expr:
            let parts = try n.subs.map(transform)
            if parts.count > 1 {
                var v: [Sx] = [.kw("sequence")]
                for x in parts { v.append(contentsOf: sequenceMembers(x)) }
                return .list(v)
            }
            return parts[0]
        case .IfExpr:
            let es = n.children(.ExprSingle)
            return .form("if", [try transform(try child(n, .Expr)), try transform(es[0]), try transform(es[1])])
        case .SwitchExpr:
            var v: [Sx] = [.kw("switch"), try transform(try child(n, .Expr))]
            for c in n.children(.SwitchCaseClause) { v.append(try transform(c)) }
            v.append(.form("default", [try transform(try child(n, .ExprSingle))]))
            return .list(v)
        case .SwitchCaseClause:
            let vals = try n.children(.SwitchCaseOperand).map(transform)
            return .form("case", [Sx.listOrNil(vals), try transform(try child(n, .ExprSingle))])
        case .TypeswitchExpr:
            var v: [Sx] = [.kw("typeswitch"), try transform(try child(n, .Expr))]
            for c in n.children(.CaseClause) { v.append(try transform(c)) }
            let body = try transform(try child(n, .ExprSingle))
            if let variable = try typeswitchBinding(n) {
                v.append(.form("default", [.kw("as"), variable, body]))
            } else {
                v.append(.form("default", [body]))
            }
            return .list(v)
        case .CaseClause:
            let type = try transform(try child(n, .SequenceTypeUnion))
            let body = try transform(try child(n, .ExprSingle))
            if let variable = try typeswitchBinding(n) {
                return .form("case", [.kw("as"), variable, type, body])
            }
            return .form("case", [type, body])
        case .SequenceTypeUnion:
            let ts = try n.children(.SequenceType).map(transform)
            return ts.count > 1 ? .form("type-union", ts) : ts[0]
        case .ParenthesizedExpr:
            if let e = n.subs.first { return try transform(e) }
            return .form("sequence")
        case .ContextItemExpr:
            return .form("context-item")
        case .IntegerLiteral:
            return .form("number", [integerValue(n)])
        case .DecimalLiteral:
            return .form("number", [decimalValue(text(n))])
        case .DoubleLiteral:
            let t = text(n)
            guard let v = Double(t) else { throw ReadError("XPST0003", "double \(t)") }
            return .form("number", [v.isInfinite ? .kw("+inf") : .dbl(v)])
        case .StringLiteral:
            return .form("literal", [.str(try stringLiteralValue(text(n)))])
        case .VarRef:
            return .form("variable", [try varSymbol(try child(n, .VarName))])
        case .FunctionCall:
            let args = try argumentList(try child(n, .ArgumentList))
            return .list([.kw("call"), try functionName(try child(n, .EQName))] + args)
        case .NamedFunctionRef:
            return .form("named-fn-ref", [try functionName(try child(n, .EQName)),
                                          integerValue(try child(n, .IntegerLiteral))])
        case .InlineFunctionExpr: return try inlineFunction(n)
        case .PathExpr: return try pathExpr(n)
        case .RelativePathExpr:
            let steps = try pathSteps(n)
            return steps.count > 1 ? pathForm(steps[0], Array(steps.dropFirst())) : steps[0]
        case .AxisStep:
            var step = try transform(n.subs[0])
            if case .list(var v) = step, let pl = n.child(.PredicateList) {
                for pd in pl.subs { v.append(try transform(pd)) }
                step = .list(v)
            }
            // XQuery 4.0's -or-self steps, as Mode.xpath40's (cl plan-0347)
            return v40 ? try axisStepForm(step) : step
        case .ForwardStep, .AbbrevForwardStep:
            return try axisStep(n)
        case .ReverseStep:
            if n.child(.AbbrevReverseStep) != nil { return .form("parent", [.kw("node")]) }
            return try axisStep(n)
        case .TypeDeclaration:
            return try transform(try child(n, .SequenceType))
        case .SequenceType:
            guard let item = n.child(.ItemType) else {
                return .form("seq-type", [.form("kind-test", [.kw("empty-sequence")])])
            }
            let it = try transform(item)
            if let o = n.child(.OccurrenceIndicator) {
                let k: String
                switch opText(o) {
                case "?": k = "?"
                case "*": k = "*"
                default: k = "+"
                }
                return .form("seq-type", [it, .kw(k)])
            }
            return .form("seq-type", [it])
        case .ItemType:
            if let k = n.subs.first { return try transform(k) }
            return .form("kind-test", [.kw("item")])
        case .AtomicOrUnionType: return try atomicType(n)
        case .AnyKindTest: return .form("kind-test", [.kw("node")])
        case .DocumentTest:
            if let inner = n.subs.first { return .form("kind-test", [.kw("document-node"), try transform(inner)]) }
            return .form("kind-test", [.kw("document-node")])
        case .TextTest: return .form("kind-test", [.kw("text")])
        case .CommentTest: return .form("kind-test", [.kw("comment")])
        case .NamespaceNodeTest: return .form("kind-test", [.kw("namespace-node")])
        case .PITest:
            var target: String?
            if let nc = n.child(.NCName) {
                target = opText(nc)
            } else if let l = n.child(.StringLiteral) {
                target = try stringLiteralValue(text(l))
            }
            var v: [Sx] = [.kw("kind-test"), .kw("processing-instruction")]
            if let target { v.append(.str(collapseWhitespace(target))) }
            return .list(v)
        case .AttributeTest:
            var v: [Sx] = [.kw("kind-test"), .kw("attribute")]
            if let nm = n.child(.AttribNameOrWildcard) { v.append(try nameOrWildcard(nm)) }
            if let t = n.child(.TypeName) { v.append(try kindTestName(t)) }
            return .list(v)
        case .SchemaAttributeTest:
            return .form("kind-test", [.kw("schema-attribute"), try kindTestName(try child(n, .AttributeDeclaration))])
        case .ElementTest:
            var v: [Sx] = [.kw("kind-test"), .kw("element")]
            if let nm = n.child(.ElementNameOrWildcard) { v.append(try nameOrWildcard(nm)) }
            if let t = n.child(.TypeName) {
                v.append(try kindTestName(t))
                if hasToken(n, "?") { v.append(.kw("nillable")) }
            }
            return .list(v)
        case .SchemaElementTest:
            return .form("kind-test", [.kw("schema-element"), try kindTestName(try child(n, .ElementDeclaration))])
        case .FunctionTest:
            guard let inner = n.subs.first(where: { $0.name == .AnyFunctionTest || $0.name == .TypedFunctionTest }) else {
                return try unsupported(n)
            }
            var test = try transform(inner)
            let names = try n.children(.Annotation).map(annotationName)
            try refuseAnnotations("function-test", names)
            if !names.isEmpty, case .list(var v) = test {
                v.append(.kw("annotations"))
                v.append(.list(names.map { .pair(.str($0.0), .str($0.1)) }))
                test = .list(v)
            }
            return test
        case .AnyFunctionTest: return .form("function-test", [.kw("wildcard")])
        case .TypedFunctionTest:
            var types = try n.children(.SequenceType).map(transform)
            let ret = types.removeLast()
            return .form("function-test", [Sx.listOrNil(types), ret])
        case .AnyMapTest: return .form("map-test")
        case .TypedMapTest:
            return .form("map-test", [try transform(try child(n, .AtomicOrUnionType)), try transform(try child(n, .SequenceType))])
        case .AnyArrayTest: return .form("array-test")
        case .TypedArrayTest: return .form("array-test", [try transform(try child(n, .SequenceType))])
        case .ParenthesizedItemType: return try transform(try child(n, .ItemType))
        case .InstanceofExpr, .TreatExpr:
            let operand = try transform(n.subs[0])
            guard let st = n.child(.SequenceType) else { return operand }
            return .form(n.name == .InstanceofExpr ? "instance-of" : "treat", [operand, try transform(st)])
        case .CastableExpr, .CastExpr:
            let operand = try transform(n.subs[0])
            guard let st = n.child(.SingleType) else { return operand }
            return .form(n.name == .CastExpr ? "cast" : "castable", [operand, try singleType(st)])
        case .Predicate: return try transform(try child(n, .Expr))
        case .PostfixExpr:
            let parts = n.subs
            let base = try transform(parts[0])
            if parts.count == 1 { return base }
            return postfixChain(base, try parts.dropFirst().map(postfixStep))
        case .UnaryLookup:
            return .form("filter", [.form("context-item"), .form("lookup-op", [try keySpecifier(try child(n, .KeySpecifier))])])
        case .ArgumentPlaceholder: return .form("placeholder")
        case .FLWORExpr:
            var clauses: [Sx] = []
            for c in n.subs { clauses.append(contentsOf: try flworClauses(c)) }
            return canonicalFLWOR(clauses)
        case .ForExpr:
            // XPath 3.1 [8] ForExpr ::= SimpleForClause "return" ExprSingle
            // (plan-0031): each SimpleForBinding read as FOR-BINDING reads
            // a ForBinding, the whole by CANONICAL-FLWOR
            var clauses = try child(n, .SimpleForClause).subs.map(forBinding)
            clauses.append(.form("return", [try transform(try child(n, .ExprSingle))]))
            return canonicalFLWOR(clauses)
        case .LetExpr:
            // XPath 3.1 [11] LetExpr ::= SimpleLetClause "return" ExprSingle
            var clauses = try child(n, .SimpleLetClause).subs.map(letBinding)
            clauses.append(.form("return", [try transform(try child(n, .ExprSingle))]))
            return canonicalFLWOR(clauses)
        case .WindowClause: return try windowClause(n.subs[0])
        case .DirElemConstructor: return try dirElement(n)
        case .ValidateExpr:
            let expr = try transform(try child(n, .Expr))
            if let t = n.child(.TypeName) {
                let txt = opText(t)
                let name: Sx = splitColon(txt).map { .form("qname", [.str($0.0), .str($0.1)]) } ?? .str(txt)
                return .form("validate", [expr, .kw("type"), name])
            }
            let lax = n.child(.ValidationMode).map { opText($0) == "lax" } ?? false
            return .form("validate", [expr, .kw("mode"), .kw(lax ? "lax" : "strict")])
        case .ExtensionExpr:
            let names = try n.children(.Pragma).map(pragmaName)
            guard let e = n.child(.Expr) else {
                throw ReadError("XQST0079", "an extension expression with no recognised pragma has no expression in its braces")
            }
            return .form("extension", [.list(names), try transform(e)])
        case .OrderedExpr, .UnorderedExpr:
            return try transform(try child(n, .EnclosedExpr))
        case .StringConstructor:
            let content = try child(n, .StringConstructorContent)
            var parts: [Sx?] = []
            for part in content.subs {
                if part.name == .StringConstructorChars {
                    parts.append(.str(text(part)))
                } else {
                    parts.append(try part.child(.Expr).map(transform))
                }
            }
            return stringPartsExpression(parts)
        case .MapConstructor:
            var v: [Sx] = [.kw("map-ctor")]
            for e in n.children(.MapConstructorEntry) {
                v.append(.pair(try transform(try child(e, .MapKeyExpr)), try transform(try child(e, .MapValueExpr))))
            }
            return .list(v)
        case .EnclosedExpr:
            if let e = n.child(.Expr) { return try transform(e) }
            return .form("sequence")
        case .DirPIConstructor:
            let data = n.child(.DirPIContents).map(text) ?? ""
            return piConstructor(.str(opText(try child(n, .PITarget))), .form("literal", [.str(data)]))
        case .DirCommentConstructor:
            let data = n.child(.DirCommentContents).map(text) ?? ""
            return .form("comment", [.form("literal", [.str(data)])])
        case .CompDocConstructor:
            return .form("document", [.kw("content"), .list([try transform(try child(n, .EnclosedExpr))])])
        case .CompElemConstructor:
            var content: [Sx] = []
            if let c = n.child(.EnclosedContentExpr)?.child(.EnclosedExpr)?.child(.Expr) {
                content = [try transform(c)]
            }
            let (name, namespace) = try computedName(n)
            return elementConstructor(name, namespace, [], [], content)
        case .CompAttrConstructor:
            let (name, namespace) = try computedName(n)
            return attributeConstructor(name, namespace, try transform(try child(n, .EnclosedExpr)))
        case .CompNamespaceConstructor:
            if n.child(.CompNodeNCName) != nil {
                // under 4.0, "namespace" CompNodeNCName EnclosedExpr
                let (nc, e) = try computedNodeNameNodes(n, wrapper: .CompNodeNCName, marked: .MarkedNCName, name: .NCName)
                var v: [Sx] = [.kw("namespace")]
                if let nc {
                    v += [.kw("prefix"), .str(opText(nc))]
                } else if let e {
                    v += [.kw("prefix-expr"), try transform(e)]
                }
                return .list(v + [.kw("uri"), try transform(try child(n, .EnclosedExpr))])
            }
            let uri = try transform(try child(n, .EnclosedURIExpr))
            var v: [Sx] = [.kw("namespace")]
            if let px = n.child(.Prefix) {
                v += [.kw("prefix"), .str(opText(px))]
            } else if let pe = n.child(.EnclosedPrefixExpr) {
                v += [.kw("prefix-expr"), try transform(pe)]
            }
            v += [.kw("uri"), uri]
            return .list(v)
        case .CompTextConstructor:
            return .form("text", [try transform(try child(n, .EnclosedExpr))])
        case .CompCommentConstructor:
            return .form("comment", [try transform(try child(n, .EnclosedExpr))])
        case .CompPIConstructor:
            let (nc, e) = try computedNodeNameNodes(n, wrapper: .CompNodeNCName, marked: .MarkedNCName, name: .NCName)
            let target: Sx = try nc.map { .str(opText($0)) } ?? transform(try need(e, .Expr, in: n))
            return piConstructor(target, try transform(try child(n, .EnclosedExpr)))
        case .TryCatchExpr:
            var v: [Sx] = [.kw("try"), try transform(try child(n, .TryClause))]
            for c in n.children(.CatchClause) { v.append(try transform(c)) }
            return .list(v)
        case .TryClause: return try transform(try child(n, .EnclosedTryTargetExpr))
        case .CatchClause:
            let handler = try transform(try child(n, .EnclosedExpr))
            let tests = try child(n, .CatchErrorList).children(.NameTest).map(catchNameTest)
            return tests.isEmpty ? .form("catch", [.kw("any"), handler]) : .form("catch", [.list(tests), handler])
        case .SquareArrayConstructor:
            return .list([.kw("square-array")] + (try n.children(.ExprSingle).map(transform)))
        case .CurlyArrayConstructor:
            let c = try transform(try child(n, .EnclosedExpr))
            return .form("curly-array", [c.isNil ? .form("sequence") : c])
        case .QuantifiedExpr:
            let head = hasToken(n, "every") ? "every" : "some"
            var clauses: [Sx] = []
            var variable: PNode?
            var type: Sx?
            let subs = n.subs
            for c in subs {
                switch c.name {
                case .VarName:
                    variable = c
                    type = nil
                case .TypeDeclaration:
                    type = try transform(c)
                case .ExprSingle:
                    if let v = variable {
                        variable = nil
                        let name = try varSymbol(v)
                        let e = try transform(c)
                        if let t = type {
                            clauses.append(.form("binding", [name, e, .kw("type"), t]))
                        } else {
                            clauses.append(.form("binding", [name, e]))
                        }
                        type = nil
                    }
                default: break
                }
            }
            return .form(head, [Sx.listOrNil(clauses), try transform(subs[subs.count - 1])])
        case .Module: return try module(n)
        case .MainModule: return try mainModule(n)
        case .LibraryModule: return try libraryModule(n)
        // cl plan-0491: the Selvedge slice reads `replace value of node' as
        // the CL reader writes it (src/xquery-update/actions.lisp),
        // (:xquf-replace-value TARGET WITH) — XQUF 3.0 §5.3.2; `replace
        // node' and every other updating form are still refused by name
        case .ReplaceExpr where hasToken(n, "value"):
            let subs = n.subs
            guard subs.count == 2 else { return try unsupported(n) }
            return .form("xquf-replace-value", [try transform(subs[0]), try transform(subs[1])])
        // cl plan-0516: copy modify (XQUF 3.0 §5.6) and transform with
        // (XQUF 3.0 §5.7) as the CL reader writes them (copyModifyIR,
        // transformWithIR); the forms their clauses hold are read, or
        // refused by name, as anywhere else
        case .CopyModifyExpr:
            let vars = try n.children(.VarName).map(varSymbol)
            let exprs = try n.children(.ExprSingle).map(transform)
            guard exprs.count == vars.count + 2 else { return try unsupported(n) }
            return copyModifyIR(Array(zip(vars, exprs)), exprs[vars.count], exprs[vars.count + 1])
        case .TransformWithExpr where hasToken(n, "transform"):
            guard let operand = n.subs.first else { return try unsupported(n) }
            return transformWithIR(try transform(operand), try n.child(.Expr).map(transform))
        default:
            if let form = updatingForm(n) { throw ReadError(xqufEval, form) }
            // the pass-through rule: one sub-production and no terminal
            let subs = n.subs
            if subs.count == 1, !n.hasToken { return try transform(subs[0]) }
            return try unsupported(n)
        }
    }

    func ladder(_ n: PNode, _ ops: [String: String]) throws -> Sx {
        var it = n.kids.makeIterator()
        guard case .node(let first)? = it.next() else { return try unsupported(n) }
        var acc = try transform(first)
        while let k = it.next() {
            var op: String
            switch k {
            case .token(let s, let e): op = text(s, e)
            case .node(let x): op = opText(x)
            }
            op = Notes.trimXMLSpace(op)
            guard case .node(let r)? = it.next() else { return try unsupported(n) }
            let rhs = try transform(r)
            guard let ir = ops[op] ?? ops.first(where: { $0.key.lowercased() == op.lowercased() })?.value else {
                throw ReadError("internal", "operator \(op) is not in the table for \(n.name.text)")
            }
            acc = .form(ir, [acc, rhs])
        }
        return acc
    }

    func arrow(_ n: PNode) throws -> Sx {
        let parts = n.subs
        var acc = try transform(parts[0])
        var i = 1
        while i + 1 < parts.count + 1, i < parts.count {
            let spec = parts[i]
            let args = try argumentList(parts[i + 1])
            if let name = spec.child(.EQName) {
                acc = .list([.kw("call"), try functionName(name), acc] + args)
            } else {
                let f = try transform(spec.subs[0])
                acc = postfixChain(f, [.list([.kw("dynamic-call"), acc] + args)])
            }
            i += 2
        }
        return acc
    }

    func argumentList(_ al: PNode) throws -> [Sx] {
        try argumentList(al, static: true)
    }

    func integerValue(_ n: PNode) -> Sx {
        let t = opText(n)
        let d = t.drop { $0 == "0" }
        return .int(d.isEmpty ? "0" : String(d))
    }

    /// STRING-LITERAL-VALUE: the delimiters off, doubled quotes undone,
    /// and in XQuery the references expanded.
    func stringLiteralValue(_ raw: String) throws -> String {
        let cs = Array(raw.unicodeScalars)
        let q = cs[0]
        var body = String.UnicodeScalarView()
        body.append(contentsOf: cs[1..<(cs.count - 1)])
        return try expandReferences(String(body), quote: q)
    }

    /// EXPAND-REFERENCES (XQuery); under the XPath 3.1 grammar only the
    /// doubled quote — its [116] StringLiteral has no PredefinedEntityRef
    /// or CharRef (plan-0031 S3).
    func expandReferences(_ body: String, quote: Unicode.Scalar?) throws -> String {
        let cs = Array(body.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < cs.count {
            let c = cs[i]
            if c == quote, i + 1 < cs.count, cs[i + 1] == c {
                out.append(c)
                i += 2
            } else if c == "&", xquery {
                let end = cs[i...].firstIndex(of: ";") ?? (cs.count - 1)
                var r = String.UnicodeScalarView()
                r.append(contentsOf: cs[i...end])
                out.append(contentsOf: try expandEntity(String(r)).unicodeScalars)
                i = end + 1
            } else {
                out.append(c)
                i += 1
            }
        }
        return String(out)
    }

    /// EXPAND-ENTITY, with CHAR-REFERENCE-CHAR's XQST0090: a reference to a
    /// C0 control identifies a Char under XML 1.1 and under 4.0 whatever the
    /// version (FN::PERMITTED-UNDER-40-P; since cl plan-0355, decision 581:
    /// until then XQST0090 under a declared 4.0 with the 1.0 binding).
    func expandEntity(_ r: String) throws -> String {
        switch r {
        case "&amp;": return "&"
        case "&lt;": return "<"
        case "&gt;": return ">"
        case "&quot;": return "\""
        case "&apos;": return "'"
        default:
            guard r.hasPrefix("&#") else { return r }
            let s = Array(r.unicodeScalars)
            let hex = s.count > 2 && (s[2] == "x" || s[2] == "X")
            var digits = String.UnicodeScalarView()
            digits.append(contentsOf: s[(hex ? 3 : 2)..<(s.count - 1)])
            let code = UInt32(String(digits), radix: hex ? 16 : 10) ?? UInt32.max
            let ok: Bool
            switch code {
            case 0x9, 0xA, 0xD: ok = true
            case 0x1...0x1F: ok = xml11 || v40
            case 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: ok = true
            default: ok = false
            }
            guard ok, let scalar = Unicode.Scalar(code) else {
                throw ReadError("XQST0090", "character reference \(r) does not identify a Char of XML \(xml11 ? "1.1" : "1.0")")
            }
            return String(scalar)
        }
    }

    func eqnameNode(_ n: PNode) throws -> PNode {
        var n = n
        while n.name != .EQName {
            let kids = n.subs
            guard kids.count == 1 else { throw ReadError("internal", "no EQName beneath \(n.name.text)") }
            n = kids[0]
        }
        return n
    }

    func bracedURIValue(_ b: PNode) throws -> String {
        let t = Array(opText(b).unicodeScalars)
        var inner = String.UnicodeScalarView()
        inner.append(contentsOf: t[2..<(t.count - 1)])
        return collapseWhitespace(try expandReferences(String(inner), quote: nil))
    }

    func eqnameParts(_ n: PNode) throws -> Name {
        let e = try eqnameNode(n)
        if let u = e.child(.URIQualifiedName) {
            let uri = try bracedURIValue(try child(u, .BracedURILiteral))
            let names = u.children(.NCName)
            // the draft's prefix after the braced URI: spec:xpath-40#id-namespaces-and-qnames “Namespaces and QNames”,
            // `It is a static error [err:XPST0154] if the prefix is present
            // and the namespace URI is absent' (PARSER:URI-QUALIFIED-NAME-PREFIX)
            if names.count > 1, uri.isEmpty {
                throw ReadError("XPST0154", "the URIQualifiedName Q{}\(opText(names[0])):… has a prefix and no namespace URI")
            }
            let local = names.last.map(opText) ?? ""
            return .uri(uri, local)
        }
        let t = opText(e)
        if let (p, l) = splitColon(t) { return .prefixed(p, l) }
        return .local(t)
    }

    /// VAR-SYMBOL through VARIABLE-NAME.
    func varSymbol(_ n: PNode) throws -> Sx {
        switch try eqnameParts(n) {
        case .uri(let u, let l): return .variable(collapseWhitespace(u), l)
        case .local(let l): return .variable("", l)
        case .prefixed(let q, let l):
            if let u = lookup(ns, q), !u.isEmpty { return .variable(u, l) }
            if !q.isEmpty, let u = lookup(xqxPredeclared, q) { return .variable(u, l) }
            return .str("\(q):\(l)")
        }
    }

    /// STATIC-FUNCTION-NAME.
    func functionName(_ n: PNode) throws -> Sx {
        switch try eqnameParts(n) {
        case .uri(let u, let l): return .form("qfunc", [.form("uri", [.str(u)]), .str(l)])
        case .prefixed(let q, let l) where !q.isEmpty: return .form("qfunc", [.str(q), .str(l)])
        case .prefixed(_, let l), .local(let l):
            if let d = defaultFunctionNamespace, d != fnURI {
                return .form("qfunc", [.form("uri", [.str(d)]), .str(l)])
            }
            return .str(l)
        }
    }

    func annotationName(_ a: PNode) throws -> (String, String) {
        switch try eqnameParts(try child(a, .EQName)) {
        case .local(let l): return (xqueryNS, l)
        case .uri(let u, let l): return (collapseWhitespace(u), l)
        case .prefixed(let q, let l):
            let uri = lookup(ns, q) ?? lookup(implicitNamespaces, q) ?? lookup(xqueryPredeclaredNamespaces, q)
            return (uri ?? "", l)
        }
    }

    /// ANNOTATION-IR: ((URI . LOCAL) VALUE-IR …).
    func annotationIR(_ a: PNode) throws -> Sx {
        let (u, l) = try annotationName(a)
        var v: [Sx] = [.pair(.str(u), .str(l))]
        for lit in a.children(.Literal) { v.append(try transform(lit)) }
        return .list(v)
    }

    func inlineFunction(_ n: PNode) throws -> Sx {
        let names = try n.children(.Annotation).map(annotationName)
        try refuseAnnotations("inline-function", names)
        let body = try transform(try child(try child(n, .FunctionBody), .EnclosedExpr))
        let annotations = try n.children(.Annotation).map(annotationIR)
        var params: [Sx] = []
        if let pl = n.child(.ParamList) {
            for prm in pl.subs {
                let name = try varSymbol(try child(prm, .EQName))
                let type = try prm.child(.TypeDeclaration).map(transform) ?? .nil
                params.append(.form("fn-param", [name, type]))
            }
        }
        let ret = try n.child(.SequenceType).map(transform) ?? .nil
        var v: [Sx] = [.kw("inline-fn"), Sx.listOrNil(params), ret, body]
        if !annotations.isEmpty { v += [.kw("annotations"), .list(annotations)] }
        return .list(v)
    }

    func pathExpr(_ n: PNode) throws -> Sx {
        let lead = tokens(n).first
        let rel = n.child(.RelativePathExpr)
        let root = Sx.form("root", [.kw("node")])
        switch (lead, rel) {
        case (nil, let r?):
            return try transform(r)
        case ("//"?, let r?):
            return pathForm(root, [.form("descendant-or-self", [.kw("node")])] + (try pathSteps(r)))
        case (_, nil):
            // REFUSE-LONE-SLASH-BEFORE-LESS-THAN, XQuery's only: XPath has
            // no DirectConstructor, so no `<' starts its RelativePathExpr
            // (plan-0031 S3)
            if xquery {
                let peg = Peg(src, mode: mode)
                let q = Notes.skipWhitespaceAndComments(peg, n.end)
                if q < src.count, src[q] == 0x3C, !(q + 1 < src.count && (src[q + 1] == 0x3D || src[q + 1] == 0x3C)) {
                    throw ReadError("XPST0003", "a RelativePathExpr after the lone slash (xgc: leading-lone-slash)")
                }
            }
            return pathForm(root, [])
        case (_, let r?):
            return pathForm(root, try pathSteps(r))
        }
    }

    func pathSteps(_ rel: PNode) throws -> [Sx] {
        var out: [Sx] = []
        for k in rel.kids {
            switch k {
            case .node(let x): out.append(try transform(x))
            case .token(let s, let e):
                if Notes.trimXMLSpace(text(s, e)) == "//" {
                    out.append(.form("descendant-or-self", [.kw("node")]))
                }
            }
        }
        return out
    }

    static let axisNames: Set<String> = [
        "child", "descendant", "attribute", "self", "descendant-or-self", "following-sibling", "following",
        "namespace", "parent", "ancestor", "preceding-sibling", "preceding", "ancestor-or-self",
        // XPath 4.0's four -or-self axes (+AXIS-IR+ from PARSER:+OR-SELF-AXES+),
        // offered by the draft's Axis under 4.0 only (Notes.draftAlternative)
        "following-or-self", "following-sibling-or-self", "preceding-or-self", "preceding-sibling-or-self",
        // and the item axis, which the draft's Axis also offers under 4.0
        // only (+AXIS-IR+'s ("item" . :item), cl plan-0197; cl plan-0334)
        "item",
    ]

    func axisStep(_ n: PNode) throws -> Sx {
        let axisNode = n.child(.ForwardAxis) ?? n.child(.ReverseAxis)
        let abbrev = n.child(.AbbrevForwardStep) ?? n.child(.AbbrevReverseStep)
        let host = abbrev ?? n
        let test = host.child(.NodeTest)
        let axis: String
        if let a = axisNode {
            // the axis node's first terminal, not its text: whitespace or a
            // comment may stand between the name and `::' (XPath 3.1
            // §A.2.4.1 Default Whitespace Handling), `child :: a' (cl
            // plan-0345, AXIS-STEP)
            let t = (tokens(a).first ?? "").lowercased()
            guard Reader.axisNames.contains(t) else { throw ReadError("internal", "unknown axis \(t)") }
            axis = t
        } else if let abbrev, hasToken(abbrev, "@") {
            axis = "attribute"
        } else {
            switch test?.child(.KindTest)?.subs.first?.name {
            case .AttributeTest?, .SchemaAttributeTest?: axis = "attribute"
            case .NamespaceNodeTest?:
                // XPath 3.1 §3.3.5: the default axis of a NamespaceNodeTest
                // is namespace; XQuery 3.1 has no namespace axis (XQST0134),
                // XQuery 4.0 has (spec:xquery-40#abbrev; cl plan-0347)
                if xquery && !v40 {
                    throw ReadError("XQST0134", "namespace-node() with no axis selects the namespace axis, which XQuery does not support")
                }
                axis = "namespace"
            default: axis = "child"
            }
        }
        guard let test else { return try unsupported(n) }
        return .form(axis, [try nodeTest(test)])
    }

    func nodeTest(_ t: PNode) throws -> Sx {
        // under 4.0 (MATCH-NODE-TEST): the draft's UnionNodeTest, its
        // DynamicNodeTest (PARSER:DYNAMIC-NODE-TEST), a JNodeType and an
        // AnyXNodeType
        let members = t.children(.NodeTest)
        if !members.isEmpty { return .list([.kw("union-test")] + (try members.map(nodeTest))) }
        if let e = t.child(.EnclosedExpr) { return .form("dynamic-node-test", [try transform(e)]) }
        if let k = t.child(.KindTest) ?? t.child(.JNodeType) ?? t.child(.AnyXNodeType) { return try transform(k) }
        let name = try child(t, .NameTest)
        if let w = name.child(.Wildcard) { return try wildcard(w) }
        switch try eqnameParts(try child(name, .EQName)) {
        case .uri(let u, let l): return .form("qname-uri", [.str(u), .str(l)])
        case .prefixed(let q, let l) where !q.isEmpty: return .form("qname", [.str(q), .str(l)])
        case .prefixed(_, let l), .local(let l): return .str(l)
        }
    }

    func wildcard(_ w: PNode) throws -> Sx {
        let t = opText(w)
        if let b = w.child(.BracedURILiteral) { return .form("namespace-uri", [.str(try bracedURIValue(b))]) }
        if t == "*" { return .star }
        if t.hasSuffix(":*") { return .form("namespace", [.str(String(t.dropLast(2)))]) }
        if t.hasPrefix("*:") { return .form("wildcard-local", [.str(String(t.dropFirst(2)))]) }
        throw ReadError("internal", "unreadable Wildcard \(t)")
    }

    func kindTestName(_ n: PNode) throws -> Sx {
        switch try eqnameParts(n) {
        case .uri(let u, let l): return .form("qname-uri", [.str(u), .str(l)])
        case .prefixed(let q, let l) where !q.isEmpty: return .form("qname", [.str(q), .str(l)])
        case .prefixed(_, let l), .local(let l): return .list([.str(l)])
        }
    }

    func nameOrWildcard(_ n: PNode) throws -> Sx {
        n.subs.isEmpty ? .star : try kindTestName(n)
    }

    func atomicType(_ n: PNode) throws -> Sx {
        switch try eqnameParts(n) {
        case .uri(let u, let l): return .form("atomic-type", [.form("uri", [.str(u)]), .str(l)])
        case .prefixed(let q, let l) where !q.isEmpty: return .form("atomic-type", [.str(q), .str(l)])
        case .prefixed(_, let l), .local(let l): return .form("atomic-type", [.nil, .str(l)])
        }
    }

    func singleType(_ st: PNode) throws -> Sx {
        let t = try atomicType(try child(st, .SimpleTypeName))
        return hasToken(st, "?") ? .form("single-type", [t, .kw("optional")]) : .form("single-type", [t])
    }

    func postfixStep(_ q: PNode) throws -> Sx {
        switch q.name {
        case .Predicate: return try transform(q)
        case .ArgumentList: return .list([.kw("dynamic-call")] + (try argumentList(q, static: false)))
        case .Lookup: return .form("lookup-op", [try keySpecifier(try child(q, .KeySpecifier))])
        default: return try unsupported(q)
        }
    }

    func keySpecifier(_ k: PNode) throws -> Sx {
        if let nc = k.child(.NCName) { return .str(opText(nc)) }
        if let i = k.child(.IntegerLiteral) { return integerValue(i) }
        if let pe = k.child(.ParenthesizedExpr) { return .form("paren", [try transform(pe)]) }
        // under 4.0 a Literal, a VarRef or `.' (PARSER:LOOKUP-LITERAL-KEY)
        if let e = k.child(.Literal) ?? k.child(.VarRef) ?? k.child(.ContextValueRef) {
            let ir = try transform(e)
            if ir.head == "literal", ir.items.count == 2, case .str(let s) = ir.items[1] { return .str(s) }
            if ir.head == "number", ir.items.count == 2, case .int = ir.items[1] { return ir.items[1] }
            return .form("paren", [ir])
        }
        return .star
    }

    func typeswitchBinding(_ clause: PNode) throws -> Sx? {
        try clause.child(.VarName).map(varSymbol)
    }

    // MARK: - FLWOR

    func flworClauses(_ clause: PNode) throws -> [Sx] {
        var c = clause
        while c.name == .InitialClause || c.name == .IntermediateClause { c = c.subs[0] }
        switch c.name {
        case .ForClause: return try c.subs.map(forBinding)
        case .LetClause: return try c.subs.map(letBinding)
        case .WhereClause: return [.form("where", [try transform(try child(c, .ExprSingle))])]
        case .WindowClause: return [try transform(c)]
        case .CountClause: return [.form("count", [try varSymbol(try child(c, .VarName))])]
        case .GroupByClause: return try groupBy(c)
        case .OrderByClause:
            var v: [Sx] = [.kw("order-by")]
            for spec in try child(c, .OrderSpecList).subs { v.append(try orderSpec(spec)) }
            return [.list(v)]
        case .ReturnClause: return [.form("return", [try transform(try child(c, .ExprSingle))])]
        default: return try unsupported(c)
        }
    }

    /// LET-BINDING-CLAUSES of one LetBinding (or XPath's SimpleLetBinding):
    /// (:let NAME := VALUE [:type T]), the `:=' key a keyword named "=".
    func letBinding(_ b: PNode) throws -> Sx {
        let name = try varSymbol(try child(b, .VarName))
        let value = try transform(try child(b, .ExprSingle))
        var v: [Sx] = [.kw("let"), name, .kw("="), value]
        if let td = b.child(.TypeDeclaration) { v += [.kw("type"), try transform(td)] }
        return .list(v)
    }

    /// FOR-BINDING of one ForBinding (or XPath's SimpleForBinding).
    func forBinding(_ b: PNode) throws -> Sx {
        let at = try b.child(.PositionalVar).map { try varSymbol(try child($0, .VarName)) }
        let expr = try transform(try child(b, .ExprSingle))
        let variable = try varSymbol(try child(b, .VarName))
        if let at, at == variable {
            throw ReadError("XQST0089", "the positional variable has the name of the variable it is associated with")
        }
        var v: [Sx] = [.kw("for"), variable, .kw("in"), expr]
        if let at { v += [.kw("at"), at] }
        if let td = b.child(.TypeDeclaration) { v += [.kw("type"), try transform(td)] }
        if b.child(.AllowingEmpty) != nil { v += [.kw("allowing-empty"), .t] }
        return .list(v)
    }

    func uriLiteralText(_ n: PNode) throws -> String {
        collapseWhitespace(try stringLiteralValue(opText(n)))
    }

    func groupBy(_ c: PNode) throws -> [Sx] {
        var lets: [Sx] = []
        var keys: [Sx] = []
        for spec in try child(c, .GroupingSpecList).subs {
            let variable = try varSymbol(try child(try child(spec, .GroupingVariable), .VarName))
            if let e = spec.child(.ExprSingle) {
                lets.append(.form("let", [variable, .kw("="), try transform(e)]))
            }
            let type = try spec.child(.TypeDeclaration).map(transform)
            let collation = try spec.child(.URILiteral).map(uriLiteralText)
            if type == nil, collation == nil {
                keys.append(variable)
            } else {
                var v: [Sx] = [variable]
                if let type { v += [.kw("type"), type] }
                if let collation { v += [.kw("collation"), .str(collation)] }
                keys.append(.list(v))
            }
        }
        lets.append(.form("group-by", keys))
        return lets
    }

    func orderSpec(_ spec: PNode) throws -> Sx {
        let expr = try transform(try child(spec, .ExprSingle))
        let m = spec.child(.OrderModifier)
        let toks = m.map(tokens) ?? []
        var v: [Sx] = [expr, .kw(toks.contains("descending") ? "desc" : "asc")]
        if toks.contains("greatest") {
            v += [.kw("empty"), .kw("greatest")]
        } else if toks.contains("least") {
            v += [.kw("empty"), .kw("least")]
        }
        if let u = m?.child(.URILiteral) { v += [.kw("collation"), .str(try uriLiteralText(u))] }
        return .list(v)
    }

    func windowClause(_ w: PNode) throws -> Sx {
        let head = w.name == .TumblingWindowClause ? "tumbling-window" : "sliding-window"
        let variable = try varSymbol(try child(w, .VarName))
        let source = try transform(try child(w, .ExprSingle))
        let type = try w.child(.TypeDeclaration).map(transform)
        let start = try w.child(.WindowStartCondition).map { try windowCondition($0, end: false) }
        let end = try w.child(.WindowEndCondition).map { try windowCondition($0, end: true) }
        // XQST0103: every variable of the clause distinct
        var names = [variable]
        for spec in [start, end].compactMap({ $0 }) {
            for key in ["item", "at", "previous", "next"] {
                if let nm = spec.getf(0, key) { names.append(nm) }
            }
        }
        for (i, a) in names.enumerated() where names[(i + 1)...].contains(a) {
            throw ReadError("XQST0103", "window clause binds a variable twice")
        }
        var v: [Sx] = [.kw(head), .kw("var"), variable, .kw("in"), source]
        if let type { v += [.kw("type"), type] }
        if let start { v += [.kw("start"), start] }
        if let end { v += [.kw("end"), end] }
        return .list(v)
    }

    func windowCondition(_ c: PNode, end: Bool) throws -> Sx {
        var v: [Sx] = []
        if let vars = c.child(.WindowVars) {
            if let x = vars.child(.CurrentItem) { v += [.kw("item"), try varSymbol(x)] }
            if let a = vars.child(.PositionalVar) { v += [.kw("at"), try varSymbol(try child(a, .VarName))] }
            if let x = vars.child(.PreviousItem) { v += [.kw("previous"), try varSymbol(x)] }
            if let x = vars.child(.NextItem) { v += [.kw("next"), try varSymbol(x)] }
        }
        v += [.kw("when"), try transform(try child(c, .ExprSingle))]
        if end, hasToken(c, "only") { v += [.kw("only"), .t] }
        return .list(v)
    }

    // MARK: - direct constructors

    func dirElement(_ n: PNode) throws -> Sx {
        let qn = n.children(.QName)
        let name = opText(qn[0])
        if qn.count > 1, opText(qn[1]) != name {
            throw ReadError("XQST0118", "end tag </\(opText(qn[1]))> does not match start tag <\(name)>")
        }
        let saved = ns
        defer { ns = saved }
        let (attrs, namespaces) = try dirAttributes(n.child(.DirAttributeList))
        ns = namespaces.filter { !$0.0.isEmpty } + saved
        let content = try dirContent(n.children(.DirElemContent))
        return elementConstructor(.str(name), nil, namespaces.map { .pair(.str($0.0), .str($0.1)) }, attrs, content)
    }

    func dirAttributes(_ list: PNode?) throws -> ([Sx], [(String, String)]) {
        guard let list else { return ([], []) }
        let pairs = zip(list.children(.QName), list.children(.DirAttributeValue)).map { (opText($0.0), $0.1) }
        var namespaces: [(String, String)] = []
        for (name, v) in pairs {
            guard let prefix = namespaceDeclarationPrefix(name) else { continue }
            var uri = ""
            for part in try dirAttributeValue(v) {
                guard case .str(let s) = part else {
                    throw ReadError("XQST0022", "namespace declaration attribute \(name) contains an enclosed expression")
                }
                uri += s
            }
            namespaces.append((prefix, uri))
        }
        let saved = ns
        defer { ns = saved }
        ns = namespaces.filter { !$0.0.isEmpty } + saved
        var attrs: [Sx] = []
        for (name, v) in pairs where namespaceDeclarationPrefix(name) == nil {
            attrs.append(attributeConstructor(.str(name), nil, attributeValueExpression(try dirAttributeValue(v))))
        }
        return (attrs, namespaces)
    }

    /// DIR-ATTRIBUTE-VALUE: strings for literal text, IR for each enclosed
    /// expression.
    func dirAttributeValue(_ v: PNode) throws -> [Sx] {
        var parts: [Sx] = []
        var run = String.UnicodeScalarView()
        var afterCR = false
        for c in v.subs {
            let common = c.child(.CommonContent)
            let escape = c.name == .EscapeQuot || c.name == .EscapeApos
            let txt = Array(src[c.start..<c.end])
            let stops: [UInt32] = [0x7B, 0x7D, 0x26, 0x22, 0x27]  // { } & " '
            let mark = (common != nil || escape) ? (txt.firstIndex { stops.contains($0) } ?? txt.count) : txt.count
            for ch in txt[..<mark] {
                if !(afterCR && ch == 0x0A) {
                    let out: UInt32 = (ch == 0x09 || ch == 0x0A || ch == 0x0D) ? 0x20 : ch
                    run.append(Unicode.Scalar(out) ?? "\u{FFFD}")
                }
                afterCR = ch == 0x0D
            }
            if escape {
                afterCR = false
                run.append(Unicode.Scalar(txt[mark]) ?? "\u{FFFD}")
            } else if let cc = common {
                afterCR = false
                let part = try commonContentPart(cc)
                if case .str(let s) = part {
                    run.append(contentsOf: s.unicodeScalars)
                } else {
                    if !run.isEmpty {
                        parts.append(.str(String(run)))
                        run = String.UnicodeScalarView()
                    }
                    parts.append(part)
                }
            }
        }
        if !run.isEmpty { parts.append(.str(String(run))) }
        return parts
    }

    func commonContentPart(_ common: PNode) throws -> Sx {
        if let e = common.child(.EnclosedExpr) { return try transform(e) }
        if let r = common.child(.PredefinedEntityRef) ?? common.child(.CharRef) {
            return .str(try expandEntity(opText(r)))
        }
        let t = text(common)
        return .str(t.unicodeScalars.first { $0 == "{" || $0 == "}" }.map { String($0) } ?? "")
    }

    func dirContent(_ nodes: [PNode]) throws -> [Sx] {
        var out: [Sx] = []
        var text = ""
        var raw = ""
        var afterCDATA = false
        let preserve = boundaryPreserve
        func flush(beforeCDATA: Bool) {
            if !text.isEmpty {
                let boundary = !(beforeCDATA || afterCDATA) && !raw.contains("&")
                    && text.unicodeScalars.allSatisfy { Notes.isXMLSpace($0.value) }
                if preserve || !boundary { out.append(.form("literal", [.str(text)])) }
            }
            text = ""
            raw = ""
            afterCDATA = false
        }
        for c in nodes {
            if let common = c.child(.CommonContent) {
                let whole = Array(self.text(c).unicodeScalars)
                let mark = whole.firstIndex { $0 == "{" || $0 == "}" || $0 == "&" } ?? 0
                var before = String.UnicodeScalarView(), rest = String.UnicodeScalarView()
                before.append(contentsOf: whole[..<mark])
                rest.append(contentsOf: whole[mark...])
                if mark > 0 {
                    text += String(before)
                    raw += String(before)
                }
                let part = try commonContentPart(common)
                if case .str(let s) = part {
                    text += s
                    raw += String(rest)
                } else {
                    flush(beforeCDATA: false)
                    out.append(part)
                }
            } else if let dc = c.child(.DirectConstructor) {
                flush(beforeCDATA: false)
                out.append(try transform(dc))
            } else if let cd = c.child(.CDataSection) {
                flush(beforeCDATA: true)
                let s = cd.child(.CDataSectionContents).map(self.text) ?? ""
                out.append(.form("text", [.form("literal", [.str(s)])]))
                afterCDATA = true
            } else {
                let t = self.text(c)
                text += t
                raw += t
            }
        }
        flush(beforeCDATA: false)
        return out
    }

    /// COMPUTED-NODE-NAME-NODES: the name node and the name expression of a
    /// computed constructor, one of them nil, under either grammar: the 3.1
    /// production holds NAME or the Expr directly; the draft's a WRAPPER
    /// (CompNodeName, CompNodeNCName) whose alternative is the `#'-marked
    /// name (QNameLiteral, MarkedNCName), read through QNAME-LITERAL-EQNAME's
    /// rule, or the braced expression.
    func computedNodeNameNodes(_ n: PNode, wrapper: ProductionName, marked: ProductionName,
                               name: ProductionName) throws -> (PNode?, PNode?) {
        guard let wrapped = n.child(wrapper) else { return (n.child(name), n.child(.Expr)) }
        if let m = wrapped.child(marked) {
            let inner = try child(m, name)
            var hash = m.start
            while hash < src.count, src[hash] != 0x23 { hash += 1 }
            if inner.start != hash + 1 {
                throw ReadError("XPST0003", "a name directly after `#' (a QName literal holds no whitespace or comment)")
            }
            return (inner, nil)
        }
        return (nil, wrapped.child(.Expr))
    }

    /// COMPUTED-NAME-IR: (NAME, NAMESPACE).
    func computedName(_ n: PNode) throws -> (Sx, String?) {
        let (nameNode, exprNode) = try computedNodeNameNodes(n, wrapper: .CompNodeName, marked: .QNameLiteral, name: .EQName)
        if let e = nameNode {
            switch try eqnameParts(e) {
            case .uri(let u, let l): return (.str(l), u)
            case .prefixed(let q, let l) where !q.isEmpty: return (.str("\(q):\(l)"), nil)
            case .prefixed(_, let l), .local(let l): return (.str(l), nil)
            }
        }
        return (try transform(try need(exprNode, .Expr, in: n)), nil)
    }

    func pragmaName(_ pr: PNode) throws -> Sx {
        let e = try child(pr, .EQName)
        if opText(e).contains("(:") {
            throw ReadError("XPST0003", "an EQName directly after the pragma's whitespace (a pragma holds no comment)")
        }
        switch try eqnameParts(e) {
        case .uri(let u, let l): return .str("Q{\(u)}\(l)")
        case .prefixed(let q, let l) where !q.isEmpty: return .str("\(q):\(l)")
        case .prefixed(_, let l), .local(let l): return .str(l)
        }
    }

    func catchNameTest(_ t: PNode) throws -> Sx {
        guard let w = t.child(.Wildcard) else {
            switch try eqnameParts(try child(t, .EQName)) {
            case .local(let l): return .form("qname-pattern", [.nil, .str(l)])
            case .prefixed(let q, let l): return .form("qname-pattern", [.str(q), .str(l)])
            case .uri(let u, let l): return .form("qname-pattern", [.form("uri", [.str(u)]), .str(l)])
            }
        }
        let nc = w.child(.NCName)
        if let b = w.child(.BracedURILiteral) {
            return .form("qname-pattern", [.form("uri", [.str(try bracedURIValue(b))]), .kw("any")])
        }
        if let nc, hasToken(w, "*:") { return .form("qname-pattern", [.kw("any"), .str(opText(nc))]) }
        if let nc { return .form("qname-pattern", [.str(opText(nc)), .kw("any")]) }
        return .kw("wildcard")
    }
}

/// XPATH-READ-VALUE's decimal, as RATIONAL->DECIMAL-STRING writes it: the
/// exact value by long division, which stops at MAX-DIGITS, 40 digits after
/// the point (`a guard, not an expectation').
func decimalValue(_ text: String) -> Sx {
    let (whole, fraction) = splitAt(text, ".")
    var int = String(whole.drop { $0 == "0" })
    var frac = fraction
    while frac.hasSuffix("0") { frac.removeLast() }
    if frac.count > 40 { frac = String(frac.prefix(40)) }
    if int.isEmpty { int = "0" }
    return .dec(frac.isEmpty ? int : "\(int).\(frac)")
}

func splitAt(_ s: String, _ c: Character) -> (String, String) {
    guard let i = s.firstIndex(of: c) else { return (s, "") }
    return (String(s[..<i]), String(s[s.index(after: i)...]))
}

/// SEQUENCE-MEMBERS.
func sequenceMembers(_ ir: Sx) -> [Sx] {
    if case .list(let v) = ir, v.first == .kw("sequence") { return Array(v.dropFirst()) }
    return [ir]
}

/// PATH-FORM.
func pathForm(_ left: Sx, _ steps: [Sx]) -> Sx {
    var v: [Sx] = [.kw("path")]
    if case .list(let l) = left, l.first == .kw("path") {
        v.append(contentsOf: l.dropFirst())
    } else {
        v.append(left)
    }
    return .list(v + steps)
}

/// COPY-MODIFY-IR (cl plan-0516): `copy $v := S, … modify M return R'
/// (XQUF 3.0 §5.6) as a FLWOR whose let clauses bind each copy, (:xquf-copy
/// S), and whose return clause is (:xquf-modify ((:variable V) …) M R) — so
/// the copy clause's variables are bound and scoped as a let clause's are.
func copyModifyIR(_ bindings: [(Sx, Sx)], _ modify: Sx, _ ret: Sx) -> Sx {
    var clauses: [Sx] = [.kw("flwor")]
    for (variable, source) in bindings {
        clauses.append(.list([.kw("let"), variable, .kw("="), .form("xquf-copy", [source])]))
    }
    let refs = Sx.list(bindings.map { .form("variable", [$0.0]) })
    clauses.append(.form("return", [.form("xquf-modify", [refs, modify, ret])]))
    return .list(clauses)
}

/// The variable TRANSFORM-WITH-IR binds: a name no query can write.
public let transformWithVariable = Sx.variable("", "%xquf-transform")

/// TRANSFORM-WITH-IR (cl plan-0516): `N transform with { U }' is `copy $v
/// := N modify $v!(U) return $v' (XQUF 3.0 §5.7), `$v!(U)' written
/// (:xquf-focus $v U) — a simple map is an other expression (XQUF 3.0
/// §7.13) whose updating operand would be XUST0001 — and `{ }' (MODIFY
/// nil) the empty expression.
func transformWithIR(_ operand: Sx, _ modify: Sx?) -> Sx {
    let v = Sx.form("variable", [transformWithVariable])
    return copyModifyIR([(transformWithVariable, operand)],
                        modify.map { .form("xquf-focus", [v, $0]) } ?? .form("sequence"), v)
}

/// POSTFIX-CHAIN.
func postfixChain(_ base: Sx, _ postfixes: [Sx]) -> Sx {
    if case .list(let v) = base, v.first == .kw("filter") { return .list(v + postfixes) }
    return .list([.kw("filter"), base] + postfixes)
}

/// CANONICAL-FLWOR.
func canonicalFLWOR(_ clauses: [Sx]) -> Sx {
    func plain(_ c: Sx) -> Bool {
        switch c.head {
        case "for"?, "let"?: return c.items.count == 4
        case "return"?: return c.items.count == 2
        default: return false
        }
    }
    let returns = clauses.filter { $0.head == "return" }.count
    guard !clauses.isEmpty, clauses.allSatisfy(plain), clauses.last?.head == "return", returns == 1 else {
        return .list([.kw("flwor")] + clauses)
    }
    func build(_ cs: ArraySlice<Sx>) -> Sx {
        let head = cs.first!.head!
        if head == "return" { return cs.first!.items[1] }
        let run = cs.prefix { $0.head == head }.count
        let bindings = cs.prefix(run).map { Sx.form("binding", [$0.items[1], $0.items[3]]) }
        return .list([.kw(head == "for" ? "for" : "let"), .list(bindings), build(cs.dropFirst(run))])
    }
    return build(clauses[...])
}

/// STRING-PARTS-EXPRESSION.
func stringPartsExpression(_ parts: [Sx?]) -> Sx {
    var strings: [Sx] = []
    for part in parts.compactMap({ $0 }) {
        if case .str(let s) = part {
            if !s.isEmpty { strings.append(.form("literal", [.str(s)])) }
        } else {
            strings.append(.form("call", [.form("qfunc", [.form("uri", [.str(fnURI)]), .str("string-join")]),
                                          part, .form("literal", [.str(" ")])]))
        }
    }
    guard let first = strings.first else { return .form("literal", [.str("")]) }
    return strings.dropFirst().reduce(first) { .form("string-concat", [$0, $1]) }
}

/// ATTRIBUTE-VALUE-EXPRESSION.
func attributeValueExpression(_ parts: [Sx]) -> Sx {
    var merged: [Sx] = []
    for part in parts {
        var p = part
        if case .list(let v) = part {
            if v.count == 2, v[0] == .kw("literal"), case .str = v[1] {
                p = v[1]
            } else if v.count == 1, v[0] == .kw("sequence") {
                continue
            }
        }
        if case .str(let s) = p, case .str(let last)? = merged.last {
            merged[merged.count - 1] = .str(last + s)
        } else {
            merged.append(p)
        }
    }
    return stringPartsExpression(merged)
}

func elementConstructor(_ name: Sx, _ namespace: String?, _ namespaces: [Sx], _ attrs: [Sx], _ content: [Sx]) -> Sx {
    var v: [Sx] = [.kw("element"), .kw("name"), name]
    if let namespace { v += [.kw("namespace"), .str(namespace)] }
    if !namespaces.isEmpty { v += [.kw("namespaces"), .list(namespaces)] }
    v += [.kw("attrs"), Sx.listOrNil(attrs), .kw("content"), Sx.listOrNil(content)]
    return .list(v)
}

func attributeConstructor(_ name: Sx, _ namespace: String?, _ value: Sx) -> Sx {
    var v: [Sx] = [.kw("attribute"), .kw("name"), name]
    if let namespace { v += [.kw("namespace"), .str(namespace)] }
    v += [.kw("value"), value]
    return .list(v)
}

func piConstructor(_ target: Sx, _ data: Sx) -> Sx {
    let d = data == .form("literal", [.str("")]) ? .form("sequence") : data
    return .form("pi", [.kw("target"), target, .kw("data"), d])
}

func namespaceDeclarationPrefix(_ name: String) -> String? {
    if name == "xmlns" { return "" }
    if name.hasPrefix("xmlns:"), name.count > 6 { return String(name.dropFirst(6)) }
    return nil
}

/// REFUSE-ANNOTATIONS.
func refuseAnnotations(_ kind: String, _ names: [(String, String)]) throws {
    var visibility = 0
    for (uri, local) in names {
        if uri == xqueryNS, local == "updating" || local == "simple" {
            // cl plan-0490: the facility's annotations (XQUF 3.0 §2.3.1),
            // which XQuery 3.1 §4.15 would refuse XQST0045 as reserved
            throw ReadError(xqufEval, "%\(local), an updating function (XQUF 3.0 §2.3.1)")
        }
        if uri == xqueryNS, local == "public" || local == "private" {
            if kind == "inline-function" {
                throw ReadError("XQST0125", "an inline function expression is annotated %\(local)")
            }
            visibility += 1
        } else if reservedNamespaces.contains(uri) {
            throw ReadError("XQST0045", "the annotation %Q{\(uri)}\(local) is in a reserved namespace")
        }
    }
    if visibility > 1 {
        if kind == "variable" {
            throw ReadError("XQST0116", "a variable declaration carries more than one %public or %private annotation")
        }
        if kind == "function" {
            throw ReadError("XQST0106", "a function declaration carries more than one %public or %private annotation")
        }
    }
}
