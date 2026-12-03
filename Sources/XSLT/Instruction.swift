import Foundation
import XDM
import XPath

/// An attribute value template — `id="{$x}-fixed"`.
///
/// Modelled as a list of parts rather than a string with holes,
/// because the parts are of two different kinds and only one of them
/// is evaluated. A rendered-string representation would have to keep
/// the braces to know where the expressions were, which is how phase
/// 1 shipped `id="{/doc/a[1]/@id}"` verbatim into a result document.
public struct AttributeValueTemplate {
    public enum Part {
        case literal(String)
        case expression(XPathIR)
    }
    public let parts: [Part]

    public init(parts: [Part]) { self.parts = parts }

    /// True when nothing needs evaluating — the common case, and
    /// worth knowing so a plain attribute costs no XPath machinery.
    public var isLiteral: Bool {
        parts.allSatisfy { if case .literal = $0 { return true } else { return false } }
    }

    /// True when EXPRESSION is whitespace and XPath comments only
    /// (`(: … :)`, which nest).
    static func isAbsentExpression(_ expression: String) -> Bool {
        var depth = 0
        var rest = Substring(expression)
        while let character = rest.first {
            if rest.hasPrefix("(:") { depth += 1; rest = rest.dropFirst(2); continue }
            if depth > 0, rest.hasPrefix(":)") { depth -= 1; rest = rest.dropFirst(2); continue }
            if depth == 0, !character.isWhitespace { return false }
            rest = rest.dropFirst()
        }
        return depth == 0
    }

    /// Parse AVT source.
    ///
    /// `{{` and `}}` are literal braces. They are the reason this
    /// cannot be a regex over `\{([^}]*)\}`: `{{` must not open an
    /// expression, and a doubled brace inside one is not an escape at
    /// all — inside `{...}` the XPath grammar is in charge.
    ///
    /// The static context — NAMESPACES, the DEFAULT ELEMENT NAMESPACE and
    /// the FUNCTIONS a call resolves against — is the host's; inside a
    /// stylesheet the compiler passes its own (`StylesheetCompiler.avt`),
    /// so `{f:label(.)}` reaches the stylesheet's functions as `select`
    /// does.
    public static func parse(_ source: String,
                             namespaces: [String: String] = [:],
                             defaultElementNamespace: String = "",
                             functions: FunctionSpace = .builtins) throws
        -> AttributeValueTemplate {
        var parts: [Part] = []
        var literal = ""
        var rest = Substring(source)

        while let character = rest.first {
            switch character {
            case "{":
                rest = rest.dropFirst()
                if rest.first == "{" {          // `{{` — a literal brace
                    literal.append("{")
                    rest = rest.dropFirst()
                    continue
                }
                if !literal.isEmpty { parts.append(.literal(literal)); literal = "" }
                let expression = try takeExpression(&rest, whole: source)
                // §5.6.1: "the expression is optional ... the string
                // contained between the curly brackets may be zero-length,
                // may comprise whitespace only, or may contain XPath
                // comments. The effective value in this case is a
                // zero-length string" — no part at all (shadow-001 writes
                // `_select="${}{$N}"`).
                if isAbsentExpression(expression) { continue }
                parts.append(.expression(
                    try XPathParser.parse(expression, namespaces: namespaces,
                                          defaultElementNamespace: defaultElementNamespace,
                                          functions: functions)))
            case "}":
                rest = rest.dropFirst()
                guard rest.first == "}" else {
                    // An unmatched `}` is an error, not a literal. XSLT
                    // requires it doubled precisely so that a typo in a
                    // template shows up here instead of as output that
                    // silently lost a brace. §5.6, for attribute and text
                    // value templates alike: "[ERR XTSE0370] It is a static
                    // error if an unescaped right curly bracket occurs in a
                    // fixed part of a value template."
                    throw XSLTError.staticError(.XTSE0370,
                        "an unescaped } in a fixed part of the value template \"\(source)\"")
                }
                literal.append("}")
                rest = rest.dropFirst()
            default:
                literal.append(character)
                rest = rest.dropFirst()
            }
        }
        if !literal.isEmpty { parts.append(.literal(literal)) }
        return AttributeValueTemplate(parts: parts)
    }

    /// Consume up to the closing brace, respecting string literals and
    /// the expression's own braces.
    ///
    /// A `}` inside a quoted XPath string is not the end of the
    /// expression — `{concat('}', $x)}` is legal — and neither is one
    /// that closes a brace the EXPRESSION opened: a map or array
    /// constructor, an inline function body (§5.6.1: the expression ends
    /// at the "}" that matches the opening one; sf-xml-to-json-002 writes
    /// `{xml-to-json(., map{'indent':true()})}`). So this cannot be a
    /// search for the next brace.
    private static func takeExpression(_ rest: inout Substring,
                                       whole: String) throws -> String {
        var expression = ""
        var quote: Character?
        var depth = 0
        while let character = rest.first {
            rest = rest.dropFirst()
            if let open = quote {
                expression.append(character)
                if character == open { quote = nil }
                continue
            }
            switch character {
            case "'", "\"":
                quote = character
                expression.append(character)
            case "{":
                depth += 1
                expression.append(character)
            case "}" where depth > 0:
                depth -= 1
                expression.append(character)
            case "}":
                return expression
            default:
                expression.append(character)
            }
        }
        // §5.6: "[ERR XTSE0350] It is a static error if an unescaped left
        // curly bracket appears in a fixed part of a value template without
        // a matching right curly bracket."
        throw XSLTError.staticError(.XTSE0350,
            "an unescaped { without a matching } in the value template \"\(whole)\"")
    }
}

/// A sort key attached to `xsl:for-each` or `xsl:apply-templates`.
public struct SortKey {
    public let select: XPathIR
    public let descending: Bool
    /// `data-type="number"` compares numerically; the default is a
    /// string comparison, where "10" sorts before "9".
    public let numeric: Bool
    /// The key's SEQUENCE CONSTRUCTOR, when it has one instead of a
    /// select (XSLT 3.0 §13.1.2: "the sort key value is ... the result
    /// of evaluating the contained sequence constructor"), atomized.
    public var body: [Instruction] = []
    /// order, data-type, collation, case-order and lang as written: each
    /// an attribute value template (§13.1.1), evaluated once per sort in
    /// the sorting instruction's focus. Nil when absent.
    public var order: AttributeValueTemplate? = nil
    public var dataType: AttributeValueTemplate? = nil
    public var collation: AttributeValueTemplate? = nil
    public var caseOrder: AttributeValueTemplate? = nil
    public var lang: AttributeValueTemplate? = nil
    /// The xsl:sort's static base (a relative collation URI resolves
    /// against it). Not the [xsl:]default-collation: §3.7.1 lets the
    /// default for xsl:sort differ ("may also (but need not necessarily)
    /// be the same"), and this processor's is codepoint
    /// (DefaultCollationTests).
    public var staticBase: String = ""
    /// XSLT 1.0 behaviour (§13.1.2: "if backwards compatible behavior is
    /// enabled, the sort key value is the first item"), not XTTE1020.
    public var firstItemOnly = false
}

/// A declared or supplied parameter.
///
/// A struct rather than a tuple because it grew a fourth field:
/// TUNNEL parameters pass through templates that do not declare them,
/// so "is this one tunnelled" travels with the name and value
/// everywhere they go.
public struct Parameter {
    public let name: String
    public let select: XPathIR?
    public let body: [Instruction]
    public let isTunnel: Bool
    /// `required="yes"`: the caller MUST supply this, and running with
    /// the default instead is XTDE0700 — not a courtesy. The
    /// regex-syntax corpus sets pass their regex this way, and an
    /// engine that quietly proceeded without one produced sixty
    /// wrong answers with nothing to see.
    public let isRequired: Bool
    /// Whether the content yields a SEQUENCE rather than a document node.
    ///
    /// True exactly when the element carries `as`. XSLT 3.0 §5.7
    /// (anchor `sequence-constructors`) puts xsl:variable, xsl:param and
    /// xsl:with-param on its closed list of containers whose content
    /// becomes a tree only "when this instruction has no as attribute";
    /// with `as`, the content is the value itself. Named for what it
    /// MEANS rather than for the attribute that sets it, because the
    /// runtime asks the first question and never the second.
    ///
    /// This flag decides tree-or-sequence and nothing else; the type
    /// itself is `declaredType`.
    public let yieldsSequence: Bool
    /// The parsed `as`, converted to by `DeclaredType` — at the door the
    /// value came through: an xsl:with-param's own value, a value
    /// supplied to an xsl:param, or an xsl:param's default.
    public let declaredType: SequenceType?

    public init(name: String, select: XPathIR?, body: [Instruction],
                isTunnel: Bool = false, isRequired: Bool = false,
                yieldsSequence: Bool = false, declaredType: SequenceType? = nil) {
        self.name = name; self.select = select
        self.body = body; self.isTunnel = isTunnel
        self.isRequired = isRequired
        self.yieldsSequence = yieldsSequence
        self.declaredType = declaredType
    }
}

/// A compiled XSLT instruction.
public indirect enum Instruction {
    /// INHERITNAMESPACES is `xsl:inherit-namespaces` (§11.1.2, default
    /// yes; see `XDMNode.childrenInheritNamespaces`), as on xsl:copy and
    /// xsl:element.
    case literalElement(name: QName, attributes: [(name: QName, value: AttributeValueTemplate)],
                        namespaces: [(prefix: String, uri: String)],
                        inheritNamespaces: Bool,
                        body: [Instruction])
    case text(String)
    /// A literal result element whose element takes BASE as its base URI
    /// (§11.1.2: the static base of where it was written, below its own
    /// xml:base); plan-0028 S3.
    case constructed(base: String, Instruction)
    /// xsl:text or xsl:value-of with disable-output-escaping="yes"
    /// (XSLT 3.0 §26.2): the instruction, its text marked.
    case disableOutputEscaping(Instruction)
    /// A text value template (§5.6.2): a stylesheet text node under
    /// `[xsl:]expand-text="yes"`, in a sequence constructor or xsl:text.
    /// "results in the construction of a text node ... The string value of
    /// that text node is obtained by computing the effective value of the
    /// value template" — the AVT's own parts and evaluator, one owner.
    case textValueTemplate(AttributeValueTemplate)
    /// `xsl:value-of` — @select, or a sequence constructor when it is
    /// absent (3.0).
    case valueOf(select: XPathIR?, body: [Instruction],
                 separator: AttributeValueTemplate?)
    case forEach(select: XPathIR, sortKeys: [SortKey], body: [Instruction])
    /// `xsl:perform-sort` (§13.1.3): the sorted sequence, as items. The
    /// input is `select`, or — without it — the sequence the content
    /// (after the xsl:sort children) constructs.
    case performSort(select: XPathIR?, sortKeys: [SortKey], body: [Instruction])
    case applyTemplates(select: XPathIR?, mode: String?, sortKeys: [SortKey],
                        parameters: [Parameter])
    case ifThen(test: XPathIR, body: [Instruction])

    /// `xsl:choose` — the first matching `when`, else the `otherwise`.
    case choose(whens: [(test: XPathIR, body: [Instruction])], otherwise: [Instruction])

    /// `xsl:copy-of` — a DEEP copy of the selection. COPYNAMESPACES is
    /// @copy-namespaces (§11.9.2, default yes; see `NamespaceCopy`).
    case copyOf(select: XPathIR, copyNamespaces: Bool)

    /// `xsl:copy` — a SHALLOW copy of the context node, whose content
    /// comes from the body rather than from the original.
    ///
    /// The distinction from `copyOf` is the whole point of the
    /// instruction: shallow-plus-body is what makes the identity
    /// template recursive, and therefore what makes "copy everything,
    /// but change this one thing" expressible at all. COPYNAMESPACES is
    /// @copy-namespaces (§11.9.1, default yes). SELECT is @select: the
    /// item copied instead of the context item, the focus for the body.
    case copy(select: XPathIR?, body: [Instruction], copyNamespaces: Bool,
              inheritNamespaces: Bool)

    /// `xsl:sequence` — append the selected ITEMS.
    ///
    /// Distinct from `copyOf` in the data model — it yields the nodes
    /// themselves rather than copies — but not in a result TREE, which
    /// must own what it contains. Where the difference is observable
    /// (node identity, `is`, `generate-id`) it is not observable here,
    /// because a result tree is the only destination this engine has.
    case sequence(select: XPathIR)

    /// `xsl:sequence` with no `@select` — its CONTENT is the sequence.
    ///
    /// A separate case rather than an optional select because the two
    /// are not the same computation: one evaluates an expression, the
    /// other runs a sequence constructor, and the shared name is the
    /// spec's, not the engine's.
    case sequenceBody(body: [Instruction])

    /// A sequence constructor containing xsl:on-empty or xsl:on-non-empty
    /// (XSLT 3.0 §8.4.2, §8.4.3), whole: BODY is its instructions in
    /// order, the two conditional ones as `.onEmpty` / `.onNonEmpty`. Which
    /// of them run depends on what the SIBLINGS yield, so the constructor
    /// is one instruction rather than a list (`ConditionalContent`).
    case conditionalContent(body: [Instruction])

    /// `xsl:on-empty` — only ever inside `.conditionalContent`, which
    /// decides whether it runs; its content is xsl:sequence's.
    case onEmpty(body: [Instruction])

    /// `xsl:on-non-empty` — only ever inside `.conditionalContent`.
    case onNonEmpty(body: [Instruction])

    /// `xsl:document` (XSLT 3.0 §11.5): a new document node whose content
    /// BODY constructs (§5.7.1); "the result ... is a single node".
    case document(body: [Instruction])

    /// `xsl:map` (XSLT 3.0 §21.3): BODY's maps, merged —
    /// "map:merge($maps, map{"duplicates":"reject"})", the error XTDE3365.
    case map(body: [Instruction])

    /// `xsl:map-entry` (XSLT 3.0 §21.3): a singleton map, KEY to the value
    /// of SELECT or BODY "with no conversion".
    case mapEntry(key: XPathIR, select: XPathIR?, body: [Instruction])

    /// `xsl:where-populated` (XSLT 3.0 §8.4.1): BODY's result, less the
    /// items `ConditionalContent.isDeemedEmpty` names.
    case wherePopulated(body: [Instruction])

    /// `xsl:for-each-group` — §14.
    ///
    /// The four grouping attributes are an enum rather than four
    /// optional fields because exactly one may appear, and a shape
    /// that can hold two is a shape someone will eventually put two
    /// in.
    case forEachGroup(select: XPathIR, grouping: Grouping,
                      sortKeys: [SortKey], body: [Instruction])

    public enum Grouping {
        /// `group-by` — every distinct key is a group, in order of the
        /// key's first appearance.
        case by(XPathIR, collation: AttributeValueTemplate?, defaultCollation: String?)
        /// `group-adjacent` — a new group wherever the key CHANGES, so
        /// the same key twice with something between makes two groups.
        /// COLLATION is the `collation` attribute — an attribute value
        /// template (`collation="{$c}"`, XSLT30TS collations-0103) —
        /// and DEFAULTCOLLATION the one in scope when it is absent; nil
        /// for both is codepoint.
        case adjacent(XPathIR, collation: AttributeValueTemplate?, defaultCollation: String?)
        /// `group-starting-with` — a pattern; each match opens a group.
        case startingWith(Pattern)
        /// `group-ending-with` — a pattern; each match closes one.
        case endingWith(Pattern)
    }

    /// `xsl:merge` — XSLT 3.0 §15 (plan-0028 S3).
    case merge(Merge)

    public struct Merge {
        public struct Source {
            public let name: String?
            public let forEachItem: XPathIR?
            public let forEachSource: XPathIR?
            public let select: XPathIR
            public let sortBeforeMerge: Bool
            /// The xsl:merge-key children, read as sort keys (§15.3: "the
            /// same rules as xsl:sort").
            public let keys: [SortKey]
            public let staticBase: String
        }
        public let sources: [Source]
        public let action: [Instruction]
    }

    /// `xsl:evaluate` — XSLT 3.0 §10.4: an XPath expression built at run
    /// time, parsed and evaluated then (plan-0028 S3).
    case evaluate(Evaluate)

    public struct Evaluate {
        /// The expression whose STRING VALUE is the target expression.
        public let xpath: XPathIR
        public let contextItem: XPathIR?
        public let namespaceContext: XPathIR?
        public let baseURI: AttributeValueTemplate?
        public let withParams: XPathIR?
        /// xsl:with-param children, which win over a with-params entry of
        /// the same name.
        public let parameters: [Parameter]
        public let declaredType: SequenceType?
        /// The instruction's own static context: its in-scope namespaces,
        /// xpath-default-namespace and static base, the target
        /// expression's when namespace-context and base-uri are absent.
        public let namespaces: [String: String]
        public let defaultElementNamespace: String
        public let staticBase: String
        public var defaultCollation: String? = nil
    }

    /// `xsl:analyze-string` — XSLT 3.0 §17.1. The matching and non-matching
    /// bodies are both optional; a missing one contributes nothing,
    /// which is how the instruction is used to DROP the parts you did
    /// not want.
    case analyzeString(select: XPathIR, pattern: AttributeValueTemplate,
                       flags: AttributeValueTemplate?,
                       matching: [Instruction], nonMatching: [Instruction])

    /// `xsl:try` — XSLT 3.0 §8.3. Run BODY; on a dynamic error, the first
    /// CATCH whose error list matches the raised code replaces it.
    ///
    /// ROLLBACKOUTPUT (default yes, §8.3): the body's result is built
    /// apart and added only if the body completes, so a caught error
    /// leaves none of it — what the CL engine, this side's oracle, now
    /// does (W3C assert-005, -010; plan-0042 S4). It was a recorded gap
    /// both engines shared until the CL engine closed it.
    case tryCatch(body: [Instruction], catches: [CatchClause],
                  rollbackOutput: Bool)

    /// One `xsl:catch`: which codes it claims, and what it runs.
    public struct CatchClause {
        public let errors: [ErrorPattern]
        public let body: [Instruction]
        public init(errors: [ErrorPattern], body: [Instruction]) {
            self.errors = errors
            self.body = body
        }
    }

    /// A NameTest of `xsl:catch/@errors` (§8.3) — `*`, `prefix:*`,
    /// `*:local`, `Q{uri}*`, or an EQName — RESOLVED when the stylesheet
    /// compiles, against the xsl:catch element's namespaces, to the
    /// expanded name it tests; nil in either part is `*`. "Error codes are
    /// QNames", so `err:XTDE0640` and `my:XTDE0640` are different codes,
    /// and an unprefixed name is in no namespace (§5.1.1). Absent @errors
    /// is `[.wildcard]`, the spec's default — an empty list would match
    /// NOTHING, which is the opposite.
    public struct ErrorPattern: Sendable {
        public let namespaceURI: String?
        public let localName: String?

        public init(namespaceURI: String?, localName: String?) {
            self.namespaceURI = namespaceURI
            self.localName = localName
        }

        public static let wildcard = ErrorPattern(namespaceURI: nil, localName: nil)

        /// What a PRESENT but empty `errors=""` means — THE ONE READING,
        /// taken from §8.3's text: "The default value is errors="*"" is the
        /// value when the attribute is ABSENT; a present value "is a
        /// whitespace-separated list of NameTests", which here lists none, and
        /// "an xsl:catch element catches an error condition if this list
        /// includes a NameTest that matches", which no condition can satisfy.
        /// So the clause catches nothing. (Until 2026-10-21 it was read as
        /// `*`, which is also what the CL engine does; no XSLT30TS case
        /// writes it.) `[.wildcard]` here is the other reading.
        public static let emptyList: [ErrorPattern] = []

        /// THE match of a raised code against a NameTest.
        public func matches(_ code: ErrorCode) -> Bool {
            (namespaceURI == nil || namespaceURI == code.namespaceURI)
                && (localName == nil || localName == code.value)
        }
    }

    /// `xsl:next-match` — the template that WOULD have matched had the
    /// current one not been there.
    case nextMatch(parameters: [Parameter])

    /// `xsl:apply-imports` — the same, but only among templates of
    /// LOWER import precedence. The narrower of the two: it reaches
    /// what an imported module said, skipping anything the importing
    /// module declared at the same level.
    case applyImports(parameters: [Parameter])

    /// `xsl:processing-instruction` — name computed, content the body.
    /// SELECT and BODY are exclusive (XTSE0880); either is simple content
    /// (`Transformer.simpleContent`).
    case processingInstruction(name: AttributeValueTemplate, select: XPathIR?,
                               body: [Instruction])

    /// `xsl:number` — §12.
    case number(value: XPathIR?, select: XPathIR?, level: NumberLevel,
                count: Pattern?, from: Pattern?,
                format: AttributeValueTemplate?,
                groupingSeparator: AttributeValueTemplate?,
                groupingSize: AttributeValueTemplate?,
                numberOptions: NumberOptions = NumberOptions())

    /// xsl:number's start-at, lang and ordinal (XSLT 3.0 §12.3, §12.4),
    /// each an attribute value template.
    public struct NumberOptions {
        public var startAt: AttributeValueTemplate?
        public var lang: AttributeValueTemplate?
        public var ordinal: AttributeValueTemplate?
        public init(startAt: AttributeValueTemplate? = nil, lang: AttributeValueTemplate? = nil,
                    ordinal: AttributeValueTemplate? = nil) {
            self.startAt = startAt; self.lang = lang; self.ordinal = ordinal
        }
    }

    public enum NumberLevel: String {
        /// One number: this node's position among its like siblings.
        case single
        /// One number PER LEVEL, outermost first — "2.7.1".
        case multiple
        /// One number counting every match in the document so far,
        /// regardless of depth: footnotes, not sections.
        case any
    }

    /// `xsl:result-document` — build a final result tree of its own
    /// (XSLT 3.0 §25.1) rather than adding to the one in progress.
    case resultDocument(ResultDocument)

    /// `xsl:source-document` (§18.1). Load the document at HREF (an AVT,
    /// resolved against BASEURI, the instruction's static base) and
    /// evaluate BODY with that document node as the context item.
    /// `streamable="yes"` may run as ordinary evaluation, and this
    /// transformer has no other kind. USEACCUMULATORS is the set of
    /// accumulators applicable to the loaded tree (§18.2.2: "the
    /// default value is an empty list").
    case sourceDocument(href: AttributeValueTemplate, baseURI: String,
                        useAccumulators: Stylesheet.ModePolicy.UseAccumulators,
                        body: [Instruction])

    /// `xsl:iterate` — XSLT 3.0 §7.2. A loop whose parameters CARRY between
    /// items, which is what makes a running total expressible without
    /// recursion.
    case iterate(select: XPathIR, parameters: [Parameter],
                 body: [Instruction], onCompletion: [Instruction])

    /// `xsl:next-iteration` — supply the next round's parameters.
    case nextIteration(parameters: [Parameter])

    /// `xsl:break` — stop the loop, after emitting its content.
    case breakIteration(body: [Instruction])

    /// `xsl:namespace` — a namespace node on the element being built.
    case namespaceNode(name: AttributeValueTemplate, select: XPathIR?,
                       body: [Instruction])

    /// `xsl:assert` (§23.2): TEST false is the error ERROR-CODE names
    /// (default XTMM9001), its message SELECT's or BODY's string value.
    case assert(test: XPathIR, select: XPathIR?, body: [Instruction],
                errorCode: AttributeValueTemplate?, namespaces: [String: String])

    /// `xsl:message` — diagnostic output, and optionally a halt.
    case message(body: [Instruction], terminate: AttributeValueTemplate)

    /// Apply named attribute sets to the element being built.
    case useAttributeSets([String])

    /// `xsl:element` / `xsl:attribute` / `xsl:comment` — nodes whose
    /// name or content is computed rather than written literally.
    /// NAMESPACE is the `namespace` attribute; IN-SCOPE the namespaces
    /// at the instruction, which a prefix of the name resolves against
    /// (`ComputedName`).
    case computedElement(name: AttributeValueTemplate, namespace: AttributeValueTemplate?,
                         inScope: [String: String], inheritNamespaces: Bool,
                         body: [Instruction])
    case computedAttribute(name: AttributeValueTemplate, namespace: AttributeValueTemplate?,
                           inScope: [String: String], select: XPathIR?,
                           body: [Instruction], separator: AttributeValueTemplate?)
    /// `xsl:comment` (XSLT 3.0 §11.8): SELECT or BODY (XTSE0940), as simple
    /// content.
    case comment(select: XPathIR?, body: [Instruction])

    /// `xsl:variable`. Scope is the FOLLOWING SIBLINGS in its own
    /// sequence constructor, so it is an instruction rather than a
    /// declaration attached to the enclosing body — the binding has a
    /// position, and instructions before it cannot see it.
    /// YIELDSSEQUENCE: see Parameter.yieldsSequence — the same §5.7 rule.
    /// TYPE is the declared `as` (`DeclaredType`), nil without one.
    case variable(name: String, select: XPathIR?, body: [Instruction], yieldsSequence: Bool,
                  type: SequenceType?)

    case callTemplate(name: String, parameters: [Parameter])
}

/// A template rule.
/// xsl:result-document's parts (XSLT 3.0 §25.1).
public struct ResultDocument {
    /// The output URI, relative to the base output URI; nil or "" is the
    /// base output URI itself, which makes this the principal result.
    public var href: AttributeValueTemplate?
    /// `format`: the output definition, by EQName; nil is the unnamed one.
    public var format: AttributeValueTemplate?
    /// The serialization attributes written on the instruction, keyed as
    /// xsl:output spells them (`output-version` is `version`). §25.1:
    /// each "takes precedence over any value obtained from the output
    /// definition".
    public var serialization: [String: AttributeValueTemplate]
    /// The instruction's in-scope namespaces, which `format` resolves in.
    public var namespaces: [String: String]
    /// `use-character-maps`, expanded where written: §25.1 makes it the
    /// one serialization attribute that is NOT a value template.
    public var useCharacterMaps: [String] = []
    public var body: [Instruction]
}

public struct Template {
    /// nil for a name-only template, which is never dispatched to.
    public let pattern: Pattern?
    public let name: String?
    public let mode: String?
    public let body: [Instruction]
    public let declarationIndex: Int
    public let explicitPriority: Double?
    /// `xsl:param` declarations, in order.
    public let parameters: [Parameter]

    /// Import PRECEDENCE (§3.5). A template from an IMPORTED module
    /// loses to one in the importing module whatever their priorities
    /// — precedence is compared FIRST, and that is the whole point of
    /// import as distinct from include.
    public var importPrecedence: Int = 0

    /// The rule's mode list as declared (XSLT 3.0 §6.6.2): expanded
    /// mode names, `#all`, or `#unnamed`; a rule with no mode attribute
    /// carries its module's default mode. nil for the rules built
    /// before this list existed, which are read through `mode`.
    public var modeTokens: [String]? = nil

    /// The template's `xsl:context-item` (XSLT 3.0 §10.1.1), nil without
    /// one. Read through `ContextItemDeclaration.admit` at every entry.
    public var contextItem: ContextItemDeclaration? = nil

    public var priority: Double { explicitPriority ?? pattern?.defaultPriority ?? 0 }

    /// Does this rule belong to MODE? nil is the unnamed mode.
    public func handles(mode: String?) -> Bool {
        guard let modeTokens else { return self.mode == mode }
        for token in modeTokens {
            switch token {
            case "#all": return true
            case "#unnamed": if mode == nil { return true }
            default: if token == mode { return true }
            }
        }
        return false
    }
}

public struct Stylesheet {
    public let templates: [Template]
    /// Set from the merged unnamed output definition (`OutputDefinition`).
    public internal(set) var outputMethod: OutputMethod

    /// Top-level `xsl:variable` and `xsl:param`, in declaration order.
    ///
    /// Params and variables in one list because they differ in exactly
    /// one respect — a param may be supplied from outside — and
    /// separating them would duplicate the evaluation, the cycle
    /// detection and the ordering for the sake of that one flag.
    public let globals: [Global]

    public struct Key {
        public let name: String
        public let match: Pattern
        /// §20.2.1: the key values are `use` evaluated at the node, or —
        /// without it — what the declaration's sequence constructor
        /// (`body`) yields there. Exactly one of the two is present.
        public let use: XPathIR?
        public var body: [Instruction] = []
        /// §20.2.1: "The collation attribute ... is used when comparing
        /// strings"; absent, the default collation in scope at the
        /// declaration.
        public var collation: Collation = .codepoint
    }

    public struct Global {
        public let name: String
        public let select: XPathIR?
        public let body: [Instruction]
        /// `xsl:param`: a caller may supply a value instead.
        public let isParameter: Bool
        /// `required="yes"` — no supplied value is XTDE0700.
        public var isRequired: Bool = false
        /// See Parameter.yieldsSequence — the same §5.7 rule.
        public var yieldsSequence: Bool = false
        /// A `static="yes"` declaration's value, fixed at compile time
        /// (`StaticScope`); a run-time value supplied for it is ignored.
        public var staticValue: XDMSequence? = nil
        /// The declared `as`, converted to by `DeclaredType` — for a
        /// parameter, at the supplied-value or the default's door.
        public var declaredType: SequenceType? = nil
    }

    /// `xsl:decimal-format` declarations, the unnamed one under "".
    public let decimalFormats: [String: DecimalFormat]

    /// `xsl:attribute-set` declarations, by name. Attributes are
    /// instructions rather than pairs because their VALUES are
    /// sequence constructors — `<xsl:attribute name="class"><xsl:value-of
    /// select="$x"/></xsl:attribute>` is ordinary.
    public let attributeSets: [String: [Instruction]]

    /// `xsl:strip-space` / `xsl:preserve-space` element name tests, in
    /// declaration order, each with its import precedence and priority
    /// (§4.3): the rule an element takes is the matching one of highest
    /// precedence, then priority, then the last declared.
    public let whitespaceControl: [WhitespaceRule]

    /// `xsl:function` declarations, in the order their ids were
    /// assigned: `functions[i]` is
    /// `functionSpace.tierRange(.stylesheet).lowerBound + i`, so a call
    /// is an index rather than the linear scan with two `String ==` per
    /// candidate that it used to be.
    public let functions: [Function]

    /// Every function this stylesheet's expressions may call: the
    /// built-ins, whatever the host registered, and this stylesheet's
    /// own declarations. Handed to the parser for every expression in
    /// the stylesheet, and to the evaluator for every one of them.
    public let functionSpace: FunctionSpace

    /// A mode's declared policy: every xsl:mode declaration of one
    /// name folds into ONE definition (XSLT 3.0 §6.6.1). Keyed in
    /// `modes` by the expanded mode name, "" for the unnamed mode.
    public struct ModePolicy: Equatable {
        /// §6.7: the six built-in rule families. nil — no declaration
        /// gave the attribute — is the XSLT 2.0 built-in rule this
        /// transformer always had, which §6.7 calls text-only-copy.
        public enum OnNoMatch: String {
            case textOnlyCopy = "text-only-copy"
            case shallowCopy = "shallow-copy"
            case deepCopy = "deep-copy"
            case shallowSkip = "shallow-skip"
            case deepSkip = "deep-skip"
            case fail
        }
        public enum OnMultipleMatch: String {
            case useLast = "use-last"
            case fail
        }
        /// §18.2.2's set for the initial match selection: the
        /// attribute absent (`unspecified` — every accumulator, the
        /// suite's reading), `#all`, or the names listed — an explicit
        /// empty list naming none.
        public enum UseAccumulators: Equatable {
            case unspecified, all, named([String])
        }
        public var onNoMatch: OnNoMatch? = nil
        public var onMultipleMatch: OnMultipleMatch = .useLast
        public var useAccumulators: UseAccumulators = .unspecified
        /// Recorded; this transformer does not stream.
        public var streamable = false
        public init() {}
    }

    /// An xsl:accumulator declaration (XSLT 3.0 §18.2.1).
    public struct Accumulator {
        public struct Rule {
            public let pattern: Pattern
            /// phase="end" — fires on the second visit, after the
            /// descendants; the default is the first visit.
            public let end: Bool
            public let select: XPathIR?
            public let body: [Instruction]
        }
        /// Expanded: `Q{uri}local`, or the local name alone.
        public let name: String
        public let initialValue: XPathIR
        /// `as` — nil is item()*, no conversion.
        public let type: SequenceType?
        public let streamable: Bool
        public let rules: [Rule]
    }

    public struct Function {
        public let namespaceURI: String
        public let localName: String
        public let parameters: [Parameter]
        public let body: [Instruction]
        /// The row this declaration owns.
        public let id: FunctionID
        /// The DECLARING module's base URI and namespaces. The
        /// transformer used the top-level module's for every function,
        /// which is wrong for an imported library: a relative URI
        /// resolved against the wrong module.
        public let baseURI: String
        public let staticNamespaces: [String: String]
        /// `visibility` as written, nil without it. An xsl:stylesheet is
        /// an implicit package exposing only modes and templates as
        /// public (XSLT 3.0 §3.5), so a function is public or final only
        /// when it says so — which `Transformer.initialFunction` asks.
        public var visibility: String? = nil
        /// The function's `as` (XSLT 3.0 §10.3.3), nil without one: its
        /// result is converted to it (plan-0135; not read until then).
        public var resultType: SequenceType? = nil
    }

    /// `xsl:key` declarations. Several may share a NAME — the key is
    /// then the union of what each matches, which is how one key
    /// indexes two different element types.
    public let keys: [Key]

    public enum OutputMethod: String {
        case xml, text, html, xhtml
    }

    /// xsl:output/@omit-xml-declaration and @standalone (see
    /// `SerializationParameters`).
    public var omitXMLDeclaration = false
    public var standalone: SerializationParameters.Standalone = .omit
    /// xsl:output/@version, @doctype-system and @doctype-public.
    public var outputVersion = "1.0"
    public var doctypeSystem: String?
    public var doctypePublic: String?

    /// This module's unnamed xsl:output declarations, by precedence layer,
    /// for the merge the principal module makes (`OutputDefinition`).
    var outputDefinition = OutputDefinition()

    /// This module's NAMED xsl:output declarations, by expanded name, for
    /// the same merge (§26: "share the same name are grouped into a named
    /// output definition").
    var namedOutputDefinitions: [String: OutputDefinition] = [:]

    /// Every output definition, merged and resolved — the unnamed one at
    /// "" — for xsl:result-document's `format` (§25.1).
    var outputs: [String: OutputDefinition.Resolved] = [:]

    /// This module's xsl:character-map declarations, by precedence layer,
    /// for the resolution the principal module makes (`CharacterMaps`).
    var characterMapDeclarations = CharacterMaps()

    /// Everything xsl:output gave the serializer, as one value:
    /// `Serializer.serialize(result, parameters: compiled.serialization)`.
    public var serialization: SerializationParameters {
        // The principal module's unnamed output definition, through
        // OutputDefinition.parameters, when compiled; the fields below
        // otherwise (a stylesheet assembled by hand).
        if let principalSerialization { return principalSerialization }
        return SerializationParameters(method: outputMethod, omitXMLDeclaration: omitXMLDeclaration,
                                standalone: standalone, version: outputVersion,
                                doctypeSystem: doctypeSystem, doctypePublic: doctypePublic,
                                characterMap: characterMap)
    }

    /// Every parameter of the unnamed output definition, as
    /// `OutputDefinition.parameters` reads them (html-version, media-type,
    /// cdata-section-elements and the rest the fields above do not hold).
    var principalSerialization: SerializationParameters?

    /// `xsl:namespace-alias`: stylesheet URI → result URI and prefix.
    ///
    /// Keyed by the URI rather than the prefix because a prefix is a
    /// spelling — two prefixes may name one namespace and the
    /// substitution is about the NAMESPACE.
    public var namespaceAliases: [String: (uri: String, prefix: String)] = [:]

    /// The character map in force for serialisation, already merged
    /// from every map `xsl:output/@use-character-maps` named.
    ///
    /// Merged at COMPILE time rather than carried as a list of names,
    /// because the serialiser's question is "what does this character
    /// become" and answering it from names would mean resolving the
    /// same list per character.
    public var characterMap: [Character: String] = [:]

    /// xsl:mode declarations by expanded name, "" for the unnamed mode.
    public var modes: [String: ModePolicy] = [:]

    /// xsl:accumulator declarations by expanded name.
    public var accumulators: [String: Accumulator] = [:]

    /// Names declared twice at ONE import precedence in this module
    /// tree and not (yet) overridden by a declaration at a higher one
    /// — XTSE3350's "unless" clause makes that a question the
    /// OUTERMOST module answers (XSLT30TS accumulator-027).
    public var unresolvedDuplicateAccumulators: Set<String> = []

    /// `[xsl:]default-mode` on the stylesheet element (§3.7.2): the
    /// mode of a template rule or xsl:apply-templates that names none,
    /// and the initial mode. nil is the unnamed mode.
    public var defaultMode: String? = nil

    /// Where this stylesheet came from, when the caller said — the
    /// STATIC base URI that `fn:static-base-uri` reports and
    /// `fn:resolve-uri` defaults to.
    public var baseURI: String = ""

    /// Prefix → URI declared on the stylesheet element — the static
    /// context a LEXICAL QName in a runtime string resolves against
    /// (fn:system-property('xslt:version') where the stylesheet bound
    /// `xslt` itself). Name tests do not use this: their prefixes are
    /// resolved at PARSE time against the element they were written
    /// on, which is stricter and stays that way.
    public var staticNamespaces: [String: String] = [:]

    /// The template that should handle NODE in MODE.
    ///
    /// Mode is part of the question, not a filter applied afterwards:
    /// a template in another mode is not a lower-priority candidate,
    /// it is not a candidate. Phase 1 ignored mode entirely and the
    /// corpus case still PASSED, because both candidates matched and
    /// the equal-priority tie-break happened to pick the right one.
    public func matchingTemplate(for node: any XDMNode, mode: String?,
                                 _ env: XPathEnvironment,
                                 memo: Pattern.PatternMemo? = nil) -> Template? {
        matchingTemplate(for: .node(node), mode: mode, env, below: nil, memo: memo)
    }

    /// The template for ITEM, which need not be a node (XSLT 3.0 §6.3):
    /// an atomic value or a function item is matched by predicate
    /// patterns alone.
    public func matchingTemplate(for item: Item, mode: String?,
                                 _ env: XPathEnvironment,
                                 memo: Pattern.PatternMemo? = nil) -> Template? {
        matchingTemplate(for: item, mode: mode, env, below: nil, memo: memo)
    }

    /// The best match RANKED BELOW a given template — `xsl:next-match`.
    ///
    /// One function rather than two because "the next one" is the same
    /// search with the winner excluded, and a separate implementation
    /// would be a second opinion about what "best" means. BELOW is a
    /// rank, not an identity: templates are ordered by (priority,
    /// declaration index), so excluding by rank also excludes the
    /// current template itself.
    /// MEMO is the RUN's pattern memo — the compiled stylesheet holds
    /// no per-run state of its own, precisely so that one compiled
    /// stylesheet can serve several transforms at once.
    public func matchingTemplate(for item: Item, mode: String?,
                                 _ env: XPathEnvironment,
                                 below ceiling: Template?,
                                 lowerPrecedenceOnly: Bool = false,
                                 memo: Pattern.PatternMemo? = nil) -> Template? {
        func outranks(_ a: Template, _ b: Template) -> Bool {
            if a.importPrecedence != b.importPrecedence {
                return a.importPrecedence > b.importPrecedence
            }
            return a.priority > b.priority
                || (a.priority == b.priority && a.declarationIndex > b.declarationIndex)
        }
        var best: Template?
        for template in templates {
            guard template.handles(mode: mode),
                  let pattern = template.pattern,
                  pattern.matches(item, env, memo: memo) else { continue }
            if let ceiling {
                if lowerPrecedenceOnly {
                    guard template.importPrecedence < ceiling.importPrecedence else { continue }
                } else if !outranks(ceiling, template) { continue }
            }
            guard let current = best else { best = template; continue }
            if outranks(template, current) { best = template }
        }
        return best
    }

    /// Two rules of equal import precedence and priority both match
    /// NODE in MODE — the conflict `xsl:mode on-multiple-match="fail"`
    /// refuses with XTDE0540 where use-last, the default, recovers by
    /// taking the last declared.
    public func hasConflictingMatches(for item: Item, mode: String?,
                                      _ env: XPathEnvironment,
                                      memo: Pattern.PatternMemo? = nil) -> Bool {
        guard let best = matchingTemplate(for: item, mode: mode, env, memo: memo) else {
            return false
        }
        return templates.contains { other in
            other.declarationIndex != best.declarationIndex
                && other.handles(mode: mode)
                && other.importPrecedence == best.importPrecedence
                && other.priority == best.priority
                && (other.pattern?.matches(item, env, memo: memo) ?? false)
        }
    }

    /// The names a caller may supply — `xsl:param` at the top level.
    public var parameterNames: [String] {
        globals.filter(\.isParameter).map(\.name)
    }

    public func namedTemplate(_ name: String) -> Template? {
        templates.last { $0.name == name }
    }
}

/// One NameTest of xsl:strip-space or xsl:preserve-space (XSLT 3.0 §4.3),
/// its prefix resolved where it was written: a namespace URI and local
/// name, nil standing for `*` in that position.
public struct WhitespaceRule {
    public let strip: Bool
    public let namespaceURI: String?
    public let localName: String?
    /// Lower for an imported module's (shifted at the import, as templates
    /// are).
    public var precedence: Int = 0

    /// §4.3: "the same rules as for template rules": a name 0, `*:local`
    /// and `prefix:*` −0.25, `*` −0.5.
    public var priority: Double {
        switch (namespaceURI, localName) {
        case (nil, nil): return -0.5
        case (_?, _?): return 0
        default: return -0.25
        }
    }

    public func matches(_ name: QName) -> Bool {
        (namespaceURI.map { $0 == name.namespaceURI } ?? true)
            && (localName.map { $0 == name.localName } ?? true)
    }
}
