import XCTest
import Foundation
@testable import XPath
@testable import XDM

/// The parser, checked the two ways everything else in this package is:
/// LAWS it must satisfy on its own, and a DIFFERENTIAL against an
/// oracle.
///
/// The oracle is unusually good here. `qt3-cases.json` already contains
/// the CL parser's IR for every corpus expression — produced by a
/// parser that passes 8616 QT3 cases. So "does this parser agree with
/// a conformance-tested one, on three thousand real expressions" is a
/// test that costs nothing to run and cannot be argued with.
final class ParserTests: XCTestCase {

    // MARK: - Losslessness

    /// The property an IDE actually needs: every byte comes back.
    /// Without it there is no reformatting, no comment-preserving
    /// rewrite and no round-trip — and it is the one property that is
    /// easy to lose quietly, because evaluation never notices.
    func testTokensReconstructTheSourceExactly() throws {
        let sources = [
            "1 + 2",
            "  $x  ",
            "a/b[c = 'd']",
            "(: a comment :) 1",
            "(: outer (: inner :) still outer :) $x",
            "'it''s'",
            "1.5e-3 idiv 2",
            "for $x in (1, 2) return $x",
            "/",
            "//a",
            "map { 'k' : 1 }",
            // A real function: an arrow resolves its call at
            // arity+1 now, and `f` names nothing.
            "$a => concat(2)",
            "\t\n 'x' \n\t",
        ]
        for source in sources {
            var lexer = XPathLexer(source)
            let tokens = try lexer.tokenize()
            XCTAssertEqual(tokens.reconstructedSource, source,
                           "lossless round-trip failed for \(source.debugDescription)")
        }
    }

    func testCommentsNest() throws {
        var lexer = XPathLexer("(: a (: b :) c :)1")
        let tokens = try lexer.tokenize()
        // One comment, not two — a non-nesting scan would end at the
        // first `:)` and leave `c :)` to be parsed as code.
        let comments = tokens.flatMap(\.leadingTrivia).filter { $0.kind == .comment }
        XCTAssertEqual(comments.count, 1)
        XCTAssertEqual(comments.first?.text, "(: a (: b :) c :)")
    }

    func testNumericLiteralsCarryTheirType() throws {
        // Three different TYPES, not three spellings of one number.
        var lexer = XPathLexer("1 1.0 1e0 1.5e-3")
        let kinds = try lexer.tokenize().compactMap { token -> String? in
            switch token.kind {
            case .integerLiteral: return "integer"
            case .decimalLiteral: return "decimal"
            case .doubleLiteral:  return "double"
            default: return nil
            }
        }
        XCTAssertEqual(kinds, ["integer", "decimal", "double", "double"])
    }

    func testATrailingEIsNotAnExponent() throws {
        // `1e` is the integer 1 followed by the name `e`; consuming the
        // `e` greedily would make a valid expression unparseable.
        var lexer = XPathLexer("1e")
        let tokens = try lexer.tokenize()
        guard case .integerLiteral = tokens[0].kind else {
            return XCTFail("expected an integer, got \(tokens[0].kind)")
        }
        guard case .name("e") = tokens[1].kind else {
            return XCTFail("expected the name e, got \(tokens[1].kind)")
        }
    }

    // MARK: - Precedence, from the emitted table

    private func parse(_ source: String) throws -> XPathIR {
        try XPathParser.parse(source)
    }

    func testUnaryPlusIsKeptNotFolded() throws {
        // `+` used to be dropped while parsing, which left B.2's
        // numeric-only rule for unary plus with nothing to attach to.
        guard case .positive(.integer(1)) = try parse("+1") else {
            return XCTFail("expected positive(integer(1))")
        }
        // Signs nest innermost-last, as the CL grammar nests them.
        guard case .negate(.positive(.negate(.integer(1)))) = try parse("-+-1") else {
            return XCTFail("expected negate(positive(negate(integer(1))))")
        }
    }

    func testPrecedenceComesOutOfTheTable() throws {
        // * binds tighter than +
        guard case .add(_, .multiply) = try parse("1 + 2 * 3") else {
            return XCTFail("`1 + 2 * 3` should be 1 + (2 * 3), got \(try parse("1 + 2 * 3"))")
        }
        // and binds tighter than or
        guard case .or(_, .and) = try parse("a or b and c") else {
            return XCTFail("`a or b and c` should be a or (b and c)")
        }
        // to is looser than +
        guard case .range(.add, _) = try parse("1 + 2 to 5") else {
            return XCTFail("`1 + 2 to 5` should be (1 + 2) to 5")
        }
        // union binds tighter than the comparison operators
        guard case .generalEqual(_, .union) = try parse("$a = $b union $c") else {
            return XCTFail("union should bind tighter than =")
        }
    }

    func testLeftAssociativity() throws {
        // (1 - 2) - 3, not 1 - (2 - 3): the difference is visible in
        // the value, which is why associativity is in the table.
        guard case .subtract(.subtract, _) = try parse("1 - 2 - 3") else {
            return XCTFail("subtraction is left-associative")
        }
    }

    func testTheOperatorTableIsTheOneEmittedFromCL() {
        // If this drifts, the differential below fails too — but this
        // says WHICH thing moved.
        XCTAssertEqual(OperatorTable.binaryOperator(for: "or")?.power, 1)
        XCTAssertEqual(OperatorTable.binaryOperator(for: "and")?.power, 2)
        XCTAssertTrue((OperatorTable.binaryOperator(for: "*")?.power ?? 0)
                      > (OperatorTable.binaryOperator(for: "+")?.power ?? 0))
        XCTAssertNotNil(OperatorTable.binaryOperator(for: "|"),
                        "`|` and `union` are the same operator")
    }

    // MARK: - Diagnostics carry structure, not just a position

    func testAnUnclosedPredicateNamesWhereItOpened() throws {
        do {
            _ = try parse("a[1")
            XCTFail("expected a diagnostic")
        } catch let diagnostic as ParseDiagnostic {
            XCTAssertEqual(diagnostic.expected, ["]"])
            XCTAssertEqual(diagnostic.context, "predicate")
            XCTAssertEqual(diagnostic.contextSpan?.start, 1,
                           "the OPENING bracket is what the reader needs to find")
            XCTAssertEqual(diagnostic.found, "end of input")
            XCTAssertTrue(diagnostic.message.contains("starting at 1"), diagnostic.message)
        }
    }

    func testAMissingElseSaysSo() throws {
        do {
            _ = try parse("if (1) then 2")
            XCTFail("expected a diagnostic")
        } catch let diagnostic as ParseDiagnostic {
            // XPath has no one-armed if, and saying "expected 'else'"
            // is worth more than "unexpected end of input".
            XCTAssertEqual(diagnostic.expected, ["'else'"])
            XCTAssertEqual(diagnostic.context, "if expression")
        }
    }

    func testAnUnterminatedStringPointsAtTheOpeningQuote() throws {
        do {
            _ = try parse("'abc")
            XCTFail("expected a diagnostic")
        } catch let diagnostic as ParseDiagnostic {
            XCTAssertEqual(diagnostic.context, "string literal")
            XCTAssertEqual(diagnostic.contextSpan?.start, 0)
        }
    }

    func testEveryDiagnosticCarriesASpanAndACode() {
        for source in ["a[1", "1 +", "if (1) then 2", "'abc", "(1", "$"] {
            do {
                _ = try parse(source)
                XCTFail("\(source) should not parse")
            } catch let diagnostic as ParseDiagnostic {
                XCTAssertEqual(diagnostic.code.value, "XPST0003", source)
                XCTAssertGreaterThanOrEqual(diagnostic.span.start, 0, source)
            } catch {
                XCTFail("\(source): non-diagnostic error \(error)")
            }
        }
    }

    // MARK: - The differential against CL

    /// Parse every corpus expression and compare the TREE against the
    /// one the CL parser produced.
    ///
    /// This is the differential the operator table needed. The CL
    /// parser passes 8616 QT3 cases; its IR for every corpus
    /// expression is already sitting in this bundle. A wrong binding
    /// power, a wrong associativity or a mis-shaped node changes some
    /// tree in three thousand, and that is a far louder check than any
    /// assertion I could write about the table by hand.
    ///
    /// Both sides are rendered to the SAME canonical text, so the
    /// comparison is of structure and leaves — not of two different
    /// spellings of the same idea.
    func testAgreesWithTheCLParserOnTheCorpus() throws {
        let cases = try QT3Export.load("qt3-cases").cases

        var agreed = 0, disagreed = 0, refused = 0, staticallyRefused = 0
        var shapes: [String: Int] = [:]
        var examples: [String: String] = [:]

        for testCase in cases {
            guard let expression = testCase["expr"] as? String,
                  let expected = testCase["ir"] else { continue }
            let theirs = CanonicalIR.render(json: expected)
            do {
                let mine = CanonicalIR.render(try XPathParser.parse(expression))
                if mine == theirs {
                    agreed += 1
                } else {
                    disagreed += 1
                    let shape = CanonicalIR.divergence(mine, theirs)
                    shapes[shape, default: 0] += 1
                    if examples[shape] == nil {
                        examples[shape] = "\(expression.prefix(64))\n        mine: "
                            + "\(mine.prefix(96))\n        CL:   \(theirs.prefix(96))"
                    }
                }
            } catch let diagnostic as ParseDiagnostic
                        where diagnostic.code.value == "XPST0017"
                            || diagnostic.code.value == "XPST0081" {
                // ITS OWN BUCKET, not a refusal — and not a
                // disagreement about grammar, which is what this
                // differential is for.
                //
                // These are the corpus's own static-error negatives:
                // `count()`, `ends-with()`, `subsequence()`. The CL
                // parser builds a tree for them because that engine
                // raises XPST0017 at EVALUATION; this parser resolves
                // function names while parsing, so it refuses them
                // where they are written. Both are right about the
                // expression — it has no value — and only one of them
                // can produce a tree to compare.
                //
                // Counting them as refusals made agreement fall by 55
                // the day resolution moved, which would have read as a
                // parser regression and was the opposite: this side got
                // stricter, in the direction XSLT 3.0 §3.9.1 requires.
                staticallyRefused += 1
                let shape = "STATIC ERROR: \(diagnostic.code.value)"
                shapes[shape, default: 0] += 1
                if examples[shape] == nil { examples[shape] = String(expression.prefix(72)) }
            } catch let diagnostic as ParseDiagnostic {
                refused += 1
                let shape = "REFUSED: expected \(diagnostic.expected.first ?? "?")"
                shapes[shape, default: 0] += 1
                if examples[shape] == nil { examples[shape] = String(expression.prefix(72)) }
            } catch {
                refused += 1
            }
        }

        let total = agreed + disagreed + refused + staticallyRefused
        print("""

        ============ parser differential vs the CL parser ============
          expressions : \(total)
          agreed      : \(agreed)  (\(total == 0 ? 0 : agreed * 100 / total)%)
          disagreed   : \(disagreed)
          refused     : \(refused)
          static errors: \(staticallyRefused)  (this parser resolves function
                        names; the CL parser defers XPST0017 to evaluation)
        ==============================================================
        """)
        for (shape, count) in shapes.sorted(by: { $0.value > $1.value }).prefix(10) {
            print("  \(count)×  \(shape)")
            if let example = examples[shape] { print("        e.g. \(example)") }
        }

        // A ratchet. Raise it as the gaps close; it must never fall.
        // The ratchet. What remains is documented, not unexplained:
        //   * 2 refusals — `treat as`, which the IR has no case for;
        //   * a handful of double PRINTING differences (same value,
        //     different shortest-round-trip rendering);
        //   * CL flattens `((), "one")` to `("one")` at parse time and
        //     this parser keeps the empty sequence as a node. Both
        //     evaluate identically — sequences are flat — so it is a
        //     representation choice, not a disagreement about grammar.
        // The ratchet counts an expression this parser refuses as a
        // STATIC ERROR alongside one it agrees about: both are correct
        // answers, and only the first can have no tree. Raise it as
        // gaps close; it must never fall.
        XCTAssertGreaterThanOrEqual(agreed + staticallyRefused, 3365,
                                    "tree agreement regressed")
    }
}

/// One canonical text for a parsed expression, whichever engine
/// produced it.
///
/// The two IRs spell the same ideas differently — `add` here, `+`
/// there — so a comparison needs a common rendering. Leaves are
/// NORMALISED as well as heads: a double is rendered from its value
/// rather than its source text, or `1e20` and `1.0e20` would count as
/// a disagreement about parsing when they are a disagreement about
/// printing.
enum CanonicalIR {

    static func render(_ ir: XPathIR) -> String {
        switch ir {
        case .argumentPlaceholder:      return "placeholder"
        case .literal(let text):        return "literal(\(text))"
        case .integer(let value):       return "integer(\(value))"
        // Rendered from the Decimal itself: going through Double
        // turned 12678967.543233 into ...232998 and reported a
        // parsing disagreement that was really a printing one.
        case .decimal(let value):       return "decimal(\(decimalText(value)))"
        case .number(let value):        return "number(\(number(value)))"
        case .boolean(let value):       return "boolean(\(value))"
        case .variable(let name):       return "variable(\(name))"
        case .contextItem:              return "context-item"
        case .emptySequence:            return "sequence"
        case .sequence(let items):      return node("sequence", items)
        case .add(let a, let b):        return node("+", [a, b])
        case .subtract(let a, let b):   return node("-", [a, b])
        case .multiply(let a, let b):   return node("*", [a, b])
        case .divide(let a, let b):     return node("div", [a, b])
        case .integerDivide(let a, let b): return node("idiv", [a, b])
        case .modulo(let a, let b):     return node("mod", [a, b])
        case .negate(let a):            return node("neg", [a])
        case .positive(let a):          return node("pos", [a])
        case .withDefaultCollation(_, let inner), .withStaticBase(_, let inner),
             .withXPath10Compatibility(let inner): return render(inner)
        case .valueEqual(let a, let b):          return node("eq", [a, b])
        case .valueNotEqual(let a, let b):       return node("ne", [a, b])
        case .valueLessThan(let a, let b):       return node("lt", [a, b])
        case .valueLessOrEqual(let a, let b):    return node("le", [a, b])
        case .valueGreaterThan(let a, let b):    return node("gt", [a, b])
        case .valueGreaterOrEqual(let a, let b): return node("ge", [a, b])
        case .generalEqual(let a, let b):          return node("=", [a, b])
        case .generalNotEqual(let a, let b):       return node("/=", [a, b])
        case .generalLessThan(let a, let b):       return node("<", [a, b])
        case .generalLessOrEqual(let a, let b):    return node("<=", [a, b])
        case .generalGreaterThan(let a, let b):    return node(">", [a, b])
        case .generalGreaterOrEqual(let a, let b): return node(">=", [a, b])
        case .and(let a, let b):        return node("and", [a, b])
        case .or(let a, let b):         return node("or", [a, b])
        case .range(let a, let b):      return node("to", [a, b])
        case .stringConcat(let a, let b): return node("string-concat", [a, b])
        case .simpleMap(let a, let b):  return node("simple-map", [a, b])
        case .pipeline(let a, let b):   return node("pipeline", [a, b])
        case .butWith(let a, let b):    return node("but-with", [a, b])
        case .nodeIs(let a, let b):     return node("is", [a, b])
        case .nodePrecedes(let a, let b): return node("precedes", [a, b])
        case .nodeFollows(let a, let b):  return node("follows", [a, b])
        case .union(let a, let b):      return node("union", [a, b])
        case .intersect(let a, let b):  return node("intersect", [a, b])
        case .except(let a, let b):     return node("except", [a, b])
        case .if(let c, let t, let e):  return node("if", [c, t, e])
        case .filter(let base, let predicates): return node("filter", [base] + predicates)
        case .path(let steps):          return node("path", steps)
        case .root:                     return "root"
        case .squareArray(let members): return node("square-array", members)
        case .curlyArray(let operand):  return node("curly-array", [operand])
        case .mapConstructor(let entries):
            return "map-ctor(" + entries.map {
                "map-entry(\(render($0.key)), \(render($0.value)))"
            }.joined(separator: ", ") + ")"
        // The IR carries an id now, so the renderer asks the space
        // for the name. `builtins` because that is what these
        // expressions are parsed against; a renderer for a stylesheet's
        // IR would be handed that stylesheet's space.
        case .functionCall(let id, let arguments):
            let name = FunctionSpace.builtins.name(of: id)
            return "call:\(prefix(name.namespaceURI)):\(name.localName)("
                + arguments.map(render).joined(separator: ", ") + ")"
        case .namedFunctionRef(let id, let arity):
            let name = FunctionSpace.builtins.name(of: id)
            return "named-fn-ref(\(prefix(name.namespaceURI)):\(name.localName), \(arity))"
        case .instanceOf(let expression, let type):
            return "instance-of(\(render(expression)), \(render(type)))"
        // `treat`, not `treat-as`: the OPERATOR is spelled "treat as"
        // and the CL grammar emits the IR node `(:treat ...)`. The
        // emitted operator table carries the operator's name, and the
        // canonical rendering has to carry the NODE's — the two are
        // different names for the same construct and the differential
        // compares nodes.
        case .treatAs(let expression, let type):
            return "treat(\(render(expression)), \(render(type)))"
        case .castAs(let expression, let type):
            return "cast(\(render(expression)), \(render(type)))"
        case .castableAs(let expression, let type):
            return "castable(\(render(expression)), \(render(type)))"
        case .inlineFunction(let parameters, _, let body):
            return "inline-fn(" + parameters.map(\.name).joined(separator: ", ") + "; " + render(body) + ")"
        case .dynamicCall(let target, let arguments):
            return node("dynamic-call", [target] + arguments)
        case .lookup(let target, _):    return node("lookup-op", [target])
        case .malformed(let description): return "malformed(\(description))"
        case .extensionExpression(let form): return form.name
        case .step, .for, .let, .some, .every:
            // Not yet mapped — rendered distinctly so they show up as a
            // NAMED gap in the differential rather than as a silent
            // near-match.
            return "unmapped(\(String(describing: ir).prefix(24)))"
        }
    }

    static func render(_ type: SequenceType) -> String {
        var text: String
        switch type.itemType {
        case .anyItem:            text = "kind-test(item)"
        case .emptySequence:      text = "kind-test(empty-sequence)"
        case .atomic(let name):   text = "atomic-type(\(name))"
        case .node(let kind):
            // Swift's enum case is `processingInstruction`; the spec
            // and CL spell it `processing-instruction`.
            let names: [NodeKind: String] = [
                .element: "element", .attribute: "attribute", .text: "text",
                .comment: "comment", .document: "document-node",
                .processingInstruction: "processing-instruction",
            ]
            text = "kind-test(\(kind.flatMap { names[$0] } ?? "node"))"
        case .namedNode(let kind, let name):
            // Rendered WITH the name, so the differential against the
            // CL's IR can see it. A named kind test that rendered like
            // its unnamed form is how the dropped name stayed
            // invisible here for as long as it did.
            let names: [NodeKind: String] = [.element: "element", .attribute: "attribute"]
            let spelled = name.namespaceURI.isEmpty
                ? name.localName : "Q{\(name.namespaceURI)}\(name.localName)"
            text = "kind-test(\(names[kind] ?? "node"), \(spelled))"
        case .function:           text = "function-test"
        case .map, .mapKeyed:     text = "map-test"
        case .noneType:           text = "none"
        case .array:              text = "array-test"
        case .staticallyInvalid:  text = "invalid"
        case .choice:             text = "choice-type"
        case .enumeration:        text = "enum-type"
        case .record:             text = "record-type"
        case .labeledRecord(let name): text = "record-ref(\(name))"
        case .jnode:              text = "jnode-type"
        }
        switch type.occurrence {
        case .one:        return "seq-type(\(text))"
        case .optional:   return "seq-type(\(text), ?)"
        case .zeroOrMore: return "seq-type(\(text), *)"
        case .oneOrMore:  return "seq-type(\(text), +)"
        }
    }

    /// The CL side, rendered into the same shape.
    static func render(json node: Any) -> String {
        guard let object = node as? [String: Any] else { return String(describing: node) }
        let head = object["h"] as? String ?? "?"
        let arguments = (object["a"] as? [Any]) ?? []

        switch head {
        case "literal":
            return "literal(\(arguments.first.map { String(describing: $0) } ?? ""))"
        case "integer":
            return "integer(\(arguments.first.map { String(describing: $0) } ?? ""))"
        case "decimal", "number":
            let raw = arguments.first.map { String(describing: $0) } ?? "0"
            return "\(head)(\(number(Double(raw) ?? 0)))"
        case "call":
            let ns = object["ns"] as? String ?? "fn"
            let name = object["name"] as? String ?? "?"
            return "call:\(ns):\(name)(" + arguments.map { render(json: $0) }.joined(separator: ", ") + ")"
        case "named-fn-ref":
            // (:NAMED-FN-REF name arity) — the name is a bare literal
            // or a (:QFUNC prefix local) pair.
            var qualified = "fn:?"
            if let first = arguments.first as? [String: Any] {
                if (first["h"] as? String) == "qfunc",
                   let parts = first["a"] as? [Any], parts.count == 2 {
                    qualified = "\(literalText(parts[0])):\(literalText(parts[1]))"
                } else if (first["h"] as? String) == "literal" {
                    qualified = "fn:\(literalText(first))"
                }
            }
            var arity = "0"
            if let second = arguments.dropFirst().first as? [String: Any],
               let a = (second["a"] as? [Any])?.first {
                arity = String(describing: a)
            }
            return "named-fn-ref(\(qualified), \(arity))"
        case "seq-type":
            let item = arguments.first.map { render(json: $0) } ?? "?"
            if arguments.count > 1 {
                // The occurrence indicator arrives as a NODE — {"h":"+"} —
                // not as a literal, so it is read by head.
                let indicator = (arguments[1] as? [String: Any])?["h"] as? String ?? "?"
                return "seq-type(\(item), \(indicator))"
            }
            return "seq-type(\(item))"
        case "atomic-type":
            // (prefix, local) — only the local name is compared, since
            // the port resolves prefixes to namespaces.
            return "atomic-type(\(literalText(arguments.last ?? "")))"
        case "kind-test":
            let inner = (arguments.first as? [String: Any])?["h"] as? String ?? "?"
            return "kind-test(\(inner))"
        case "map-ctor":
            return "map-ctor(" + arguments.map { render(json: $0) }.joined(separator: ", ") + ")"
        case "context-item", "root", "empty-sequence":
            return head == "empty-sequence" ? "sequence" : head
        default:
            return arguments.isEmpty
                ? head
                : head + "(" + arguments.map { render(json: $0) }.joined(separator: ", ") + ")"
        }
    }

    private static func literalText(_ node: Any) -> String {
        if let object = node as? [String: Any],
           let arguments = object["a"] as? [Any], let first = arguments.first {
            return String(describing: first)
        }
        return String(describing: node)
    }

    private static func node(_ head: String, _ children: [XPathIR]) -> String {
        children.isEmpty ? head
            : head + "(" + children.map(render).joined(separator: ", ") + ")"
    }

    /// The `xs:` prefix is what CL records; the port carries the URI.
    private static func prefix(_ namespaceURI: String) -> String {
        switch namespaceURI {
        case fnNamespace: return "fn"
        case Constructors.namespaceURI: return "xs"
        case MapArrayLibrary.mapNamespace: return "map"
        case MapArrayLibrary.arrayNamespace: return "array"
        case "http://www.w3.org/2005/xpath-functions/math": return "math"
        default: return namespaceURI
        }
    }

    /// A double rendered from its VALUE, so 1e20 and 1.0e20 are the
    /// same leaf.
    /// A Decimal's own digits, with a trailing `.0` trimmed so an
    /// integral decimal compares equal however it was written.
    private static func decimalText(_ value: Decimal) -> String {
        var text = "\(value)"
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15
            ? String(Int64(value))
            : String(value)
    }

    /// The first place two renderings differ, as a coarse shape — so
    /// the report groups causes rather than listing three thousand
    /// individual strings.
    static func divergence(_ mine: String, _ theirs: String) -> String {
        let a = mine.prefix(while: { $0 != "(" })
        let b = theirs.prefix(while: { $0 != "(" })
        if a != b { return "root: \(a) vs \(b)" }
        let common = zip(mine, theirs).prefix(while: { $0 == $1 }).count
        let mineTail = mine.dropFirst(common).prefix(18)
        let theirsTail = theirs.dropFirst(common).prefix(18)
        return "\(a): '\(mineTail)' vs '\(theirsTail)'"
    }
}

/// Error recovery: the parser must never fail to produce a tree.
///
/// An editor needs one from half-typed input — highlighting, folding
/// and the outline all keep working while the expression is mid-edit.
/// So recovery inserts a hole and carries on, and the diagnostics are
/// COLLECTED rather than thrown: showing one error, having it fixed
/// and then finding the next is the experience this exists to avoid.
final class ParserRecoveryTests: XCTestCase {

    private func recover(_ source: String) -> (XPathIR, [ParseDiagnostic]) {
        XPathParser.parseRecovering(source)
    }

    func testABrokenExpressionStillYieldsATree() throws {
        let (tree, diagnostics) = recover("1 + ")
        XCTAssertFalse(diagnostics.isEmpty)
        // The `1 +` survives with a hole where the operand should be —
        // an editor can still highlight the addition.
        XCTAssertTrue(CanonicalIR.render(tree).contains("+("), CanonicalIR.render(tree))
    }

    func testEveryErrorIsReportedNotJustTheFirst() throws {
        // Two broken arguments, two reports. (`*` alone would NOT do
        // here: it is a valid wildcard name test, which is a good
        // reminder that "looks wrong" and "is wrong" differ in a
        // language where `*` means three things.)
        let (_, diagnostics) = recover("f(1 +, 2 *)")
        XCTAssertGreaterThanOrEqual(diagnostics.count, 2,
                                    "one report per broken argument, not one per expression")
    }

    func testTheGoodArgumentsSurviveABadOne() throws {
        // The comma is the most reliable synchronisation point any
        // expression language has, so recovery is per ITEM.
        let (tree, diagnostics) = recover("concat('a', +, 'c')")
        let rendered = CanonicalIR.render(tree)
        XCTAssertFalse(diagnostics.isEmpty)
        XCTAssertTrue(rendered.contains("literal(a)"), rendered)
        XCTAssertTrue(rendered.contains("literal(c)"), rendered)
        XCTAssertTrue(rendered.contains("malformed"), rendered)
    }

    func testDiagnosticsCarryTheWholeConstructStack() throws {
        let (_, diagnostics) = recover("f(a[1")
        guard let diagnostic = diagnostics.first else { return XCTFail("no diagnostic") }
        let names = diagnostic.frames.map(\.name)
        XCTAssertTrue(names.contains("argument list"), "\(names)")
        XCTAssertTrue(names.contains("predicate"), "\(names)")
        // Outermost first, and every frame knows where it opened — so
        // an editor can offer to jump to any of them.
        XCTAssertEqual(names.first, "argument list")
        XCTAssertTrue(diagnostic.frames.allSatisfy { $0.span.start >= 0 })
    }

    /// The classic recovery bug: a strategy that neither consumes a
    /// token nor terminates.
    func testRecoveryAlwaysTerminates() throws {
        for source in ["", "(", "((((", ")))", ",,,", "a[[[[", "1 +++",
                       "f(", "if", "if (", "for", "$", "*", "/*/*/*"] {
            let (_, diagnostics) = recover(source)
            XCTAssertLessThanOrEqual(diagnostics.count, XPathParser.diagnosticLimit, source)
        }
    }

    func testAHoleRefusesToEvaluate() throws {
        let (tree, _) = recover("1 + ")
        // The tree is for looking at, not for running.
        XCTAssertThrowsError(try XPathEvaluator.eval(tree, XPathEnvironment())) { error in
            XCTAssertEqual((error as? XDMError)?.code.value, "XPST0003")
        }
    }

    func testValidInputIsUnaffected() throws {
        // Recovery must not change a good parse — the corpus
        // differential would catch it, but this says so directly.
        for source in ["1 + 2 * 3", "a/b[c]", "for $x in (1,2) return $x",
                       "map { 'k' : 1 }", "$a => concat(2)"] {
            let (recovered, diagnostics) = recover(source)
            XCTAssertTrue(diagnostics.isEmpty, source)
            XCTAssertEqual(CanonicalIR.render(recovered),
                           CanonicalIR.render(try XPathParser.parse(source)), source)
        }
    }

    // MARK: - Name tests resolve their prefix

    /// The three prefixed forms, each of which was wrong in a
    /// different direction before the prefix was actually resolved.
    func testPrefixedNameTestsCarryResolvedURIs() throws {
        func nodeTest(_ source: String) throws -> NodeTest {
            var parser = try XPathParser(source, namespaces: [
                "x": "urn:x", "xml": "http://www.w3.org/XML/1998/namespace",
            ])
            return try parser.parseNodeTest()
        }

        // prefix:local — used to keep the colon INSIDE the local name,
        // so it could only match a node literally called "x:a".
        XCTAssertEqual(try nodeTest("x:a"),
                       .qname(namespaceURI: "urn:x", localName: "a"))

        // prefix:* — used to collapse to .wildcard, matching every
        // node of the kind in EVERY namespace.
        XCTAssertEqual(try nodeTest("x:*"), .namespaceWildcard("urn:x"))

        // *:local — used to be encoded as .namespaceWildcard(local),
        // comparing a local name against namespace URIs.
        XCTAssertEqual(try nodeTest("*:a"), .anyNamespaceName("a"))

        // Unprefixed still means "no namespace", not "any".
        XCTAssertEqual(try nodeTest("a"), .name("a"))
    }

    func testTheTwoWildcardsAreDuals() throws {
        // Same document, two tests that must NOT agree: one fixes the
        // namespace and frees the name, the other the reverse. Mixing
        // them up is invisible until a document has both.
        let doc = try XMLLoader.load(string:
            #"<r xmlns:x="urn:x"><x:a/><b/><x:b/></r>"#)
        func selected(_ test: NodeTest) -> [String] {
            AxisTraversal.nodes(on: .descendant, from: doc)
                .filter { test.matches($0, on: .descendant) }
                .compactMap { $0.nodeName?.localName }
        }
        XCTAssertEqual(selected(.namespaceWildcard("urn:x")), ["a", "b"])
        XCTAssertEqual(selected(.anyNamespaceName("b")), ["b", "b"])
    }

    func testUnboundPrefixIsAStaticError() throws {
        // XPST0081, raised at the PARSE — the point of resolving in
        // the static context is that this does not wait to find out
        // whether any node happens to be visited.
        //
        // A ParseDiagnostic rather than an XDMError, deliberately: the
        // recovery machinery collects diagnostics, and anything else
        // thrown through it vanishes into an unexplained `malformed`
        // node. It also means the error arrives with a span.
        for source in ["nope:a", "nope:*", "/a/nope:b"] {
            XCTAssertThrowsError(try XPathParser.parse(source), source) { error in
                let diagnostic = error as? ParseDiagnostic
                XCTAssertEqual(diagnostic?.code, ErrorCode("XPST0081"), source)
                XCTAssertNotNil(diagnostic?.span, source)
            }
        }
    }

    // MARK: - Q{uri}local

    /// XPath 3.0's URI-qualified names, mirroring the CL engine's
    /// gap 48 case-for-case.
    ///
    /// The two parsers reached this from opposite directions and meet
    /// at the same place: CL had to ADD resolved name-test forms to
    /// receive it, this side has carried them from the start. A name
    /// written `Q{uri}local` states its namespace, so neither parser
    /// has anything to look up and neither can raise XPST0081 for it.
    func testURIQualifiedNames() throws {
        func nodeTest(_ source: String) throws -> NodeTest {
            var parser = try XPathParser(source, namespaces: [:])
            return try parser.parseNodeTest()
        }
        XCTAssertEqual(try nodeTest("Q{http://example.com}foo"),
                       .qname(namespaceURI: "http://example.com", localName: "foo"))
        // Empty braces mean NO namespace, not a missing one.
        XCTAssertEqual(try nodeTest("Q{}local"),
                       .qname(namespaceURI: "", localName: "local"))
        XCTAssertEqual(try nodeTest("Q{urn:x}*"), .namespaceWildcard("urn:x"))

        // The URI is arbitrary text: `//`, `:` and `.` are all
        // punctuation to the lexer, which is why this is scanned at
        // the character level rather than assembled from tokens.
        XCTAssertEqual(try nodeTest("Q{http://a.b/c?d=e}n"),
                       .qname(namespaceURI: "http://a.b/c?d=e", localName: "n"))

        // And it works in a path, where a naive scan would have left
        // `Q` as a name and started a map constructor at the brace.
        XCTAssertNoThrow(try XPathParser.parse("foo/Q{urn:x}bar"))
        XCTAssertNoThrow(try XPathParser.parse("foo/@Q{urn:x}baz"))
        XCTAssertNoThrow(try XPathParser.parse("parent::Q{urn:x}*"))
    }

    func testURIQualifiedNamesMatchByURI() throws {
        // The point of the resolved form, end to end: a prefix the
        // DOCUMENT binds is irrelevant — the URI is what matches.
        let doc = try XMLLoader.load(string:
            #"<r xmlns:p="urn:x"><p:a>hit</p:a><a>miss</a></r>"#)
        func values(_ expression: String) throws -> [String] {
            try XPathEvaluator.eval(XPathParser.parse(expression),
                                    XPathEnvironment(contextItem: .node(doc)))
                .map(\.stringValue)
        }
        XCTAssertEqual(try values("//Q{urn:x}a"), ["hit"])
        XCTAssertEqual(try values("//Q{urn:other}a"), [])
        XCTAssertEqual(try values("//Q{}a"), ["miss"])
    }

    func testURIQualifiedFunctionAndTypeNames() throws {
        // A function name: the URI names the namespace, and the
        // splitter must not cut `Q{http` off at the URI's own colon.
        XCTAssertEqual(
            try XPathEvaluator.eval(
                XPathParser.parse(
                    "Q{http://www.w3.org/2005/xpath-functions}upper-case('ab')"),
                XPathEnvironment()).map(\.stringValue), ["AB"])

        // A type name, checked against XSD rather than trusted on its
        // local part — dropping the URI would make the second of these
        // a synonym for the first.
        func instanceOf(_ expression: String) throws -> String {
            try XPathEvaluator.eval(XPathParser.parse(expression), XPathEnvironment())
                .map(\.stringValue).joined()
        }
        XCTAssertEqual(
            try instanceOf("1 instance of Q{http://www.w3.org/2001/XMLSchema}integer"),
            "true")
        // An unknown type name is XPST0051 — a STATIC error, not the
        // answer `false`, which would assert the type exists and this
        // value merely is not of it. Written expecting "false" first;
        // the CL engine answered false too, and both were wrong. The
        // shared corpus caught it because a case where one side
        // ANSWERS and the other REFUSES is a divergence.
        XCTAssertThrowsError(
            try instanceOf("1 instance of Q{urn:nonsense}integer")) { error in
            XCTAssertEqual((error as? XDMError)?.code, .XPST0051)
        }

        // The prefixed spellings are untouched.
        XCTAssertEqual(try instanceOf("1 instance of xs:integer"), "true")
    }

    func testMalformedURIQualifiedNameIsRefused() {
        // An unterminated brace must not silently become a name.
        for source in ["Q{urn:x", "Q{urn:x}"] {
            XCTAssertThrowsError(try XPathParser.parse(source), source)
        }
    }
}
