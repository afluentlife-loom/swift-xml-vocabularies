/// cl plan-0491: every expression of a module simple or updating, and the
/// static errors of the XQuery Update Facility 3.0's category rules (XQUF
/// 3.0 §2.2, §4, §7) — the port of the CL engine's walker
/// (src/xquery-update/static.lisp CHECK-UPDATE-CATEGORIES), over the IR the
/// reader writes, before the module is compiled.
///
/// XQUF 3.0 §2.2: `An updating expression is an expression that can return
/// a non-empty pending update list. This includes basic updating
/// expressions, static function calls to an updating function, or any
/// expression that directly contains an updating expression.' 3.0 is
/// permissive where 1.0 was not: most operands may be of either category,
/// and XUST0001 is raised only where a rule prohibits an updating one — a
/// FLWOR clause other than return (XQUF 3.0 §7.1), the test of a
/// conditional, typeswitch or switch and a switch's case operands (XQUF
/// 3.0 §7.2 to §7.4), every expression XQUF 3.0 §7.13 calls other, a
/// variable's or a context item's value (XQUF 3.0 §4.3, §4.4), a simple
/// function's body (XQUF 3.0 §4.2).
///
/// THE SLICE'S WALKER. The one basic updating expression the reader writes
/// is `replace value of node' (`xquf-replace-value'), beside copy modify and
/// transform with (cl plan-0516: `xquf-copy', `xquf-modify', `xquf-focus');
/// every other updating form, and every updating function, is refused by
/// name before this runs
/// (Actions.updatingForm, Prolog), so no call is a call of an updating
/// function: a call's category is its arguments'. An inline function whose
/// body is updating would return an updating function (XQUF 3.0 §7.9),
/// which nothing here builds: refused by name.
public enum UpdateCategories {
    /// XQUF 3.0 §2.2's basic updating expressions the reader writes.
    static let basic: Set<String> = ["xquf-replace-value"]

    /// Heads whose category is the OR of their operands', none prohibited:
    /// the comma (XQUF 3.0 §7.6), try/catch (§7.5), an extension expression
    /// (§7.8), the node constructors (§7.12), and the module's stamps
    /// around its body, which are no expressions of the query's (CL's
    /// +XQUF-TRANSPARENT-HEADS+ and +MODULE-STAMP-HEADS+).
    static let transparent: Set<String> = [
        "sequence", "try", "extension", "element", "attribute", "text", "comment", "pi", "document",
        "namespace", "language-version", "prolog-namespaces", "import-schemas", "construction-mode",
        "serialization-parameters", "with-user-functions", "revalidation", "static-base-uri",
        "default-collation", "default-order-empty", "element-namespace-fixed", "default-element-namespace",
        "decimal-formats", "copy-namespaces", "ordered", "unordered",
    ]

    /// Is the module or expression IR updating? XUST0001 (a ReadError of
    /// that code) where a rule prohibits an updating operand.
    public static func isUpdating(_ ir: Sx) throws -> Bool {
        try category(ir)
    }

    static func xust0001(_ whereText: String) -> ReadError {
        ReadError("XUST0001", "an updating expression is used \(whereText), which XQUF 3.0's category rules prohibit")
    }

    /// Is any of FORMS updating? Every one is walked, so each applies its
    /// own rules, before the answer (CL's XQUF-SOME-UPDATING-P).
    static func any(_ forms: [Sx]) throws -> Bool {
        var updating = false
        for f in forms where try category(f) { updating = true }
        return updating
    }

    static func simpleOnly(_ forms: [Sx], _ whereText: String) throws {
        if try any(forms) { throw xust0001(whereText) }
    }

    /// The category of F, true for updating.
    static func category(_ f: Sx) throws -> Bool {
        switch f {
        case .pair(let a, let b):
            return try any([a, b])
        case .list(let items):
            guard case .kw(let head)? = items.first else { return try any(items) }
            return try rule(head, f, Array(items.dropFirst()))
        default:
            return false
        }
    }

    static func rule(_ head: String, _ f: Sx, _ rest: [Sx]) throws -> Bool {
        if basic.contains(head) {
            // `The TargetExpr and expression following the keyword with can
            // be expressions of any category' (XQUF 3.0 §5.3.2)
            _ = try any(rest)
            return true
        }
        if transparent.contains(head) { return try any(rest) }
        switch head {
        case "main-module", "library-module", "module":
            for decl in f.getf(1, "prolog")?.items ?? [] { try declaration(decl) }
            return try category(f.getf(1, "body") ?? .nil)
        case "flwor":
            // XQUF 3.0 §7.1: `If any ForClause, LetClause, WindowClause,
            // WhereClause, GroupByClause, or OrderByClause has operand
            // expressions that are an updating expression, an error is
            // raised [err:XUST0001]'; the FLWOR's category is its return's.
            // — and a copy modify's copy clause, a let over (:xquf-copy S)
            // here, may be of either category and makes it updating (cl
            // plan-0516, XQUF 3.0 §5.6)
            var updating = false
            var copyUpdating = false
            for clause in rest {
                if clause.head == "return" {
                    updating = try any(Array(clause.items.dropFirst()))
                } else if Self.isCopyClause(clause) {
                    if try category(clause.items[3]) { copyUpdating = true }
                } else {
                    try simpleOnly(Array(clause.items.dropFirst()), "in a FLWOR clause other than return")
                }
            }
            return updating || copyUpdating
        case "xquf-copy":
            // a copy clause's source (cl plan-0516): `If any of the copy
            // modify expression's copy or return clauses have operand
            // expressions that are updating expressions, then the copy
            // modify expression is a updating expression' (XQUF 3.0 §5.6)
            return try category(rest.first ?? .nil)
        case "xquf-modify":
            // (:xquf-modify VARS MODIFY RETURN): the modify clause of either
            // category (XQUF 3.0 §5.6), the return's category the expression's
            _ = try category(rest.count > 1 ? rest[1] : .nil)
            return try category(rest.count > 2 ? rest[2] : .nil)
        case "xquf-focus":
            // transform with's `$v!(U)' (XQUF 3.0 §5.7): U's category
            return try category(rest.count > 1 ? rest[1] : .nil)
        case "let", "for":
            // the FLWOR the reader writes as XPath's, (HEAD BINDINGS BODY)
            try simpleOnly(rest.isEmpty ? [] : [rest[0]], "in a for or let clause")
            return try category(rest.count > 1 ? rest[1] : .nil)
        case "if":
            // XQUF 3.0 §7.4: `If test is an updating expression, an error is
            // raised [err:XUST0001].'
            try simpleOnly(rest.isEmpty ? [] : [rest[0]], "as a conditional's test")
            return try any(Array(rest.dropFirst()))
        case "typeswitch", "switch":
            // XQUF 3.0 §7.2 and §7.3: the test, and a switch's case operands,
            // simple; each clause's last element is its branch
            try simpleOnly(rest.isEmpty ? [] : [rest[0]], "as a typeswitch or switch test")
            var branches: [Sx] = []
            for c in rest.dropFirst() {
                let parts = Array(c.items.dropFirst())
                try simpleOnly(Array(parts.dropLast()), "as a case operand")
                if let last = parts.last { branches.append(last) }
            }
            return try any(branches)
        case "call":
            // XQUF 3.0 §7.10: `The argument expressions … can be expressions
            // of any category'; no call here is of an updating function
            return try any(Array(rest.dropFirst()))
        case "filter":
            // a dynamic function invocation (XQUF 3.0 §7.11): its PrimaryExpr
            // and arguments of any category; any other filter is an other
            // expression
            if rest.dropFirst().allSatisfy({ $0.head == "dynamic-call" }) { return try any(rest) }
            try simpleOnly(rest, "as an operand of filter")
            return false
        case "dynamic-call":
            return try any(rest)
        case "keyword-argument", "catch":
            // (HEAD NAME-OR-TESTS EXPR): its expression's category
            return try category(rest.count > 1 ? rest[1] : .nil)
        case "inline-fn":
            // XQUF 3.0 §7.9: with an updating body and no %updating the
            // inline function returns an updating function, which this
            // port does not build — refused by name
            if try category(rest.count > 2 ? rest[2] : .nil) {
                throw ReadError(xqufEval, "an inline function with an updating body (XQUF 3.0 §7.9)")
            }
            return false
        case "variable":
            return false
        default:
            // XQUF 3.0 §7.13: `The expression is a simple expression. If an
            // operand expression of the expresion is an updating expression,
            // a static error is raised [err:XUST0001].'
            try simpleOnly(rest, "as an operand of \(head)")
            return false
        }
    }

    /// Is CLAUSE a copy modify's copy clause, (:let V := (:xquf-copy S))
    /// (copyModifyIR)?
    static func isCopyClause(_ clause: Sx) -> Bool {
        clause.head == "let" && clause.items.count == 4 && clause.items[3].head == "xquf-copy"
    }

    /// A prolog declaration: a simple function's body and a variable's
    /// value simple (XQUF 3.0 §4.2, §4.3), any other declaration's operands
    /// too (XQUF 3.0 §4.4, the context item declaration). No updating
    /// function reaches here (the reader refuses `declare updating' and
    /// %updating by name).
    static func declaration(_ decl: Sx) throws {
        switch decl.head {
        case "function":
            if try category(decl.getf(2, "body") ?? .nil) {
                throw xust0001("as the body of a simple function")
            }
        case "variable":
            try simpleOnly(Array(decl.items.dropFirst(2)), "as a variable's value")
        case nil:
            return
        default:
            try simpleOnly(Array(decl.items.dropFirst()), "in a prolog declaration")
        }
    }
}
