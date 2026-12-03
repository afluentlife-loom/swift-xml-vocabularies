import Foundation
import XDM

/// A hand-written recursive-descent parser with a precedence-climbing
/// core.
///
/// **Why hand-written.** A generated parser answers "does this parse";
/// an editor needs "what was expected here, in what construct, opened
/// where" — and that information exists only at the point of failure,
/// which is exactly what a generator abstracts away. Every `expect`
/// below names what it wanted and what it was doing, because a message
/// cannot be improved after the fact if the information was never
/// captured.
///
/// **Why precedence climbing.** The CL grammar expresses precedence as
/// a chain of sixteen nonterminals; transcribing that as sixteen
/// mutually recursive Swift functions would work and would be
/// unreadable. The same facts arrive here as the EMITTED
/// `OperatorTable`, so the whole binary-expression grammar is one
/// loop, and the two parsers cannot disagree about binding power
/// without the emitted table changing.
///
/// **What checks it.** Not this file's own tests, primarily: the CL
/// parser has already produced IR for the QT3 expression corpus, and
/// that IR is sitting in the test bundle. Parsing the same expressions
/// here and comparing trees is a differential against a
/// conformance-tested oracle — the same arrangement used for the
/// calendar kernel and for BigInt.
public struct XPathParser {
    private let tokens: [Token]
    private var index = 0

    /// The stack of constructs currently open, each with the span of
    /// the token that opened it. This is what turns "unexpected end of
    /// input" into "unclosed predicate opened at offset 12".
    private var openConstructs: [(name: String, span: SourceSpan)] = []

    /// The static context's in-scope namespaces, prefix → URI.
    ///
    /// A name test's prefix resolves HERE, not at the node. That is
    /// what the spec means by making an unbound prefix XPST0081, a
    /// *static* error: whether `foo:bar` is a legal name test is a
    /// property of the expression and its context, and cannot depend
    /// on which nodes a walk happens to reach — including none.
    ///
    /// The CL engine resolves at the step instead, because its parser
    /// is handed no context to resolve against. This one is, so the
    /// error lands where the spec puts it.
    private let namespaces: [String: String]

    /// The DEFAULT ELEMENT NAMESPACE — XSLT's
    /// `xpath-default-namespace` (XSLT 3.0 §5.1.2).
    ///
    /// An unprefixed name test resolves into it, and only a name test
    /// does: attribute names, variable names and function names are
    /// unaffected, which is why this cannot be folded into
    /// `namespaces[""]`.
    ///
    /// It is what makes a stylesheet over XHTML readable — without it
    /// every step has to be written `h:div`, and the mistake of
    /// writing `div` produces no match and no error.
    private let defaultElementNamespace: String

    /// Names that may not be used as a function name (XPath 3.1
    /// §3.1.5), because the grammar needs them for something else.
    ///
    /// The parser did not need this list while function names were
    /// kept as written: `function($x) { … }` parsed as a call to a
    /// function called `function`, went unresolved, and failed later
    /// with XPST0003 at the `{` it could not account for — the right
    /// code, by accident. With resolution at parse the call fails
    /// FIRST, and an unsupported inline function started reporting
    /// XPST0017 "no such function `function`", which is a worse answer
    /// dressed as a better one. B's equivalence transcript caught all
    /// five of them in the run that introduced them.
    static let reservedFunctionNames: Set<String> = [
        "array", "attribute", "comment", "document-node", "element",
        "empty-sequence", "function", "if", "item", "map", "namespace-node",
        "node", "processing-instruction", "schema-attribute", "schema-element",
        "switch", "text", "typeswitch",
    ]

    /// The prefixes bound in every static context (XPath 3.1 §2.1.1).
    ///
    /// `Constructors.predeclaredNamespaces` is the same list minus
    /// `xml`, since a type name is never in the xml: namespace. It is
    /// left alone rather than widened: resolving `xml:` there would
    /// turn one error code into another for no gain.
    public static let predeclaredNamespaces: [String: String] =
        Constructors.predeclaredNamespaces.merging(
            ["xml": "http://www.w3.org/XML/1998/namespace"]) { current, _ in current }

    /// The functions this expression may call, and the id space its
    /// calls are resolved into.
    private let functions: FunctionSpace

    /// Namespaces an UNPREFIXED call name is looked up in, in order,
    /// before fn:. Empty for XPath itself. A host language whose own
    /// library is called by bare names puts its namespace here: XForms
    /// 1.1 §7 calls instance(), avg(), current() unprefixed, and the CL
    /// engine's FormModel claims those bare names ahead of fn: in the
    /// same order (xforms/src/form-functions.lisp). A prefixed name —
    /// `fn:avg` — is never redirected (plan-0011 S2).
    private let unprefixedFunctionNamespaces: [String]

    public init(_ source: String,
                namespaces: [String: String] = XPathParser.predeclaredNamespaces,
                defaultElementNamespace: String = "",
                functions: FunctionSpace = .builtins,
                unprefixedFunctionNamespaces: [String] = []) throws {
        // the CL engine's XPath doors ask FN::REFUSE-RAW-XPATH-NON-CHAR
        // before they parse: a raw character not a Char of XPath 3.1's
        // version (XML 1.0's: this parser has no generation and no
        // binding) — U+0000, U+FFFE, U+FFFF, a C0 control — is XPST0003
        // before anything is lexed (cl plan-0338, decision 540)
        let scalars = source.unicodeScalars.map(\.value)
        if let p = QueryTextChars.queryTextRefusal(scalars, references: false, xml11: false, v40: false) {
            let start = source.unicodeScalars.prefix(p).reduce(0) { $0 + $1.utf16.count }
            let found = String(format: "U+%04X", scalars[p])
            throw ParseDiagnostic(span: SourceSpan(start: start, end: start + 1), found: found,
                                  expected: ["a character XPath text may hold raw"])
        }
        var lexer = XPathLexer(source)
        self.tokens = try lexer.tokenize()
        self.namespaces = namespaces
        self.defaultElementNamespace = defaultElementNamespace
        self.functions = functions
        self.unprefixedFunctionNamespaces = unprefixedFunctionNamespaces
    }

    /// Resolve a name-test prefix, or fail with the static error.
    ///
    /// Reported as a ParseDiagnostic carrying XPST0081 rather than as
    /// an XDMError: the recovery machinery collects diagnostics, and
    /// an error of some other type thrown through it is swallowed into
    /// an unexplained `malformed` node. A static error the parser
    /// cannot describe is worse than the silent match it replaced.
    private func resolve(prefix: String, span: SourceSpan) throws -> String {
        guard let uri = namespaces[prefix] else {
            throw ParseDiagnostic(
                span: span,
                found: "`\(prefix):'",
                expected: ["a namespace prefix bound in the static context"],
                frames: openConstructs.map {
                    ParseDiagnostic.Frame(name: $0.name, span: $0.span)
                },
                code: ErrorCode("XPST0081"))
        }
        return uri
    }

    /// Parse, failing on the first error. What an evaluator wants:
    /// a broken expression has no value and there is nothing to
    /// recover FOR.
    public static func parse(_ source: String,
                             functions: FunctionSpace = .builtins) throws -> XPathIR {
        let (tree, diagnostics) = parseRecovering(source, functions: functions)
        if let first = diagnostics.first { throw first }
        return tree
    }

    /// Parse in a given static context.
    ///
    /// The overload exists because a HOST LANGUAGE has namespace
    /// declarations and a bare expression does not: an XSLT stylesheet
    /// binds prefixes on its own elements, and a name test written
    /// there resolves against those, not against the predeclared seven.
    /// Without this the parser refused every such expression with
    /// XPST0081 — correctly, for a context it had not been given.
    public static func parse(_ source: String,
                             namespaces: [String: String],
                             defaultElementNamespace: String = "",
                             functions: FunctionSpace = .builtins,
                             unprefixedFunctionNamespaces: [String] = []) throws -> XPathIR {
        var parser = try XPathParser(source, namespaces: namespaces,
                                     defaultElementNamespace: defaultElementNamespace,
                                     functions: functions,
                                     unprefixedFunctionNamespaces: unprefixedFunctionNamespaces)
        let expression = parser.parseExprRecovering()
        parser.recoverAtEndOfInput()
        if let first = parser.diagnostics.first { throw first }
        return expression
    }

    /// Parse a SequenceType on its own — `as="map(xs:string, xs:integer)"`
    /// on an xsl:accumulator — in a host's static context. The same
    /// parser the `instance of` operand uses, entered at that
    /// production.
    public static func parseSequenceType(_ source: String,
                                         namespaces: [String: String],
                                         defaultElementNamespace: String = "",
                                         functions: FunctionSpace = .builtins) throws -> SequenceType {
        // Entered through `instance of` rather than at the production
        // itself: the LEXER reads `map(` at the start of its input as a
        // function-call name, and only the operand position tells it
        // that `map(xs:string, xs:integer)` is a type. Same tokens the
        // stylesheet's own `instance of` would see.
        let ir = try parse("() instance of " + source, namespaces: namespaces,
                           defaultElementNamespace: defaultElementNamespace,
                           functions: functions)
        guard case .instanceOf(_, let type) = ir else {
            throw ParseDiagnostic(span: SourceSpan(start: 0, end: source.count),
                                  found: source, expected: ["a sequence type"],
                                  frames: [], code: ErrorCode("XPST0003"))
        }
        return type
    }

    /// Parse, recovering. What an EDITOR wants: always a tree, and
    /// every error rather than the first.
    ///
    /// Only lexing can still throw — an unterminated string or comment
    /// leaves no token stream to recover within, so there is nothing
    /// to build a tree from.
    public static func parseRecovering(_ source: String,
                                       namespaces: [String: String]
                                           = XPathParser.predeclaredNamespaces,
                                       functions: FunctionSpace = .builtins)
        -> (tree: XPathIR, diagnostics: [ParseDiagnostic]) {
        // A lexical failure — an unterminated string, a lone `$` — is a
        // diagnostic like any other. Letting it throw would break the
        // promise this method exists to make, and an editor would lose
        // its tree at exactly the keystroke where the user is
        // mid-token.
        var parser: XPathParser
        do {
            parser = try XPathParser(source, namespaces: namespaces, functions: functions)
        } catch let diagnostic as ParseDiagnostic {
            return (.malformed("could not be tokenised"), [diagnostic])
        } catch {
            return (.malformed("could not be tokenised"), [])
        }
        let expression = parser.parseExprRecovering()
        parser.recoverAtEndOfInput()
        return (expression, parser.diagnostics)
    }

    /// Collected rather than thrown. An editor wants them all; showing
    /// one error, fixing it and finding the next is the experience
    /// this avoids.
    public private(set) var diagnostics: [ParseDiagnostic] = []

    /// Cap on reported errors. Past this the input is not being
    /// mistyped, it is not XPath — and a thousand cascading messages
    /// help nobody.
    static let diagnosticLimit = 100

    private mutating func report(_ diagnostic: ParseDiagnostic) {
        guard diagnostics.count < Self.diagnosticLimit else { return }
        // One report per position. Recovery can revisit a token, and
        // the same complaint twice is noise.
        if diagnostics.last?.span == diagnostic.span,
           diagnostics.last?.expected == diagnostic.expected { return }
        diagnostics.append(diagnostic)
    }

    private mutating func parseExprRecovering() -> XPathIR {
        do {
            return try parseExpr()
        } catch let diagnostic as ParseDiagnostic {
            report(diagnostic)
            return recoverFromFailure()
        } catch {
            return .malformed("unrecognised input")
        }
    }

    /// Skip forward to something that could plausibly continue, and
    /// return a hole for what was skipped.
    ///
    /// The synchronisation set is taken from the OPEN CONSTRUCTS —
    /// their closing tokens are exactly the places an enclosing
    /// production can pick up again — plus the separators that end an
    /// item anywhere.
    private mutating func recoverFromFailure() -> XPathIR {
        let closers: Set<String> = ["}", ")", "]", ",", "then", "else",
                                    "return", "satisfies"]
        let start = current.span
        var skipped = 0
        while !isAtEnd && !closers.contains(current.spelling) {
            _ = advance()
            skipped += 1
            // PROGRESS GUARANTEE. `advance` refuses to move past the
            // final token, so without this a failure at end-of-input
            // would spin forever. Every recovery must either consume a
            // token or stop.
            if skipped > tokens.count { break }
        }
        return .malformed(skipped == 0
                          ? "expected an expression at \(start.start)"
                          : "skipped \(skipped) token(s) from \(start.start)")
    }

    private mutating func recoverAtEndOfInput() {
        guard !isAtEnd else { return }
        report(ParseDiagnostic(span: current.span, found: describe(current),
                               expected: ["end of the expression"]))
        while !isAtEnd { _ = advance() }
    }

    // MARK: - Token access

    private var current: Token { tokens[index] }

    private var isAtEnd: Bool {
        if case .endOfInput = current.kind { return true }
        return false
    }

    private mutating func advance() -> Token {
        let token = tokens[index]
        if index < tokens.count - 1 { index += 1 }
        return token
    }

    private func check(_ spelling: String) -> Bool {
        !isAtEnd && current.spelling == spelling
    }

    /// A NAME token whose text is `spelling`. Kept distinct from
    /// `check` because `div`, `and`, `to`, `instance` and friends are
    /// ordinary NCNames — matching them as punctuation would let
    /// `$div` or `element(and)` misparse.
    private func checkKeyword(_ spelling: String) -> Bool {
        if case .name(let name) = current.kind { return name == spelling }
        return false
    }

    private mutating func match(_ spelling: String) -> Bool {
        if check(spelling) { _ = advance(); return true }
        return false
    }

    private mutating func expect(_ spelling: String, in construct: String) throws {
        guard check(spelling) else { throw error(expected: [spelling], construct: construct) }
        _ = advance()
    }

    private func error(expected: [String], construct: String? = nil) -> ParseDiagnostic {
        // The WHOLE stack, not the innermost frame: a grammar-level
        // backtrace, each frame carrying the span where it opened so
        // an editor can offer to jump to any of them.
        var frames = openConstructs.map {
            ParseDiagnostic.Frame(name: $0.name, span: $0.span)
        }
        if let construct, frames.last?.name != construct {
            frames.append(ParseDiagnostic.Frame(name: construct, span: current.span))
        }
        return ParseDiagnostic(span: current.span,
                               found: describe(current),
                               expected: expected,
                               frames: frames)
    }

    private func describe(_ token: Token) -> String {
        switch token.kind {
        case .endOfInput:            return "end of input"
        case .name(let name):        return "'\(name)'"
        case .punctuation(let text): return "'\(text)'"
        case .variable(let name):    return "'$\(name)'"
        case .stringLiteral:         return "a string literal"
        case .integerLiteral(let t), .decimalLiteral(let t), .doubleLiteral(let t):
            return "the number \(t)"
        }
    }

    private mutating func expectEndOfInput() throws {
        guard isAtEnd else {
            throw ParseDiagnostic(span: current.span, found: describe(current),
                                  expected: ["end of the expression"])
        }
    }

    private mutating func opening(_ name: String) {
        openConstructs.append((name, current.span))
    }

    private mutating func closed() {
        if !openConstructs.isEmpty { openConstructs.removeLast() }
    }

    // MARK: - Expr

    /// `Expr := ExprSingle ("," ExprSingle)*` — the comma builds a
    /// SEQUENCE, and a bare single expression is not wrapped in one.
    public mutating func parseExpr() throws -> XPathIR {
        var items = [try parseItemRecovering()]
        while match(",") { items.append(try parseItemRecovering()) }
        return items.count == 1 ? items[0] : .sequence(items)
    }

    /// One comma-separated item, with a hole in place of a broken one.
    ///
    /// Recovering PER ITEM is what keeps `f(1, +, 3)` from losing the
    /// 1 and the 3 — the comma is the most reliable synchronisation
    /// point any expression language has.
    private mutating func parseItemRecovering() throws -> XPathIR {
        do {
            return try parseExprSingle()
        } catch let diagnostic as ParseDiagnostic {
            report(diagnostic)
            return recoverFromFailure()
        }
    }

    mutating func parseExprSingle() throws -> XPathIR {
        if checkKeyword("for")    { return try parseFor() }
        if checkKeyword("let")    { return try parseLet() }
        if checkKeyword("some") || checkKeyword("every") { return try parseQuantified() }
        if checkKeyword("if"), tokens[index + 1].spelling == "(" { return try parseIf() }
        return try parseBinary(minimumPower: 1)
    }

    // MARK: - The precedence-climbing core

    /// One loop for the entire binary grammar, driven by the emitted
    /// table. The type operators are handled INSIDE the loop rather
    /// than as table entries because their right operand is a sequence
    /// type, not an expression — feeding them to a climbing loop would
    /// have it parse `xs:integer` as a path.
    mutating func parseBinary(minimumPower: Int) throws -> XPathIR {
        var left = try parseUnary()

        while !isAtEnd {
            if let typeOperator = matchingTypeOperator(), typeOperator.power >= minimumPower {
                _ = advance(); _ = advance()          // both keywords
                let type = try parseSequenceType()
                left = try applyTypeOperator(typeOperator.head, left, type)
                continue
            }
            guard let op = binaryOperator(at: current), op.power >= minimumPower else { break }
            _ = advance()
            // The arrow's right side is NOT an expression: XPath 3.1's
            // ArrowExpr is `UnaryExpr ("=>" ArrowFunctionSpecifier
            // ArgumentList)*`, a NAME and an argument list. Parsing it
            // here rather than as an operand is what lets the call be
            // resolved at the arity it really has — `$x => f(y)` is
            // `f($x, y)`, arity 2, and a resolver that saw `f(y)` first
            // would have looked up the wrong function and refused
            // `(1,2,3) => count()` outright.
            if op.head == "arrow" {
                left = try parseArrowApplication(left: left)
                continue
            }
            // Left-associative operators parse their right side at one
            // power HIGHER, so a same-power operator ends the right
            // operand and re-binds to the left. Right-associative ones
            // stay at the same power and absorb it.
            //
            // A broken RIGHT operand becomes a hole rather than losing
            // the operator and the left side with it: `1 + ` is still
            // an addition with something missing, and an editor can
            // still highlight it as one. Recovering only at the
            // enclosing item would throw the `1 +` away.
            var right: XPathIR
            do {
                right = try parseBinary(minimumPower: op.isLeftAssociative
                                        ? op.power + 1 : op.power)
            } catch let diagnostic as ParseDiagnostic {
                report(diagnostic)
                right = recoverFromFailure()
            }
            left = try combine(op.head, left, right)
        }
        return left
    }

    /// A binary operator at this position — but only if an operator is
    /// what may come next. `div` is an NCName and `*` is a wildcard;
    /// both are operators ONLY where an operator is expected, which is
    /// precisely here, after a complete left operand.
    private func binaryOperator(at token: Token) -> BinaryOperator? {
        switch token.kind {
        case .name(let name):        return OperatorTable.binaryOperator(for: name)
        case .punctuation(let text): return OperatorTable.binaryOperator(for: text)
        default:                     return nil
        }
    }

    private func matchingTypeOperator() -> (head: String, power: Int)? {
        guard case .name(let first) = current.kind else { return nil }
        guard case .name(let second) = tokens[index + 1].kind else { return nil }
        for (offset, entry) in OperatorTable.typeOperators.enumerated()
        where entry.first == first && entry.second == second {
            return (entry.head, 10 + offset)
        }
        return nil
    }

    private func applyTypeOperator(_ head: String, _ left: XPathIR,
                                   _ type: SequenceType) throws -> XPathIR {
        switch head {
        case "instance-of":  return .instanceOf(left, type)
        case "treat-as":     return .treatAs(left, type)
        case "cast-as":      return .castAs(left, type)
        case "castable-as":  return .castableAs(left, type)
        default:
            // Refused rather than silently dropped: returning `left`
            // would make an unknown type operator evaluate as its own
            // operand, which reads as a correct answer.
            throw ParseDiagnostic(span: current.span, found: head,
                                  expected: ["a type operator"],
                                  frames: [.init(name: "type operator", span: current.span)])
        }
    }

    private func combine(_ head: String, _ a: XPathIR, _ b: XPathIR) throws -> XPathIR {
        switch head {
        case "or":         return .or(a, b)
        case "and":        return .and(a, b)
        case "general-eq": return .generalEqual(a, b)
        case "general-ne": return .generalNotEqual(a, b)
        case "general-lt": return .generalLessThan(a, b)
        case "general-le": return .generalLessOrEqual(a, b)
        case "general-gt": return .generalGreaterThan(a, b)
        case "general-ge": return .generalGreaterOrEqual(a, b)
        case "eq":         return .valueEqual(a, b)
        case "ne":         return .valueNotEqual(a, b)
        case "lt":         return .valueLessThan(a, b)
        case "le":         return .valueLessOrEqual(a, b)
        case "gt":         return .valueGreaterThan(a, b)
        case "ge":         return .valueGreaterOrEqual(a, b)
        case "is":         return .nodeIs(a, b)
        case "precedes":   return .nodePrecedes(a, b)
        case "follows":    return .nodeFollows(a, b)
        case "concat":     return .stringConcat(a, b)
        case "to":         return .range(a, b)
        case "add":        return .add(a, b)
        case "subtract":   return .subtract(a, b)
        case "multiply":   return .multiply(a, b)
        case "divide":     return .divide(a, b)
        case "idiv":       return .integerDivide(a, b)
        case "mod":        return .modulo(a, b)
        case "union":      return .union(a, b)
        case "intersect":  return .intersect(a, b)
        case "except":     return .except(a, b)
        case "simple-map": return .simpleMap(a, b)
        case "arrow":
            // Unreachable: parseBinary takes the arrow before it can
            // build a right operand. Spelled out rather than left to
            // the default, so that a future operator-table change that
            // routed it back here fails loudly instead of quietly
            // dropping the left side.
            throw ParseDiagnostic(span: current.span, found: "=>",
                                  expected: ["a function name and an argument list"],
                                  frames: [.init(name: "=>", span: current.span)])
        default:
            throw ParseDiagnostic(span: current.span, found: head,
                                  expected: ["a known operator"])
        }
    }

    // MARK: - Unary and path

    mutating func parseUnary() throws -> XPathIR {
        // UnaryExpr ::= ("-" | "+")* ValueExpr. Every sign is kept and
        // applied innermost-last, as the CL grammar nests them
        // (`(:neg (:pos (:neg a)))` for `-+-a`): counting negations and
        // dropping the pluses lost `+`'s B.2 numeric-only check.
        var negations: [Bool] = []
        while check("-") || check("+") {
            negations.append(check("-"))
            _ = advance()
        }
        var operand = try parsePath()
        for isNegation in negations.reversed() {
            operand = isNegation ? .negate(operand) : .positive(operand)
        }
        return operand
    }

    mutating func parsePath() throws -> XPathIR {
        if check("//") {
            _ = advance()
            let rest = try parseRelativePath()
            // `//x` is `/descendant-or-self::node()/x` — the abbreviation
            // expands to a step, which is why it is not simply "root
            // then descendant".
            return .path([.root, .step(.descendantOrSelf, .anyNode, [])] + steps(of: rest))
        }
        if check("/") {
            _ = advance()
            if startsAStep() {
                return .path([.root] + steps(of: try parseRelativePath()))
            }
            return .path([.root])            // `/` alone is the root
        }
        return try parseRelativePath()
    }

    /// Is WORD, at the current position, a binary operator rather than
    /// a name?
    ///
    /// Two-word operators are decided by their second word. Single-word
    /// ones are decided by what follows: an operand means operator,
    /// and anything else means the word was a name — so `/ to 3` is a
    /// range and `/to` is still a path.
    private func isOperatorHere(_ word: String) -> Bool {
        let next = tokens[index + 1]
        switch word {
        case "instance": return next.spelling == "of"
        case "cast", "castable", "treat": return next.spelling == "as"
        case "is", "to", "div", "idiv", "mod", "and", "or",
             "eq", "ne", "lt", "le", "gt", "ge",
             "union", "intersect", "except":
            switch next.kind {
            case .name, .variable, .integerLiteral, .decimalLiteral,
                 .doubleLiteral, .stringLiteral: return true
            case .punctuation(let text): return ["(", "@", "/", "//", "."].contains(text)
            default: return false
            }
        default: return false
        }
    }

    private func steps(of expression: XPathIR) -> [XPathIR] {
        if case .path(let steps) = expression { return steps }
        return [expression]
    }

    private func startsAStep() -> Bool {
        switch current.kind {
        case .name(let word):
            // A lone `/` followed by an OPERATOR is a complete
            // expression — `/ instance of document-node()` tests the
            // root, it does not select an element named `instance`.
            // XPath 3.1 §3.3.1 note 3 calls this out explicitly; the
            // ambiguity is real because `/instance` IS a path.
            //
            // Resolved by looking one token further, which is what
            // makes the two readable apart: `instance` is an operator
            // only when `of` follows it.
            return !isOperatorHere(word)
        case .variable: return true
        case .punctuation(let text): return ["@", "*", "(", ".", "..", "["].contains(text)
        default: return false
        }
    }

    mutating func parseRelativePath() throws -> XPathIR {
        var steps = [try parseStepOrPrimary()]
        while true {
            if match("//") {
                steps.append(.step(.descendantOrSelf, .anyNode, []))
                steps.append(try parseStepOrPrimary())
            } else if match("/") {
                steps.append(try parseStepOrPrimary())
            } else {
                break
            }
        }
        return steps.count == 1 ? steps[0] : .path(steps)
    }

    mutating func parseStepOrPrimary() throws -> XPathIR {
        if let step = try parseAxisStep() { return step }
        return try parsePostfix(try parsePrimary())
    }

    /// An axis step, or nil when this position is a primary expression
    /// instead. Deciding here rather than in the lexer is what lets
    /// `element` be an axis name, a kind test and an element name.
    mutating func parseAxisStep() throws -> XPathIR? {
        var axis: Axis?
        if case .name(let name) = current.kind,
           tokens[index + 1].spelling == "::",
           let named = Self.axes[name] {
            _ = advance(); _ = advance()
            axis = named
        } else if check("@") {
            _ = advance()
            axis = .attribute
        } else if check("..") {
            _ = advance()
            return .step(.parent, .anyNode, try parsePredicates())
        }

        let implicit = axis == nil
        if axis == nil {
            // An unprefixed node test is a child-axis step, but only
            // when it IS a node test — a function call looks identical
            // until the next token is seen.
            guard looksLikeNodeTest() else { return nil }
            axis = .child
        }
        // The default element namespace applies to ELEMENT name tests
        // only. On the attribute axis an unprefixed name is in NO
        // namespace — an XML rule, and the one that made
        // `xpath-default-namespace` break `@*`-style selections when
        // it was applied to every unprefixed name.
        var writtenSchemaTest = false
        if case .name(let written) = current.kind, written.hasPrefix("schema-") {
            writtenSchemaTest = true
        }
        let test = try parseNodeTest(onAttributeAxis: axis == .attribute)
        // XPath 3.1 §3.3.5: with the axis left out, "if the NodeTest in an
        // axis step contains an AttributeTest or SchemaAttributeTest then
        // the default axis is attribute"; for a NamespaceNodeTest, the
        // namespace axis (`attribute()` selected nothing on the child
        // axis: accessor-003, plan-0028 S3)
        // (schema-attribute() aside: schema awareness is out of scope, and
        // it keeps the reading it had)
        if implicit, !writtenSchemaTest {
            switch test {
            case .kind(.attribute), .namedKind(.attribute, _), .typed(.attribute, _, _): axis = .attribute
            case .kind(.namespace): axis = .namespace
            default: break
            }
        }
        return .step(axis!, test, try parsePredicates())
    }

    private func looksLikeNodeTest() -> Bool {
        switch current.kind {
        case .name(let name):
            if Self.kindTests[name] != nil { return tokens[index + 1].spelling == "(" }
            // A name followed by `(` is a function call and one
            // followed by `#` is a function reference — neither is a
            // step, and treating them as one makes the very next token
            // inexplicable.
            let next = tokens[index + 1].spelling
            if next == "(" || next == "#" { return false }
            // `map {` and `array {` are constructors, not name tests.
            if (name == "map" || name == "array") && next == "{" { return false }
            return true
        case .punctuation("*"): return true
        default: return false
        }
    }

    mutating func parseNodeTest(onAttributeAxis: Bool = false) throws -> NodeTest {
        if check("*") {
            _ = advance()
            // `*:local` — any namespace, that local name. Note the
            // direction: this frees the NAMESPACE, so it is
            // .anyNamespaceName. It used to return
            // .namespaceWildcard(local), which fixes the namespace to
            // a URI — and was therefore handed a local name to
            // compare against namespace URIs.
            // (`prefix:*` arrives as a single name token; below.)
            if check(":"), case .name(let local) = tokens[index + 1].kind {
                _ = advance(); _ = advance()
                return .anyNamespaceName(local)
            }
            return .wildcard
        }
        guard case .name(let name) = current.kind else {
            throw error(expected: ["a node test"], construct: "step")
        }
        if Self.kindTests[name] != nil, tokens[index + 1].spelling == "(" {
            _ = advance()
            opening("kind test"); defer { closed() }
            try expect("(", in: "kind test")
            // element(NAME) / attribute(NAME) CONSTRAIN THE NAME. The
            // comment that used to stand here said the arguments were
            // "skipped rather than modelled ... pretending otherwise
            // would lose them silently" — they were lost silently
            // anyway, because skipping them makes `child::element(b)`
            // select every element child.
            //
            // A processing-instruction target is a different production
            // (an NCName or a string literal, not an EQName), in no
            // namespace; it was skipped until plan-0026 S4 (QT3
            // fn-except-node-args-006: every PI matched).
            var namedTest: NodeTest?
            if let kindForName = Self.kindTests[name],
               kindForName == .element || kindForName == .attribute, name != "node" {
                var testName: QName?
                var named = false
                var schemaTest = false
                if case .name(let inner) = current.kind, inner != "*" {
                    testName = try kindTestName(inner)
                    named = true
                    _ = advance()
                } else if check("*") {
                    named = true
                    _ = advance()
                }
                if let testName { namedTest = .namedKind(kindForName, testName) }
                // schema-element(N) / schema-attribute(N) stay read as
                // element(N) / attribute(N), on the axis they always had:
                // schema awareness is out of this port's scope (plan-0028,
                // David 2026-10-28), and what they match is a schema's
                // business (nodetest-004 … -025 run schema-aware)
                if name == "schema-element" || name == "schema-attribute" {
                    schemaTest = true
                }
                // `, T`: the type annotation the node must carry
                if named, !schemaTest, check(","), case .name(let typeName) = tokens[index + 1].kind {
                    _ = advance(); _ = advance()
                    namedTest = .typed(kindForName, testName, type: try kindTestName(typeName))
                }
            } else if name == "processing-instruction" {
                switch current.kind {
                case .name(let target), .stringLiteral(let target):
                    let trimmed = target.trimmingCharacters(in: .whitespaces)
                    namedTest = .namedKind(.processingInstruction, QName(namespaceURI: "", localName: trimmed))
                    _ = advance()
                default: break
                }
            }
            var depth = 1
            while depth > 0 && !isAtEnd {
                if check("(") { depth += 1 }
                if check(")") { depth -= 1; if depth == 0 { break } }
                _ = advance()
            }
            try expect(")", in: "kind test")
            // `node()` is ANY node, not an element. The shared
            // `kindTests` table maps it to `.element` because the
            // SEQUENCE TYPE parser needs a placeholder there and
            // special-cases the name itself (`.node(nil)`); reading the
            // table without that special case made `a/node()` mean
            // `a/element()`, so a step over mixed content silently
            // dropped its text.
            if let namedTest { return namedTest }
            return name == "node" ? .anyNode : .kind(Self.kindTests[name]!)
        }
        let nameSpan = current.span
        _ = advance()
        // `Q{uri}local` / `Q{uri}*` — the namespace is written out, so
        // there is no prefix to resolve and this CANNOT raise
        // XPST0081. It goes straight to the resolved node tests, which
        // is what this side has carried all along.
        if name.hasPrefix("Q{") {
            guard let (uri, local) = Self.splitURIQualified(name) else {
                throw error(expected: ["a closing `}` in Q{uri}local"],
                            construct: "URI-qualified name")
            }
            if local == "*" { return .namespaceWildcard(uri) }
            guard !local.isEmpty else {
                throw error(expected: ["a local name after Q{uri}"],
                            construct: "URI-qualified name")
            }
            return .qname(namespaceURI: uri, localName: local)
        }
        // `prefix:*` — every node of the principal kind in ONE
        // namespace. This used to return .wildcard, matching every
        // node of that kind in EVERY namespace: a name test that
        // constrains nothing, which is the widest possible reading of
        // the narrowest possible syntax.
        //
        // The lexer joins `prefix:local` into ONE name token but
        // leaves `prefix:*` as three, since `*` is punctuation
        // everywhere else. Both spellings are handled here rather than
        // by teaching the lexer a second joining rule.
        if check(":"), tokens[index + 1].spelling == "*" {
            _ = advance(); _ = advance()
            return .namespaceWildcard(try resolve(prefix: name, span: nameSpan))
        }
        if name.hasSuffix(":*") {
            return .namespaceWildcard(
                try resolve(prefix: String(name.dropLast(2)), span: nameSpan))
        }
        // `prefix:local`. Left as .name(name) this kept the colon
        // inside the local name, so the test could only match a node
        // literally named "prefix:local" — i.e. nothing.
        if let colon = name.firstIndex(of: ":") {
            return .qname(
                namespaceURI: try resolve(prefix: String(name[name.startIndex..<colon]),
                                          span: nameSpan),
                localName: String(name[name.index(after: colon)...]))
        }
        // An unprefixed name test takes the default ELEMENT namespace
        // when there is one. `.name` means "in no namespace", which is
        // a different test, not a shorthand for it.
        if !defaultElementNamespace.isEmpty, !onAttributeAxis {
            return .qname(namespaceURI: defaultElementNamespace, localName: name)
        }
        return .name(name)
    }

    mutating func parsePredicates() throws -> [XPathIR] {
        var predicates: [XPathIR] = []
        while check("[") {
            opening("predicate")
            _ = advance()
            predicates.append(try parseExpr())
            try expect("]", in: "predicate")
            closed()
        }
        return predicates
    }

    // MARK: - Postfix

    mutating func parsePostfix(_ primary: XPathIR) throws -> XPathIR {
        var expression = primary
        while true {
            if check("[") {
                let predicates = try parsePredicates()
                expression = .filter(expression, predicates)
            } else if check("(") {
                opening("argument list")
                _ = advance()
                var arguments: [XPathIR] = []
                if !check(")") {
                    arguments.append(try parseArgument())
                    while match(",") { arguments.append(try parseArgument()) }
                }
                try expect(")", in: "argument list")
                closed()
                expression = .dynamicCall(expression, arguments)
            } else if check("?") {
                _ = advance()
                expression = .lookup(expression, try parseKeySpecifier())
            } else {
                break
            }
        }
        return expression
    }

    /// XPath 3.1 §3.11.3.1 KeySpecifier ::= NCName | IntegerLiteral |
    /// ParenthesizedExpr | "*" — the one reading of what follows a `?`,
    /// shared by the postfix and the unary lookup.
    mutating func parseKeySpecifier() throws -> XPathIR.LookupKey {
        if case .integerLiteral(let text) = current.kind, let n = Int(text) {
            _ = advance()
            return .position(n)
        } else if case .name(let name) = current.kind {
            _ = advance()
            return .name(name)
        } else if check("*") {
            _ = advance()
            return .wildcard
        } else if check("(") {
            opening("lookup key")
            _ = advance()
            if match(")") { closed(); return .expression(.emptySequence) }
            let key = try parseExpr()
            try expect(")", in: "lookup key")
            closed()
            return .expression(key)
        }
        throw error(expected: ["a key, an integer or '*'"], construct: "lookup")
    }

    // MARK: - Primary

    mutating func parsePrimary() throws -> XPathIR {
        switch current.kind {
        case .integerLiteral(let text):
            _ = advance()
            guard let value = Int64(text) else {
                // Beyond Int64 the IR's literal cannot carry it, but the
                // evaluator's integers are unbounded: the xs:integer of
                // its exact digits, as the QT3 bridge decodes one
                // (plan-0026 S5; it was refused here).
                if BigInt(decimal: text) != nil,
                   let id = functions.resolve(namespace: Constructors.namespaceURI, localName: "integer", arity: 1) {
                    return .functionCall(id, arguments: [.literal(text)])
                }
                throw ParseDiagnostic(span: current.span, found: "the number \(text)",
                                      expected: ["an integer this parser can represent"])
            }
            return .integer(value)
        case .decimalLiteral(let text):
            _ = advance()
            do {
                return .decimal(try XSDNumber.decimalLiteral(text))
            } catch let error as XDMError {
                // a literal past the declared limit, FOAR0002 (plan-0026 S5)
                throw ParseDiagnostic(span: current.span, found: "the number \(text)",
                                      expected: ["a decimal of at most 38 significant digits"],
                                      frames: [], code: error.code)
            }
        case .doubleLiteral(let text):
            _ = advance()
            return .number(Double(text) ?? 0)
        case .stringLiteral(let value):
            _ = advance()
            return .literal(value)
        case .variable(let name):
            _ = advance()
            return .variable(name)
        case .punctuation("."):
            _ = advance()
            return .contextItem
        case .punctuation("?"):
            // The UNARY lookup (XPath 3.1 §3.11.3.2): `?K` is `.?K`, the
            // context item's entries — `select="?*"`, the built-in rule
            // for an array (XSLT 3.0 §6.7.1).
            _ = advance()
            return .lookup(.contextItem, try parseKeySpecifier())
        case .punctuation("("):
            opening("parenthesised expression")
            _ = advance()
            if match(")") { closed(); return .emptySequence }
            let inner = try parseExpr()
            try expect(")", in: "parenthesised expression")
            closed()
            return inner
        case .punctuation("["):
            // `[a, b]` — a SQUARE array, whose members are the
            // expressions themselves. Distinct from `array { … }`,
            // which flattens its operand: `[(1,2)]` has one member and
            // `array {(1,2)}` has two.
            opening("array constructor")
            _ = advance()
            var members: [XPathIR] = []
            if !check("]") {
                members.append(try parseExprSingle())
                while match(",") { members.append(try parseExprSingle()) }
            }
            try expect("]", in: "array constructor")
            closed()
            return .squareArray(members)

        case .name("map") where tokens[index + 1].spelling == "{":
            _ = advance()
            opening("map constructor")
            _ = advance()
            var entries: [(key: XPathIR, value: XPathIR)] = []
            if !check("}") {
                repeat {
                    let key = try parseExprSingle()
                    try expect(":", in: "map constructor")
                    entries.append((key: key, value: try parseExprSingle()))
                } while match(",")
            }
            try expect("}", in: "map constructor")
            closed()
            return .mapConstructor(entries)

        case .name("array") where tokens[index + 1].spelling == "{":
            _ = advance()
            opening("array constructor")
            _ = advance()
            let operand = check("}") ? XPathIR.emptySequence : try parseExpr()
            try expect("}", in: "array constructor")
            closed()
            return .curlyArray(operand)

        case .name("function") where tokens[index + 1].spelling == "(":
            return try parseInlineFunction()

        case .name(let name):
            // A named function reference, a call, or a bare name that
            // the step logic already declined — in which case it is a
            // name test after all.
            if tokens[index + 1].spelling == "#" { return try parseFunctionReference(name) }
            if tokens[index + 1].spelling == "(", !Self.reservedFunctionNames.contains(name) {
                return try parseFunctionCall(name)
            }
            _ = advance()
            return .step(.child, .name(name), [])
        default:
            throw error(expected: ["an expression"])
        }
    }

    /// Turn a written name and an argument count into an id, or into
    /// the diagnostic that says why not.
    ///
    /// Three failures, one code (docs/function-space-spec.md §4.3): a name with no rows is
    /// UNKNOWN; a name whose rows do not accept this arity is WRONG
    /// ARITY, and the diagnostic offers the arities that exist; a name
    /// whose rows carry no implementation is DECLARED BUT NOT
    /// IMPLEMENTED, which is a different sentence about a real
    /// function rather than a shrug about an imaginary one.
    ///
    /// `expected` is where a byte-trie's completions will go in phase
    /// 2; the wrong-arity case fills it already, so the field is not
    /// waiting to be discovered.
    private func resolveCall(name: String, arity: Int,
                             nameSpan: SourceSpan, callSpan: SourceSpan) throws -> FunctionID {
        if !name.contains(":") {
            for namespace in unprefixedFunctionNamespaces {
                if let id = functions.resolve(namespace: namespace, localName: name, arity: arity) {
                    return id
                }
            }
        }
        guard let (namespaceURI, local) = try resolveFunctionName(name, span: nameSpan) else {
            throw ParseDiagnostic(span: nameSpan, found: "`\(name)'",
                                  expected: ["a function name"],
                                  frames: openFrames(),
                                  code: ErrorCode("XPST0017"))
        }
        if let id = functions.resolve(namespace: namespaceURI, localName: local, arity: arity) {
            return id
        }
        let spellings = functions.arities(namespace: namespaceURI, localName: local)
        if !spellings.isEmpty {
            // Wrong arity: the span is the WHOLE CALL, because the
            // fix is not in the name — and `expected` carries the
            // spellings that do exist, which is what an editor offers.
            throw ParseDiagnostic(
                span: callSpan, found: "`\(name)#\(arity)'",
                expected: spellings.map { "\(name)#\($0.minimum)" }.sorted(),
                frames: openFrames(), code: ErrorCode("XPST0017"))
        }
        let declared = functions.isDeclaredButNotImplemented(namespace: namespaceURI,
                                                            localName: local)
        // Unknown, or declared-and-unimplemented: both are about the
        // NAME, so both span it.
        throw ParseDiagnostic(
            span: nameSpan,
            found: declared ? "`\(name)#\(arity)' (declared, not implemented)"
                            : "`\(name)#\(arity)'",
            expected: [], frames: openFrames(), code: ErrorCode("XPST0017"))
    }

    /// `(namespace, local)` for a function name, raising XPST0081 for
    /// an unbound prefix.
    ///
    /// The prefix used to be KEPT as its own namespace so that a later
    /// XPST0017 could name it; with resolution here there is no later
    /// site to defer to, and XPath 3.1 §2.4.1 makes an unexpandable
    /// prefix XPST0081. The span is the whole name token, which is
    /// what every other name error in this parser reports (phase C
    /// adjudicated the spec's "span on the prefix" against its own
    /// cited precedent, ▶ docs/function-space-spec.md §6.6).
    private func resolveFunctionName(_ name: String, span: SourceSpan) throws
        -> (String, String)? {
        if let split = Self.splitURIQualified(name) { return split }
        guard let colon = name.firstIndex(of: ":") else { return (fnNamespace, name) }
        let prefix = String(name[name.startIndex..<colon])
        let local = String(name[name.index(after: colon)...])
        guard let uri = namespaces[prefix] ?? Constructors.predeclaredNamespaces[prefix] else {
            throw ParseDiagnostic(
                span: span, found: "`\(prefix):'",
                expected: ["a namespace prefix bound in the static context"],
                frames: openFrames(), code: ErrorCode("XPST0081"))
        }
        return (uri, local)
    }

    private func openFrames() -> [ParseDiagnostic.Frame] {
        openConstructs.map { ParseDiagnostic.Frame(name: $0.name, span: $0.span) }
    }

    private mutating func parseFunctionReference(_ name: String) throws -> XPathIR {
        let start = current.span
        _ = advance(); _ = advance()
        guard case .integerLiteral(let text) = current.kind, let arity = Int(text) else {
            throw error(expected: ["an arity"], construct: "function reference")
        }
        let end = current.span
        _ = advance()
        return .namedFunctionRef(try resolveCall(name: name, arity: arity,
                                                 nameSpan: start,
                                                 callSpan: start.extended(to: end)),
                                 arity: arity)
    }

    /// One argument: an expression, or `?` — the placeholder that
    /// turns the call into a partial application (XPath 3.1 §3.1.5). Written
    /// as its own production because BOTH call forms (static and
    /// dynamic) take it, and the two argument lists had drifted into
    /// using different expression parsers already.
    private mutating func parseArgument() throws -> XPathIR {
        if check("?"),
           // `?` followed by `,` or `)` is a placeholder; anything
           // else here is a lookup, which parsePostfix owns.
           peekIsArgumentBreak(after: 1) {
            _ = advance()
            return .argumentPlaceholder
        }
        return try parseItemRecovering()
    }

    /// Is the token OFFSET ahead a `,` or `)`?
    private func peekIsArgumentBreak(after offset: Int) -> Bool {
        let at = index + offset
        guard at < tokens.count else { return false }
        if case .punctuation(let text) = tokens[at].kind {
            return text == "," || text == ")"
        }
        return false
    }

    private mutating func parseFunctionCall(_ name: String) throws -> XPathIR {
        let start = current.span
        _ = advance()
        opening("argument list")
        try expect("(", in: "argument list")
        var arguments: [XPathIR] = []
        if !check(")") {
            arguments.append(try parseArgument())
            while match(",") { arguments.append(try parseArgument()) }
        }
        let close = current.span
        try expect(")", in: "argument list")
        closed()
        return .functionCall(try resolveCall(name: name, arity: arguments.count,
                                             nameSpan: start,
                                             callSpan: start.extended(to: close)),
                             arguments: arguments)
    }

    /// `left => name(args)` — the call is `name(left, args)`.
    private mutating func parseArrowApplication(left: XPathIR) throws -> XPathIR {
        let arrowSpan = index > 0 ? tokens[index - 1].span : current.span
        guard case .name(let name) = current.kind else {
            // `$x => $f()` and `$x => ($f)()` are legal XPath 3.1 and
            // are not supported here, before this change or after it.
            // The refusal is explicit so the gap is a message rather
            // than a mystery.
            throw ParseDiagnostic(span: current.span, found: "the arrow's right side",
                                  expected: ["a function name"],
                                  frames: [.init(name: "=>", span: arrowSpan)])
        }
        let start = current.span
        _ = advance()
        opening("argument list")
        try expect("(", in: "argument list")
        var arguments: [XPathIR] = [left]
        if !check(")") {
            arguments.append(try parseArgument())
            while match(",") { arguments.append(try parseArgument()) }
        }
        let close = current.span
        try expect(")", in: "argument list")
        closed()
        return .functionCall(try resolveCall(name: name, arity: arguments.count,
                                             nameSpan: start,
                                             callSpan: start.extended(to: close)),
                             arguments: arguments)
    }

    /// Prefix resolution for a FUNCTION name.
    ///
    /// The static context is consulted first and the predeclared
    /// bindings second — the same table name tests resolve through.
    /// It was predeclared-only, with a comment saying the parser did
    /// not receive the query's own namespaces; it does, and has since
    /// name tests needed them. So `my:total()` in a stylesheet that
    /// binds `my` kept the spelling "my" as its namespace, and every
    /// call to a stylesheet function reported "no function my:total in
    /// scope" — with the prefix in the message, which is the tell.
    ///
    /// An UNKNOWN prefix still keeps its spelling rather than raising:
    /// unlike a name test, an unresolvable function name is XPST0017
    /// at the call, and reporting it there names the function the
    /// author wrote.
    private func resolve(_ name: String) -> (String, String) {
        // `Q{uri}local` FIRST: the URI is arbitrary text and contains
        // colons of its own, so splitting on the first colon would cut
        // `Q{http` from `//example.com}f` and resolve a namespace named
        // "Q{http".
        if let split = Self.splitURIQualified(name) { return split }
        guard let colon = name.firstIndex(of: ":") else { return (fnNamespace, name) }
        let prefix = String(name[name.startIndex..<colon])
        let local = String(name[name.index(after: colon)...])
        return (namespaces[prefix] ?? Constructors.predeclaredNamespaces[prefix] ?? prefix,
                local)
    }

    /// `Q{uri}local` → (uri, local), or nil when NAME is not that form.
    ///
    /// One place, because three positions need it — name tests,
    /// function names and type names — and they must not disagree
    /// about where the URI ends.
    static func splitURIQualified(_ name: String) -> (String, String)? {
        guard name.hasPrefix("Q{"), let close = name.firstIndex(of: "}") else { return nil }
        let uri = String(name[name.index(name.startIndex, offsetBy: 2)..<close])
        let local = String(name[name.index(after: close)...])
        return (uri, local)
    }

    // MARK: - Bindings and conditionals

    /// `function($a as T, …) as R { body }` (XPath 3.1 §3.1.7), the IR the
    /// CL export already carries (`.inlineFunction`). The text parser never
    /// read it, so every XSLT expression with one was XPST0003 (plan-0028
    /// S3: higher-order-functions, function-0004, snapshot-0102a, …). An
    /// empty body is the empty sequence (XPath 3.1: "FunctionBody ::=
    /// EnclosedExpr", whose Expr is optional).
    private mutating func parseInlineFunction() throws -> XPathIR {
        opening("inline function"); defer { closed() }
        _ = advance(); _ = advance()
        var parameters: [XPathIR.InlineParameter] = []
        if !check(")") {
            repeat {
                guard case .variable(let name) = current.kind else {
                    throw error(expected: ["a parameter"], construct: "inline function")
                }
                _ = advance()
                var type: SequenceType?
                if checkKeyword("as") {
                    _ = advance()
                    type = try parseSequenceType()
                }
                parameters.append(XPathIR.InlineParameter(name: name, type: type))
            } while match(",")
        }
        try expect(")", in: "inline function")
        var result: SequenceType?
        if checkKeyword("as") {
            _ = advance()
            result = try parseSequenceType()
        }
        try expect("{", in: "inline function")
        let body = check("}") ? XPathIR.emptySequence : try parseExpr()
        try expect("}", in: "inline function")
        return .inlineFunction(parameters, result: result, body: body)
    }

    private mutating func parseFor() throws -> XPathIR {
        opening("for expression"); defer { closed() }
        _ = advance()
        var bindings: [XPathIR.Binding] = []
        repeat {
            guard case .variable(let name) = current.kind else {
                throw error(expected: ["a variable"], construct: "for expression")
            }
            _ = advance()
            try expectKeyword("in", in: "for expression")
            bindings.append(XPathIR.Binding(name: name, value: try parseExprSingle()))
        } while match(",")
        try expectKeyword("return", in: "for expression")
        return .for(bindings, try parseExprSingle())
    }

    private mutating func parseLet() throws -> XPathIR {
        opening("let expression"); defer { closed() }
        _ = advance()
        var bindings: [XPathIR.Binding] = []
        repeat {
            guard case .variable(let name) = current.kind else {
                throw error(expected: ["a variable"], construct: "let expression")
            }
            _ = advance()
            try expect(":=", in: "let expression")
            bindings.append(XPathIR.Binding(name: name, value: try parseExprSingle()))
        } while match(",")
        try expectKeyword("return", in: "let expression")
        return .let(bindings, try parseExprSingle())
    }

    private mutating func parseQuantified() throws -> XPathIR {
        let isSome = checkKeyword("some")
        opening("\(isSome ? "some" : "every") expression"); defer { closed() }
        _ = advance()
        var bindings: [XPathIR.Binding] = []
        repeat {
            guard case .variable(let name) = current.kind else {
                throw error(expected: ["a variable"])
            }
            _ = advance()
            try expectKeyword("in", in: "quantified expression")
            bindings.append(XPathIR.Binding(name: name, value: try parseExprSingle()))
        } while match(",")
        try expectKeyword("satisfies", in: "quantified expression")
        let body = try parseExprSingle()
        return isSome ? .some(bindings, body) : .every(bindings, body)
    }

    private mutating func parseIf() throws -> XPathIR {
        opening("if expression"); defer { closed() }
        _ = advance()
        try expect("(", in: "if expression")
        let condition = try parseExpr()
        try expect(")", in: "if expression")
        try expectKeyword("then", in: "if expression")
        let thenBranch = try parseExprSingle()
        try expectKeyword("else", in: "if expression")
        // `else` is REQUIRED in XPath — there is no one-armed if, and
        // saying so is more useful than "unexpected end of input".
        let elseBranch = try parseExprSingle()
        return .if(condition, thenBranch, elseBranch)
    }

    private mutating func expectKeyword(_ keyword: String, in construct: String) throws {
        guard checkKeyword(keyword) else {
            throw error(expected: ["'\(keyword)'"], construct: construct)
        }
        _ = advance()
    }

    // MARK: - Sequence types

    mutating func parseSequenceType() throws -> SequenceType {
        if checkKeyword("empty-sequence"), tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            try expect(")", in: "empty-sequence()")
            return SequenceType(.emptySequence)
        }
        let item = try parseItemType()
        if match("?") { return SequenceType(item, .optional) }
        if match("*") { return SequenceType(item, .zeroOrMore) }
        if match("+") { return SequenceType(item, .oneOrMore) }
        return SequenceType(item)
    }

    /// The NAME inside `element(...)` / `attribute(...)`, expanded.
    ///
    /// `Q{uri}local` is written out; a prefix resolves against the
    /// static context (XPST0081 when it is not declared); and an
    /// unprefixed name is in NO namespace. That last one is the rule
    /// worth stating: a kind test's name does NOT take the default
    /// element namespace (XPath 3.1 §2.5.5.3), which is the same
    /// answer NodeTest.name gives on a step and the opposite of what
    /// "it names an element" suggests.
    private mutating func kindTestName(_ lexical: String) throws -> QName {
        if lexical.hasPrefix("Q{") {
            guard let (uri, local) = Self.splitURIQualified(lexical), !local.isEmpty else {
                throw error(expected: ["Q{uri}local in a kind test"],
                            construct: "kind test")
            }
            return QName(namespaceURI: uri, localName: local)
        }
        if let colon = lexical.firstIndex(of: ":") {
            let prefix = String(lexical[..<colon])
            let local = String(lexical[lexical.index(after: colon)...])
            return QName(namespaceURI: try resolve(prefix: prefix, span: current.span),
                         localName: local, prefix: prefix)
        }
        return QName(localName: lexical)
    }

    private mutating func parseItemType() throws -> SequenceType.ItemType {
        guard case .name(let name) = current.kind else {
            throw error(expected: ["a type"], construct: "sequence type")
        }
        if name == "item", tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            try expect(")", in: "item()")
            return .anyItem
        }
        if let kind = Self.kindTests[name], tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            // element(NAME) / attribute(NAME) CONSTRAIN THE NAME, and
            // reading it is the whole of this branch's job. The loop
            // below used to swallow the parentheses wholesale, so the
            // name reached nothing and every named kind test behaved
            // as its unnamed form.
            //
            // Only element and attribute take a name. `element(*)` is
            // a wildcard and stays the bare kind. A second argument —
            // `element(E, T)`'s type — is still skipped by the loop:
            // there are no schema types here to check it against.
            var named: QName?
            var unknownType: String?
            if kind == .element || kind == .attribute, name != "node",
               case .name(let inner) = current.kind, inner != "*" {
                named = try kindTestName(inner)
                _ = advance()
            }
            // element(N, T) / attribute(N, T): "If the TypeName is not
            // defined in the in-scope schema types, a static error is
            // raised [err:XPST0008]" (XPath 3.1 §2.5.5.3). Without an
            // imported schema those are the xs: built-ins, so a type in
            // any other namespace is unknown. The xs: ones themselves are
            // still not checked (no annotations to compare), and an
            // unprefixed name — the default type namespace's — is left
            // alone rather than judged.
            if kind == .element || kind == .attribute, name != "node",
               current.spelling == "*", tokens[index + 1].spelling == "," {
                _ = advance()
            }
            if kind == .element || kind == .attribute, check(","),
               case .name(let typeName) = tokens[index + 1].kind,
               typeName.contains(":") || typeName.hasPrefix("Q{") {
                _ = advance()
                let type = try kindTestName(typeName)
                if type.namespaceURI != Constructors.namespaceURI { unknownType = typeName }
            }
            // document-node(element(N)) constrains the document ELEMENT's
            // name (XPath 3.1 §2.5.5.3), carried as `.namedNode(.document, N)`.
            // element(*) and element() constrain no name and stay the bare
            // kind, as does the schema-element form's (unchecked) declaration.
            var depth = 1
            if kind == .document, case .name(let inner) = current.kind,
               inner == "element", tokens[index + 1].spelling == "(" {
                _ = advance(); _ = advance()
                depth += 1
                if case .name(let elementName) = current.kind, elementName != "*" {
                    named = try kindTestName(elementName)
                    _ = advance()
                }
            }
            while depth > 0 && !isAtEnd {
                if check("(") { depth += 1 }
                if check(")") { depth -= 1; if depth == 0 { break } }
                _ = advance()
            }
            try expect(")", in: "kind test")
            if let unknownType { return .staticallyInvalid(.XPST0008, unknownType) }
            if let named { return .namedNode(kind, named) }
            return name == "node" ? .node(nil) : .node(kind)
        }
        if name == "function", tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            if match("*") {
                try expect(")", in: "function(*)")
                return .function(.wildcard)
            }
            var parameters: [SequenceType] = []
            if !check(")") {
                parameters.append(try parseSequenceType())
                while match(",") { parameters.append(try parseSequenceType()) }
            }
            try expect(")", in: "function type")
            try expectKeyword("as", in: "function type")
            return .function(.typed(parameters: parameters, result: try parseSequenceType()))
        }
        if name == "map", tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            if match("*") {
                try expect(")", in: "map(*)")
                return .map(key: nil, value: nil)
            }
            guard case .atomic(let key) = try parseItemType() else {
                throw error(expected: ["an atomic type as the map's key type"],
                            construct: "map type")
            }
            try expect(",", in: "map type")
            let value = try parseSequenceType()
            try expect(")", in: "map type")
            return .map(key: key, value: value)
        }
        if name == "array", tokens[index + 1].spelling == "(" {
            _ = advance(); _ = advance()
            if match("*") {
                try expect(")", in: "array(*)")
                return .array(nil)
            }
            let member = try parseSequenceType()
            try expect(")", in: "array type")
            return .array(member)
        }
        _ = advance()
        // A type name carries only its LOCAL part into ItemType.atomic,
        // so a URI-qualified one is checked here — nothing outside XSD
        // is an atomic type this engine knows, and dropping the URI
        // would make Q{urn:nonsense}integer a synonym for xs:integer.
        if let (uri, local) = Self.splitURIQualified(name) {
            guard uri == Constructors.namespaceURI else {
                return .staticallyInvalid(.XPST0051, name)
            }
            return .atomic(local)
        }
        let local = name.contains(":") ? String(name[name.index(after: name.firstIndex(of: ":")!)...])
                                       : name
        return .atomic(local)
    }

    // MARK: - Tables

    static let axes: [String: Axis] = [
        "child": .child, "descendant": .descendant, "parent": .parent,
        "ancestor": .ancestor, "following-sibling": .followingSibling,
        "preceding-sibling": .precedingSibling, "following": .following,
        "preceding": .preceding, "attribute": .attribute, "self": .selfAxis,
        "descendant-or-self": .descendantOrSelf, "ancestor-or-self": .ancestorOrSelf,
        "namespace": .namespace,
    ]

    /// XPath 3.1 §2.5.5's KindTest, for steps AND sequence types.
    ///
    /// `namespace-node()` and `schema-element(N)` / `schema-attribute(N)`
    /// were missing until 2026-10-19, which was invisible while an
    /// xsl:variable's `as` went unparsed and became XPST0003 the day it
    /// was enforced (mode-0009..0013, copy-of-009). The schema tests take
    /// the element / attribute kind with the NAME constrained, as
    /// `element(N)` does: there are no schema types here, so a
    /// declaration's type is not checked — the same approximation as
    /// `element(E, T)`'s skipped T.
    static let kindTests: [String: NodeKind] = [
        "node": .element, "text": .text, "comment": .comment,
        "processing-instruction": .processingInstruction,
        "element": .element, "attribute": .attribute, "document-node": .document,
        "namespace-node": .namespace,
        "schema-element": .element, "schema-attribute": .attribute,
    ]
}
