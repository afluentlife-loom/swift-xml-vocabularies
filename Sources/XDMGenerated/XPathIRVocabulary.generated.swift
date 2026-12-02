// XPath IR head vocabulary — the engine's core IR.
//
// GENERATED — DO NOT EDIT.
//
// Emitted from cl-xml-vocabularies by tools/emit-swift.lisp
//   engine revision : 6552562a
//   emitter version : 5
//
// Both commands are run FROM THE PROJECT ROOT — the
// load is a relative pathname.
// Regenerate:  sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:emit-all)'
// Verify:      sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:check-drift)'

/// One head of the engine's core XPath IR.
public struct XPathIRHead: Hashable, Sendable {
    public let name: String
    public let category: String
    public let summary: String
}

public enum XPathIRVocabulary {
    /// Every core head the engine dispatches on.
    ///
    /// Consumer-registered extension heads (SPARQL's COALESCE)
    /// are deliberately absent: the core vocabulary stays
    /// closed while consumers extend it at runtime.
    public static let all: [XPathIRHead] = [
        XPathIRHead(name: "*", category: "arithmetic", summary: "Multiplication."),
        XPathIRHead(name: "+", category: "arithmetic", summary: "Addition."),
        XPathIRHead(name: "-", category: "arithmetic", summary: "Subtraction, or unary minus when unary."),
        XPathIRHead(name: "/=", category: "general-comparison", summary: "General inequality."),
        XPathIRHead(name: "<", category: "general-comparison", summary: "General less-than."),
        XPathIRHead(name: "<=", category: "general-comparison", summary: "General less-or-equal."),
        XPathIRHead(name: "=", category: "general-comparison", summary: "General equality."),
        XPathIRHead(name: ">", category: "general-comparison", summary: "General greater-than."),
        XPathIRHead(name: ">=", category: "general-comparison", summary: "General greater-or-equal."),
        XPathIRHead(name: "ancestor", category: "axis", summary: "ancestor::"),
        XPathIRHead(name: "ancestor-or-self", category: "axis", summary: "ancestor-or-self::"),
        XPathIRHead(name: "and", category: "logical", summary: "Logical and, short-circuit on EBV."),
        XPathIRHead(name: "attribute", category: "path", summary: "Abbreviated attribute step, `@x`."),
        XPathIRHead(name: "but-with", category: "operator", summary: "Record update, `but with`: (:but-with RECORD CHANGES)."),
        XPathIRHead(name: "call", category: "call", summary: "Function call: (:call NAME . ARGS), NAME a string or (:qfunc prefix local)."),
        XPathIRHead(name: "cast", category: "type", summary: "cast as."),
        XPathIRHead(name: "castable", category: "type", summary: "castable as."),
        XPathIRHead(name: "child", category: "axis", summary: "child::"),
        XPathIRHead(name: "context-item", category: "primary", summary: "The context item, `.`."),
        XPathIRHead(name: "curly-array", category: "constructor", summary: "array { … } — members are the flattened items."),
        XPathIRHead(name: "default-collation", category: "stamp", summary: "The static context's DEFAULT COLLATION for its whole subtree      (XPath 3.1 §2.1.1) — the URI string comparisons, and F&O      functions with an absent $collation argument, compare under.      Same compile-time, scope-rebound shape as the two stamps above:      the XSLT compiler emits it from the nearest [xsl:]default-      collation attribute (XSLT 3.0 §3.4 @collation-attribute), the XQueryX translator from      a module's DefaultCollationDecl (XQuery 3.1 §4.4). Absent at      evaluation time means codepoint, which is also what the stamp      carries when a stylesheet declares nothing — so bare XPath and      an undeclared stylesheet agree by construction."),
        XPathIRHead(name: "default-element-namespace", category: "stamp", summary: "The static context's default element/type namespace for its      whole subtree — the URI an unprefixed ELEMENT or TYPE node test      resolves against. Attributes are unaffected by this,      unconditionally, whether or not a default is declared. Same      compile-time, scope-rebound shape as the two stamps above, and      the same reason: which namespace an unprefixed step resolves      against is a property of WHERE the expression was written.      Absence of a BINDING at evaluation time (the dynamic variable's      unbound default, NIL) means no host resolved a value — bare      XPath with no XSLT compile context — and preserves this engine's      long-standing leniency there (unprefixed element steps match any      namespace). An XSLT-compiled expression ALWAYS carries this      stamp, with a definite value, even the empty string for      \"declared nowhere in scope\": XSLT's static context has an      answer either way, unlike bare XPath's."),
        XPathIRHead(name: "descendant", category: "axis", summary: "descendant::"),
        XPathIRHead(name: "descendant-or-self", category: "axis", summary: "descendant-or-self::"),
        XPathIRHead(name: "div", category: "arithmetic", summary: "Division."),
        XPathIRHead(name: "eq", category: "value-comparison", summary: "Value equality."),
        XPathIRHead(name: "every", category: "binding", summary: "Universal quantifier (XPath 2.0 §3.9 @every)."),
        XPathIRHead(name: "except", category: "sequence-op", summary: "except."),
        XPathIRHead(name: "filter", category: "path", summary: "Filter / predicate application."),
        XPathIRHead(name: "following", category: "axis", summary: "following::"),
        XPathIRHead(name: "following-sibling", category: "axis", summary: "following-sibling::"),
        XPathIRHead(name: "follows", category: "node-comparison", summary: "Document-order follows."),
        XPathIRHead(name: "follows-or-is", category: "node-comparison", summary: "Document-order follows, or the same node."),
        XPathIRHead(name: "for", category: "binding", summary: "For expression (XPath 2.0 §3.7)."),
        XPathIRHead(name: "ge", category: "value-comparison", summary: "Value greater-or-equal."),
        XPathIRHead(name: "gt", category: "value-comparison", summary: "Value greater-than."),
        XPathIRHead(name: "idiv", category: "arithmetic", summary: "Integer division."),
        XPathIRHead(name: "if", category: "control", summary: "Conditional; only the selected branch evaluates."),
        XPathIRHead(name: "in-scope-namespaces", category: "stamp", summary: "The static context's in-scope namespaces for its whole subtree,      as a prefix→URI alist. Compile-time, scope-rebound — the same      shape as :xpath-1.0-compat above, for the same reason: which      namespaces a name test resolves against is a property of WHERE      THE EXPRESSION WAS WRITTEN, and nothing at evaluation time can      recover that. An XSLT stylesheet may bind a prefix differently      on two elements; the expressions on them are then two different      expressions that happen to share a spelling."),
        XPathIRHead(name: "inline-fn", category: "hof", summary: "Inline function expression."),
        XPathIRHead(name: "instance-of", category: "type", summary: "instance of."),
        XPathIRHead(name: "intersect", category: "sequence-op", summary: "intersect."),
        XPathIRHead(name: "is", category: "node-comparison", summary: "Node identity."),
        XPathIRHead(name: "is-not", category: "node-comparison", summary: "Node non-identity, `is-not`."),
        XPathIRHead(name: "item", category: "axis", summary: "item:: — 4.0 only."),
        XPathIRHead(name: "keyword-argument", category: "primary", summary: "A keyword argument of a static call: (:keyword-argument NAME EXPR), NAME the keyword as written."),
        XPathIRHead(name: "le", category: "value-comparison", summary: "Value less-or-equal."),
        XPathIRHead(name: "let", category: "binding", summary: "Let expression (§3.10)."),
        XPathIRHead(name: "literal", category: "primary", summary: "String / general literal."),
        XPathIRHead(name: "lt", category: "value-comparison", summary: "Value less-than."),
        XPathIRHead(name: "map-ctor", category: "constructor", summary: "map { … }."),
        XPathIRHead(name: "mod", category: "arithmetic", summary: "Modulus."),
        XPathIRHead(name: "named-fn-ref", category: "hof", summary: "Named function reference, `f#n`."),
        XPathIRHead(name: "namespace", category: "axis", summary: "namespace:: — dispatched; navigator is a stub."),
        XPathIRHead(name: "ne", category: "value-comparison", summary: "Value inequality."),
        XPathIRHead(name: "neg", category: "arithmetic", summary: "Unary negation."),
        XPathIRHead(name: "number", category: "primary", summary: "Numeric literal."),
        XPathIRHead(name: "or", category: "logical", summary: "Logical or, short-circuit on EBV."),
        XPathIRHead(name: "parent", category: "axis", summary: "parent::"),
        XPathIRHead(name: "path", category: "path", summary: "Path expression; steps in the tail."),
        XPathIRHead(name: "pipeline", category: "operator", summary: "Pipeline, `->`: (:pipeline LEFT RIGHT)."),
        XPathIRHead(name: "placeholder", category: "primary", summary: "The `?` argument placeholder of a partial application."),
        XPathIRHead(name: "pos", category: "arithmetic", summary: "Unary plus, `+A`. Numeric operands only (B.2)."),
        XPathIRHead(name: "precedes", category: "node-comparison", summary: "Document-order precedes."),
        XPathIRHead(name: "precedes-or-is", category: "node-comparison", summary: "Document-order precedes, or the same node."),
        XPathIRHead(name: "preceding", category: "axis", summary: "preceding::"),
        XPathIRHead(name: "preceding-sibling", category: "axis", summary: "preceding-sibling::"),
        XPathIRHead(name: "qname-literal", category: "primary", summary: "QName literal, `#name`."),
        XPathIRHead(name: "self", category: "axis", summary: "self::"),
        XPathIRHead(name: "sequence", category: "primary", summary: "Sequence constructor, `,`."),
        XPathIRHead(name: "simple-map", category: "operator", summary: "Simple map, `!`."),
        XPathIRHead(name: "some", category: "binding", summary: "Existential quantifier (XPath 2.0 §3.9 @some)."),
        XPathIRHead(name: "square-array", category: "constructor", summary: "[ … ] — one member per expression."),
        XPathIRHead(name: "static-base-uri", category: "stamp", summary: "The static context's STATIC BASE URI for its whole subtree      (XPath 3.1 §2.1.1) — what fn:static-base-uri answers and a      one-argument fn:resolve-uri, fn:doc and document() resolve a      relative reference against. The XSLT compiler emits it only      where an xml:base attribute on the expression's element or a      stylesheet ancestor makes that base differ from the module's      own (XSLT 3.0 §5.8, XML Base); absent, the runtime's module      base stands, so an undeclared stylesheet allocates nothing."),
        XPathIRHead(name: "string-concat", category: "operator", summary: "String concatenation, `||`."),
        XPathIRHead(name: "to", category: "sequence-op", summary: "Range expression."),
        XPathIRHead(name: "treat", category: "type", summary: "treat as."),
        XPathIRHead(name: "union", category: "sequence-op", summary: "union / `|`."),
        XPathIRHead(name: "variable", category: "primary", summary: "Variable reference."),
        XPathIRHead(name: "xpath-1.0-compat", category: "stamp", summary: "XSLT backward-compatibility wrapper: selects 1.0 conversion      rules for its whole subtree. Compile-time, scope-rebound —      the pattern other mode flags should follow."),
    ]

    public static let names: Set<String> =
        Set(all.map(\.name))
}
