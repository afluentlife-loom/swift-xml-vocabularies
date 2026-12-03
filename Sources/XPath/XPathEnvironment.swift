import XDM

/// The evaluation context, threaded explicitly through every call.
///
/// Kept from the July port, and kept deliberately. The CL engine
/// carries this in dynamic variables (`*xpath-runtime*`,
/// `*environment*`), and a compilability assay of the engine found that
/// to be the main thing standing between the engine and any compiled
/// target: what a compiler must do first is turn implicit dynamic
/// context into explicit parameters. The Swift side had already done
/// that, by accident of the language, a month before the assay named
/// it. It stays explicit for the same reason it must become explicit
/// there.
public struct XPathEnvironment {
    public var variables: [String: XDMSequence]
    /// The context item. Setting it (to an item, or to nil) clears
    /// `contextValue`, so every focus this evaluator sets is what it was.
    public var contextItem: Item? {
        get { focusItem }
        set { focusItem = newValue; contextValue = nil }
    }
    private var focusItem: Item?
    /// XPath 4.0's context VALUE when it is not a single item — a sequence a
    /// pipeline (`->') or a focus function made the focus (spec:xpath-40#eval_context “Dynamic Context”:
    /// "The context value is the value currently being processed"); nil
    /// otherwise (plan-0046 S6).
    public var contextValue: XDMSequence?
    /// The XPath language this environment runs (plan-0051): 3.1 by
    /// default. Setting it selects the language's function space
    /// (`functions`) and its regex dialect together (XPathLanguage); a host
    /// that adds functions of its own to a 4.0 environment builds its space
    /// on `FunctionSpace.builtins40` and sets `functions` after this.
    public var language: XPathLanguage = .xpath31 {
        didSet { functions = language.functions }
    }
    /// The regex grammar fn:matches, fn:replace, fn:tokenize and
    /// fn:analyze-string read: the language's (plan-0046 S6), never chosen
    /// apart from it (plan-0051).
    public var regexDialect: XPathRegex.Dialect { language.regexDialect }
    public var contextPosition: Int
    public var contextSize: Int

    /// Minutes east of UTC, used to resolve values that carry no
    /// timezone when they are compared (F&O 3.1 §9.4).
    public var implicitTimezone: TimezoneOffset

    /// The value `fn:current-dateTime` returns.
    ///
    /// A FIELD, not a clock read. F&O requires every call within one
    /// execution to return the same value, so it is captured once
    /// into the context — which is also where the CL engine keeps it
    /// (`xpath-runtime`'s current-datetime slot). Reading the clock
    /// per call is the classic way to get this wrong, and it fails
    /// only intermittently, which is worse.
    public var currentDateTime: XSDDateTime

    /// The current group and grouping key (XSLT 3.0 §14).
    ///
    /// Dynamic-context components, not host callbacks: the spec lists
    /// them beside the context item, and `fn:current-group()` reads
    /// one exactly as `fn:position()` reads another. Modelling them as
    /// functions the XSLT layer injects would have needed a function
    /// registry the environment could carry, to express something the
    /// environment already is.
    ///
    /// Empty outside a grouping context, which is what makes
    /// `current-group()` answerable anywhere rather than an error the
    /// XPath layer would have to know an XSLT rule to raise.
    public var currentGroup: XDMSequence = []
    public var currentGroupingKey: XDMSequence = []

    /// xsl:merge's current merge group, by merge source (its name, nil
    /// for an unnamed one, and its items), and current merge key (XSLT
    /// 3.0 §15.6): nil outside an xsl:merge-action, where
    /// fn:current-merge-group and fn:current-merge-key raise XTDE3480 and
    /// XTDE3510 (plan-0028 S3).
    public var currentMergeGroup: [(source: String?, items: XDMSequence)]?
    public var currentMergeKey: [AtomicValue]?
    /// Every merge source's name, for XTDE3490.
    public var currentMergeSourceNames: Set<String> = []

    /// The captured groups of the substring `xsl:analyze-string` is
    /// currently processing — group 0 is the whole match.
    ///
    /// Same reasoning as `currentGroup`: XSLT 3.0 §17.2's "current regex group"
    /// is a dynamic-context component, and `fn:regex-group` reads it.
    /// Empty everywhere else, which is also what the spec says the
    /// function returns outside a matching substring.
    public var regexGroups: [String] = []

    /// The node the current template rule MATCHED — what `fn:current()`
    /// returns. Distinct from the context item, which `xsl:for-each`
    /// and predicates move; that difference is the whole reason the
    /// function exists.
    public var currentNode: (any XDMNode)?

    /// The current ITEM, when XSLT has one that is not a node — an
    /// xsl:for-each over atomic values. `fn:current()` prefers it.
    public var currentItem: Item?

    /// Resolves `fn:key`, when there is a host that can.
    ///
    /// A closure, unlike the context components above, because this is
    /// genuinely a callback and not a value: answering it means
    /// evaluating a stylesheet's `use` expression over a document,
    /// which is XSLT's knowledge and not XPath's. Nil outside XSLT,
    /// where `fn:key` is not defined at all — the error then says
    /// exactly that rather than pretending the key is empty.
    ///
    /// (name, key values, a node identifying the document) -> nodes.
    /// `xsl:decimal-format` declarations, the default under "".
    ///
    /// A value, not a callback: unlike `fn:key`, nothing needs
    /// evaluating to answer it.
    /// The STATIC base URI — where the expression was written, which
    /// for XSLT is the stylesheet module. `fn:static-base-uri` reads
    /// it and `fn:resolve-uri` defaults to it.
    ///
    /// Empty rather than nil when unknown, matching what the function
    /// returns: the empty sequence.
    public var staticBaseURI: String = ""

    /// Prefix → URI for resolving a LEXICAL QName that arrives as a
    /// runtime string — fn:system-property's argument today. Name
    /// tests never consult this; theirs are resolved when the
    /// expression is parsed, against the element it was written on.
    public var staticNamespaces: [String: String] = [:]

    public var decimalFormats: [String: DecimalFormat] = ["": DecimalFormat()]

    /// Functions the HOST defines — `xsl:function` (XSLT 3.0 §10.3).
    ///
    /// Consulted before the built-in library reports XPST0017, and
    /// only for names outside `fn:`, which a stylesheet may not
    /// redefine. Like `keyLookup` this is a callback rather than a
    /// value: calling one means running a sequence constructor.
    ///
    /// (namespace, local name, arguments) -> result, or nil when the
    /// stylesheet declares no such function.
    /// Every function this expression may call, with its id space.
    ///
    /// The ONLY route the space has to the evaluator: the evaluator is
    /// `static eval(ir, env)` with no context object of its own, so an
    /// id in the IR is meaningless until the environment says which
    /// space numbered it.
    ///
    /// **Invariant:** an IR parsed against space S is evaluated only in
    /// an environment whose `functions.extends(S)`. Violating it is a
    /// HOST bug rather than a user error, and the space's accessors
    /// `precondition` on it rather than inventing an XPath code for a
    /// programming mistake.
    public var functions: FunctionSpace = .builtins

    /// How a tier-2 row reaches its body.
    ///
    /// The space holds a trampoline for every `xsl:function`; this is
    /// the other end of it, installed once per transform. It replaces
    /// the by-NAME `functionLookup` hook, which asked the transformer
    /// to search its declarations on every call — two `String ==` per
    /// candidate, at every recursion level.
    public var stylesheetFunctions: ((FunctionID, [XDMSequence]) throws -> XDMSequence)?

    /// Loads another document — `fn:doc`, `fn:document`.
    ///
    /// A callback for the same reason as `keyLookup`: where documents
    /// come from is the HOST's business. Nil means no document is
    /// available, which is FODC0002 rather than an empty result — a
    /// caller asking for a document and getting nothing back would
    /// otherwise read it as an empty one.
    public var documentLookup: ((String) throws -> (any XDMNode)?)?

    /// Where fn:unparsed-text and its siblings get text resources: the
    /// HOST's business, like `documentLookup` (`TextResource.fileLoader`
    /// is a ready-made one for file: URIs). Nil is FOUT1170.
    public var textResources: TextResource.Loader?

    /// fn:collection and fn:uri-collection (F&O 3.1 §14.6.3-4): the
    /// available collections, by absolute URI, the default collection
    /// under "". The HOST's, like `documentLookup`; a URI with no entry is
    /// FODC0002.
    public var collections: [String: XDMSequence] = [:]

    /// fn:environment-variable and fn:available-environment-variables
    /// (F&O 3.1 §14.6.8-9) answer from this, the HOST's choice: "an
    /// implementation might choose to make no environment variables
    /// available", and that, empty, is the default — a process's
    /// environment is not something an embedded evaluator should leak.
    public var environmentVariables: [String: String] = [:]

    /// fn:default-language (F&O 3.1 §15.8, the dynamic context's default
    /// language), as an xs:language.
    public var defaultLanguage = "en"

    /// The XML version whose Char production fn:codepoints-to-string
    /// holds to: "1.1" (the default, the wider one) or "1.0", which also
    /// refuses the C0 controls but tab, newline and return.
    public var xmlVersion = "1.1"

    /// The markup writer fn:serialize hands the xml, html and xhtml
    /// methods' normalized sequence to: the HOST's, like `documentLookup`
    /// — the writer is the XSLT module's (`Serializer.xpathSerializer`),
    /// which this module cannot depend on. Nil writes atomic values only
    /// and answers a node with SENR0001.
    public var serializer: (([SerializationPiece], SerializationRequest) throws -> String)?

    /// fn:transform's XSLT processor (F&O 3.1 §16.3.2): the option map
    /// and the CALLER's environment (its static base, documents and text
    /// resources) in, the result map out. The HOST's, like `serializer`:
    /// the processor is the XSLT module's (`FnTransform.transform`),
    /// which this module cannot depend on (plan-0028 S2). Nil is
    /// FOXT0001, "no suitable XSLT processor is available".
    public var transformer: ((XDMMap, XPathEnvironment) throws -> XDMMap)?

    /// fn:load-xquery-module's XQuery processor (F&O 3.1 §16.3.1): the
    /// module URI, the option map and the CALLER's environment in, the
    /// result map out. The HOST's, like `transformer`: the processor is
    /// the XQuery module's, which this module cannot depend on
    /// (plan-0038). Nil is FOQM0006.
    public var xqueryModuleLoader: ((String, XDMMap, XPathEnvironment) throws -> XDMMap)?

    public var keyLookup: ((String, [AtomicValue], any XDMNode) throws -> [any XDMNode])?

    /// Variables a HOST declares and evaluates on demand — XQuery's
    /// prolog variables, which are LAZY (XQuery 3.1 §4.16: a variable is
    /// evaluated when first referenced, and a cycle is XQDY0054;
    /// plan-0038 D4). Consulted when `variables` has no binding for the
    /// name; nil, or an answer of nil, is no such variable (XPST0008).
    public var globalVariables: ((String) throws -> XDMSequence?)?

    /// The default collation (XPath 3.1 §2.1.1): what every
    /// collation-taking function uses when its $collation argument is
    /// absent, and what fn:default-collation() reports. Codepoint
    /// unless an `XPathIR.withDefaultCollation` stamp rebinds it.
    public var defaultCollation: Collation = .codepoint
    public var defaultCollationURI: String = Collation.codepointURI

    /// `fn:accumulator-before` / `fn:accumulator-after` (XSLT 3.0
    /// §18.2.6, §18.2.7): (accumulator name as written, after?, the
    /// context node) → the value. A callback for the same reason as
    /// `keyLookup`: the walk that computes accumulator values runs the
    /// stylesheet's own rules, which is the HOST's business.
    public var accumulatorLookup: ((String, Bool, any XDMNode) throws -> XDMSequence)?

    /// The Unicode Character Database fn:normalize-unicode and the regex
    /// categories and blocks answer from: the Unicode version, chosen once
    /// here (see `UnicodeDatabase`).
    public var unicode: UnicodeDatabase = .shipped

    /// Where fn:matches, fn:replace and fn:tokenize keep compiled patterns
    /// (`RegexCache`); nil compiles every call.
    public var regexCache: RegexCache?

    /// Where a function that returns a node INSIDE a tree it has just
    /// built keeps that tree's root (`NodeArena`): fn:snapshot's copy of N
    /// sits under copies of N's ancestors, and a tree's parent links are
    /// weak, so with nothing holding the root the ancestors are gone the
    /// moment the call returns. The host's, one per run; nil keeps none
    /// (plan-0028 S3).
    public var nodeArena: NodeArena?

    /// XPath 1.0 compatibility mode (XPath 3.1 §2.1.1), bound by a
    /// `withXPath10Compatibility` stamp for its subtree.
    public var xpath10Compatible = false

    /// The host language is XSLT: the functions XSLT 3.0 §20 adds to the
    /// static context (fn:unparsed-entity-uri, -public-id) are there.
    /// Every stylesheet environment sets it; plain XPath has none of them
    /// and answers XPST0017 (QT3 K-FunctionCallExpr-23; plan-0028 S3).
    public var isXSLT = false

    /// XSLT 3.0 §25.3's current output URI, nil when absent (temporary
    /// output state, or no base output URI): fn:current-output-uri.
    public var currentOutputURI: String?

    public init(variables: [String: XDMSequence] = [:],
                contextItem: Item? = nil,
                contextPosition: Int = 0,
                contextSize: Int = 0,
                implicitTimezone: TimezoneOffset = 0,
                currentDateTime: XSDDateTime? = nil) {
        self.variables = variables
        self.focusItem = contextItem
        self.contextPosition = contextPosition
        self.contextSize = contextSize
        self.implicitTimezone = implicitTimezone
        self.currentDateTime = currentDateTime ?? XSDDateTime.now(timezone: implicitTimezone)
    }

    /// An environment for LANGUAGE (plan-0051): its function space and
    /// regex dialect selected together, everything else the default.
    public init(language: XPathLanguage) {
        self.init()
        // an initializer's assignment calls no observer
        self.language = language
        self.functions = language.functions
    }

    /// A copy with BINDINGS overlaid. Used by let / for / some / every.
    public func with(bindings: [(String, XDMSequence)]) -> XPathEnvironment {
        var copy = self
        for (name, value) in bindings {
            copy.variables[name] = value
        }
        return copy
    }
}
