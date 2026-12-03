/// The XPath 4.0 mode's actions (plan-0046 D1): actions.lisp's readings of
/// the XPath 4.0 draft's productions, and of the 3.1 productions a draft
/// alternative also matches, ported with the owners in src/parser
/// (grammar.lisp, lexer.lisp) they build through. Called first under
/// Mode.xpath40; a production this does not read falls to the 3.1 actions,
/// which read either tree where actions.lisp's do.

/// +IMPLICIT-VARIABLE+: the variable a focus function, a mapping arrow, an
/// otherwise expression, a method call and a destructuring let bind.
let implicitVariable = "Q{urn:cl-xml-vocabularies:implicit}value"

/// +OR-SELF-AXES+: (AXIS BASE DIRECTION).
let orSelfAxes: [(String, String, Bool)] = [
    ("following-or-self", "following", false),
    ("following-sibling-or-self", "following-sibling", false),
    ("preceding-or-self", "preceding", true),
    ("preceding-sibling-or-self", "preceding-sibling", true),
]

/// +REVERSE-AXES+.
let reverseAxes: Set<String> = ["parent", "ancestor", "ancestor-or-self", "preceding", "preceding-sibling"]

/// A built-in function called by its namespace URI, which no default
/// function namespace can redirect: (:call (:qfunc (:uri U) LOCAL) . ARGS).
func uriCall(_ uri: String, _ local: String, _ args: [Sx]) -> Sx {
    .list([.kw("call"), .form("qfunc", [.form("uri", [.str(uri)]), .str(local)])] + args)
}

let arrayURI = "http://www.w3.org/2005/xpath-functions/array"

/// PARSER:BINDING-FORM.
func bindingForm(_ variable: Sx, _ expr: Sx, _ type: Sx? = nil) -> Sx {
    if let type { return .form("binding", [variable, expr, .kw("type"), type]) }
    return .form("binding", [variable, expr])
}

/// PARSER:OTHERWISE-FORM: `FIRST otherwise SECOND' as the let and the
/// conditional it is (spec:xpath-40#id-otherwise “Otherwise Expressions”: `The otherwise expression returns the
/// value of its first operand, unless this is the empty sequence, in which
/// case it returns the value of its second operand').
func otherwiseForm(_ first: Sx, _ second: Sx) -> Sx {
    let z = Sx.form("variable", [.str(implicitVariable)])
    return .form("let", [.list([bindingForm(.str(implicitVariable), first)]),
                         .form("if", [uriCall(fnURI, "exists", [z]), z, second])])
}

/// PARSER:ATOMIC-LITERAL-IR-P.
func atomicLiteralIR(_ ir: Sx) -> Bool {
    switch ir.head {
    case "literal"?, "number"?, "qname-literal"?: return true
    case "neg"?, "pos"?: return ir.items.count > 1 && ir.items[1].head == "number"
    default: return false
    }
}

/// The decimal digits of TEXT read in RADIX (PARSER:RADIX-INTEGER-LITERAL-
/// VALUE's value), without a bound: the IR's integer is its digits.
func radixDecimalDigits(_ text: String, radix: UInt32) -> String {
    var digits: [UInt8] = [0]  // little-endian base 10
    for c in text.unicodeScalars {
        guard let d = UInt32(String(c), radix: Int(radix)) else { continue }
        var carry = d
        for i in digits.indices {
            let v = UInt32(digits[i]) * radix + carry
            digits[i] = UInt8(v % 10)
            carry = v / 10
        }
        while carry > 0 {
            digits.append(UInt8(carry % 10))
            carry /= 10
        }
    }
    while digits.count > 1, digits.last == 0 { digits.removeLast() }
    return String(digits.reversed().map { Character(String($0)) })
}

extension Reader {
    /// The XPath 4.0 mode's action for N, or nil when the 3.1 action reads it.
    func transform40(_ n: PNode) throws -> Sx? {
        switch n.name {
        case .XPath:
            if n.child(.DefaultElementNamespaceDecl) != nil || n.child(.NamespaceDecl) != nil {
                return try xpathNamespacePrologue(n)
            }
            return try transform(try child(n, .Expr))
        case .ForExpr, .LetExpr:
            return n.child(.ForLetReturn) != nil ? try xpath40ForLet(n) : nil
        case .QuantifiedExpr:
            guard !n.children(.QuantifierBinding).isEmpty else { return nil }
            var clauses: [Sx] = []
            for b in n.children(.QuantifierBinding) {
                let v = try child(b, .VarNameAndType)
                let td = try v.child(.TypeDeclaration).map(transform)
                clauses.append(bindingForm(try varSymbol(try child(v, .EQName)), try transform(try child(b, .ExprSingle)), td))
            }
            let head = hasToken(n, "every") ? "every" : "some"
            return .form(head, [Sx.listOrNil(clauses), try transform(try child(n, .ExprSingle))])
        case .OtherwiseExpr:
            // reduce: left to right, one operand itself
            let parts = try n.subs.map(transform)
            return parts.dropFirst().reduce(parts[0]) { otherwiseForm($0, $1) }
        case .ButWithExpr:
            // ButWithExpr ::= InstanceofExpr ("but" "with" InstanceofExpr)*,
            // left to right through PARSER:BUT-WITH-EXPRESSION, (:but-with
            // RECORD CHANGES); one operand itself (cl plan-0334)
            let parts = try n.subs.map(transform)
            return parts.dropFirst().reduce(parts[0]) { .form("but-with", [$0, $1]) }
        case .PipelineExpr:
            let parts = try n.subs.map(transform)
            return parts.dropFirst().reduce(parts[0]) { .form("pipeline", [$0, $1]) }
        case .ComparisonExpr:
            return try ladder(n, ["=": "=", "!=": "/=", "<": "<", "<=": "<=", ">": ">", ">=": ">=",
                                  "eq": "eq", "ne": "ne", "lt": "lt", "le": "le", "gt": "gt", "ge": "ge",
                                  "is": "is", "<<": "precedes", ">>": "follows",
                                  "precedes": "precedes", "follows": "follows", "is-not": "is-not",
                                  "precedes-or-is": "precedes-or-is", "follows-or-is": "follows-or-is"])
        case .MultiplicativeExpr:
            return try ladder(n, ["*": "*", "div": "div", "idiv": "idiv", "mod": "mod", "×": "*", "÷": "div"])
        case .ContextValueRef:
            return .form("context-item")
        case .IntegerLiteral:
            return .form("number", [try integerValue40(n)])
        case .HexIntegerLiteral, .BinaryIntegerLiteral:
            let t = opText(n)
            let digits = String(t.unicodeScalars.dropFirst(2)).filter { $0 != "_" }
            return .form("number", [.int(radixDecimalDigits(digits, radix: n.name == .HexIntegerLiteral ? 16 : 2))])
        case .DecimalLiteral:
            return .form("number", [decimalValue(try numericLiteralDigits(text(n)))])
        case .DoubleLiteral:
            let t = try numericLiteralDigits(text(n))
            guard let v = Double(t) else { throw ReadError("XPST0003", "double \(t)") }
            return .form("number", [v.isInfinite ? .kw("+inf") : .dbl(v)])
        case .QNameLiteral:
            return try qnameLiteral(n)
        case .StringTemplate:
            return stringPartsExpression(try stringTemplateParts(n))
        case .IfExpr:
            if let braced = n.child(.BracedAction) {
                return .form("if", [try transform(try child(n, .Expr)), try transform(try child(braced, .EnclosedExpr)),
                                    .form("sequence")])
            }
            if let unbraced = n.child(.UnbracedActions) {
                let es = unbraced.children(.ExprSingle)
                return .form("if", [try transform(try child(n, .Expr)), try transform(es[0]), try transform(es[1])])
            }
            return nil
        case .ArrowExpr:
            return try arrow40(n)
        case .FunctionCall:
            let args = try argumentList(try child(n, .ArgumentList), static: true)
            return .list([.kw("call"), try functionName(try child(n, .EQName))] + args)
        case .NamedFunctionRef:
            return .form("named-fn-ref", [try functionName(try child(n, .EQName)),
                                          try integerValue40(try child(n, .IntegerLiteral))])
        case .CastExpr, .CastableExpr:
            guard let target = n.child(.CastTarget) else { return nil }
            return .form(n.name == .CastExpr ? "cast" : "castable", [try transform(n.subs[0]), try castTarget(target)])
        case .InlineFunctionExpr:
            return try inlineFunction40(n)
        case .MapConstructor:
            var v: [Sx] = [.kw("map-ctor")]
            for e in n.children(.MapConstructorEntry) {
                let parts = e.children(.ExprSingle)
                guard !parts.isEmpty else { return nil }
                let key = try transform(parts[0])
                if parts.count > 1 {
                    v.append(.pair(key, try transform(parts[1])))
                } else {
                    // PARSER:KEYLESS-MAP-ENTRY (spec:xpath-40#id-map-constructors “Map Constructors”: `Each item
                    // in the sequence must be a map')
                    if atomicLiteralIR(key) {
                        throw ReadError("XPTY0004", "a map constructor entry with no key must deliver maps")
                    }
                    v.append(.pair(.kw("entries"), key))
                }
            }
            return .list(v)
        case .AxisStep:
            var step = try transform(n.subs[0])
            if case .list(var v) = step, let pl = n.child(.PredicateList) {
                for pd in pl.subs { v.append(try transform(pd)) }
                step = .list(v)
            }
            return try axisStepForm(step)
        case .AtomicOrUnionType:
            let literals = n.children(.StringLiteral)
            guard !literals.isEmpty else { return nil }
            return .list([.kw("enum-type")] + (try literals.map { .str(try stringLiteralValue(text($0))) }))
        case .DocumentTest:
            guard let inner = n.subs.first else { return nil }
            if inner.name == .NameTestUnion {
                return .form("kind-test", [.kw("document-node"),
                                           .form("kind-test", [.kw("element"), try kindTestNameOf(try nameTestUnion(inner))])])
            }
            return nil
        case .AttributeTest:
            guard let union = n.child(.NameTestUnion) else { return nil }
            var v: [Sx] = [.kw("kind-test"), .kw("attribute"), try kindTestNameOf(try nameTestUnion(union))]
            if let t = n.child(.TypeName) { v.append(try kindTestName(t)) }
            return .list(v)
        case .ElementTest, .ElementNodeType:
            if let union = n.child(.NameTestUnion) {
                var v: [Sx] = [.kw("kind-test"), .kw("element"), try kindTestNameOf(try nameTestUnion(union))]
                if let t = n.child(.TypeName) {
                    v.append(try kindTestName(t))
                    if hasToken(n, "?") { v.append(.kw("nillable")) }
                }
                return .list(v)
            }
            if n.name == .ElementNodeType {
                var v: [Sx] = [.kw("kind-test"), .kw("element")]
                if let t = n.child(.TypeName) {
                    v.append(try kindTestName(t))
                    if hasToken(n, "?") { v.append(.kw("nillable")) }
                }
                return .list(v)
            }
            return nil
        case .SchemaElementNodeType:
            return .form("kind-test", [.kw("schema-element"), try kindTestName(try child(n, .ElementName))])
        case .TypedFunctionTest:
            let named = n.children(.TypedFunctionParam)
            guard !named.isEmpty else { return nil }
            let types = try n.children(.SequenceType).map(transform)
            // PARSER:TYPED-FUNCTION-TYPE: `Any parameter names that are
            // supplied must be distinct [err:XQST0039]'
            var names: [Sx] = []
            var params: [Sx] = []
            for p in named {
                if let e = p.child(.EQName) {
                    let name = try varSymbol(e)
                    if names.contains(name) {
                        throw ReadError("XQST0039", "a parameter name is written twice in a function type")
                    }
                    names.append(name)
                }
                params.append(try transform(try child(p, .SequenceType)))
            }
            return .form("function-test", [Sx.listOrNil(params), types.last ?? .nil])
        case .TypedMapTest:
            let key = try transform(try n.child(.AtomicOrUnionType) ?? child(n, .ItemType))
            return try typedMapType(key, try transform(try child(n, .SequenceType)))
        case .AnyRecordType:
            return .form("record-type", [.kw("wildcard")])
        case .TypedRecordType:
            return try recordType(n)
        case .JNodeType:
            return try jnodeType(n)
        case .AnyXNodeType:
            return .form("kind-test", [.kw("xnode")])
        case .ParenthesizedItemType:
            let items = try n.children(.ItemType).map(transform)
            return items.count == 1 ? items[0] : .list([.kw("choice-type")] + items)
        case .PostfixExpr:
            return try postfix40(n)
        default:
            return nil
        }
    }

    // MARK: - literals

    /// PARSER:NUMERIC-LITERAL-DIGITS: the underscores stripped (XPath 4.0
    /// spec:xpath-40#id-numeric-literals “Numeric Literals”: `Underscore characters are stripped out').
    func numericLiteralDigits(_ text: String) throws -> String {
        text.contains("_") ? text.filter { $0 != "_" } : text
    }

    /// INTEGER-LITERAL-VALUE.
    func integerValue40(_ n: PNode) throws -> Sx {
        let t = try numericLiteralDigits(opText(n))
        let d = t.drop { $0 == "0" }
        return .int(d.isEmpty ? "0" : String(d))
    }

    /// The QNameLiteral action, through QNAME-LITERAL-EQNAME's rule (XQuery
    /// 4.0 spec:xquery-40#id-qname-literals “QName Literals”: `No whitespace or comment is permitted between the #
    /// character and the EQName') and PARSER:QNAME-LITERAL's shape.
    func qnameLiteral(_ n: PNode) throws -> Sx {
        let name = try child(n, .EQName)
        var hash = n.start
        while hash < src.count, src[hash] != 0x23 { hash += 1 }
        if name.start != hash + 1 {
            throw ReadError("XPST0003", "a name directly after `#' (a QName literal holds no whitespace or comment)")
        }
        let (parts, prefix) = try eqnameParts40(name)
        switch parts {
        case .local(let l): return .form("qname-literal", [.nil, .str(l)])
        case .prefixed(let q, let l): return .form("qname-literal", [.str(q), .str(l)])
        case .uri(let u, let l):
            // `#Q{}L' is `#L'
            if u.isEmpty && prefix == nil { return .form("qname-literal", [.nil, .str(l)]) }
            var q: [Sx] = [.kw("uri"), .str(u)]
            if let prefix { q.append(.str(prefix)) }
            return .form("qname-literal", [.list(q), .str(l)])
        }
    }

    /// EQNAME-PARTS with its fourth value: the prefix a 4.0 URIQualifiedName
    /// writes, passed by PARSER:URI-QUALIFIED-NAME-PREFIX (XPST0154 after
    /// `Q{}').
    func eqnameParts40(_ n: PNode) throws -> (Name, String?) {
        let parts = try eqnameParts(n)
        let e = try eqnameNode(n)
        if let u = e.child(.URIQualifiedName) {
            let names = u.children(.NCName)
            if names.count > 1 {
                let p = opText(names[0])
                if case .uri(let uri, _) = parts, uri.isEmpty {
                    throw ReadError("XPST0154", "the URIQualifiedName Q{}\(p):… has a prefix and no namespace URI")
                }
                return (parts, p)
            }
        }
        return (parts, nil)
    }

    /// STRING-TEMPLATE-PARTS: a fixed part's characters with the three
    /// escapes undone (`{{', `}}', `` ``), a variable part's Expr or nil.
    func stringTemplateParts(_ n: PNode) throws -> [Sx?] {
        var parts: [Sx?] = []
        for part in n.subs {
            if part.name == .StringTemplateFixedPart {
                let raw = Array(src[part.start..<part.end])
                var out = String.UnicodeScalarView()
                var i = 0
                while i < raw.count {
                    let c = raw[i]
                    out.append(Unicode.Scalar(c) ?? "\u{FFFD}")
                    let escape = (c == 0x7B || c == 0x7D || c == 0x60) && i + 1 < raw.count && raw[i + 1] == c
                    i += escape ? 2 : 1
                }
                parts.append(.str(String(out)))
            } else {
                parts.append(try part.child(.EnclosedExpr)?.child(.Expr).map(transform))
            }
        }
        return parts
    }

    // MARK: - calls

    /// ARGUMENT-LIST-IR under either grammar: the positional arguments, then
    /// each KeywordArgument as PARSER:KEYWORD-ARGUMENT builds it; a keyword
    /// argument where the call is not static is refused
    /// (REFUSE-KEYWORD-ARGUMENTS).
    func argumentList(_ al: PNode, static isStatic: Bool) throws -> [Sx] {
        let positional = al.child(.PositionalArguments)
        let keywords = al.child(.KeywordArguments)
        if keywords != nil && !isStatic {
            throw ReadError("XPST0003", "a positional argument (a dynamic function call takes no keyword arguments)")
        }
        var out: [Sx]
        if let positional {
            out = try positional.subs.map(transform)
        } else if keywords != nil {
            out = []
        } else {
            out = try al.subs.map(transform)
        }
        for k in keywords?.children(.KeywordArgument) ?? [] {
            let name: String
            switch try eqnameParts(try child(k, .EQName)) {
            case .local(let l): name = l
            case .prefixed(let q, let l): name = "\(q):\(l)"
            case .uri(let u, let l): name = "Q{\(u)}\(l)"
            }
            out.append(.form("keyword-argument", [.str(name), try transform(try child(k, .Argument))]))
        }
        return out
    }

    /// The draft's ArrowExpr ::= UnaryExpr (SequenceArrowTarget |
    /// MappingArrowTarget)*, left to right (ARROW-TARGET-APPLICATION).
    func arrow40(_ n: PNode) throws -> Sx {
        let parts = n.subs
        var acc = try transform(parts[0])
        for target in parts.dropFirst() {
            guard target.name == .SequenceArrowTarget || target.name == .MappingArrowTarget else {
                return try unsupported(target)
            }
            let at = try child(target, .ArrowTarget)
            let application: (Sx) -> Sx
            if let call = at.child(.FunctionCall) {
                let name = try functionName(try child(call, .EQName))
                let args = try argumentList(try child(call, .ArgumentList), static: true)
                application = { .list([.kw("call"), name, $0] + args) }
            } else {
                let dynamic = try child(at, .RestrictedDynamicCall)
                let ps = dynamic.subs
                let callee = try transform(ps[0])
                let args = try ps[1].child(.PositionalArguments)?.subs.map(transform) ?? []
                application = { postfixChain(callee, [.list([.kw("dynamic-call"), $0] + args)]) }
            }
            if target.name == .MappingArrowTarget {
                // PARSER:MAPPING-ARROW: `for $u in U return F($u, A, B, C...)'
                acc = .form("for", [.list([bindingForm(.str(implicitVariable), acc)]),
                                    application(.form("variable", [.str(implicitVariable)]))])
            } else {
                acc = application(acc)
            }
        }
        return acc
    }

    /// The draft's InlineFunctionExpr ::= ("function" | "fn")
    /// FunctionSignature? FunctionBody: a focus function without a signature
    /// (PARSER:FOCUS-FUNCTION: `function { EXPR } is … function($Z as
    /// item()*) as item()* { $Z -> (EXPR) }').
    func inlineFunction40(_ n: PNode) throws -> Sx {
        let body = try transform(try child(try child(n, .FunctionBody), .EnclosedExpr))
        let paramList: PNode?
        let returnType: PNode?
        if let signature = n.child(.FunctionSignature) {
            paramList = signature.child(.ParamList)
            returnType = signature.child(.TypeDeclaration)?.child(.SequenceType)
        } else if hasToken(n, "(") {
            paramList = n.child(.ParamList)
            returnType = n.child(.SequenceType)
        } else {
            let z = Sx.form("variable", [.str(implicitVariable)])
            return .form("inline-fn", [.list([.form("fn-param", [.str(implicitVariable), .nil])]), .nil,
                                       .form("pipeline", [z, body])])
        }
        var params: [Sx] = []
        for prm in paramList?.subs ?? [] {
            let name = try varSymbol(try child(prm, .EQName))
            let type = try prm.child(.TypeDeclaration).map(transform) ?? .nil
            params.append(.form("fn-param", [name, type]))
        }
        return .form("inline-fn", [Sx.listOrNil(params), try returnType.map(transform) ?? .nil, body])
    }

    /// [121] PostfixExpr with the draft's method call among its postfixes
    /// (PARSER:POSTFIX-EXPRESSION, METHOD-CALL).
    func postfix40(_ n: PNode) throws -> Sx {
        let parts = n.subs
        var base = try transform(parts[0])
        if parts.count == 1 { return base }
        var pending: [Sx] = []
        var i = 1
        while i < parts.count {
            let p = parts[i]
            if p.name == .NCName {
                let positional = i + 1 < parts.count ? parts[i + 1].child(.PositionalArguments) : nil
                let args = try positional?.subs.map(transform) ?? []
                if args.contains(.form("placeholder")) {
                    throw ReadError("XPST0003", "a method call =?> \(opText(p))(…) must not be a partial function application")
                }
                let subject = pending.isEmpty ? base : postfixChain(base, pending)
                let v = Sx.form("variable", [.str(implicitVariable)])
                base = .form("for", [.list([bindingForm(.str(implicitVariable), subject,
                                                        .form("seq-type", [.form("map-test")]))]),
                                     postfixChain(v, [.form("lookup-op", [.str(opText(p))]),
                                                      .list([.kw("dynamic-call"), v] + args)])])
                pending = []
                i += 2
            } else {
                pending.append(try postfixStep(p))
                i += 1
            }
        }
        return pending.isEmpty ? base : postfixChain(base, pending)
    }

    // MARK: - steps

    /// PARSER:AXIS-STEP-FORM: a step on one of the four -or-self axes, or
    /// with a union node test, as the expression it is defined as (XPath 4.0
    /// spec:xpath-40#axes “Axes”, spec:xpath-40#node-tests “Node Tests”).
    func axisStepForm(_ step: Sx) throws -> Sx {
        let it = step.items
        guard it.count >= 2, case .kw(let axis) = it[0] else { return step }
        let test = it[1]
        let predicates = Array(it.dropFirst(2))
        let entry = orSelfAxes.first { $0.0 == axis }
        let union = test.head == "union-test"
        guard entry != nil || union else { return step }
        let tests = union ? Array(test.items.dropFirst()) : [test]
        let base = entry?.1 ?? axis
        let reverse = entry?.2 ?? reverseAxes.contains(axis)
        var steps: [Sx] = []
        for member in tests {
            if entry != nil { steps.append(.form("self", [member])) }
            steps.append(.form(base, [member]))
        }
        if steps.count == 1 { return .list(steps[0].items + predicates) }
        let nodes = steps.dropFirst().reduce(steps[0]) { .form("union", [$0, $1]) }
        if predicates.isEmpty { return nodes }
        if !reverse { return postfixChain(nodes, predicates) }
        return pathForm(postfixChain(uriCall(fnURI, "reverse", [nodes]), predicates), [.form("context-item")])
    }

    // MARK: - types

    /// NAME-TEST-UNION-IR: each NameTest as a step's name test has it.
    func nameTestUnion(_ n: PNode) throws -> [Sx] {
        try n.children(.NameTest).map { t in
            if let w = t.child(.Wildcard) { return try wildcard(w) }
            return try kindTestName(try child(t, .EQName))
        }
    }

    /// PARSER:KIND-TEST-NAME: one name or `*' itself; a wildcard itself;
    /// several (:name-union …).
    func kindTestNameOf(_ tests: [Sx]) throws -> Sx {
        if tests.count == 1 { return tests[0] }
        return .list([.kw("name-union")] + tests)
    }

    /// PARSER:GENERALIZED-ATOMIC-TYPE-FORM-P.
    func generalizedAtomic(_ t: Sx) -> Bool {
        switch t.head {
        case "atomic-type"?, "enum-type"?: return true
        case "choice-type"?: return t.items.dropFirst().allSatisfy(generalizedAtomic)
        default: return false
        }
    }

    /// PARSER:TYPED-MAP-TYPE (spec:xpath-40#id-map-test “Map Types”: `the item type used must be a
    /// generalized atomic type [err:XPST0152]').
    func typedMapType(_ key: Sx, _ value: Sx, itemTypeSyntax: Bool = false) throws -> Sx {
        if !(key.head == "atomic-type" && !itemTypeSyntax), !generalizedAtomic(key) {
            throw ReadError("XPST0152", "the key type of a map type must be a generalized atomic type")
        }
        return .form("map-test", [key, value])
    }

    /// RECORD-FIELD-DECLARATIONS through PARSER:RECORD-TYPE (XPath 4.0
    /// spec:xpath-40#id-simple-record-types “Simple Record Types”: `If the type declaration for a particular field is omitted,
    /// then item()* is assumed'; `The names of the fields in a record type
    /// must be distinct [err:XPST0021]').
    func recordType(_ n: PNode) throws -> Sx {
        var seen = Set<String>()
        var fields: [Sx] = []
        for field in n.children(.FieldDeclaration) {
            let fname = try child(field, .FieldName)
            let name: String
            if let nc = fname.child(.NCName) {
                name = opText(nc)
            } else {
                name = try stringLiteralValue(text(try child(fname, .StringLiteral)))
            }
            if !seen.insert(name).inserted {
                throw ReadError("XPST0021", "the field name \"\(name)\" is declared twice in a record type")
            }
            let type = try field.child(.SequenceType).map(transform)
                ?? .form("seq-type", [.form("kind-test", [.kw("item")]), .kw("*")])
            fields.append(.list([.str(name), type]))
        }
        return .list([.kw("record-type")] + fields)
    }

    /// JNODE-TYPE-IR through PARSER:JNODE-TYPE and JNODE-TYPE-KEY.
    func jnodeType(_ n: PNode) throws -> Sx {
        let type = try n.child(.SequenceType).map(transform) ?? .nil
        let key: Sx
        if n.child(.JRootSelector) != nil {
            key = .kw("root")
        } else if let nc = n.child(.NCName) {
            key = .form("key", [.str(opText(nc))])
        } else if let c = n.child(.Constant) {
            let t = Notes.trimXMLSpace(text(c))
            if let lit = c.child(.StringLiteral) ?? c.child(.NumericLiteral) {
                let ir = try transform(lit)
                var value = ir.items.count > 1 ? ir.items[1] : ir
                if t.hasPrefix("-") {
                    switch value {
                    case .int(let i): value = .int(i == "0" ? i : "-" + i)
                    case .dec(let d): value = .dec(d.hasPrefix("-") ? String(d.dropFirst()) : "-" + d)
                    case .dbl(let d): value = .dbl(-d)
                    case .kw("+inf"): value = .kw("-inf")
                    default: break
                    }
                }
                key = .form("key", [value])
            } else if c.child(.QNameLiteral) != nil {
                throw ReadError("XPST0003", "a QName literal as the key of a JNode type is not supported yet")
            } else {
                // the engine's xs:boolean, the keyword :TRUE or :FALSE
                key = .form("key", [.kw(t.hasPrefix("true") ? "true" : "false")])
            }
        } else {
            key = .kw("*")
        }
        return .form("jnode-type", [key, type])
    }

    /// CAST-TARGET-IR through PARSER:CAST-TARGET (spec:xpath-40#id-cast “Cast”: `If the
    /// target type is not in one of the categories listed, then a static
    /// error is raised [err:XPST0080]').
    func castTarget(_ target: PNode) throws -> Sx {
        let t: Sx
        let typeName = target.child(.TypeName)
        if let typeName {
            t = try atomicType(typeName)
        } else if let choice = target.child(.ChoiceItemType) {
            let items = try choice.children(.ItemType).map(transform)
            t = items.count == 1 ? items[0] : .list([.kw("choice-type")] + items)
        } else if let e = target.child(.EnumerationType) {
            t = .list([.kw("enum-type")] + (try e.children(.StringLiteral).map { .str(try stringLiteralValue(text($0))) }))
        } else if let a = target.child(.ArrayType) {
            if let typed = a.child(.TypedArrayType) {
                t = .form("array-test", [try transform(try child(typed, .SequenceType))])
            } else {
                t = .form("array-test")
            }
        } else if let m = target.child(.MapType) {
            if let typed = m.child(.TypedMapType) {
                t = try typedMapType(try transform(try child(typed, .ItemType)), try transform(try child(typed, .SequenceType)))
            } else {
                t = .form("map-test")
            }
        } else {
            t = try transform(try child(target, .RecordType))
        }
        if typeName == nil {
            let ok = generalizedAtomic(t) || ["array-test", "map-test", "record-type", "record-ref"].contains(t.head ?? "")
            if !ok { throw ReadError("XPST0080", "\(t.head ?? "?") is not a permitted target type for cast or castable") }
        }
        return hasToken(target, "?") ? .form("single-type", [t, .kw("optional")]) : .form("single-type", [t])
    }

    // MARK: - for, let, the namespace prolog

    /// XPATH-40-FOR-LET.
    func xpath40ForLet(_ n: PNode) throws -> Sx {
        let flr = try child(n, .ForLetReturn)
        let body = try transform(try flr.child(.ForExpr) ?? flr.child(.LetExpr) ?? child(flr, .ExprSingle))
        if let fc = n.child(.ForClause) {
            return .form("for", [Sx.listOrNil(try fc.subs.map(xpath40ForBinding)), body])
        }
        var bindings: [Sx] = []
        for b in try child(n, .LetClause).subs {
            for (name, value, type) in try letBindingParts(b) { bindings.append(bindingForm(name, value, type)) }
        }
        return .form("let", [Sx.listOrNil(bindings), body])
    }

    func nameAndType(_ v: PNode?) throws -> (Sx?, Sx?) {
        guard let v else { return (nil, nil) }
        return (try varSymbol(try child(v, .EQName)), try v.child(.TypeDeclaration).map(transform))
    }

    /// XPATH-40-FOR-BINDING through PARSER:BINDING-FORM and FOR-BINDING-40.
    func xpath40ForBinding(_ b: PNode) throws -> Sx {
        guard let inner = b.child(.ForItemBinding) ?? b.child(.ForMemberBinding) ?? b.child(.ForEntryBinding) else {
            return try unsupported(b)
        }
        let expr = try transform(try child(inner, .ExprSingle))
        func forBinding40(_ over: String, _ variable: Sx?, type: Sx?, value: Sx? = nil, valueType: Sx? = nil) throws -> Sx {
            // spec:xpath-40#id-for-expressions “For Expressions”: `If both the key and value keywords are present,
            // then the corresponding variables must have distinct names.
            // [err:XQST0089]'
            if let value, value == variable {
                throw ReadError("XQST0089", "the key and value variables of a for binding are the same")
            }
            var v: [Sx] = [.kw("binding"), variable ?? .nil, expr, .kw("over"), .kw(over)]
            if let value { v += [.kw("value"), value] }
            if let type { v += [.kw("type"), type] }
            if let valueType { v += [.kw("value-type"), valueType] }
            return .list(v)
        }
        switch inner.name {
        case .ForItemBinding:
            let (name, type) = try nameAndType(inner.child(.VarNameAndType))
            return bindingForm(name ?? .nil, expr, type)
        case .ForMemberBinding:
            let (name, type) = try nameAndType(inner.child(.VarNameAndType))
            return try forBinding40("members", name, type: type)
        default:
            let key = inner.child(.ForEntryKeyBinding), value = inner.child(.ForEntryValueBinding)
            let (k, kt) = try nameAndType(key?.child(.VarNameAndType))
            let (v, vt) = try nameAndType(value?.child(.VarNameAndType))
            if key != nil && value != nil { return try forBinding40("entries", k, type: kt, value: v, valueType: vt) }
            if key != nil { return try forBinding40("keys", k, type: kt) }
            return try forBinding40("values", v, type: vt)
        }
    }

    /// LET-BINDING-PARTS: (NAME VALUE TYPE) per binding, a destructuring
    /// binding's through PARSER:LET-DESTRUCTURING (spec:xpath-40#id-flwor-expressions “For and Let Expressions”'s own
    /// expansions).
    func letBindingParts(_ b: PNode) throws -> [(Sx, Sx, Sx?)] {
        guard let inner = b.child(.LetValueBinding) ?? b.child(.LetSequenceBinding)
                ?? b.child(.LetArrayBinding) ?? b.child(.LetMapBinding) else {
            let td = try b.child(.TypeDeclaration).map(transform)
            return [(try varSymbol(try child(b, .VarName)), try transform(try child(b, .ExprSingle)), td)]
        }
        if inner.name == .LetValueBinding {
            let (name, type) = try nameAndType(inner.child(.VarNameAndType))
            return [(name ?? .nil, try transform(try child(inner, .ExprSingle)), type)]
        }
        let declared = try inner.child(.TypeDeclaration).map(transform)
        let expr = try transform(try child(inner, .ExprSingle))
        let variables = try inner.children(.VarNameAndType).map { v -> (Sx, Sx?, String) in
            let e = try child(v, .EQName)
            let local: String
            switch try eqnameParts(e) {
            case .local(let l), .prefixed(_, let l), .uri(_, let l): local = l
            }
            return (try varSymbol(e), try v.child(.TypeDeclaration).map(transform), local)
        }
        let temp = Sx.form("variable", [.str(implicitVariable)])
        let tempType: Sx?
        switch inner.name {
        case .LetSequenceBinding: tempType = declared
        case .LetArrayBinding:
            tempType = declared.map { .form("seq-type", [$0.items.count > 1 ? $0.items[1] : .nil]) }
                ?? .form("seq-type", [.form("array-test")])
        default:
            tempType = declared.map { .form("seq-type", [$0.items.count > 1 ? $0.items[1] : .nil]) }
                ?? .form("seq-type", [.form("map-test")])
        }
        var out: [(Sx, Sx, Sx?)] = [(.str(implicitVariable), expr, tempType)]
        let count = variables.count
        for (i, (name, type, local)) in variables.enumerated() {
            let value: Sx
            switch inner.name {
            case .LetSequenceBinding:
                value = i + 1 < count ? uriCall(fnURI, "items-at", [temp, .form("number", [.int(String(i + 1))])])
                                      : uriCall(fnURI, "subsequence", [temp, .form("number", [.int(String(count))])])
            case .LetArrayBinding:
                value = uriCall(arrayURI, "get", [temp, .form("number", [.int(String(i + 1))])])
            default:
                value = postfixChain(temp, [.form("lookup-op", [.str(local)])])
            }
            out.append((name, value, type))
        }
        return out
    }

    /// XPATH-NAMESPACE-PROLOG (spec:xpath-40#namespace-declarations “Namespace Declarations”).
    func xpathNamespacePrologue(_ n: PNode) throws -> Sx {
        var bindings: [(String, String)] = []
        for d in n.children(.NamespaceDecl) {
            bindings.append((opText(try child(d, .NCName)), try uriLiteralText(try child(d, .URILiteral))))
        }
        for (p, u) in bindings {
            // REQUIRE-UNRESERVED-NAMESPACE-BINDINGS
            if p == "xml" || p == "xmlns" || u == "http://www.w3.org/XML/1998/namespace" || u == "http://www.w3.org/2000/xmlns/" {
                throw ReadError("XQST0070", "the namespace declaration \(p) = \(u) binds a reserved prefix or URI")
            }
        }
        var seen = Set<String>()
        for (p, _) in bindings where !seen.insert(p).inserted {
            throw ReadError("XQST0033", "the prefix \(p) is declared twice")
        }
        let saved = ns
        ns = ns.filter { b in !bindings.contains { $0.0 == b.0 } }
        defer { ns = saved }
        var ir = try transform(try child(n, .Expr))
        if let d = n.child(.DefaultElementNamespaceDecl) {
            ir = .form("default-element-namespace", [.str(try uriLiteralText(try child(d, .URILiteral))), ir])
        }
        if !bindings.isEmpty {
            ir = .form("in-scope-namespaces", [.list(bindings.map { .pair(.str($0.0), .str($0.1)) }), ir])
        }
        return ir
    }
}
