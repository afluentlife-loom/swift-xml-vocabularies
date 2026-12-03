import Foundation
import XDM
import XPath

/// Everything an instruction needs to know about where it is.
///
/// Bundled rather than passed as four arguments because they travel
/// together and change together: `xsl:for-each` moves all of node,
/// position and size at once, and a signature that lets one move
/// without the others is a signature that will eventually be used
/// that way. Phase 1 passed only the node, so `position()` inside
/// `xsl:for-each` answered 0.
public struct Focus {
    /// The context ITEM, not the context node.
    ///
    /// `xsl:for-each select="1 to 4"` is legal and common, and a focus
    /// that could only hold a node made it iterate over nothing — the
    /// atomics were filtered out on the way in, so the instruction
    /// silently produced an empty result rather than refusing. XPath
    /// has always said "context item"; this type used to say node.
    public var item: Item {
        didSet { isAbsent = false }
    }
    public var position: Int
    public var size: Int
    public var variables: [String: XDMSequence]

    /// The focus is ABSENT (XPath 3.1 §2.1.2): there is no context item,
    /// position or size, and an expression that reads one raises XPDY0002.
    /// `item` stays set (this type has always needed one) and is not seen:
    /// the environment carries no context item while this holds. Giving the
    /// focus an item — every instruction that moves the focus assigns
    /// `item` — makes it present again, so absence cannot leak into a
    /// for-each below. Set by `makeAbsent`: xsl:context-item use="absent"
    /// (XSLT 3.0 §10.1.1) and an initial named template invoked with no
    /// global context item (XSLT 3.0 §2.3.2).
    public private(set) var isAbsent = false

    mutating func makeAbsent() { isAbsent = true }

    /// The context node, when the item is one — nil for an atomic
    /// context, which is XPTY0020 for anything that needs an axis.
    public var node: (any XDMNode)? {
        if case .node(let node) = item { return node }
        return nil
    }

    public init(item: Item, position: Int, size: Int,
                variables: [String: XDMSequence]) {
        self.item = item; self.position = position
        self.size = size; self.variables = variables
    }

    public init(node: any XDMNode, position: Int, size: Int,
                variables: [String: XDMSequence]) {
        self.init(item: .node(node), position: position, size: size,
                  variables: variables)
    }

    /// The group being processed, and its key — empty outside
    /// `xsl:for-each-group`. Carried on the focus because that is what
    /// they are: components of the dynamic context that move with the
    /// context item and move back with it.
    public var currentGroup: XDMSequence = []
    public var currentGroupingKey: XDMSequence = []
    /// xsl:merge's, inside xsl:merge-action (§15.6).
    var currentMergeGroup: [(source: String?, items: XDMSequence)]?
    var currentMergeKey: [AtomicValue]?
    var currentMergeSourceNames: Set<String> = []

    /// The captured groups of the substring being processed by
    /// `xsl:analyze-string`; group 0 is the whole match.
    public var regexGroups: [String] = []

    /// The template rule now executing, and the node it MATCHED —
    /// which is not the context item once `xsl:for-each` has moved it.
    /// `xsl:next-match` needs both: the node to re-match, and the rule
    /// to rank below.
    var currentTemplate: Template?
    var currentNode: (any XDMNode)?
    /// The ITEM the current rule matched — a node, or (XSLT 3.0 §6.3) an
    /// atomic value or function item — which xsl:next-match re-matches.
    var matchedItem: Item?
    /// The CURRENT ITEM (§20.4.1, what `fn:current()` returns): the node
    /// a rule matched, or the item an xsl:for-each, xsl:iterate or
    /// xsl:for-each-group is at — which may be an atomic value, where
    /// `currentNode` (what xsl:next-match re-matches) stays a node.
    /// Set through `makeCurrent`, the one place both are written.
    var currentItem: Item?

    /// ITEM becomes the current item; a node also becomes the current node.
    mutating func makeCurrent(_ item: Item) {
        currentItem = item
        if case .node(let node) = item { currentNode = node }
    }
    /// The mode the current rule was reached in — `xsl:next-match`
    /// stays in it.
    var mode: String?

    /// Installed by the transformer: `fn:key` needs to evaluate a
    /// stylesheet's `use` expression, which is XSLT's knowledge.
    /// Tunnel parameters in flight.
    ///
    /// Separate from `variables` because that is the whole point: a
    /// tunnel parameter passes THROUGH a template that does not
    /// declare it, so it must not be visible as a variable there and
    /// must still be there for the one that does.
    public var tunnelParameters: [String: XDMSequence] = [:]

    /// The stylesheet's function space, carried on the focus because
    /// the focus is what becomes an `XPathEnvironment` — and an id in
    /// the IR means nothing without the space that numbered it.
    var functions: FunctionSpace = .builtins
    var keyLookup: ((String, [AtomicValue], any XDMNode) throws -> [any XDMNode])?
    var stylesheetFunctions: ((FunctionID, [XDMSequence]) throws -> XDMSequence)?
    var decimalFormats: [String: DecimalFormat] = ["": DecimalFormat()]
    var staticBaseURI: String = ""
    var staticNamespaces: [String: String] = [:]
    var currentDateTime: XSDDateTime?
    var documentLookup: ((String) throws -> (any XDMNode)?)?
    var textResources: TextResource.Loader?
    var unicode: UnicodeDatabase = .shipped
    var regexCache: RegexCache?
    var nodeArena: NodeArena?
    var outputState: OutputState?
    var accumulatorLookup: ((String, Bool, any XDMNode) throws -> XDMSequence)?

    var environment: XPathEnvironment {
        var env = XPathEnvironment(variables: variables,
                                   contextItem: isAbsent ? nil : item,
                                   contextPosition: position,
                                   contextSize: size,
                                   currentDateTime: currentDateTime)
        env.currentGroup = currentGroup
        env.currentGroupingKey = currentGroupingKey
        env.currentMergeGroup = currentMergeGroup
        env.currentMergeKey = currentMergeKey
        env.currentMergeSourceNames = currentMergeSourceNames
        env.isXSLT = true
        env.currentOutputURI = outputState?.current
        env.regexGroups = regexGroups
        env.keyLookup = keyLookup
        env.decimalFormats = decimalFormats
        env.staticBaseURI = staticBaseURI
        env.staticNamespaces = staticNamespaces
        env.documentLookup = documentLookup
        env.textResources = textResources
        env.serializer = Serializer.xpathSerializer
        // fn:transform runs on this module's processor (plan-0028 S2)
        env.transformer = FnTransform.transform
        env.unicode = unicode
        env.regexCache = regexCache
        env.nodeArena = nodeArena
        env.accumulatorLookup = accumulatorLookup
        env.functions = functions
        env.stylesheetFunctions = stylesheetFunctions
        env.currentNode = currentNode
        env.currentItem = currentItem
        return env
    }
}

/// Runs a compiled stylesheet against a source tree, building a
/// result tree.
///
/// The result tree is an ordinary `TreeNode` — the same type
/// `XMLLoader` produces — so a transform's output can be queried, or
/// fed to another transform, without conversion.
public struct Transformer {
    let stylesheet: Stylesheet

    /// Where `fn:doc` and `document()` get their documents.
    ///
    /// Supplied by the caller — a bundle, a cache, a network fetch —
    /// because this package has no business deciding. Nil means those
    /// functions report FODC0002 rather than pretending a document was
    /// empty.
    ///
    /// Documents are loaded ONCE per URI within a transform: §16.1
    /// requires that two calls with the same URI return the SAME node,
    /// and a second parse would return an equal one that `is` says is
    /// different.
    public var documents: ((String) throws -> String)?

    /// Where fn:unparsed-text, unparsed-text-lines and
    /// unparsed-text-available get text resources, by absolute URI — the
    /// caller's business, as for `documents`. `TextResource.fileLoader`
    /// reads file: URIs. Nil: those functions report FOUT1170.
    public var textResources: TextResource.Loader?

    /// The Unicode Character Database the run answers from (regex
    /// categories and blocks, fn:normalize-unicode): see `UnicodeDatabase`.
    public var unicode: UnicodeDatabase = .shipped

    /// The evaluated top-level variables and parameters.
    ///
    /// Held on the transformer rather than threaded through the focus
    /// because they are the BASE scope, not a local binding: a
    /// template's parameters replace the caller's variables (a
    /// template is not lexically inside its call site) and globals
    /// must survive that replacement. Threading them through the
    /// focus would mean every reset site had to remember to keep
    /// them, and one that forgot would produce XPST0008 from a
    /// stylesheet that is correct.
    private var globals: [String: XDMSequence] = [:]

    /// Shared by every focus in one run — see `KeyIndex` for why it is
    /// a reference.
    private let keyIndex: KeyIndex

    /// Compiled regular expressions, shared by every focus — and every
    /// thread — this transformer runs, like `keyIndex`.
    private let regexCache = RegexCache()

    /// The static base the literal result element being run gives its
    /// element (`Instruction.constructed`); nil once it is used.
    fileprivate var constructedBase: String?

    /// The trees fn:snapshot builds, held for the run (`NodeArena`).
    private let nodeArena = NodeArena()

    /// The current output URI (§25.3), shared by the run's copies.
    private let outputState = OutputState()

    /// Accumulator values (§18.2), per run like the key indexes.
    private let accumulatorStore = AccumulatorStore()

    /// A named template to START from instead of applying templates to
    /// the source (XSLT 3.0 §2.3.2: an invocation names an initial
    /// template, or a stylesheet declares `xsl:initial-template` and
    /// is invoked with no source). The source node is still the
    /// context item, which is what lets the W3C suite's source-less
    /// cases run with the stylesheet as their document.
    public var initialTemplate: String? = nil

    /// The initial named template is invoked with NO global context item
    /// (XSLT 3.0 §2.3.2: the global context item "may be absent"), so its
    /// focus is absent: `.` there is XPDY0002, and an xsl:context-item
    /// use="required" on it is XTTE3090 (§10.1.1). The run still needs a
    /// node for its globals and key indexes, which keep the source passed
    /// to `run(on:)` — absence is the initial template's focus only.
    /// False (the default) gives that template the source as its context
    /// item, as before.
    public var globalContextItemAbsent = false

    /// The mode to START in (§2.3.3), overriding the stylesheet's
    /// `default-mode` as an invocation may: an EQName or lexical QName
    /// against the stylesheet's namespaces, `#default`, or `#unnamed`.
    /// Nil is the stylesheet's default mode.
    public var initialMode: String? = nil

    /// A stylesheet function to CALL as the entry point instead (XSLT 3.0
    /// §2.3.4): its EQName, or a lexical QName against the stylesheet's
    /// namespaces, and its arguments, one sequence per parameter. The
    /// function's result is the raw result, and becomes the principal
    /// result as any raw result does (adjacent atomics space-joined).
    /// XTDE0041 when no function with that name and arity is public or
    /// final. Nil (the default) runs the initial template or mode.
    public var initialFunction: (name: String, arguments: [XDMSequence])? = nil

    /// What apply-templates invocation STARTS with instead of the source
    /// (XSLT 3.0 §2.3.3, the initial match selection: "any sequence", an
    /// integer included). Nil applies templates to the source node, as
    /// before. fn:transform's initial-match-selection and source-node
    /// (plan-0028 S2).
    public var initialMatchSelection: XDMSequence? = nil

    /// Values for the parameters of the initial template, or of the
    /// templates apply-templates invocation first matches, and for their
    /// tunnel parameters (§2.3.2–§2.3.3), by name as declared.
    /// fn:transform's template-params and tunnel-params.
    public var initialTemplateParameters: [String: XDMSequence] = [:]
    public var initialTunnelParameters: [String: XDMSequence] = [:]

    /// What the run's general patterns have matched, per document —
    /// see `Pattern.PatternMemo`. It belongs to the RUN and not to the
    /// compiled stylesheet, which is what lets one compiled stylesheet
    /// serve several transforms, including at the same time.
    private let patternMemo: Pattern.PatternMemo

    /// Where `xsl:result-document` puts what it builds. Also a
    /// reference, and for the same reason.
    private let collector = ResultCollector()

    /// The base output URI (XSLT 3.0 §2.3.6: "The way in which a base
    /// output URI is established is implementation-defined"): the host's
    /// to give. Absent, a result-document's href is its URI as written.
    public var baseOutputURI: String? = nil

    /// The recursion counter — see `RunLimits`.
    private let limits = RunLimits()

    /// Whether this run writes a piece table. Carried on the engine
    /// because stylesheet FUNCTIONS build fragments with no builder in
    /// scope — everything else asks the builder it was handed.
    fileprivate var buildsPieces = false

    /// The value `fn:current-dateTime()` reports for this execution.
    ///
    /// F&O 3.1 §15.3 requires every call within one execution to return
    /// the SAME value. It was being computed inside
    /// `XPathEnvironment.init`, which `Focus.environment` calls on
    /// every access — so a transform over 400 nodes produced 400
    /// distinct timestamps, and read the clock 400 times to do it.
    /// Found in a PROFILE (`mach_absolute_time` and
    /// `NSDecimal._multiply` inside an identity transform, which does
    /// no arithmetic and asks for no clock) rather than by a test: the
    /// differential corpus cannot contain a case whose answer is the
    /// current time.
    private var executionDateTime = XSDDateTime.now(timezone: 0)

    /// Documents already loaded in this run, by resolved URI.
    private let loaded = LoadedDocuments()

    /// The static base URI a run uses when the stylesheet has none of
    /// its own (compiled from a document with no URI — a generated
    /// stylesheet): the principal source's base URI, the CL engine's
    /// rule (measured: its static-base-uri() answers the source's
    /// directory there). Without it, document('x.xml') in such a
    /// stylesheet was XTDE1162 where the CL engine reads the file beside
    /// the source — Schematron's pattern/@documents (conformance
    /// pattern-subordinate-document-02). Set per execution.
    fileprivate var sourceBaseURI: String = ""

    /// The static base URI the run's expressions see — the one place the
    /// fallback above is applied.
    var runStaticBaseURI: String { stylesheet.baseURI.isEmpty ? sourceBaseURI : stylesheet.baseURI }

    public init(_ stylesheet: Stylesheet) {
        self.stylesheet = stylesheet
        // One memo per run, shared by template dispatch, xsl:number and
        // the key indexes — one cache, one lifetime.
        let memo = Pattern.PatternMemo()
        self.patternMemo = memo
        self.keyIndex = KeyIndex(keys: stylesheet.keys, patternMemo: memo)
    }

    public static func transform(stylesheet source: String,
                                 document: String,
                                 parameters: [String: XDMSequence] = [:],
                                 resolve: StylesheetCompiler.ModuleResolver? = nil) throws -> String {
        let compiled = try StylesheetCompiler.compile(source: source, resolve: resolve)
        let input = try XMLLoader.load(string: document)
        let result = try Transformer(compiled).run(on: input, parameters: parameters)
        return try Serializer.serialize(result, parameters: compiled.serialization)
    }

    /// Apply the stylesheet, returning the principal result AND every
    /// secondary document `xsl:result-document` built.
    ///
    /// The transform is the same one `run(on:)` performs; this is the
    /// call that keeps the secondaries rather than dropping them.
    public func resultDocuments(from node: any XDMNode,
                                parameters: [String: XDMSequence] = [:]) throws
        -> TransformResult {
        let engine = self
        let principal = try engine.run(on: node, parameters: parameters)
        return TransformResult(principal: principal,
                               serialization: engine.collector.principal?.serialization
                                   ?? stylesheet.serialization,
                               secondary: engine.collector.secondaries)
    }

    /// The RAW result (XSLT 3.0 §2.3.6: what the initial template, mode
    /// or function returns, before any result tree is built from it) and
    /// the secondary results: fn:transform's delivery-format "raw" (F&O
    /// 3.1 §16.3.2; plan-0028 S2). A result-document with no href that
    /// wrote the principal result is that result, as in `run(on:)`.
    public func rawResultDocuments(from node: any XDMNode,
                                   parameters: [String: XDMSequence] = [:]) throws
        -> (principal: XDMSequence, secondary: [TransformResult.Secondary]) {
        let source: any XDMNode = strippedSource(node) ?? node
        let engine = self
        let raw = try DeepStack.run {
            var output = ResultBuilder.sequence()
            try engine.traverse(source, parameters, into: &output, pieces: false)
            return output.finishSequence()
        }
        if let written = collector.principal {
            guard raw.isEmpty else {
                throw XDMError(ErrorCode("XTDE1490"),
                               "an xsl:result-document with no href writes the principal result, "
                               + "and the initial template's result is not empty")
            }
            return ([.node(written.document)], collector.secondaries)
        }
        return (raw, collector.secondaries)
    }

    /// The traversal WITHOUT the stack hop — for measuring what the
    /// hop costs, and for a caller who knows their stylesheet does not
    /// recurse deeply and is already on a thread with room.
    ///
    /// Not the default: 500-deep recursion is ordinary XSLT and the
    /// default 8MB stack dies at about 200, with a SIGSEGV a caller
    /// cannot catch. Speed is not worth a crash, but the choice should
    /// be available and measurable.
    public func runOnThisThread(on node: any XDMNode,
                                parameters: [String: XDMSequence] = [:]) throws -> TreeNode {
        let result = TreeNode(kind: .document)
        var output = ResultBuilder(root: result)
        try traverse(node, parameters, into: &output, pieces: false)
        result.sealDocumentOrder()
        return try principalResult(result)
    }

    /// Apply the stylesheet to NODE, returning the result tree's root.
    ///
    /// PARAMETERS supply top-level `xsl:param` values. A name that is
    /// not a declared parameter is ignored, per §9.5 — supplying a
    /// value for something the stylesheet never asked for is not an
    /// error, and the alternative would make a caller's generic
    /// parameter bag fail on a stylesheet that happens not to use one
    /// of its entries.
    public func run(on node: any XDMNode,
                    parameters: [String: XDMSequence] = [:]) throws -> TreeNode {
        // On a stack of its own: an XSLT template recursing 500 deep
        // is ordinary, and the default 8MB ran out around 200 with a
        // SIGSEGV — which a caller cannot catch.
        let source: any XDMNode = strippedSource(node) ?? node
        return try DeepStack.run {
            let result = TreeNode(kind: .document)
            var output = ResultBuilder(root: result)
            try traverse(source, parameters, into: &output, pieces: false)
            result.sealDocumentOrder()
            return try principalResult(result)
        }
    }

    /// The piece-table twin of `run(on:)`: same transform, but the
    /// result is RECORDS OVER SLICES — names interned once, scaffold
    /// copies blitted, typed values retained — and, being the same
    /// map shape the engine reads, directly consumable by the next
    /// pipeline stage with no serialise and no reparse.
    public func runPieces(on node: any XDMNode,
                          parameters: [String: XDMSequence] = [:]) throws -> PieceNode {
        let source: any XDMNode = strippedSource(node) ?? node
        return try DeepStack.run {
            let builder = PieceBuilder()
            var output = ResultBuilder(pieces: builder)
            try traverse(source, parameters, into: &output, pieces: true)
            return try principalPieces(builder.rootNode)
        }
    }

    /// `principalResult` for the PIECE sink — the same rule (XSLT 3.0
    /// §25.1, XTDE1490), so a result-document with no href is the
    /// principal result in piece mode as in tree mode. The written
    /// document is a piece document unless it was built inside a sequence
    /// body (whose fragments are trees); that one is copied into pieces,
    /// so the caller gets the type it asked for.
    func principalPieces(_ implicit: PieceNode) throws -> PieceNode {
        guard let written = collector.principal else { return implicit }
        guard implicit.children.isEmpty else {
            throw XDMError(ErrorCode("XTDE1490"),
                           "an xsl:result-document with no href writes the principal result, "
                           + "and the initial template's result is not empty")
        }
        if let pieces = written.document as? PieceNode { return pieces }
        let builder = PieceBuilder()
        let copy = ResultBuilder(pieces: builder)
        for child in written.document.children { copy.appendCopyOf(child) }
        return builder.rootNode
    }

    /// The traversal itself, with no opinion about which stack it is
    /// on — or, now, which sink it writes.
    private func traverse(_ source: any XDMNode,
                          _ parameters: [String: XDMSequence],
                          into output: inout ResultBuilder,
                          pieces: Bool) throws {
        // A transform is a ROOT read borrow (mutation spec §4.6.1 rule
        // 3): nothing may move inside it, and every piece-document edit
        // attempted meanwhile throws `editInsideReadExtent`. Bound here,
        // inside whatever thread DeepStack chose, because a task-local
        // does not cross onto a new thread.
        defer { keyIndex.evaluateBody = nil }
        collector.reset()
        loaded.resetWritten()
        try ReadExtent.$documentOrder.withValue(true) {
            try traverseInExtent(source, parameters, into: &output, pieces: pieces)
        }
    }

    private func traverseInExtent(_ source: any XDMNode,
                                  _ parameters: [String: XDMSequence],
                                  into output: inout ResultBuilder,
                                  pieces: Bool) throws {
        var engine = self
        engine.buildsPieces = pieces
        // Pinned HERE, not at init: one value per EXECUTION, and a
        // Transformer may legitimately be run more than once.
        engine.executionDateTime = XSDDateTime.now(timezone: 0)
        engine.sourceBaseURI = baseURI(of: source.root) ?? ""
        // §25.3.1: initially the base output URI — absent when the run is
        // an initial function's, which runs in temporary output state
        outputState.current = initialFunction == nil ? baseOutputURI : nil
        if let tree = source.root as? TreeNode, let uri = tree.documentURI {
            loaded.seed(uri, tree)
        }
        // §18.2.2: the accumulators applicable to the initial tree are
        // the initial mode's use-accumulators — three-way, the suite's
        // reading (CL `initial-selection-accumulators`): no declaration
        // of the mode → none; a declaration without the attribute →
        // every accumulator; with it → that list, an empty one naming
        // none. Noted BEFORE the globals run, which may read them.
        let initialMode: String?
        switch self.initialMode {
        case nil, "#default"?: initialMode = stylesheet.defaultMode
        case "#unnamed"?: initialMode = nil
        case let name?:
            initialMode = try StylesheetCompiler.expandName(name,
                                                            namespaces: stylesheet.staticNamespaces)
        }
        let applicable: AccumulatorStore.Applicable
        switch stylesheet.modes[initialMode ?? ""]?.useAccumulators {
        case nil: applicable = .named([])
        case .unspecified?, .all?: applicable = .all
        case .named(let names)?: applicable = .named(Set(names))
        }
        accumulatorStore.noteInitialTree(source.root, applicable: applicable)
        engine.globals = try engine.evaluateGlobals(context: source,
                                                    supplied: parameters, &output)
        if let (name, arguments) = initialFunction {
            try engine.append(try engine.callInitialFunction(name, arguments),
                              "the initial function", &output)
            return
        }
        if let name = initialTemplate {
            var focus = engine.makeFocus(node: source, position: 1, size: 1,
                                         variables: engine.globals)
            focus.mode = initialMode
            if globalContextItemAbsent { focus.makeAbsent() }
            if initialTemplateParameters.isEmpty, initialTunnelParameters.isEmpty {
                try engine.run([.callTemplate(name: name, parameters: [])], focus, &output)
            } else {
                // xsl:call-template's own steps, with the invocation's
                // values where with-param would have put a call's
                guard let template = stylesheet.namedTemplate(name) else {
                    throw XSLTError.noSuchTemplate(name)
                }
                var scope = try ContextItemDeclaration.admit(template, focus)
                scope.tunnelParameters = initialTunnelParameters
                scope.variables = try engine.bindParameters(
                    template.parameters, supplied: initialTemplateParameters, scope, &output)
                try engine.run(template.body, scope, &output)
            }
            return
        }
        try engine.applyTemplates(to: initialMatchSelection ?? [.node(source)], mode: initialMode,
                                  variables: engine.globals,
                                  supplied: initialTemplateParameters,
                                  tunnel: initialTunnelParameters, &output)
    }

    /// Evaluate the top-level variables and parameters.
    ///
    /// ORDER is by DEPENDENCY, not by declaration — §9.5 says a global
    /// may refer to one declared later. Rather than analyse the
    /// references, this evaluates what it can and repeats: a pass that
    /// binds nothing new means every remaining global is waiting on
    /// another, which is the circularity (XTDE0640). The count of
    /// globals in a stylesheet is small enough that the quadratic
    /// worst case is cheaper than a dependency graph, and it cannot
    /// disagree with the evaluator about what a reference IS.
    ///
    /// The context item is the source document's root — globals are
    /// evaluated before any template runs and have no other focus.
    func evaluateGlobals(context node: any XDMNode,
                         supplied: [String: XDMSequence],
                         _ output: inout ResultBuilder) throws -> [String: XDMSequence] {
        guard !stylesheet.globals.isEmpty else { return [:] }
        // §25.3.1: absent while global variables and parameters evaluate
        let saved = outputState.current
        outputState.current = nil
        defer { outputState.current = saved }
        var bound: [String: XDMSequence] = [:]
        var pending = stylesheet.globals

        while !pending.isEmpty {
            var deferred: [Stylesheet.Global] = []
            var progressed = false
            for global in pending {
                if let value = global.staticValue {
                    bound[global.name] = value
                    progressed = true
                    continue
                }
                if global.isParameter, let value = supplied[global.name] {
                    bound[global.name] = try DeclaredType.convert(
                        value, global.declaredType, name: global.name,
                        at: .suppliedParameter, functions: stylesheet.functionSpace)
                    progressed = true
                    continue
                }
                if global.isRequired {
                    throw XDMError(.XTDE0700,
                                   "required parameter $\(global.name) was not supplied")
                }
                let focus = makeFocus(node: node, position: 1, size: 1, variables: bound)
                do {
                    bound[global.name] = try DeclaredType.convert(
                        try value(of: global.select, body: global.body, focus, &output,
                                  asSequence: global.yieldsSequence),
                        global.declaredType, name: global.name,
                        at: global.isParameter
                            ? .forDefault(select: global.select, body: global.body, global: true)
                            : .variable,
                        functions: stylesheet.functionSpace)
                    progressed = true
                } catch let error as XDMError where error.code == .XPST0008 {
                    // Waiting on a global not yet bound. Any OTHER
                    // error is the global's own and is raised now — a
                    // catch-all here would turn a real failure into a
                    // spurious circularity report.
                    deferred.append(global)
                }
            }
            if !progressed {
                throw XDMError(.XTDE0640,
                               "circular definition among global variables: "
                                   + deferred.map(\.name).sorted().joined(separator: ", "))
            }
            pending = deferred
        }
        return bound
    }

    /// A fresh focus, with the host seams stamped on it.
    ///
    /// Every focus the transformer makes from scratch comes through
    /// here. Derived focuses (`var scope = focus`) inherit the seams
    /// by copying, so there is one place that can forget to install
    /// them rather than five.
    func makeFocus(node: any XDMNode, position: Int, size: Int,
                   variables: [String: XDMSequence]) -> Focus {
        makeFocus(item: .node(node), position: position, size: size, variables: variables)
    }

    func makeFocus(item: Item, position: Int, size: Int,
                   variables: [String: XDMSequence]) -> Focus {
        var focus = Focus(item: item, position: position, size: size,
                          variables: variables)
        focus.functions = stylesheet.functionSpace
        focus.decimalFormats = stylesheet.decimalFormats
        focus.staticBaseURI = runStaticBaseURI
        focus.staticNamespaces = stylesheet.staticNamespaces
        focus.currentDateTime = executionDateTime
        if let documents {
            let cache = loaded
            let stripper = self
            focus.documentLookup = { uri in
                try cache.document(at: uri, load: documents,
                                   prepare: { stripper.strippedSource($0) ?? $0 })
            }
        }
        focus.textResources = textResources
        focus.unicode = unicode
        focus.regexCache = regexCache
        focus.nodeArena = nodeArena
        focus.outputState = outputState
        // Stylesheet functions. `engine` is a copy with the globals
        // already bound — a function body sees globals and its own
        // parameters, and nothing of the call site, which is what
        // makes it a function rather than a template.
        let engine = self
        focus.stylesheetFunctions = { id, arguments in
            try engine.callStylesheetFunction(id, arguments)
        }
        let store = accumulatorStore
        let namespaces = stylesheet.staticNamespaces
        focus.accumulatorLookup = { name, after, node in
            try store.value(of: try StylesheetCompiler.expandName(name, namespaces: namespaces),
                            after: after, at: node, engine: engine)
        }
        let index = keyIndex
        let keyEnvironment = Self.keyEnvironment(from: focus, globals: globals, index: index)
        // A key with content: its body at the node, outside any template,
        // seeing the globals — the same scope keyEnvironment gives `use`.
        // Installed by every focus, so the latest globals are the ones
        // seen, and cleared when the run ends (traverse): the closure
        // holds a copy of the engine, which holds the index.
        if stylesheet.keys.contains(where: { $0.use == nil }) {
            index.evaluateBody = { body, node in
                let keyFocus = engine.makeFocus(node: node, position: 1, size: 1,
                                                variables: engine.globals)
                var items = ResultBuilder.sequence()
                try engine.run(body, keyFocus, &items)
                return items.finishSequence()
            }
        }
        focus.keyLookup = { name, values, from in
            try index.lookup(name, values, from: from, keyEnvironment)
        }
        return focus
    }

    /// The environment a key's `match` and `use` are evaluated in — the
    /// one place it is made.
    ///
    /// It is the FOCUS's environment, every run seam already stamped
    /// (the function space and the stylesheet-function call, documents,
    /// decimal formats, the execution date-time), with the GLOBALS for
    /// variables: a key is evaluated outside any template, so there are
    /// no local variables for it to see. Built field by field from
    /// nothing, as it was, it lacked the function space: a key whose
    /// match or use called an xsl:function resolved the call at compile
    /// time and then trapped at run time on an id the built-ins do not
    /// have.
    ///
    /// It can resolve keys ITSELF. Not for recursive keys — which are an
    /// error — but so that every pattern in a run is evaluated in an
    /// environment of the same shape. A pattern tested once where fn:key
    /// works and once where it does not is a pattern with two answers,
    /// and the memo in Pattern.PatternMemo would keep whichever came first.
    static func keyEnvironment(from focus: Focus, globals: [String: XDMSequence],
                               index: KeyIndex) -> XPathEnvironment {
        var environment = focus.environment
        environment.variables = globals
        environment.keyLookup = nil
        let inner = environment
        environment.keyLookup = { [weak index] name, values, from in
            guard let index else { return [] }
            return try index.lookup(name, values, from: from, inner)
        }
        return environment
    }

    // MARK: - Dispatch

    func applyTemplates(to nodes: [any XDMNode], mode: String?,
                        variables: [String: XDMSequence],
                        supplied: [String: XDMSequence] = [:],
                        tunnel: [String: XDMSequence] = [:],
                        _ output: inout ResultBuilder) throws {
        try applyTemplates(to: nodes.map { Item.node($0) }, mode: mode, variables: variables,
                           supplied: supplied, tunnel: tunnel, &output)
    }

    /// Over ITEMS (XSLT 3.0 §6.3): "the input sequence may contain nodes,
    /// atomic values, or function items". An atomic or a map is matched by
    /// predicate patterns and otherwise takes its mode's built-in rule; it
    /// used to be filtered out of the selection, which is the wrong answer
    /// with no error that xsl:for-each once gave for `1 to 4`.
    func applyTemplates(to items: XDMSequence, mode: String?,
                        variables: [String: XDMSequence],
                        supplied: [String: XDMSequence] = [:],
                        tunnel: [String: XDMSequence] = [:],
                        _ output: inout ResultBuilder) throws {
        for (index, item) in items.enumerated() {
            var focus = makeFocus(item: item, position: index + 1, size: items.count,
                                  variables: variables)
            focus.tunnelParameters = tunnel
            if let template = stylesheet.matchingTemplate(for: item, mode: mode,
                                                          focus.environment, memo: patternMemo) {
                // §6.6.1 on-multiple-match="fail": the recovery use-last
                // takes (the winner above); fail refuses the conflict.
                if stylesheet.modes[mode ?? ""]?.onMultipleMatch == .fail,
                   stylesheet.hasConflictingMatches(for: item, mode: mode,
                                                    focus.environment, memo: patternMemo) {
                    throw XDMError(ErrorCode("XTDE0540"),
                                   "xsl:mode on-multiple-match=\"fail\": more than one template "
                                   + "rule matches \(describe(item)) in mode \(mode ?? "#unnamed")")
                }
                // A template's own xsl:param defaults are evaluated in
                // the callee's focus; a parameter the caller did not
                // supply takes its default.
                var scope = try ContextItemDeclaration.admit(template, focus)
                scope.variables = try bindParameters(template.parameters, supplied: supplied,
                                                     scope, &output)
                scope.currentTemplate = template
                scope.makeCurrent(item)
                scope.matchedItem = item
                scope.mode = mode
                try limits.enter()
                defer { limits.leave() }
                try run(template.body, scope, &output)
            } else {
                try builtInRule(for: focus, item: item, mode: mode, &output)
            }
        }
    }

    /// The built-in rule for ITEM: a node's own (below), or §6.7's rule
    /// for an atomic value, a function item or an array, by the mode's
    /// on-no-match.
    func builtInRule(for focus: Focus, item: Item, mode: String?,
                     _ output: inout ResultBuilder) throws {
        if case .node(let node) = item {
            try builtInRule(for: focus, node: node, mode: mode, &output)
            return
        }
        let onNoMatch = stylesheet.modes[mode ?? ""]?.onNoMatch
        // An ARRAY's rule is apply-templates to its members (`?*`) in
        // every family but deep-skip, deep-copy and shallow-copy
        // (§6.7.1, §6.7.5, §6.7.6) — and fail, which fails first.
        if case .array(let array) = item,
           onNoMatch == nil || onNoMatch == .textOnlyCopy || onNoMatch == .shallowSkip {
            try applyTemplates(to: array.members.flatMap { $0 }, mode: mode,
                               variables: focus.variables, tunnel: focus.tunnelParameters,
                               &output)
            return
        }
        switch onNoMatch {
        case nil, .textOnlyCopy?:
            // §6.7.1: an atomic value becomes a text node of its string
            // value; a function item (a map included) yields nothing.
            if case .atomic(let atom) = item {
                output.appendText(item.stringValue, retaining: atom)
            }
        case .shallowSkip?, .deepSkip?:
            break
        case .shallowCopy?, .deepCopy?:
            // §6.7.2 / §6.7.3: xsl:copy and xsl:copy-of both return a
            // non-node item as it is.
            try append([item], "xsl:mode on-no-match", &output)
        case .fail?:
            throw XDMError(.XTDE0555,
                           "xsl:mode on-no-match=\"fail\": no template rule matches "
                           + "\(describe(item)) in mode \(mode ?? "#unnamed")")
        }
    }

    /// The built-in template rules (§6.7).
    ///
    /// Not merely a fallback: they are why a stylesheet can be short.
    /// Without them, selecting an element with no rule of its own
    /// would end the recursion, and a stylesheet would have to
    /// enumerate every element type in its input to reach any of them.
    func builtInRule(for focus: Focus, node: any XDMNode, mode: String?,
                     _ output: inout ResultBuilder) throws {
        // Every built-in rule keeps the CURRENT MODE — that is what
        // makes `apply-templates mode="m"` reach mode-m templates
        // several levels down without a rule at every level — and the
        // TUNNEL, which passes through a node with no rule of its own
        // exactly as it passes through one that has.
        func apply(_ nodes: [any XDMNode]) throws {
            try applyTemplates(to: nodes, mode: mode, variables: focus.variables,
                               tunnel: focus.tunnelParameters, &output)
        }
        // XSLT 3.0 §6.7: the mode's on-no-match chooses the family. The
        // absent attribute is the XSLT 2.0 rule this transformer always
        // had, which the REC calls text-only-copy.
        switch stylesheet.modes[mode ?? ""]?.onNoMatch {
        case nil, .textOnlyCopy?:
            switch node.nodeKind {
            case .document, .element: try apply(node.children)
            case .text, .attribute: output.appendText(node.stringValue)
            case .comment, .processingInstruction, .namespace: break
            }
        case .shallowSkip?:
            // §6.7.5: attributes FIRST, then children; every other kind
            // of node produces nothing.
            switch node.nodeKind {
            case .element: try apply(node.attributes); try apply(node.children)
            case .document: try apply(node.children)
            default: break
            }
        case .deepSkip?:
            // §6.7.4: nothing, and no recursion — except the document
            // node, whose rule is apply-templates to its children.
            if node.nodeKind == .document { try apply(node.children) }
        case .shallowCopy?:
            // §6.7.2: a shallow copy of the node, its attributes and
            // children processed in the current mode as the content.
            switch node.nodeKind {
            case .element:
                output.startElement(node.nodeName ?? QName(localName: ""))
                output.copyNamespaces(of: node)
                try apply(node.attributes)
                try apply(node.children)
                output.endElement()
            case .document: try apply(node.children)
            case .attribute:
                output.addAttribute(node.nodeName ?? QName(localName: ""), node.stringValue)
            case .text: output.appendText(node.stringValue)
            case .comment: output.appendComment(node.stringValue)
            case .processingInstruction, .namespace: output.appendCopyOf(node)
            }
        case .deepCopy?:
            // §6.7.3: the node copied whole — attributes, descendants
            // and all — which is xsl:copy-of's shape.
            try append([.node(node)], "xsl:mode on-no-match=\"deep-copy\"", &output)
        case .fail?:
            throw XDMError(.XTDE0555,
                           "xsl:mode on-no-match=\"fail\": no template rule matches "
                           + "\(describe(node)) in mode \(mode ?? "#unnamed")")
        }
    }

    /// A node for an error message: its kind and, for an element or
    /// attribute, its name.
    private func describe(_ node: any XDMNode) -> String {
        if let name = node.nodeName, node.nodeKind == .element || node.nodeKind == .attribute {
            return "\(node.nodeKind == .attribute ? "@" : "")\(name.localName)"
        }
        return "\(node.nodeKind)"
    }

    private func describe(_ item: Item) -> String {
        switch item {
        case .node(let node): return describe(node)
        case .atomic(let atom): return "the atomic value \(Item.atomic(atom).stringValue.prefix(40).debugDescription)"
        case .map: return "a map"
        case .array: return "an array"
        case .function: return "a function item"
        case .jnode: return "a JNode"
        }
    }

    /// xsl:apply-templates/@mode at run time: `#current` is the mode
    /// the current rule was reached in, `#default` the stylesheet's
    /// default mode (nil, the unnamed mode, when none is declared).
    func resolveMode(_ requested: String?, _ focus: Focus) -> String? {
        switch requested {
        case "#current"?: return focus.mode
        case "#default"?: return stylesheet.defaultMode
        default: return requested
        }
    }

    /// One pass over ROOT in document order (XSLT 3.0 §18.2.3): every
    /// node visited twice, the LAST declared rule of the visit's phase
    /// that matches moving the running value, and the value after each
    /// visit recorded for the node in WALK's before- or after-table.
    /// The initial value is evaluated once with the document as its
    /// focus; a rule sees its node as the focus, the globals, and
    /// `$value`; both are converted to the declared `as` type by the
    /// function conversion rules, a failure being XPTY0004 (CL
    /// `accumulator-rule-value`: the REC names no XTTE code here).
    /// Attribute and namespace nodes are not visited.
    func runAccumulatorWalk(_ declaration: Stylesheet.Accumulator,
                            over root: any XDMNode,
                            into walk: AccumulatorStore.Walk) throws {
        var output = ResultBuilder(root: TreeNode(kind: .document))
        let documentFocus = makeFocus(node: root, position: 1, size: 1, variables: globals)
        func converted(_ value: XDMSequence) throws -> XDMSequence {
            guard let type = declaration.type else { return value }
            return try Coercion.convert(value, to: type,
                                        function: QName(localName: "xsl:accumulator " + declaration.name),
                                        position: 0, in: stylesheet.functionSpace)
        }
        var value = try converted(try XPathEvaluator.eval(declaration.initialValue,
                                                          documentFocus.environment))
        func step(_ node: any XDMNode, end: Bool) throws {
            var winner: Stylesheet.Accumulator.Rule?
            for rule in declaration.rules
            where rule.end == end && rule.pattern.matches(node, documentFocus.environment,
                                                          memo: patternMemo) {
                winner = rule
            }
            if let rule = winner {
                var focus = makeFocus(node: node, position: 1, size: 1, variables: globals)
                focus.variables["value"] = value
                value = try converted(try self.value(of: rule.select, body: rule.body,
                                                     focus, &output, asSequence: true))
            }
            if end { walk.after[ObjectIdentifier(node)] = value }
            else { walk.before[ObjectIdentifier(node)] = value }
        }
        func visit(_ node: any XDMNode) throws {
            try step(node, end: false)
            for child in node.children { try visit(child) }
            try step(node, end: true)
        }
        try visit(root)
    }

    // MARK: - Instructions

    func run(_ body: [Instruction], _ focus: Focus,
             _ output: inout ResultBuilder) throws {
        // A local copy, because xsl:variable binds for the FOLLOWING
        // SIBLINGS in this sequence constructor and for nothing
        // outside it. Threading the focus through the loop is what
        // gives the binding a position rather than a scope-wide effect.
        var scope = focus
        for instruction in body {
            if case .variable(let name, let select, let variableBody, let yieldsSequence,
                              let type) = instruction {
                scope.variables[name] = try DeclaredType.variable(
                    try value(of: select, body: variableBody, scope, &output,
                              asSequence: yieldsSequence),
                    type, name: name, functions: stylesheet.functionSpace)
                continue
            }
            try run(instruction, scope, &output)
        }
    }

    func run(_ instruction: Instruction, _ focus: Focus,
             _ output: inout ResultBuilder) throws {
        switch instruction {
        case .variable:
            // Handled by run(_:_:_:) above, which owns the scope. A
            // variable reached here would bind nothing and silently
            // vanish, so it is a programming error, not a no-op.
            preconditionFailure("xsl:variable must be run through its sequence constructor")

        case .text(let string):
            output.appendText(string)

        case .textValueTemplate(let template):
            output.appendText(try evaluate(template, focus))

        case .disableOutputEscaping(let inner):
            // §26.2: the text xsl:text or xsl:value-of writes, marked so
            // the serializer writes it unescaped
            var text = ResultBuilder.sequence()
            try run([inner], focus, &text)
            output.appendText(text.finishSequence().map(\.stringValue).joined(),
                              disableOutputEscaping: true)

        case .constructed(let base, let inner):
            // the literal result element INNER, its element given BASE
            var scope = self
            scope.constructedBase = base
            try scope.run(inner, focus, &output)

        case .literalElement(let name, let attributes, let namespaces, let inheritNamespaces,
                             let body):
            let constructedBase = self.constructedBase
            // the base is this element's alone, not its descendants'
            var engine = self
            engine.constructedBase = nil
            // §11.1.2: an ALIASED namespace is substituted as the
            // element is written, not as it is compiled — the aliases
            // are a stylesheet-wide declaration and may be declared
            // after the element that uses them.
            output.startElement(aliased(name))
            if let base = constructedBase { output.setConstructedBase(base) }
            // CLOSED ON UNWIND, not merely at the end: xsl:try makes
            // a throw out of the body observable, and an element left
            // open then SWALLOWS the catch clause's output. Measured
            // against the oracle, which pops in an unwind-protect:
            // CL answers <o><bad/><ok/></o>, this side answered
            // <o><bad><ok/></bad></o> until the defer.
            defer { output.endElement() }
            for (prefix, uri) in namespaces where stylesheet.namespaceAliases[uri] == nil {
                output.declareNamespace(prefix, uri)
            }
            if !inheritNamespaces { output.refuseNamespaceInheritance() }
            // §10.2: attribute SETS first, then the element's own —
            // so an attribute written on the element overrides the set
            // rather than the other way round. The set instruction
            // sits at the head of the body, so it is taken out and run
            // before the attributes rather than with the rest.
            var rest = body
            while case .useAttributeSets? = rest.first {
                try engine.run(rest.removeFirst(), focus, &output)
            }
            for attribute in attributes {
                output.addAttribute(attribute.name,
                                    try engine.evaluate(attribute.value, focus))
            }
            try engine.run(rest, focus, &output)

        case .valueOf(let select, let body, let separator):
            guard let select else {
                // No @select: the CONTENT is the value (3.0). Its
                // string value, not its nodes — xsl:value-of always
                // produces text.
                output.appendText(try stringValue(of: body, focus, output))
                return
            }
            let value = try XPathEvaluator.eval(select, focus.environment)
            // A space is only the DEFAULT separator for a multi-item
            // selection (in 1.0 this was the first item's string value;
            // the difference is measured — the oracle answers "alpha
            // beta" here, not "alpha"). `@separator` replaces it, and
            // is itself an attribute value template.
            let join = try separator.map { try evaluate($0, focus) } ?? " "
            // A SINGLE atomic keeps its type in the piece table —
            // cache mode: the value wrote the lexical form, so a later
            // cast to the same type may answer from the value with
            // identical semantics and no parse.
            if value.count == 1, case .atomic(let atom) = value[0] {
                output.appendText(Item.atomic(atom).stringValue, retaining: atom)
            } else {
                output.appendText(Self.simpleContentString(value, separator: join))
            }

        case .forEach(let select, let sortKeys, let body):
            // Over ITEMS. `select="1 to 4"` selects four integers, and
            // filtering the selection down to nodes made that loop run
            // zero times — a wrong answer with no error, which is the
            // failure mode this project treats as worst.
            let selected = try XPathEvaluator.eval(select, focus.environment)
            let ordered = try sortItems(selected, by: sortKeys, focus)
            for (index, item) in ordered.enumerated() {
                // DERIVED from the enclosing focus, not built fresh: a
                // new Focus loses the host seams stamped by makeFocus,
                // and `fn:key` inside an xsl:for-each answered "not in
                // XSLT" until this was a copy.
                var scope = focus
                scope.item = item
                scope.position = index + 1
                scope.size = ordered.count
                // xsl:for-each changes the CURRENT NODE as well as the
                // context item (XSLT 3.0 §7.1). The two differ inside
                // PREDICATES — where `.` moves and current() does not —
                // and not across an instruction that iterates.
                scope.makeCurrent(item)
                try run(body, scope, &output)
            }

        case .performSort(let select, let sortKeys, let body):
            let input: XDMSequence
            if let select {
                input = try XPathEvaluator.eval(select, focus.environment)
            } else {
                var items = ResultBuilder.sequence()
                try run(body, focus, &items)
                input = items.finishSequence()
            }
            try append(try sortItems(input, by: sortKeys, focus), "xsl:perform-sort", &output)

        case .applyTemplates(let select, let mode, let sortKeys, let parameters):
            let items: XDMSequence
            if let select {
                // ITEMS, not nodes (XSLT 3.0 §6.3): an atomic value or a
                // map selected here is processed like a node.
                items = try XPathEvaluator.eval(select, focus.environment)
            } else {
                // No select: the CHILDREN of the context node. Not a
                // fixed path — it follows the context wherever the
                // dispatch has moved it. §6.3: with no select, a context
                // item that is not a node is XTTE0510 (and none at all,
                // XPDY0002, as `child::node()` would raise).
                if focus.isAbsent {
                    throw XDMError(.XPDY0002,
                                   "xsl:apply-templates with no @select and an absent focus")
                }
                guard let contextNode = focus.node else {
                    throw XDMError(.XTTE0510,
                                   "xsl:apply-templates with no @select requires a node context")
                }
                items = contextNode.children.map { Item.node($0) }
            }
            let (supplied, tunnelled) = try evaluateArguments(parameters, focus, &output)
            // The tunnel carries on: what arrived here plus what this
            // call adds, so a parameter set three templates up is
            // still there for one that declares it here.
            var tunnel = focus.tunnelParameters
            tunnel.merge(tunnelled) { _, new in new }
            try applyTemplates(to: try sortItems(items, by: sortKeys, focus),
                               mode: resolveMode(mode, focus),
                               variables: focus.variables,
                               supplied: supplied, tunnel: tunnel, &output)

        case .ifThen(let test, let body):
            if try XPathEvaluator.eval(test, focus.environment).effectiveBooleanValue() {
                try run(body, focus, &output)
            }

        case .assert(let test, let select, let body, let errorCode, let namespaces):
            guard !(try XPathEvaluator.eval(test, focus.environment).effectiveBooleanValue()) else { return }
            let message = try select.map {
                try XPathEvaluator.eval($0, focus.environment).atomized().map { Item.atomic($0).stringValue }
                    .joined(separator: " ")
            } ?? stringValue(of: body, focus, output)
            var code = ErrorCode("XTMM9001")
            if let errorCode {
                let lexical = try evaluate(errorCode, focus)
                guard let expanded = try? StylesheetCompiler.expandName(lexical, namespaces: namespaces) else {
                    throw XDMError(ErrorCode("XTDE0030"), "xsl:assert/@error-code \"\(lexical)\" is not an EQName")
                }
                if expanded.hasPrefix("Q{"), let close = expanded.firstIndex(of: "}") {
                    let uri = String(expanded[expanded.index(expanded.startIndex, offsetBy: 2)..<close])
                    let local = String(expanded[expanded.index(after: close)...])
                    let prefix = lexical.contains(":") && !lexical.hasPrefix("Q{")
                        ? String(lexical.prefix { $0 != ":" }) : ""
                    code = ErrorCode(namespaceURI: uri, localName: local, prefix: prefix)
                } else {
                    code = ErrorCode(namespaceURI: "", localName: expanded, prefix: "")
                }
            }
            throw XDMError(code, message)

        case .choose(let whens, let otherwise):
            for when in whens {
                if try XPathEvaluator.eval(when.test, focus.environment)
                    .effectiveBooleanValue() {
                    try run(when.body, focus, &output)
                    return
                }
            }
            try run(otherwise, focus, &output)

        case .copyOf(let select, let copyNamespaces):
            try append(try XPathEvaluator.eval(select, focus.environment),
                       "xsl:copy-of", &output, preservingNamespaces: copyNamespaces)

        case .copy(let select, let body, let copyNamespaces, let inheritNamespaces):
            // §11.9.1: @select names the item to copy, and it becomes
            // the focus for the body; nothing selected copies nothing,
            // and more than one item is XTTE3180.
            var focus = focus
            if let select {
                let selected = try XPathEvaluator.eval(select, focus.environment)
                guard let item = selected.first else { return }
                guard selected.count == 1 else {
                    throw XDMError(.XTTE3180, "xsl:copy/@select selected \(selected.count) items")
                }
                focus.item = item
                focus.position = 1
                focus.size = 1
            }
            // SHALLOW. Attributes and children of the original are not
            // copied — the body supplies the content, and that is what
            // makes the identity template recursive rather than a
            // one-shot deep copy.
            guard let node = focus.node else {
                // §11.9.1: "When the context item is an atomic value or
                // function item, the xsl:copy instruction returns this
                // value" — the ITEM, as xsl:sequence would, so a typed
                // variable receives an integer and tree content a
                // space-separated atomic. The body is not evaluated —
                // there is nothing for it to be the content OF.
                try append([focus.item], "xsl:copy", &output)
                return
            }
            switch node.nodeKind {
            case .element:
                output.startElement(node.nodeName ?? QName(localName: ""))
                defer { output.endElement() }   // see the literal-element note
                // §11.9.2: a copied element carries its NAMESPACE
                // NODES. Without this the result declares each
                // namespace at every element that happens to need it
                // rather than once at the top — 4,683 copies of
                // `xmlns:w14` in one real document, against Saxon's
                // handful, for trees that are otherwise identical.
                output.copyNamespaces(of: node, preserving: copyNamespaces)
                if !inheritNamespaces { output.refuseNamespaceInheritance() }
                try run(body, focus, &output)
            case .document:
                // A copied document node is not wrapped in anything —
                // there is already a document being built, and nesting
                // one inside it is not a tree the data model has.
                try run(body, focus, &output)
            case .attribute:
                output.addAttribute(node.nodeName ?? QName(localName: ""), node.stringValue)
            case .text:
                output.appendText(node.stringValue)
            case .comment:
                output.appendComment(node.stringValue)
            case .processingInstruction, .namespace:
                output.appendCopyOf(node)
            }

        case .sequence(let select):
            try append(try XPathEvaluator.eval(select, focus.environment),
                       "xsl:sequence", &output)

        case .tryCatch(let body, let catches, let rollbackOutput):
            do {
                if rollbackOutput {
                    // built apart, as a sequence, and added only when the
                    // body completes: a caught error leaves nothing of it
                    var buffered = ResultBuilder.sequence()
                    try run(body, focus, &buffered)
                    try append(buffered.finishSequence(), "xsl:try", &output)
                } else {
                    try run(body, focus, &output)
                }
            } catch let error {
                // IterationSignal-class control flow is not a dynamic
                // error and must pass through — xsl:break inside an
                // xsl:try inside an xsl:iterate breaks the iterate,
                // it does not get caught here. Same for the
                // recursion limit, which is the engine saying stop.
                if error is IterationSignal { throw error }
                if case XSLTError.recursionLimit = error { throw error }
                let code = Self.errorCode(of: error)
                guard let clause = catches.first(where: { clause in
                    clause.errors.contains { $0.matches(code) }
                }) else { throw error }
                var caught = focus
                // §8.3: the catch body sees $err:*, and "err:code" is
                // "the error code", an xs:QName — local-name-from-QName
                // works on it, and its string value keeps the prefixed
                // spelling (`err:XTDE0640`) the CL engine binds.
                caught.variables["err:code"] = [.atomic(.qName(code.qName))]
                caught.variables["err:description"] =
                    [.atomic(.string(Self.errorDescription(error)))]
                caught.variables["err:value"] = []
                // module, line-number, column-number and additional: this
                // processor keeps no source locations, and §8.3 lets each
                // be empty (the CL engine's are, for an XPath error)
                for name in ["err:module", "err:line-number", "err:column-number", "err:additional"] {
                    caught.variables[name] = []
                }
                try run(clause.body, caught, &output)
            }

        case .forEachGroup(let select, let grouping, let sortKeys, let body):
            let population = try XPathEvaluator.eval(select, focus.environment)
            var groups = try makeGroups(population, grouping, focus)
            let count = groups.count
            groups = try sorted(groups, by: sortKeys, in: focus) { group, index in
                self.groupFocus(group, index: index, of: count, in: focus)
            }
            for (index, group) in groups.enumerated() {
                try run(body, groupFocus(group, index: index, of: groups.count, in: focus),
                        &output)
            }

        case .merge(let merge):
            try runMerge(merge, focus, &output)

        case .evaluate(let instruction):
            try append(try evaluate(instruction, focus, &output), "xsl:evaluate", &output)

        case .analyzeString(let select, let pattern, let flags, let matching, let nonMatching):
            let input = try XPathEvaluator.eval(select, focus.environment)
                .map(\.stringValue).joined()
            let compiled = try XPathRegex.compile(
                pattern: try evaluate(pattern, focus),
                flags: try XPathRegex.Flags(parsing: flags.map { try evaluate($0, focus) }),
                unicode: focus.unicode, cache: focus.regexCache)
            if compiled.matchesEmptyString {
                // XSLT 3.0 §17.1 raises here rather than looping: a pattern that
                // matches "" would match at every position forever.
                throw XDMError(.FORX0003,
                               "xsl:analyze-string regex matches a zero-length string")
            }
            let pieces = try compiled.analyze(input)
            for (index, piece) in pieces.enumerated() {
                // XSLT 3.0 §17.1: the context item INSIDE either branch is the
                // substring itself, as an xs:string — not the node the
                // instruction was reached with. Without this, `.` in a
                // matching-substring body was the source node and every
                // branch emitted its string value instead of the match.
                var scope = focus
                scope.item = .atomic(.string(piece.text))
                scope.position = index + 1
                scope.size = pieces.count
                scope.regexGroups = piece.groups
                if piece.matched {
                    try run(matching, scope, &output)
                } else {
                    try run(nonMatching, scope, &output)
                }
            }

        case .applyImports(let parameters), .nextMatch(let parameters):
            let importsOnly: Bool
            if case .applyImports = instruction { importsOnly = true } else { importsOnly = false }
            guard let current = focus.currentTemplate, let matched = focus.matchedItem else {
                throw XDMError(.XTDE0560,
                               "xsl:next-match with no current template rule")
            }
            var scope = focus
            let (supplied, tunnelled) = try evaluateArguments(parameters, focus, &output)
            scope.tunnelParameters.merge(tunnelled) { _, new in new }
            if let next = stylesheet.matchingTemplate(for: matched, mode: focus.mode,
                                                      focus.environment, below: current,
                                                      lowerPrecedenceOnly: importsOnly,
                                                      memo: patternMemo) {
                scope = try ContextItemDeclaration.admit(next, scope)
                scope.variables = try bindParameters(next.parameters, supplied: supplied,
                                                     scope, &output)
                scope.currentTemplate = next
                try run(next.body, scope, &output)
            } else {
                // Nothing left: the BUILT-IN rule, which is what would
                // have run had no template matched at all. Falling
                // through to nothing instead would make next-match on
                // the last rule silently swallow the node's content.
                try builtInRule(for: focus, item: matched, mode: focus.mode, &output)
            }

        case .processingInstruction(let name, let select, let body):
            // §11.6: "If the result of evaluating the content ... contains
            // the string ?>, this string is modified by inserting a space
            // between the ? and > characters."
            output.appendProcessingInstruction(
                try evaluate(name, focus),
                try simpleContent(select, body, focus, output)
                    .replacingOccurrences(of: "?>", with: "? >"))

        case .number(let value, let select, let level, let count, let from,
                     let format, let groupingSeparator, let groupingSize, let options):
            var numbers = try numbering(value: value, select: select, level: level,
                                        count: count, from: from, focus)
            // §12.3 start-at: "a sequence of integers ... the first number
            // is offset by start-at[1]-1, the second by start-at[2]-1, and
            // so on; if there are more numbers than integers, the last
            // integer is used for the rest" (XTDE0030 for one that is not
            // an integer)
            if let startAt = try options.startAt.map({ try evaluate($0, focus) }) {
                let offsets = try startAt.split(whereSeparator: \.isWhitespace).map { token -> Int in
                    guard let n = Int(token) else {
                        throw XDMError(.XTDE0030, "xsl:number start-at \"\(startAt)\" is not a list of integers")
                    }
                    return n
                }
                if let last = offsets.last {
                    numbers = numbers.enumerated().map { index, number in
                        number + (index < offsets.count ? offsets[index] : last) - 1
                    }
                }
            }
            let rendered = NumberFormat.parse(
                try format.map { try evaluate($0, focus) } ?? "1")
            let separator = try groupingSeparator.map { try evaluate($0, focus) }?.first
            let size = Int(try groupingSize.map { try evaluate($0, focus) } ?? "") ?? 0
            let language = NumberingLanguages.named(
                try options.lang.map { try evaluate($0, focus) }).language
            let ordinal = try options.ordinal.map { try evaluate($0, focus) }
                .map { !["", "no", "false", "0"].contains($0.trimmingCharacters(in: .whitespaces)) } ?? false
            output.appendText(rendered.render(numbers,
                                              groupingSeparator: separator,
                                              groupingSize: size,
                                              language: language, ordinal: ordinal))

        case .useAttributeSets(let names):
            for name in names {
                guard let set = stylesheet.attributeSets[name] else {
                    throw XSLTError.noSuchTemplate("attribute set \(name)")
                }
                try run(set, focus, &output)
            }

        case .resultDocument(let instruction):
            // A SEPARATE tree with its own builder: the instruction's
            // content must not reach the document in progress, and
            // sharing the builder is exactly how it would.
            let target = try instruction.href.map { try evaluate($0, focus) } ?? ""
            let uri = outputURI(target)
            let (method, serialization) = try resultSerialization(instruction, focus)
            try loaded.noteWritten(uri)
            let slot = try collector.reserve(href: target, uri: uri,
                                             isPrincipal: uri == (baseOutputURI ?? ""),
                                             method: method, serialization: serialization)
            var secondary = output.freshFragment()
            // §25.3.1: within it, the href resolved against the base output
            // URI is the current output URI
            let saved = outputState.current
            if instruction.href != nil { outputState.current = uri }
            defer { outputState.current = saved }
            try run(instruction.body, focus, &secondary)
            collector.complete(slot, with: secondary.finishFragment())

        case .sourceDocument(let href, let baseURI, let useAccumulators, let body):
            let document = try loadSourceDocument(try evaluate(href, focus), base: baseURI)
            let applicable: AccumulatorStore.Applicable
            switch useAccumulators {
            case .all, .unspecified: applicable = .all
            case .named(let names): applicable = .named(Set(names))
            }
            accumulatorStore.noteInitialTree(document.root, applicable: applicable)
            // The document node is the context item, position and size
            // one. There is no current template rule inside the
            // instruction (the CL clears it the same way), so
            // xsl:next-match or xsl:apply-imports there is XTDE0560.
            var scope = focus
            scope.item = .node(document)
            scope.position = 1
            scope.size = 1
            scope.makeCurrent(.node(document))
            scope.currentTemplate = nil
            try run(body, scope, &output)

        case .iterate(let select, let parameters, let body, let onCompletion):
            let items = try XPathEvaluator.eval(select, focus.environment)
            // The parameters' DEFAULTS are evaluated once, before the
            // first item, in the focus the instruction was reached in
            // — they are the loop's initial state, not per-item
            // bindings.
            var carried = try bindParameters(parameters, supplied: [:], focus, &output)
            var completed = true
            for (index, item) in items.enumerated() {
                var scope = focus
                scope.item = item
                scope.position = index + 1
                scope.size = items.count
                scope.makeCurrent(item)
                scope.variables = focus.variables.merging(carried) { _, new in new }
                do {
                    try run(body, scope, &output)
                } catch let signal as IterationSignal {
                    switch signal {
                    case .next(let updated):
                        // Only the parameters this round supplied
                        // change; the rest carry unchanged, which is
                        // what makes a partial update readable. Each is
                        // SUPPLIED to the loop's xsl:param, and meets
                        // its `as` there.
                        for parameter in parameters {
                            guard let value = updated[parameter.name] else { continue }
                            carried[parameter.name] = try DeclaredType.convert(
                                value, parameter.declaredType, name: parameter.name,
                                at: .suppliedParameter, functions: stylesheet.functionSpace)
                        }
                        carried.merge(updated) { old, _ in old }
                    case .stop:
                        completed = false
                    }
                    if case .stop = signal { break }
                }
            }
            // on-completion runs only if the loop RAN OUT — a break is
            // the other way to leave, and running both would make
            // xsl:break mean "and also finish".
            //
            // With the parameters as the LAST iteration left them:
            // reporting a running total after the loop is the reason
            // the clause exists, and `focus` alone does not have them.
            if completed {
                var scope = focus
                scope.variables = focus.variables.merging(carried) { _, new in new }
                try run(onCompletion, scope, &output)
            }

        case .nextIteration(let parameters):
            var updated: [String: XDMSequence] = [:]
            for parameter in parameters {
                updated[parameter.name] = try withParamValue(parameter, focus, &output)
            }
            throw IterationSignal.next(updated)

        case .breakIteration(let body):
            // Content FIRST: xsl:break may produce output, and it
            // belongs to the document being built, not to nothing.
            try run(body, focus, &output)
            throw IterationSignal.stop

        case .namespaceNode(let nameTemplate, let select, let body):
            let prefix = try evaluate(nameTemplate, focus)
            let uri = try select.map {
                try XPathEvaluator.eval($0, focus.environment).map(\.stringValue).joined()
            } ?? (try stringValue(of: body, focus, output))
            output.declareNamespace(prefix, uri)

        case .sequenceBody(let body):
            // The constructor writes straight into the result — which
            // is what a sequence constructor's items DO when the
            // destination is a tree. No fragment, no copy: interposing
            // one would deep-copy every node for no observable reason.
            try run(body, focus, &output)

        case .conditionalContent(let body):
            try runConditionalContent(body, focus, &output)

        case .onEmpty, .onNonEmpty:
            // ConditionalContent.wrap puts every one inside the
            // `.conditionalContent` that decides whether it runs.
            preconditionFailure("xsl:on-empty / xsl:on-non-empty outside its sequence constructor")

        case .wherePopulated(let body):
            try runWherePopulated(body, focus, &output)

        case .map(let body):
            var items = ResultBuilder.sequence()
            try run(body, focus, &items)
            let maps = try items.finishSequence().map { item -> XDMMap in
                guard case .map(let map) = item else {
                    throw XDMError(.XTTE3375,
                        "the content of xsl:map must be a sequence of maps, not \(item)")
                }
                return map
            }
            let merged: XDMMap
            do {
                merged = try XDMMap.merge(maps, policy: .reject)
            } catch let error as XDMError where error.code == .FOJS0003 {
                // "(other than the choice of error code)": the instruction's own.
                throw XDMError(.XTDE3365, "xsl:map: duplicate key")
            }
            try append([.map(merged)], "xsl:map", &output)

        case .mapEntry(let keyExpression, let select, let body):
            // §21.3: the key "converted to the required type
            // xs:anyAtomicType by applying the function conversion rules.
            // If the supplied key (after conversion) is of type
            // xs:untypedAtomic, it is cast to xs:string."
            let keys = try XPathEvaluator.eval(keyExpression, focus.environment).atomized()
            guard keys.count == 1, var key = keys.first else {
                throw XDMError(.XPTY0004,
                    "xsl:map-entry/@key must be a single atomic value, not \(keys.count) items")
            }
            if case .untypedAtomic(let text) = key { key = .string(text) }
            let value = try self.value(of: select, body: body, focus, &output, asSequence: true)
            try append([.map(XDMMap([(key, value)]))], "xsl:map-entry", &output)

        case .document(let body):
            // The node itself, through the one item door: an item at the
            // top of a sequence body, its children as content elsewhere.
            var fragment = output.freshFragment()
            try run(body, focus, &fragment)
            try append([.node(fragment.finishFragment())], "xsl:document", &output)

        case .message(let body, let terminate):
            let text = try stringValue(of: body, focus, output)
            // the transformer's one diagnostic channel (standard error)
            XSLTDiagnostics.emit(text)
            switch StylesheetCompiler.trimmed(try evaluate(terminate, focus)) {
            case "yes", "true", "1": throw XSLTError.terminated(text)
            case "no", "false", "0": break
            case let other:
                throw XDMError(ErrorCode("XTDE0030"), "xsl:message terminate=\"\(other)\" is not yes or no")
            }

        case .comment(let select, let body):
            output.appendComment(Self.commentContent(try simpleContent(select, body, focus, output)))

        case .computedElement(let nameTemplate, let namespace, let inScope,
                              let inheritNamespaces, let body):
            let name = try ComputedName.resolve(
                try evaluate(nameTemplate, focus),
                namespace: try namespace.map { try evaluate($0, focus) },
                kind: .element, inScope: inScope)
            output.startElement(name)
            defer { output.endElement() }   // see the literal-element note
            if !inheritNamespaces { output.refuseNamespaceInheritance() }
            try run(body, focus, &output)

        case .computedAttribute(let nameTemplate, let namespace, let inScope,
                                let select, let body, let separator):
            let name = try ComputedName.resolve(
                try evaluate(nameTemplate, focus),
                namespace: try namespace.map { try evaluate($0, focus) },
                kind: .attribute, inScope: inScope)
            guard let select else {
                output.addAttribute(name, try stringValue(of: body, focus, output))
                return
            }
            // With @select the value is a SEQUENCE joined by the
            // separator — default a space, as for xsl:value-of.
            let value = try XPathEvaluator.eval(select, focus.environment)
            let join = try separator.map { try evaluate($0, focus) } ?? " "
            if value.count == 1, case .atomic(let atom) = value[0] {
                output.addAttribute(name, Item.atomic(atom).stringValue, retaining: atom)
            } else {
                output.addAttribute(name, Self.simpleContentString(value, separator: join))
            }

        case .callTemplate(let name, let parameters):
            guard let template = stylesheet.namedTemplate(name) else {
                throw XSLTError.noSuchTemplate(name)
            }
            let (supplied, tunnelled) = try evaluateArguments(parameters, focus, &output)
            var scope = try ContextItemDeclaration.admit(template, focus)
            // Tunnelled arguments join the tunnel and stay there for
            // every template below, declared or not.
            scope.tunnelParameters.merge(tunnelled) { _, new in new }
            scope.variables = try bindParameters(template.parameters, supplied: supplied,
                                                 scope, &output)
            try limits.enter()
            defer { limits.leave() }
            try run(template.body, scope, &output)
        }
    }

    // MARK: - Values

    /// Evaluate call arguments, split into ordinary and tunnelled.
    func evaluateArguments(_ parameters: [Parameter], _ focus: Focus,
                           _ output: inout ResultBuilder)
        throws -> (supplied: [String: XDMSequence], tunnelled: [String: XDMSequence]) {
        var supplied: [String: XDMSequence] = [:]
        var tunnelled: [String: XDMSequence] = [:]
        for parameter in parameters {
            let value = try withParamValue(parameter, focus, &output)
            if parameter.isTunnel { tunnelled[parameter.name] = value }
            else { supplied[parameter.name] = value }
        }
        return (supplied, tunnelled)
    }

    /// An xsl:with-param's value, converted to its OWN `as` — "the
    /// supplied value of a variable" (§9.3), so XTTE0570. The parameter
    /// it is supplied to converts it again, to ITS type (bindParameters).
    func withParamValue(_ parameter: Parameter, _ focus: Focus,
                        _ output: inout ResultBuilder) throws -> XDMSequence {
        try DeclaredType.convert(
            try value(of: parameter.select, body: parameter.body, focus, &output,
                      asSequence: parameter.yieldsSequence),
            parameter.declaredType, name: parameter.name, at: .variable,
            functions: stylesheet.functionSpace)
    }

    /// A parameter or variable's value: `select=` if present, else the
    /// body as a result-tree fragment.
    /// ASSEQUENCE: the body's result IS the value (an xsl:accumulator
    /// rule, §18.2.1; an xsl:function body, §10.3) rather than the
    /// content of a temporary tree, which is what an xsl:variable with
    /// no `as` builds (§9.4) — XSLT30TS construct-node-027 counts on
    /// the tree. ASSEQUENCE is also set for an xsl:variable, xsl:param or
    /// xsl:with-param that carries `as` — §5.7 puts those containers on
    /// the tree list only "when this instruction has no as attribute".
    /// (Until 2026-09-14 this said `as` was not read on variables, and
    /// every variable body was a tree.)
    func value(of select: XPathIR?, body: [Instruction], _ focus: Focus,
               _ output: inout ResultBuilder, asSequence: Bool = false) throws -> XDMSequence {
        if let select {
            return try XPathEvaluator.eval(select, focus.environment)
        }
        if asSequence {
            // The general rule (SequenceSink), replacing the special
            // case that recognised only `xsl:variable* xsl:sequence`
            // and let every other body fall silently to a tree.
            var items = ResultBuilder.sequence()
            try run(body, focus, &items)
            return items.finishSequence()
        }
        // No select: the body builds a fragment, which in XSLT 2.0+ is
        // an ordinary document node rather than a distinct RTF type —
        // so it can be navigated like any other tree. The fragment
        // FOLLOWS THE PARENT BUILDER'S MODE: a piece-mode transform
        // whose variables were trees would pay a conversion at every
        // boundary the piece table exists to remove.
        var fragmentOutput = output.freshFragment()
        try run(body, focus, &fragmentOutput)
        return [.node(fragmentOutput.finishFragment())]
    }

    /// Bind a template's declared parameters, preferring supplied
    /// arguments and falling back to each parameter's own default.
    ///
    /// The caller's variables are NOT inherited: a template is not
    /// lexically inside its call site, and letting the caller's
    /// bindings leak in would make a template's behaviour depend on
    /// who called it.
    func bindParameters(_ declared: [Parameter],
                        supplied: [String: XDMSequence],
                        _ focus: Focus,
                        _ output: inout ResultBuilder) throws -> [String: XDMSequence] {
        // The two kinds of parameter do NOT see each other's
        // arguments. A declared TUNNEL parameter reads the tunnel and
        // only the tunnel; an ordinary one reads the call's ordinary
        // arguments and only those.
        //
        // Letting an ordinary `<xsl:with-param name="p"/>` satisfy a
        // `<xsl:param name="p" tunnel="yes"/>` is the mistake the
        // tunnel sets exist to catch: the callee asked for something
        // passed THROUGH the chain, and a value handed to it directly
        // is a different thing that happens to share a name.
        var supplied = supplied
        for parameter in declared where parameter.isTunnel {
            supplied[parameter.name] = focus.tunnelParameters[parameter.name]
        }
        // Globals first: a template parameter of the same name shadows
        // one, and everything else stays visible.
        var bindings = globals
        for parameter in declared {
            if let argument = supplied[parameter.name] {
                bindings[parameter.name] = try DeclaredType.convert(
                    argument, parameter.declaredType, name: parameter.name,
                    at: .suppliedParameter, functions: stylesheet.functionSpace)
                continue
            }
            if parameter.isRequired {
                throw XDMError(.XTDE0700,
                               "required parameter $\(parameter.name) was not supplied")
            }
            // A default is evaluated where the parameter IS — with the
            // bindings made so far, which is how a later parameter's
            // default may refer to an earlier one. Evaluating it in the
            // caller's scope instead let a GLOBAL of the same name
            // shadow the template's own parameter, and a recursive
            // template whose base case tested that parameter never
            // reached it: call-template-0901 (a factorial) recursed
            // until the stack ran out.
            var defaultFocus = focus
            defaultFocus.variables = bindings
            bindings[parameter.name] = try DeclaredType.convert(
                try value(of: parameter.select, body: parameter.body,
                          defaultFocus, &output, asSequence: parameter.yieldsSequence),
                parameter.declaredType, name: parameter.name,
                at: .forDefault(select: parameter.select, body: parameter.body, global: false),
                functions: stylesheet.functionSpace)
        }
        return bindings
    }

    /// The raised error's CODE — an expanded QName (`ErrorCode`), what
    /// `xsl:catch/@errors` matches against and `$err:code` reports. THE
    /// ONE OWNER of "what code does this failure carry".
    ///
    /// Channels, mirroring the CL side's error-code-qname: the typed
    /// XDMError carries its code; XSLTError's spec-coded cases map by
    /// hand; everything else answers the XTDE0000 fallback, which is
    /// what makes a wildcard catch behave like one.
    static func errorCode(of error: Error) -> ErrorCode {
        if let xdm = error as? XDMError { return xdm.code }
        // A static error from the XPath parser — an unknown function,
        // an unbound prefix — now reaches here, because resolution
        // happens while the stylesheet compiles. Without this arm
        // xsl:catch and the W3C harness read err:XTDE0000 for every one
        // of them.
        if let diagnostic = error as? ParseDiagnostic { return diagnostic.code }
        if let xslt = error as? XSLTError {
            switch xslt {
            case .staticError(let code, _): return code
            case .terminated: return .XTMM9000
            case .noSuchTemplate: return .XTSE0650
            case .missingAttribute: return .XTSE0010
            default: return .XTDE0000
            }
        }
        return .XTDE0000
    }

    /// The code's lexical QName (`err:XPST0008`), for reporting.
    static func errorCodeQName(_ error: Error) -> String { errorCode(of: error).lexical }

    static func errorDescription(_ error: Error) -> String {
        if let xdm = error as? XDMError { return xdm.message.isEmpty
            ? xdm.code.description : xdm.message }
        if let xslt = error as? XSLTError { return xslt.description }
        return "\(error)"
    }

    /// The string value of a SEQUENCE as simple content — XSLT 3.0 §5.7.2,
    /// anchor `constructing-simple-content`, applied in its five steps and
    /// in their order:
    ///
    ///   "Zero-length text nodes in the sequence are discarded. Adjacent
    ///   text nodes in the sequence are merged into a single text node.
    ///   The sequence is atomized (which may cause a dynamic error). Every
    ///   value in the atomized sequence is cast to a string. The strings
    ///   within the resulting sequence are concatenated, with a (possibly
    ///   zero-length) separator inserted between successive strings."
    ///
    /// ONE FUNCTION because §5.7.2 names every door it governs —
    /// xsl:attribute, xsl:comment, xsl:processing-instruction,
    /// xsl:namespace, xsl:value-of, and value templates — and the CL
    /// engine learned to make it one rule for all of them in `e6293d7`.
    ///
    /// ▶ STEP 2 WAS MISSING, and an older bug had been hiding it. These
    /// doors joined every item's string value with the separator, so three
    /// adjacent text nodes `'`, `test`, `'` came out as `' test '`. Nothing
    /// produced adjacent text nodes in a sequence while xsl:function
    /// returned one DOCUMENT node wrapping its body; fixing that to return
    /// the sequence §10.3 requires made XSLT30TS whitespace-025 go from
    /// equivalent to fail, asserting `/out = "'test''test'"`. The fix was
    /// right, and it exposed this.
    ///
    /// The merge matters only between TEXT NODES: an atomic beside a text
    /// node is separated as before, and a zero-length separator makes the
    /// merge unobservable.
    static func simpleContentString(_ items: XDMSequence, separator: String) -> String {
        var strings: [String] = []
        var run: String?          // the adjacent-text-node run being merged
        // An array is atomized to its flattened members (XPath 3.1
        // §2.4.2), so `[1, 2]` contributes "1 2", not one string for
        // the array: flattened first, so each member is joined as an item.
        let flat = items.contains { if case .array = $0 { return true } else { return false } }
            ? items.flatMap { item -> XDMSequence in
                if case .array(let array) = item { return array.flattened() }
                return [item]
            }
            : items
        for item in flat {
            if case .node(let node) = item, node.nodeKind == .text {
                let text = node.stringValue
                // Step 1 before step 2: a zero-length text node is gone
                // before adjacency is judged, so it does not break a run.
                if text.isEmpty { continue }
                run = (run ?? "") + text
                continue
            }
            if let merged = run { strings.append(merged); run = nil }
            strings.append(item.stringValue)
        }
        if let merged = run { strings.append(merged) }
        return strings.joined(separator: separator)
    }

    /// The string value of a sequence constructor, used where the
    /// spec calls for text rather than nodes (`xsl:comment`,
    /// `xsl:attribute`).
    func stringValue(of body: [Instruction], _ focus: Focus,
                     _ output: ResultBuilder) throws -> String {
        var fragmentOutput = output.freshFragment()
        try run(body, focus, &fragmentOutput)
        return fragmentOutput.finishFragment().stringValue
    }

    /// §11.8: "In the generated comment node, the processor must insert a
    /// space after any occurrence of x2D (hyphen) that is followed by another
    /// occurrence of x2D (hyphen) or that ends the comment."
    static func commentContent(_ text: String) -> String {
        var out = ""
        var characters = text.makeIterator()
        var next = characters.next()
        while let character = next {
            next = characters.next()
            out.append(character)
            if character == "-", next == nil || next == "-" { out.append(" ") }
        }
        return out
    }

    /// xsl:comment's and xsl:processing-instruction's value: SELECT as
    /// simple content (§5.7.2, the separator a single space), else BODY's
    /// string value.
    func simpleContent(_ select: XPathIR?, _ body: [Instruction], _ focus: Focus,
                       _ output: ResultBuilder) throws -> String {
        guard let select else { return try stringValue(of: body, focus, output) }
        return Self.simpleContentString(try XPathEvaluator.eval(select, focus.environment),
                                        separator: " ")
    }

    func evaluate(_ template: AttributeValueTemplate, _ focus: Focus) throws -> String {
        var out = ""
        for part in template.parts {
            switch part {
            case .literal(let string):
                out += string
            case .expression(let expression):
                // §5.7.2 again: "These rules are also used to compute
                // the effective value of a value template ... and the
                // separator is a single space character."
                out += Self.simpleContentString(
                    try XPathEvaluator.eval(expression, focus.environment), separator: " ")
            }
        }
        return out
    }

    // MARK: - Sorting

    /// Sort NODES by KEYS, or return them in document order when there
    /// are none.
    ///
    /// STABLE, because the spec requires it: items comparing equal on
    /// every key keep their original order. Swift's `sort` is not
    /// stable, so the index is carried as the final tie-break rather
    /// than trusted to the algorithm.
    func sort(_ nodes: [any XDMNode], by keys: [SortKey],
              _ focus: Focus) throws -> [any XDMNode] {
        guard !keys.isEmpty else { return nodes }
        return try sortItems(nodes.map { Item.node($0) }, by: keys, focus)
            .compactMap { if case .node(let node) = $0 { return node } else { return nil } }
    }

    /// The same sort over ITEMS — what `xsl:for-each` needs, since its
    /// selection need not be nodes.
    func sortItems(_ items: XDMSequence, by keys: [SortKey],
                   _ focus: Focus) throws -> XDMSequence {
        try sorted(items, by: keys, in: focus) { item, index in
            var keyFocus = focus
            keyFocus.item = item
            keyFocus.position = index + 1
            keyFocus.size = items.count
            return keyFocus
        }
    }

    /// Sort ANYTHING by sort keys, given how to build the focus each
    /// key is evaluated in.
    ///
    /// Generic because `xsl:for-each` sorts items and
    /// `xsl:for-each-group` sorts GROUPS, and the only difference is
    /// that focus. Two copies of a stability rule is two chances to
    /// lose it.
    ///
    /// STABLE, because the spec requires it: elements comparing equal
    /// on every key keep their original order. Swift's `sort` is not
    /// stable, so the index is carried as the final tie-break rather
    /// than trusted to the algorithm.
    func sorted<T>(_ elements: [T], by keys: [SortKey], in context: Focus,
                   focus makeFocus: (T, Int) throws -> Focus) throws -> [T] {
        guard !keys.isEmpty else { return elements }
        // The key's attributes, once per sort, in the instruction's focus.
        let plans = try keys.map { try SortPlan($0, self, context) }

        var decorated: [(index: Int, node: T, keys: [AtomicValue?])] = []
        for (index, node) in elements.enumerated() {
            let keyFocus = try makeFocus(node, index)
            var values: [AtomicValue?] = []
            for plan in plans {
                values.append(try plan.value(of: keyFocus, self))
            }
            decorated.append((index, node, values))
        }
        // The comparator throws (XTDE1030); `sort(by:)` cannot, so the
        // first error is held and raised after.
        var failure: Error?
        decorated.sort { lhs, rhs in
            guard failure == nil else { return false }
            for (position, plan) in plans.enumerated() {
                do {
                    let ordering = try plan.compare(lhs.keys[position], rhs.keys[position])
                    if ordering == .orderedSame { continue }
                    return (ordering == .orderedAscending) != plan.descending
                } catch {
                    failure = error
                    return false
                }
            }
            return lhs.index < rhs.index
        }
        if let failure { throw failure }
        return decorated.map(\.node)
    }

    /// One sort key with its attributes evaluated (XSLT 3.0 §13.1): how
    /// a value is computed and how two compare.
    struct SortPlan {
        let key: SortKey
        let descending: Bool
        /// "text", "number", or nil (the values' own types).
        let dataType: String?
        let collation: Collation
        /// "upper-first", "lower-first", or nil.
        let caseOrder: String?

        init(_ key: SortKey, _ engine: Transformer, _ focus: Focus) throws {
            self.key = key
            func value(_ template: AttributeValueTemplate?) throws -> String? {
                try template.map { StylesheetCompiler.trimmed(try engine.evaluate($0, focus)) }
            }
            switch try value(key.order) {
            case nil, "ascending"?: descending = false
            case "descending"?: descending = true
            case let other?:
                throw XDMError(.XTDE0030, "xsl:sort order=\"\(other)\" is not ascending or descending")
            }
            switch try value(key.dataType) {
            case nil: dataType = nil
            case "text"?: dataType = "text"
            case "number"?: dataType = "number"
            case let other?:
                // a QName with a prefix names an implementation-defined
                // type this processor does not have: the default applies
                guard other.contains(":") else {
                    throw XDMError(.XTDE0030, "xsl:sort data-type=\"\(other)\" is not text or number")
                }
                dataType = nil
            }
            switch try value(key.caseOrder) {
            case nil: caseOrder = nil
            case "upper-first"?, "lower-first"?: caseOrder = try value(key.caseOrder)
            case let other?:
                throw XDMError(.XTDE0030, "xsl:sort case-order=\"\(other)\" is not upper-first or lower-first")
            }
            let lang = try value(key.lang)
            if let uri = try value(key.collation) {
                // §13.1.3: "[ERR XTDE1035] It is a dynamic error if the
                // collation attribute of xsl:sort ... is not one that is
                // recognized by the implementation"
                do {
                    collation = try Collation.resolve(uri, base: key.staticBase)
                } catch {
                    throw XDMError(ErrorCode("XTDE1035"), "xsl:sort collation \(uri) is not supported")
                }
            } else if lang != nil || caseOrder != nil {
                // §13.1.3: lang and case-order select a collation "for the
                // language", case ordered as asked: UCA's, tailored by
                // lang where the tables have it, caseFirst for case-order
                var uri = "http://www.w3.org/2013/collation/UCA?fallback=yes"
                if let lang, !lang.isEmpty { uri += ";lang=\(lang)" }
                if let caseOrder { uri += ";caseFirst=" + (caseOrder == "upper-first" ? "upper" : "lower") }
                collation = (try? Collation.resolve(uri)) ?? .codepoint
            } else {
                collation = .codepoint
            }
        }

        /// The sort key value at FOCUS (§13.1.2): the select's (or the
        /// sequence constructor's) value atomized — empty, or one item,
        /// else XTTE1020 — cast as data-type asks: text to xs:string,
        /// number to xs:double (NaN where it does not convert); with no
        /// data-type an xs:untypedAtomic is compared as an xs:string.
        func value(of focus: Focus, _ engine: Transformer) throws -> AtomicValue? {
            let items: XDMSequence
            if key.body.isEmpty {
                items = try XPathEvaluator.eval(key.select, focus.environment)
            } else {
                var output = ResultBuilder.sequence()
                try engine.run(key.body, focus, &output)
                items = output.finishSequence()
            }
            var atoms = try items.atomized()
            if key.firstItemOnly { atoms = Array(atoms.prefix(1)) }
            guard atoms.count <= 1 else {
                throw XDMError(ErrorCode("XTTE1020"),
                               "xsl:sort: the sort key value is a sequence of \(atoms.count) items, not one")
            }
            guard let atom = atoms.first else { return nil }
            switch dataType {
            case "text"?:
                return .string(Item.atomic(atom).stringValue)
            case "number"?:
                if case .number(let n) = atom.primitive { return .number(.double(n.asDoublePublic)) }
                return .number(.double(Double(Item.atomic(atom).stringValue
                    .trimmingCharacters(in: .whitespacesAndNewlines)) ?? .nan))
            default:
                if case .untypedAtomic(let text) = atom { return .string(text) }
                return atom
            }
        }

        /// Ascending order of two key values (§13.1.3): the empty
        /// sequence first, then NaN, "considered equal to each other and
        /// less than any other value", then by `lt` under the collation.
        /// Values `lt` cannot compare are XTDE1030.
        func compare(_ a: AtomicValue?, _ b: AtomicValue?) throws -> ComparisonResult {
            switch (a, b) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedAscending
            case (_, nil): return .orderedDescending
            default: break
            }
            let (x, y) = (a!, b!)
            let nanX = Self.isNaN(x), nanY = Self.isNaN(y)
            if nanX || nanY {
                return nanX && nanY ? .orderedSame : (nanX ? .orderedAscending : .orderedDescending)
            }
            if let s = Self.text(x), let t = Self.text(y) {
                return XPathEvaluator.ordering(s, t, collation)
            }
            do {
                return try XPathEvaluator.order(x, y, collation: collation)
            } catch {
                throw XDMError(ErrorCode("XTDE1030"),
                               "xsl:sort: sort key values that cannot be compared (\(error))")
            }
        }

        static func isNaN(_ value: AtomicValue) -> Bool {
            if case .number(let n) = value.primitive { return n.asDoublePublic.isNaN }
            return false
        }

        static func text(_ value: AtomicValue) -> String? {
            switch value.primitive {
            case .string(let s), .anyURI(let s), .untypedAtomic(let s): return s
            default: return nil
            }
        }

    }

    /// A deep copy of NODE into fresh `TreeNode`s.
    /// Append a whole SEQUENCE to the result tree (§5.7.1) — the shared
    /// body of `xsl:copy-of` and `xsl:sequence`.
    ///
    /// One function because the difference between those two lives in
    /// the data model, not in a result tree: `xsl:sequence` yields the
    /// nodes themselves and `xsl:copy-of` yields copies, and a tree
    /// that must own its contents cannot tell them apart. Two arms
    /// spelling the same rule would drift.
    ///
    /// ADJACENT ATOMIC VALUES become ONE text node with a single space
    /// between them. `<xsl:sequence select="1,2"/>` is "1 2", not "12"
    /// — the sequence has two items and the tree has no way to say so
    /// except that space.
    ///
    /// Applied to BOTH, on the spec's word rather than on evidence:
    /// measured with the rule and without it, the W3C corpus scores
    /// identically (706/52/318/746), so no case there tells copy-of's
    /// old per-atomic behaviour apart from this one. §5.7.1 states the
    /// rule once, for appending a sequence, so it is written once.
    ///
    /// WHO is the instruction's name, so a refusal names the
    /// instruction the author wrote rather than this helper.
    /// PRESERVINGNAMESPACES is xsl:copy-of's copy-namespaces.
    func append(_ items: XDMSequence, _ who: String,
                _ output: inout ResultBuilder,
                preservingNamespaces: Bool = true) throws {
        // AT THE TOP OF A SEQUENCE BODY, AN ITEM IS AN ITEM. The rest of
        // this function exists to turn items into TREE CONTENT —
        // adjacent atomics space-joined into one text node, nodes
        // deep-copied, maps and arrays refused because a tree cannot
        // hold them — and none of that applies where the result is the
        // sequence itself (see SequenceSink). There `xsl:sequence
        // select="25"` is the integer 25, `select="(1,2)"` is two
        // integers rather than the text "1 2", a selected node keeps its
        // identity, and a map is a legitimate result.
        if output.collectsTopLevelItems {
            for item in items { output.appendItem(item) }
            return
        }
        for item in items {
            switch item {
            case .node(let node):
                // In tree mode this is the DEEP copy it always was —
                // the result tree must own its nodes. In piece mode a
                // scaffold subtree is THE BLIT: records referencing
                // the source's buffers, no content bytes copied.
                output.appendCopyOf(node, preservingNamespaces: preservingNamespaces)
            case .atomic(let atom):
                // Adjacency is the BUILDER's: the atomic before this one
                // may have come from another instruction (ResultBuilder.appendAtomic).
                output.appendAtomic(atom)
            case .array(let array):
                // XSLT 3.0 §5.7.1: "Any array item in the sequence is
                // replaced by its members, recursively" (array:flatten);
                // nodes among them stay nodes.
                try append(array.flattened(), who, &output,
                           preservingNamespaces: preservingNamespaces)
            case .map, .function:
                // Enumerated rather than swept into a `default:`. A
                // catch-all arm is this codebase's most-repeated bug —
                // five times in Swift, once in CL as `(t t)` — and it
                // is always the same shape: a case nobody thought about
                // taking the behaviour of one that was.
                // §5.7.1: "[ERR XTDE0450] It is a dynamic error if the
                // result sequence contains a function item" — a map is one.
                throw XDMError(.XTDE0450, "\(who): a map or function item cannot be added to a tree")
            case .jnode:
                // XSLT 3.0 holds no JNode (plan-0053: only a 4.0 XPath
                // evaluation constructs one); refused with this door's
                // own code for an item a tree cannot hold
                throw XDMError(.XTDE0450, "\(who): a JNode cannot be added to a tree")
            }
        }
    }

    /// One group: its items, and the key they were grouped by.
    struct Group {
        var items: XDMSequence
        /// Empty for the positional forms — `group-starting-with` and
        /// `group-ending-with` have no key, and `current-grouping-key()`
        /// returns nothing there rather than something invented.
        var key: XDMSequence
    }

    /// The focus a group's body runs in (§14.3): the context item is
    /// the group's FIRST item, position and size count GROUPS rather
    /// than items, and the group and its key are readable.
    func groupFocus(_ group: Group, index: Int, of count: Int,
                    in outer: Focus) -> Focus {
        var focus = outer
        focus.item = group.items.first ?? outer.item
        focus.position = index + 1
        focus.size = count
        if let first = group.items.first { focus.makeCurrent(first) }
        focus.currentGroup = group.items
        focus.currentGroupingKey = group.key
        return focus
    }

    /// Partition POPULATION per §14.2.
    func makeGroups(_ population: XDMSequence, _ grouping: Instruction.Grouping,
                    _ focus: Focus) throws -> [Group] {
        switch grouping {
        case .by(let key, let collationTemplate, let defaultCollation):
            // Order is by the key's FIRST APPEARANCE, and an item with
            // several keys joins several groups — which is why this
            // accumulates into an ordered list rather than a dictionary.
            // Keys compare under the group's collation (§14.3).
            let collation = try groupCollation(collationTemplate, defaultCollation, focus)
            var groups: [Group] = []
            for (index, item) in population.enumerated() {
                for atom in try groupingKeys(key, item, index, population.count, focus) {
                    if let existing = groups.firstIndex(where: {
                        sameKey($0.key.first, .atomic(atom), collation)
                    }) {
                        groups[existing].items.append(item)
                    } else {
                        groups.append(Group(items: [item], key: [.atomic(atom)]))
                    }
                }
            }
            return groups

        case .adjacent(let key, let collationTemplate, let defaultCollation):
            let collation = try groupCollation(collationTemplate, defaultCollation, focus)
            var groups: [Group] = []
            for (index, item) in population.enumerated() {
                let keys = try groupingKeys(key, item, index, population.count, focus)
                guard keys.count == 1 else {
                    throw XDMError(.XTTE1100,
                                   "group-adjacent must yield exactly one key per item")
                }
                let atom = Item.atomic(keys[0])
                if var last = groups.last, sameKey(last.key.first, atom, collation) {
                    last.items.append(item)
                    groups[groups.count - 1] = last
                } else {
                    groups.append(Group(items: [item], key: [atom]))
                }
            }
            return groups

        case .startingWith(let pattern):
            var groups: [Group] = []
            for item in population {
                let starts = try patternMatches(pattern, item, focus)
                if starts || groups.isEmpty {
                    groups.append(Group(items: [item], key: []))
                } else {
                    groups[groups.count - 1].items.append(item)
                }
            }
            return groups

        case .endingWith(let pattern):
            var groups: [Group] = []
            var open = false
            for item in population {
                if open {
                    groups[groups.count - 1].items.append(item)
                } else {
                    groups.append(Group(items: [item], key: []))
                    open = true
                }
                // The MATCHING item is the last of its group, so the
                // next item starts a new one.
                if try patternMatches(pattern, item, focus) { open = false }
            }
            return groups
        }
    }

    /// The grouping keys of one item: the key expression evaluated with
    /// that item as the context, atomized.
    func groupingKeys(_ key: XPathIR, _ item: Item, _ index: Int, _ size: Int,
                      _ focus: Focus) throws -> [AtomicValue] {
        var itemFocus = focus
        itemFocus.item = item
        itemFocus.position = index + 1
        itemFocus.size = size
        return try XPathEvaluator.eval(key, itemFocus.environment).atomized()
    }

    /// Do two grouping keys belong to the same group?
    ///
    /// The "same key" relation — what `fn:distinct-values` and maps
    /// use — rather than `eq`: NaN groups with NaN, and untypedAtomic
    /// compares as a string. Reusing `itemsEqual` is deliberate; a
    /// second equality here would drift from the one the function
    /// library already applies, and the disagreement would show up as
    /// a group that silently splits in two.
    /// xsl:for-each-group's collation: the `collation` attribute value
    /// template evaluated now, else the default in scope, else codepoint.
    func groupCollation(_ template: AttributeValueTemplate?, _ defaultURI: String?,
                        _ focus: Focus) throws -> Collation {
        if let template {
            let uri = try evaluate(template, focus).trimmingCharacters(in: .whitespacesAndNewlines)
            if !uri.isEmpty { return try Collation.resolve(uri) }
        }
        return try Collation.resolve(defaultURI)
    }

    func sameKey(_ lhs: Item?, _ rhs: Item, _ collation: Collation = .codepoint) -> Bool {
        guard case .atomic(let a)? = lhs, case .atomic(let b) = rhs else {
            return lhs == nil
        }
        if case .number(let x) = a, case .number(let y) = b, x.isNaN, y.isNaN {
            return true
        }
        return FunctionLibrary.itemsEqual(a, b, collation)
    }

    /// `group-starting-with` / `group-ending-with` match PATTERNS, and
    /// a pattern matches nodes. An atomic value in the population is
    /// XTTE1120 rather than a silent non-match.
    func patternMatches(_ pattern: Pattern, _ item: Item, _ focus: Focus) throws -> Bool {
        guard case .node(let node) = item else {
            throw XDMError(.XTTE1120,
                           "group-starting-with/group-ending-with require nodes")
        }
        return pattern.matches(node, focus.environment, memo: patternMemo)
    }

    /// A result-document's output URI: HREF against the base output URI
    /// when the host gave one, else HREF as written; no href (or "") is
    /// the base output URI itself (XSLT 3.0 §25.1).
    func outputURI(_ href: String) -> String {
        guard let base = baseOutputURI else { return href }
        return href.isEmpty ? base : URIReference.resolve(href, against: base)
    }

    /// A result-document's serialization parameters (XSLT 3.0 §25.1): the
    /// output definition `format` names (XTDE1460 when none has that
    /// name; absent, the unnamed one), each attribute written on the
    /// instruction taking precedence over the definition's value, through
    /// `OutputDefinition.parameters`, the door xsl:output also takes.
    /// Also the `method` as written, for `TransformResult.Secondary`.
    func resultSerialization(_ instruction: ResultDocument,
                             _ focus: Focus) throws -> (String?, SerializationParameters) {
        var name = ""
        if let format = instruction.format {
            let lexical = try evaluate(format, focus)
            do {
                name = try StylesheetCompiler.expandName(lexical, namespaces: instruction.namespaces)
            } catch {
                throw XDMError(ErrorCode("XTDE1460"),
                               "xsl:result-document/@format \"\(lexical)\" is not a valid EQName")
            }
        }
        guard let definition = stylesheet.outputs[name] ?? (name.isEmpty ? .init(values: [:],
                                                            characterMap: [:]) : nil) else {
            throw XDMError(ErrorCode("XTDE1460"),
                           "xsl:result-document/@format names \(name), which no xsl:output declares")
        }
        var values = definition.values
        for (attribute, avt) in instruction.serialization {
            values[attribute] = try evaluate(avt, focus)
        }
        // XSLT 3.0 §25.1's more specific rules. cdata-section-elements is
        // the UNION of the instruction's names and the definition's; the
        // instruction's character maps "supplement and take precedence
        // over" the definition's; a zero-length doctype-public or
        // doctype-system makes the parameter absent.
        var cdata = definition.cdataSectionElements
        if let names = values.removeValue(forKey: "cdata-section-elements") {
            if instruction.serialization["cdata-section-elements"] != nil {
                do {
                    cdata.formUnion(try StylesheetCompiler.expandElementNames(
                        names, namespaces: instruction.namespaces))
                } catch {
                    throw XDMError(ErrorCode("XTDE0030"),
                        "xsl:result-document/@cdata-section-elements \"\(names)\" is not a list of EQNames")
                }
            }
        }
        var suppress = definition.suppressIndentation
        if let names = values.removeValue(forKey: "suppress-indentation"),
           instruction.serialization["suppress-indentation"] != nil {
            do {
                suppress.formUnion(try StylesheetCompiler.expandElementNames(
                    names, namespaces: instruction.namespaces))
            } catch {
                throw XDMError(ErrorCode("XTDE0030"),
                    "xsl:result-document/@suppress-indentation \"\(names)\" is not a list of EQNames")
            }
        }
        for name in ["doctype-public", "doctype-system"] where values[name] == "" {
            values[name] = nil
        }
        var characterMap = definition.characterMap
        if !instruction.useCharacterMaps.isEmpty {
            characterMap.merge(try stylesheet.characterMapDeclarations.resolve(instruction.useCharacterMaps))
                { _, instruction in instruction }
        }
        let parameters = try OutputDefinition.parameters(values, characterMap: characterMap,
                                                         cdataSectionElements: cdata,
                                                         suppressIndentation: suppress,
                                                         invalid: ErrorCode("XTDE0030"))
        return (instruction.serialization["method"] == nil ? nil : values["method"], parameters)
    }

    /// The principal result: the implicit one, unless an
    /// xsl:result-document wrote to the base output URI. XSLT 3.0 §25.1
    /// (XTDE1490): "it is an error ... to evaluate any xsl:result-document
    /// instruction that omits the href attribute if an initial final
    /// result tree is created implicitly" — taken here as the implicit
    /// result having any content; an empty one yields.
    func principalResult(_ implicit: TreeNode) throws -> TreeNode {
        guard let written = collector.principal else { return implicit }
        guard implicit.childNodes.isEmpty else {
            throw XDMError(ErrorCode("XTDE1490"),
                           "an xsl:result-document with no href writes the principal result, "
                           + "and the initial template's result is not empty")
        }
        return written.document as? TreeNode ?? implicit
    }

    /// Remove whitespace-only text nodes under elements the stylesheet
    /// strips (§4.3).
    ///
    /// The LAST matching declaration wins, which is why the rules are
    /// an ordered list rather than two sets — `<xsl:strip-space
    /// elements="*"/>` followed by `<xsl:preserve-space elements="pre"/>`
    /// is the ordinary way to write "all but this one".
    /// The document an xsl:source-document names (§18.1). HREF is
    /// resolved against the instruction's static base, fetched through
    /// the host's `documents` seam, and stripped per xsl:strip-space,
    /// since §4.3 applies to every source document and not only the
    /// principal one. Any failure to get a document is FODC0002, as for
    /// fn:doc.
    ///
    /// Not shared with fn:doc's cache. §18.1 lets each evaluation return
    /// a fresh tree, and a shared tree would carry whichever
    /// use-accumulators list reached it first.
    func loadSourceDocument(_ href: String, base: String) throws -> TreeNode {
        guard let documents else {
            throw XDMError(.FODC0002, "no document resolver: xsl:source-document needs "
                               + "a host that can say where documents come from")
        }
        let uri = URIReference.resolve(href, against: base)
        let loaded: TreeNode
        do {
            loaded = try XMLLoader.load(string: try documents(uri))
        } catch {
            throw XDMError(.FODC0002, "document not available: \(uri) (\(error))")
        }
        let document = strippedSource(loaded) ?? loaded
        document.documentURI = uri
        return document
    }

    /// `xsl:strip-space` (§4.3) applied to a SOURCE tree — the one place
    /// it is done, for the principal source (both sinks) and every
    /// document xsl:source-document loads; nil when the stylesheet strips
    /// nothing. Done on a COPY, not in place: the caller handed us their
    /// document, and a transform that quietly edited it would change what
    /// their next query returns.
    ///
    /// The copy is a new tree, so what the original knew about where it
    /// came from is carried across: a document's URI, which its nodes'
    /// base URI and fn:document-uri read. Without it, every source of a
    /// stripping stylesheet lost its base URI, and document() relative to
    /// one of its nodes was XTDE1162 (document-0116, -0120, -0204).
    func strippedSource(_ node: any XDMNode) -> TreeNode? {
        guard !stylesheet.whitespaceControl.isEmpty else { return nil }
        let stripped = TreeNode.deepCopy(of: node, sealed: false)
        if node.parent == nil, let tree = node as? TreeNode {
            stripped.documentURI = tree.documentURI
        }
        stripWhitespace(in: stripped)
        stripped.sealDocumentOrder()
        return stripped
    }

    /// Whether HREF starts with a URI scheme (RFC 3986 §3.1: a letter,
    /// then letters, digits, `+`, `-` or `.`, then a colon). An href
    /// with one is absolute and is not resolved against a base.
    ///
    /// The rule an element takes is the matching one of highest import
    /// precedence, then priority (a name over `*:local` and `prefix:*` over
    /// `*`), then the last declared (XSLT 3.0 §4.3: strip-space-003, where `*`
    /// strips and `*:elem` preserves). And an `xml:space="preserve"` on
    /// the element or its nearest ancestor that has one keeps its
    /// whitespace whatever the rules say.
    func stripWhitespace(in node: TreeNode, preserving inherited: Bool = false) {
        var preserving = inherited
        if node.nodeKind == .element,
           let space = node.attributes.first(where: {
               $0.nodeName?.localName == "space"
                   && $0.nodeName?.namespaceURI == "http://www.w3.org/XML/1998/namespace"
           }) {
            preserving = space.stringValue.trimmingCharacters(in: .whitespaces) == "preserve"
        }
        for child in node.childNodes where child.nodeKind == .element {
            stripWhitespace(in: child, preserving: preserving)
        }
        guard node.nodeKind == .element, let name = node.nodeName, !preserving else { return }
        var chosen: (rule: WhitespaceRule, index: Int)?
        for (index, rule) in stylesheet.whitespaceControl.enumerated() where rule.matches(name) {
            if let current = chosen,
               (current.rule.precedence, current.rule.priority) > (rule.precedence, rule.priority) {
                continue
            }
            chosen = (rule, index)
        }
        guard let chosen, chosen.rule.strip else { return }
        node.replaceChildren(node.childNodes.filter { child in
            !(child.nodeKind == .text && child.characterContent.allSatisfy(\.isWhitespace))
        })
    }

    /// A name with `xsl:namespace-alias` applied.
    func aliased(_ name: QName) -> QName {
        guard let alias = stylesheet.namespaceAliases[name.namespaceURI] else { return name }
        return QName(namespaceURI: alias.uri, localName: name.localName,
                     prefix: alias.prefix)
    }

    /// Call an `xsl:function` — by ID, which is an index.
    ///
    /// What used to be here: `stylesheet.functions.first(where:)` with
    /// two `String ==` and an arity comparison per candidate, run on
    /// every call at every recursion level, and returning nil so that
    /// the library could have its own turn at reporting XPST0017 with
    /// the name the author wrote. None of that is needed now: the call
    /// was resolved when it was parsed, so the only function this can
    /// be asked for is one that exists, and finding it is subtraction.
    func callStylesheetFunction(_ id: FunctionID,
                                _ arguments: [XDMSequence]) throws -> XDMSequence {
        try limits.enter()
        defer { limits.leave() }
        // §25.3.1: absent in stylesheet functions
        let saved = outputState.current
        outputState.current = nil
        defer { outputState.current = saved }
        // By ID, in the id-sorted records (the compiler sorts them): not
        // by position, since a declaration that lost to a host function
        // owns a row and no record, and the records came in document
        // order besides.
        let functions = stylesheet.functions
        var low = 0, high = functions.count
        while low < high {
            let middle = (low + high) / 2
            if functions[middle].id.raw < id.raw { low = middle + 1 } else { high = middle }
        }
        guard low < functions.count, functions[low].id == id else {
            // A host bug, not a stylesheet's: an IR resolved against
            // another stylesheet's space reached this transform.
            throw XDMError(.XTDE0000,
                           "function id \(id.raw) is not this stylesheet's")
        }
        let function = functions[low]

        // XSLT 3.0 §10.3.2: "The rules for converting the values of the
        // actual arguments supplied in the function call to the types
        // required by each xsl:param element, and the errors that can
        // occur, are defined in [XPath 3.0]" — the function conversion
        // rules, XPTY0004 (plan-0135: applied here, by the engine, for every
        // call; until then only an initial function's arguments were)
        let functionName = QName(namespaceURI: function.namespaceURI, localName: function.localName)
        var variables = globals
        for (index, (parameter, argument)) in zip(function.parameters, arguments).enumerated() {
            variables[parameter.name] = try parameter.declaredType.map {
                try Coercion.convert(argument, to: $0, function: functionName, position: index + 1,
                                     in: stylesheet.functionSpace)
            } ?? argument
        }
        var focus = Focus(item: .atomic(.string("")), position: 0, size: 0,
                          variables: variables)
        focus.functions = stylesheet.functionSpace
        focus.decimalFormats = stylesheet.decimalFormats
        // The DECLARING module's, not the principal module's. A
        // library function resolving a relative URI used to resolve it
        // against whichever module happened to be on top.
        focus.staticBaseURI = function.baseURI.isEmpty ? runStaticBaseURI : function.baseURI
        focus.staticNamespaces = function.staticNamespaces.isEmpty
            ? stylesheet.staticNamespaces : function.staticNamespaces
        focus.currentDateTime = executionDateTime
        if let documents {
            let cache = loaded
            let stripper = self
            focus.documentLookup = { uri in
                try cache.document(at: uri, load: documents,
                                   prepare: { stripper.strippedSource($0) ?? $0 })
            }
        }
        focus.textResources = textResources
        focus.unicode = unicode
        focus.regexCache = regexCache
        focus.nodeArena = nodeArena
        focus.outputState = outputState
        focus.keyLookup = nil
        let engine = self
        focus.stylesheetFunctions = { id, arguments in
            try engine.callStylesheetFunction(id, arguments)
        }
        // A body that is ONE xsl:sequence is a value, not a tree: its
        // items are returned as they are — a map, an array, a function
        // item, or a node without a copy — which a fragment cannot
        // carry at all (a downstream `f:push` returns an array) and
        // would copy where §10.3 returns the node itself. The general
        // body below still builds a fragment.
        // XSLT 3.0 §10.3, anchor `function-result`: "The result of the
        // function is the result of evaluating the contained sequence
        // constructor." Not a document node — xsl:function is not on
        // §5.7's closed list of containers whose content becomes a tree.
        //
        // ▶ It was. This ran the body into a fragment and returned
        // `[.node(fragment)]`, special-casing ONE body shape
        // (`xsl:variable* xsl:sequence`) through sequenceValue. So
        // `count(f:attribute('x','y'))` was 1 where the REC owes 2 —
        // the constructed attribute had nowhere to go in a tree and the
        // atomic became text — and `<e><c/></e>` came back wrapped, so
        // `f()/*` selected `e` instead of `c`.
        //
        // The wrapper's own comment defended it: collapsing a text-only
        // result to xs:string broke recursive arithmetic, and a document
        // node atomizes to xs:untypedAtomic. A parentless TEXT node
        // atomizes to xs:untypedAtomic too, so the sequence result keeps
        // `$n * my:fact($n - 1)` working without the wrapper — which is
        // a claim, measured by baseline cell F5, not assumed.
        var items = ResultBuilder.sequence()
        try run(function.body, focus, &items)
        let result = items.finishSequence()
        // §10.3.3: "[ERR XTTE0780] If the as attribute is specified, then the
        // result evaluated by the sequence constructor … is converted to the
        // required type, using the function conversion rules. It is a type
        // error if this conversion fails" (plan-0135)
        guard let resultType = function.resultType else { return result }
        do {
            return try Coercion.convert(result, to: resultType, function: functionName, position: 0,
                                        in: stylesheet.functionSpace)
        } catch let error as XDMError {
            throw XDMError(.XTTE0780, "the result of \(functionName): \(error.message)")
        }
    }

    /// XSLT 3.0 §2.3.4: "[ERR XTDE0041] It is a dynamic error if the
    /// invocation of the stylesheet specifies a function name and arity
    /// that does not match the expanded QName and arity of a named
    /// stylesheet function defined in the stylesheet, whose visibility is
    /// public or final." Each argument is converted to its parameter's
    /// type by the function conversion rules (XPTY0004), as a call's is.
    func callInitialFunction(_ name: String, _ arguments: [XDMSequence]) throws -> XDMSequence {
        let expanded: String
        do {
            expanded = try StylesheetCompiler.expandName(name, namespaces: stylesheet.staticNamespaces)
        } catch {
            throw XDMError(ErrorCode("XTDE0041"), "initial function \(name): \(error)")
        }
        guard let function = stylesheet.functions.first(where: {
            ($0.namespaceURI.isEmpty ? $0.localName : "Q{\($0.namespaceURI)}\($0.localName)")
                == expanded && $0.parameters.count == arguments.count
        }) else {
            throw XDMError(ErrorCode("XTDE0041"),
                           "no stylesheet function \(name)#\(arguments.count)")
        }
        guard let visibility = function.visibility, ["public", "final"].contains(visibility) else {
            throw XDMError(ErrorCode("XTDE0041"),
                           "stylesheet function \(name)#\(arguments.count) is not public or final")
        }
        // converted by the call itself, as every call's are (plan-0135)
        return try callStylesheetFunction(function.id, arguments)
    }

    /// xsl:evaluate (XSLT 3.0 §10.4). The target expression is the xpath
    /// attribute's string value, parsed in the namespaces of the
    /// namespace-context node (else the instruction's own), with the
    /// stylesheet's functions; its variables are the xsl:with-param
    /// children's and the with-params map's (the map winning), and nothing else in
    /// scope at the instruction; its focus is the context-item's, absent
    /// when that is absent or empty. A static error in it is XTDE3160; a
    /// context item of more than one item XTTE3210; a result converted to
    /// `as` by the function conversion rules (XTTE3210).
    func evaluate(_ instruction: Instruction.Evaluate, _ focus: Focus,
                  _ output: inout ResultBuilder) throws -> XDMSequence {
        let env = focus.environment
        let source = try XPathEvaluator.eval(instruction.xpath, env).map(\.stringValue).joined()
        var namespaces = instruction.namespaces
        if let namespaceContext = instruction.namespaceContext {
            let value = try XPathEvaluator.eval(namespaceContext, env)
            guard value.count == 1, case .node(let node) = value[0] else {
                throw XDMError(ErrorCode("XTTE3170"),
                               "xsl:evaluate namespace-context must be a single node")
            }
            namespaces = node.inScopeNamespaces
        }
        // §10.4.1: "if the same QName is bound in both, the value in the
        // with-params map takes precedence" — the children first, the map
        // over them
        let (supplied, _) = try evaluateArguments(instruction.parameters, focus, &output)
        var variables = supplied
        func variableName(_ name: QName) -> String {
            guard !name.namespaceURI.isEmpty else { return name.localName }
            if let prefix = namespaces.first(where: { $0.value == name.namespaceURI })?.key, !prefix.isEmpty {
                return "\(prefix):\(name.localName)"
            }
            return "Q{\(name.namespaceURI)}\(name.localName)"
        }
        if let withParams = instruction.withParams {
            let value = try XPathEvaluator.eval(withParams, env)
            guard value.count == 1, case .map(let map) = value[0] else {
                throw XDMError(.XPTY0004, "xsl:evaluate with-params must be a map(xs:QName, item()*)")
            }
            for (key, entry) in map.entries {
                guard case .qName(let name) = key.value else {
                    throw XDMError(.XPTY0004, "xsl:evaluate with-params keys must be xs:QName")
                }
                variables[variableName(name)] = entry
            }
        }

        let ir: XPathIR
        do {
            ir = try XPathParser.parse(source, namespaces: namespaces,
                                       defaultElementNamespace: instruction.defaultElementNamespace,
                                       functions: stylesheet.functionSpace)
            if let unbound = ir.freeVariables.first(where: { variables[$0] == nil }) {
                throw XDMError(.XPST0008, "variable $\(unbound) is not a parameter of the target expression")
            }
        } catch let error as ParseDiagnostic {
            throw XDMError(ErrorCode("XTDE3160"), "xsl:evaluate: \(source): \(error.code.value)")
        } catch let error as XDMError where error.code.value.hasPrefix("XPST") {
            throw XDMError(ErrorCode("XTDE3160"), "xsl:evaluate: \(source): \(error.message)")
        }

        var target = env
        target.variables = variables
        target.staticNamespaces = namespaces
        // the default collation in scope at the instruction (§10.4.1)
        if let uri = instruction.defaultCollation {
            target.defaultCollation = try Collation.resolve(uri, base: instruction.staticBase)
            target.defaultCollationURI = uri
        }
        if let base = try instruction.baseURI.map({ try evaluate($0, focus) }) {
            target.staticBaseURI = URIReference.resolve(base, against: instruction.staticBase)
        } else {
            target.staticBaseURI = instruction.staticBase
        }
        target.contextItem = nil
        target.contextPosition = 0
        target.contextSize = 0
        if let contextItem = instruction.contextItem {
            let value = try XPathEvaluator.eval(contextItem, env)
            guard value.count <= 1 else {
                throw XDMError(ErrorCode("XTTE3210"),
                               "xsl:evaluate context-item is a sequence of \(value.count) items")
            }
            if let item = value.first {
                target.contextItem = item
                target.contextPosition = 1
                target.contextSize = 1
            }
        }
        let result = try XPathEvaluator.eval(ir, target)
        guard let type = instruction.declaredType else { return result }
        do {
            return try Coercion.convert(result, to: type,
                                        function: QName(namespaceURI: StylesheetCompiler.xslNamespace,
                                                        localName: "evaluate"),
                                        position: 0, in: stylesheet.functionSpace)
        } catch let error as XDMError {
            throw XDMError(ErrorCode("XTTE3210"), "xsl:evaluate as: \(error.message)")
        }
    }

    /// xsl:merge (XSLT 3.0 §15). Each merge source's input sequences — the
    /// select evaluated once, or once per for-each-item item, or once per
    /// document for-each-source names — are taken with their merge keys,
    /// sorted first when sort-before-merge asks; then all of them merge in
    /// key order (the first source's keys decide: §15.4 makes the sources'
    /// keys compatible), items of equal composite key forming one group,
    /// earlier sources first within it. merge-action runs once per group,
    /// its focus the group's first item, at the group's position among
    /// the groups, with current-merge-group() and current-merge-key().
    func runMerge(_ merge: Instruction.Merge, _ focus: Focus,
                  _ output: inout ResultBuilder) throws {
        var entries: [(item: Item, keys: [AtomicValue?], source: Int)] = []
        var plans: [[SortPlan]] = []
        for (index, source) in merge.sources.enumerated() {
            let sourcePlans = try source.keys.map { try SortPlan($0, self, focus) }
            plans.append(sourcePlans)
            var anchors: [Focus] = []
            if let forEachItem = source.forEachItem {
                let items = try XPathEvaluator.eval(forEachItem, focus.environment)
                for (position, item) in items.enumerated() {
                    anchors.append(makeAnchor(focus, item, position, items.count))
                }
            } else if let forEachSource = source.forEachSource {
                let uris = try XPathEvaluator.eval(forEachSource, focus.environment)
                for (position, uri) in uris.enumerated() {
                    let document = try loadSourceDocument(uri.stringValue, base: source.staticBase)
                    anchors.append(makeAnchor(focus, .node(document), position, uris.count))
                }
            } else {
                anchors.append(focus)
            }
            for anchor in anchors {
                let input = try XPathEvaluator.eval(source.select, anchor.environment)
                var sequence: [(item: Item, keys: [AtomicValue?], source: Int)] = []
                for (position, item) in input.enumerated() {
                    let keyFocus = makeAnchor(anchor, item, position, input.count)
                    sequence.append((item, try sourcePlans.map { try $0.value(of: keyFocus, self) }, index))
                }
                if source.sortBeforeMerge {
                    sequence = try stableSorted(sequence, sourcePlans)
                }
                entries.append(contentsOf: sequence)
            }
        }
        guard let order = plans.first else { return }
        let merged = try stableSorted(entries, order)
        var groups: [[(item: Item, keys: [AtomicValue?], source: Int)]] = []
        for entry in merged {
            if let last = groups.last?.last,
               try zip(order, zip(last.keys, entry.keys)).allSatisfy({
                   try $0.compare($1.0, $1.1) == .orderedSame
               }) {
                groups[groups.count - 1].append(entry)
            } else {
                groups.append([entry])
            }
        }
        let names = Set(merge.sources.compactMap(\.name))
        for (index, group) in groups.enumerated() {
            var scope = makeAnchor(focus, group[0].item, index, groups.count)
            if case .node(let node) = group[0].item { scope.makeCurrent(.node(node)) }
            var parts: [(source: String?, items: XDMSequence)] = []
            for (sourceIndex, source) in merge.sources.enumerated() {
                let items = group.filter { $0.source == sourceIndex }.map(\.item)
                if !items.isEmpty { parts.append((source.name, items)) }
            }
            scope.currentMergeGroup = parts
            scope.currentMergeKey = group[0].keys.compactMap { $0 }
            scope.currentMergeSourceNames = names
            try run(merge.action, scope, &output)
        }
    }

    /// FOCUS moved onto ITEM, at POSITION of SIZE.
    private func makeAnchor(_ focus: Focus, _ item: Item, _ position: Int, _ size: Int) -> Focus {
        var anchor = focus
        anchor.item = item
        anchor.position = position + 1
        anchor.size = size
        return anchor
    }

    /// ENTRIES in key order, stably (an equal key keeps the earlier entry
    /// first), the keys compared by PLANS.
    private func stableSorted(_ entries: [(item: Item, keys: [AtomicValue?], source: Int)],
                              _ plans: [SortPlan]) throws -> [(item: Item, keys: [AtomicValue?], source: Int)] {
        var failure: Error?
        let sorted = entries.enumerated().sorted { lhs, rhs in
            guard failure == nil else { return false }
            for (position, plan) in plans.enumerated() {
                do {
                    let ordering = try plan.compare(lhs.element.keys[position], rhs.element.keys[position])
                    if ordering == .orderedSame { continue }
                    return (ordering == .orderedAscending) != plan.descending
                } catch {
                    failure = error
                    return false
                }
            }
            return lhs.offset < rhs.offset
        }
        if let failure { throw failure }
        return sorted.map(\.element)
    }

    /// The numbers `xsl:number` will format (§12.1).
    func numbering(value: XPathIR?, select: XPathIR?, level: Instruction.NumberLevel,
                   count: Pattern?, from: Pattern?, _ focus: Focus) throws -> [Int] {
        // @value short-circuits everything: the node tree is not
        // consulted at all, which is how xsl:number is used as a plain
        // formatter.
        if let value {
            return try XPathEvaluator.eval(value, focus.environment)
                .atomized()
                .map { atom -> Int in
                    // §12.2: the value is rounded to an integer; one
                    // beyond Int's range is XTDE0980's territory
                    // (not a positive integer that can be formatted)
                    // rather than a trap — `Int(Double)` on 1e300 is a
                    // fatal error that took the whole survey down.
                    if case .number(let n) = atom {
                        let rounded = n.asDoublePublic.rounded()
                        guard rounded.isFinite, let exact = Int(exactly: rounded) else {
                            throw XDMError(ErrorCode("XTDE0980"),
                                           "xsl:number: value \(n.lexicalForm) cannot be formatted")
                        }
                        return exact
                    }
                    return Int(atom.lexicalForm) ?? 0
                }
        }
        let start: any XDMNode
        if let select {
            guard case .node(let node)? = try XPathEvaluator.eval(select, focus.environment).first
            else { return [] }
            start = node
        } else {
            guard let node = focus.node else { return [] }
            start = node
        }

        // With no @count, a node counts nodes of ITS OWN NAME and kind
        // — which is why xsl:number inside a template for `section`
        // numbers sections and not everything.
        let memo = patternMemo
        let matches: (any XDMNode) -> Bool = { candidate in
            if let count { return count.matches(candidate, focus.environment, memo: memo) }
            return candidate.nodeKind == start.nodeKind
                && candidate.nodeName?.localName == start.nodeName?.localName
                && candidate.nodeName?.namespaceURI == start.nodeName?.namespaceURI
        }
        let isBoundary: (any XDMNode) -> Bool = { candidate in
            from.map { $0.matches(candidate, focus.environment, memo: memo) } ?? false
        }

        switch level {
        case .single:
            guard let target = ancestorOrSelf(of: start, matching: matches, until: isBoundary)
            else { return [] }
            return [1 + precedingSiblings(of: target).filter(matches).count]

        case .multiple:
            // Outermost first, which is the order a "2.7.1" reads in.
            var numbers: [Int] = []
            var node: (any XDMNode)? = start
            while let current = node {
                if isBoundary(current) { break }
                if matches(current) {
                    numbers.append(1 + precedingSiblings(of: current).filter(matches).count)
                }
                node = current.parent
            }
            return numbers.reversed()

        case .any:
            // Everything matching that precedes this node at ANY depth
            // — footnotes, not sections — counting from the LAST
            // preceding @from node rather than from the nearest @from
            // ANCESTOR. The two agree whenever the boundary is an
            // ancestor and disagree when a sibling subtree contains
            // one, which is the case the spec's wording is about.
            var root: any XDMNode = start
            while let parent = root.parent { root = parent }
            var count = 0
            for node in keyIndex.flattened(root) {
                if node.isSameNode(as: start) { break }
                if isBoundary(node) { count = 0; continue }
                if matches(node) { count += 1 }
            }
            // §12.2: with nothing counted the place-marker list is empty,
            // and formats to the format's prefix and suffix alone
            // (number-0501), not "0"
            let total = count + (matches(start) ? 1 : 0)
            return total == 0 ? [] : [total]
        }
    }

    private func ancestorOrSelf(of node: any XDMNode,
                                matching: (any XDMNode) -> Bool,
                                until boundary: (any XDMNode) -> Bool) -> (any XDMNode)? {
        var current: (any XDMNode)? = node
        while let candidate = current {
            if boundary(candidate) { return nil }
            if matching(candidate) { return candidate }
            current = candidate.parent
        }
        return nil
    }

    private func precedingSiblings(of node: any XDMNode) -> [any XDMNode] {
        guard let parent = node.parent else { return [] }
        var out: [any XDMNode] = []
        for sibling in parent.children {
            if sibling.isSameNode(as: node) { break }
            out.append(sibling)
        }
        return out
    }

}

/// How `xsl:next-iteration` and `xsl:break` leave the body.
///
/// Thrown, because they are non-local exits from an arbitrarily deep
/// sequence constructor — inside an xsl:if inside an xsl:for-each —
/// and a return value would have to be checked and re-propagated at
/// every level, which is the same unwinding written by hand and
/// forgotten in one place.
///
/// Not an XDMError: it is control flow and must never surface to a
/// caller as a diagnostic. The iterate arm catches both cases.
/// `@unchecked Sendable`: `Error` is Sendable-refining, and the
/// payload carries `Item`s, which reach nodes (classes). The signal
/// is thrown and caught INSIDE one `xsl:iterate` on one thread — it
/// is control flow within a run, never a value handed across one —
/// so the exemption states a fact rather than hiding a question. It
/// becomes a checked conformance when nodes become Sendable.
enum IterationSignal: Error, @unchecked Sendable {
    case next([String: XDMSequence])
    case stop
}

/// The result sink — ONE interpreter, two output shapes.
///
/// A cursor rather than a return value: instructions APPEND, and
/// several of them (`xsl:for-each` over an empty sequence, an
/// `xsl:if` that fails) legitimately append nothing. Returning nodes
/// up the call chain would make "produced nothing" and "produced an
/// empty thing" easy to confuse.
///
/// Tree mode is the incumbent and its behaviour is pinned by the whole
/// existing suite. Piece mode writes a `PieceDocument` — records over
/// byte slices, names interned once, typed values retained — and is
/// pinned to tree mode by the MODE DIFFERENTIAL, which serialises
/// every corpus transform both ways and requires identical bytes.
///
/// A class rather than the struct it replaced: fragments must follow
/// their parent's mode, secondary documents collect across scopes,
/// and the `inout` threading the interpreter already does is
/// unaffected by the change of container.
final class ResultBuilder {
    enum Sink {
        case tree(TreeSink)
        case pieces(PieceBuilder)
        /// A body whose result is a SEQUENCE, not a tree — see
        /// SequenceSink for which containers those are and why.
        case sequence(SequenceSink)
    }
    var sink: Sink

    /// True while the last thing appended was an ATOMIC VALUE — §5.7.1's
    /// "any atomic value in the sequence is cast to a string … a single
    /// space is inserted between adjacent atomic values". Adjacent in the
    /// SEQUENCE, which spans instructions: two xsl:copy or xsl:sequence
    /// instructions in a row each contribute one atomic, and the space
    /// between them is no single instruction's to write. Every other
    /// append clears it.
    private var afterAtomic = false

    /// ATOM as content: its string value, a space before it when an
    /// atomic value came immediately before.
    func appendAtomic(_ atom: AtomicValue) {
        let separated = afterAtomic
        appendText(separated ? " " + atom.lexicalForm : atom.lexicalForm)
        afterAtomic = true
    }

    init(root: TreeNode) { sink = .tree(TreeSink(root: root)) }
    init(pieces: PieceBuilder) { sink = .pieces(pieces) }
    init(sequence: SequenceSink) { sink = .sequence(sequence) }

    /// A builder that yields ITEMS. See SequenceSink.
    static func sequence() -> ResultBuilder { ResultBuilder(sequence: SequenceSink()) }

    /// True where the next item produced is a TOP-LEVEL item of a
    /// sequence result rather than content of an element being built.
    /// TRANSFORMER.APPEND asks, because xsl:sequence's atomics and
    /// nodes must survive as items there and become text or copies
    /// everywhere else.
    var collectsTopLevelItems: Bool {
        if case .sequence(let s) = sink { return s.isAtTopLevel }
        return false
    }

    /// Append ITEM as a top-level item. Only meaningful where
    /// COLLECTSTOPLEVELITEMS is true.
    func appendItem(_ item: Item) {
        afterAtomic = false
        guard case .sequence(let s) = sink else {
            preconditionFailure("appendItem on a builder that does not collect items")
        }
        s.appendItem(item)
    }

    /// The finished SEQUENCE. Only a sequence builder has one.
    func finishSequence() -> XDMSequence {
        guard case .sequence(let s) = sink else {
            preconditionFailure("finishSequence on a builder that builds a tree")
        }
        return s.items
    }

    /// A fragment builder in THIS builder's mode — xsl:variable
    /// bodies, message bodies, result-documents. The mode is why this
    /// exists: a piece-mode transform whose variables were trees would
    /// pay the conversion at every boundary the piece table removes.
    func freshFragment() -> ResultBuilder {
        switch sink {
        case .tree: return ResultBuilder(root: TreeNode(kind: .document))
        case .pieces: return ResultBuilder(pieces: PieceBuilder())
        // A TREE is being asked for from inside a sequence body — an
        // xsl:variable with no `as` inside an xsl:function, say. It
        // is a tree, so it gets a tree builder; the sequence-ness of
        // the enclosing body does not propagate into it.
        case .sequence: return ResultBuilder(root: TreeNode(kind: .document))
        }
    }

    /// The finished fragment as a document node.
    func finishFragment() -> any XDMNode {
        switch sink {
        case .tree(let tree):
            tree.root.sealDocumentOrder()
            return tree.root
        case .pieces(let builder):
            return builder.rootNode
        case .sequence:
            // Enumerated, not defaulted: the codebase's most-repeated
            // bug is a catch-all arm taking the behaviour of a case
            // nobody considered. A sequence has no document to finish.
            preconditionFailure("finishFragment on a sequence builder — call finishSequence")
        }
    }

    func startElement(_ name: QName) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.startElement(name)
        case .pieces(let pieces): pieces.startElement(name)
        case .sequence(let seq): seq.startElement(name)
        }
    }

    /// The element just started was built by a stylesheet element whose
    /// static base is BASE (`TreeNode.constructedBaseURI`); the piece sink
    /// keeps no base.
    func setConstructedBase(_ base: String) {
        switch sink {
        case .tree(let tree): tree.setConstructedBase(base)
        case .pieces: break
        case .sequence(let seq): seq.setConstructedBase(base)
        }
    }

    func endElement() {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.endElement()
        case .pieces(let pieces): pieces.endElement()
        case .sequence(let seq): seq.endElement()
        }
    }

    /// xsl:copy and the shallow-copy rule: the copied ELEMENT's namespace
    /// nodes, on the element just started (`NamespaceCopy` decides which).
    func copyNamespaces(of element: any XDMNode, preserving: Bool = true) {
        for (prefix, uri) in NamespaceCopy.declarations(of: element, preserving: preserving).declare {
            declareNamespace(prefix, uri)
        }
    }

    func declareNamespace(_ prefix: String, _ uri: String) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.declareNamespace(prefix, uri)
        case .pieces(let pieces): pieces.declareNamespace(prefix, uri)
        case .sequence(let seq): seq.declareNamespace(prefix, uri)
        }
    }

    /// inherit-namespaces="no": the element just started does not pass
    /// its namespaces to its children (`XDMNode.childrenInheritNamespaces`).
    func refuseNamespaceInheritance() {
        switch sink {
        case .tree(let tree): tree.refuseNamespaceInheritance()
        case .pieces(let pieces): pieces.refuseNamespaceInheritance()
        case .sequence(let seq): seq.refuseNamespaceInheritance()
        }
    }

    func addAttribute(_ name: QName, _ value: String,
                      retaining atomic: AtomicValue? = nil) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.addAttribute(name, value)
        case .pieces(let pieces): pieces.addAttribute(name, value, retaining: atomic)
        case .sequence(let seq): seq.addAttribute(name, value)
        }
    }

    /// DISABLEOUTPUTESCAPING marks the text for the serializer (§26.2);
    /// the piece sink keeps no mark.
    func appendText(_ string: String, retaining atomic: AtomicValue? = nil,
                    disableOutputEscaping: Bool = false) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.appendText(string, disableOutputEscaping: disableOutputEscaping)
        case .pieces(let pieces): pieces.appendText(string, retaining: atomic)
        case .sequence(let seq): seq.appendText(string, disableOutputEscaping: disableOutputEscaping)
        }
    }

    func appendComment(_ string: String) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.appendComment(string)
        case .pieces(let pieces): pieces.appendComment(string)
        case .sequence(let seq): seq.appendComment(string)
        }
    }

    func appendProcessingInstruction(_ target: String, _ data: String) {
        afterAtomic = false
        switch sink {
        case .tree(let tree): tree.appendProcessingInstruction(target, data)
        case .pieces(let pieces): pieces.appendProcessingInstruction(target, data)
        case .sequence(let seq): seq.appendProcessingInstruction(target, data)
        }
    }

    /// xsl:copy-of / xsl:sequence of a node. In tree mode this is the
    /// deep copy it always was; in piece mode a scaffold subtree is
    /// THE BLIT — records referencing the source's own buffers.
    func appendCopyOf(_ node: any XDMNode, preservingNamespaces: Bool = true) {
        afterAtomic = false
        // A namespace node is not a child: in the content of an element
        // (§5.7.1, which places them with the attributes, XTDE0410) it
        // becomes one of the element's namespaces, so its copy is the
        // declaration, through the one namespace door every sink has.
        // The tree sink built a namespace-KIND child here and the piece
        // sink dropped it.
        if node.nodeKind == .namespace {
            declareNamespace(node.nodeName?.localName ?? "", node.stringValue)
            return
        }
        // §5.7.1: "Zero-length text nodes within the sequence are
        // removed" from CONTENT. A sequence's top level is not content,
        // so a zero-length text node survives there (§11.4).
        if node.nodeKind == .text, node.stringValue.isEmpty, !collectsTopLevelItems { return }
        switch sink {
        case .tree(let tree):
            tree.append(TreeNode.deepCopy(of: node, sealed: false,
                                          preservingNamespaces: preservingNamespaces))
        case .pieces(let pieces):
            pieces.appendCopy(of: node, preservingNamespaces: preservingNamespaces)
        case .sequence(let seq):
            seq.appendCopyOf(node, preservingNamespaces: preservingNamespaces)
        }
    }
}

/// The original tree sink, verbatim.
final class TreeSink {
    let root: TreeNode
    private var stack: [TreeNode]

    init(root: TreeNode) {
        self.root = root
        stack = [root]
    }

    private var current: TreeNode { stack[stack.count - 1] }

    func startElement(_ name: QName) {
        let element = TreeNode(kind: .element, name: name)
        current.appendChild(element)
        stack.append(element)
    }

    func setConstructedBase(_ base: String) { current.constructedBaseURI = base }

    /// Record a namespace DECLARATION on the element being built.
    ///
    /// Stored on the node rather than written as an attribute: the
    /// serialiser already re-declares what a name needs, and an
    /// attribute would also show up on the attribute axis, where a
    /// namespace node is not.
    func declareNamespace(_ prefix: String, _ uri: String) {
        current.namespaceDeclarations[prefix] = uri
    }

    func refuseNamespaceInheritance() { current.childrenInheritNamespaces = false }

    func endElement() {
        precondition(stack.count > 1, "endElement without a matching startElement")
        stack.removeLast()
    }

    func addAttribute(_ name: QName, _ value: String) {
        // `addAttribute` on TreeNode replaces one of the same name.
        current.addAttribute(TreeNode(kind: .attribute, name: name, content: value))
    }

    func appendText(_ string: String, disableOutputEscaping: Bool = false) {
        // merged with a text node before it (§5.7.1)
        current.appendText(string, disableOutputEscaping: disableOutputEscaping)
    }

    func appendComment(_ string: String) {
        current.appendChild(TreeNode(kind: .comment, content: string))
    }

    func appendProcessingInstruction(_ target: String, _ data: String) {
        current.appendChild(TreeNode(kind: .processingInstruction,
                                     name: QName(localName: target), content: data))
    }

    /// Append an already-built subtree — `xsl:copy-of`'s output.
    func append(_ node: TreeNode) {
        if node.nodeKind == .attribute {
            current.addAttribute(node)
        } else if node.nodeKind == .document {
            // A copied document node contributes its CHILDREN: a
            // document inside an element is not a thing the data model
            // has, and nesting one would produce a tree no serializer
            // could print.
            for child in node.childNodes {
                if child.nodeKind == .text { current.appendText(child.characterContent) }
                else { current.appendChild(child) }
            }
        } else if node.nodeKind == .text {
            current.appendText(node.characterContent, disableOutputEscaping: node.disableOutputEscaping)
        } else {
            current.appendChild(node)
        }
    }
}

/// A sink whose result is a SEQUENCE OF ITEMS rather than a tree.
///
/// XSLT 3.0 §5.7 (anchor `sequence-constructors`) gives a CLOSED LIST of
/// the containers whose content becomes a tree: "The sequence may be used
/// to construct the content of a new element or document node. This
/// happens when the sequence constructor appears as the content of a
/// literal result element, or of one of the instructions xsl:copy,
/// xsl:element, xsl:document, xsl:result-document, xsl:assert, or
/// xsl:message. It also happens when the sequence constructor is
/// contained in one of the elements xsl:variable, xsl:param, or
/// xsl:with-param, when this instruction has no as attribute."
///
/// Everything OFF that list returns the sequence itself — an
/// xsl:function body ("The result of the function is the result of
/// evaluating the contained sequence constructor", `function-result`),
/// an xsl:accumulator rule, and a variable-binding element that carries
/// `as`. This sink is what those use.
///
/// WHAT IT DOES, in one rule: anything produced at DEPTH ZERO is an item;
/// anything produced inside an element being built attaches to that
/// element exactly as TreeSink attaches it. So `<xsl:attribute/>` at the
/// top of a function body is a parentless ATTRIBUTE item (§5.7: "a
/// literal result element is evaluated to create a new parentless
/// element node"), `<xsl:sequence select="25"/>` is the integer 25 and
/// not the text "25", and `<a/><b/>` is two items and not one document.
///
/// ▶ This replaces a special case. `sequenceValue(of:)` recognised ONE
/// body shape — `xsl:variable* xsl:sequence` — and every other body fell
/// silently to a tree wrapped in a document node, so
/// `count(f:attribute('x','y'))` was 1 where the REC owes 2. The general
/// rule was never written; its one instance was.
final class SequenceSink {
    private(set) var items: XDMSequence = []
    private var stack: [TreeNode] = []

    var isAtTopLevel: Bool { stack.isEmpty }

    private var current: TreeNode? { stack.last }

    /// A top-level ITEM, as it is. A node reaching here from
    /// xsl:sequence is returned without a copy — xsl:sequence
    /// "selects" a node, it does not construct one, and identity is
    /// observable (`f:f() is $n`). xsl:copy-of arrives through
    /// APPENDCOPYOF instead, which copies, because that instruction does.
    func appendItem(_ item: Item) {
        precondition(isAtTopLevel, "appendItem below the top level")
        items.append(item)
    }

    func startElement(_ name: QName) {
        let element = TreeNode(kind: .element, name: name)
        if let current {
            current.appendChild(element)
        } else {
            // A parentless element: the item is recorded NOW, and its
            // children attach to it as they are built.
            items.append(.node(element))
        }
        stack.append(element)
    }

    func setConstructedBase(_ base: String) { current?.constructedBaseURI = base }

    func endElement() {
        precondition(!stack.isEmpty, "endElement without a matching startElement")
        let finished = stack.removeLast()
        // A top-level tree is complete when its root closes: it is only
        // then that document order can be assigned over it.
        if stack.isEmpty { finished.sealDocumentOrder() }
    }

    /// Inside an element being built, a namespace of it; at depth zero a
    /// parentless namespace node ITEM (§11.7: "the result of evaluating
    /// the xsl:namespace instruction is a single node, the newly
    /// constructed namespace node"). Dropped there until 2026-10-19, which the survey
    /// saw only once `as="namespace-node()"` was enforced (mode-0009).
    func declareNamespace(_ prefix: String, _ uri: String) {
        if let current { current.namespaceDeclarations[prefix] = uri }
        else { items.append(.node(NamespaceAxis.parentless(prefix: prefix, uri: uri))) }
    }

    func refuseNamespaceInheritance() { current?.childrenInheritNamespaces = false }

    func addAttribute(_ name: QName, _ value: String) {
        let attribute = TreeNode(kind: .attribute, name: name, content: value)
        if let current { current.addAttribute(attribute) }
        else { items.append(.node(attribute)) }
    }

    /// At depth zero a zero-length string is still a TEXT NODE — §11.4:
    /// "It is possible to construct text nodes whose string value is
    /// zero-length" (`<xsl:value-of select="''"/>`, `<xsl:text/>`), and
    /// `as="text()"` counts it. Only content construction drops one
    /// (§5.7.1), which is the element branch here, `ResultBuilder.appendCopyOf`
    /// and `simpleContentString`.
    func appendText(_ string: String, disableOutputEscaping: Bool = false) {
        let text = TreeNode(kind: .text, content: string)
        text.disableOutputEscaping = disableOutputEscaping
        if let current {
            guard !string.isEmpty else { return }
            current.appendChild(text)
        } else {
            items.append(.node(text))
        }
    }

    func appendComment(_ string: String) {
        let comment = TreeNode(kind: .comment, content: string)
        if let current { current.appendChild(comment) }
        else { items.append(.node(comment)) }
    }

    func appendProcessingInstruction(_ target: String, _ data: String) {
        let pi = TreeNode(kind: .processingInstruction,
                          name: QName(localName: target), content: data)
        if let current { current.appendChild(pi) }
        else { items.append(.node(pi)) }
    }

    /// xsl:copy-of's output: a COPY, parentless at the top level.
    func appendCopyOf(_ node: any XDMNode, preservingNamespaces: Bool = true) {
        let copy = TreeNode.deepCopy(of: node, sealed: false,
                                     preservingNamespaces: preservingNamespaces)
        if let current {
            if copy.nodeKind == .attribute { current.addAttribute(copy) }
            else if copy.nodeKind == .document {
                for child in copy.childNodes { current.appendChild(child) }
            } else { current.appendChild(copy) }
        } else {
            copy.sealDocumentOrder()
            items.append(.node(copy))
        }
    }
}

/// The current output URI (XSLT 3.0 §25.3): one per run, set and restored
/// as xsl:result-document, stylesheet functions and global variables enter
/// and leave, read by every focus's environment.
final class OutputState {
    var current: String?
}
