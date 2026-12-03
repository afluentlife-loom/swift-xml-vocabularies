# Function Space — Specification

**Phase A of the protocol in `docs/function-space-brief.md`.** Written
2026-08-19 against HEAD `098a5b9` (branch `concurrency/level-2-readers`).
Answers brief §5; the §9 API table is what phase B tests against;
the review brief for phase C is `docs/function-space-review-brief.md`.
No tests and no implementation were written by this session. Every
code claim carries a `file:line` at `098a5b9`; every spec claim names
the section of XSLT 3.0 / XPath 3.1 / F&O 3.1 it rests on. Where the
spec DEPARTS from `docs/TRIE-INTERNING.md` it says so in §11, with
the reason; the assessment's "Where a trie is NOT the answer" section
is inherited unchanged and the scaffold is not touched (the brief's 1.5).

---

## 0. The one-paragraph version

A **`FunctionSpace`** is an immutable, `Sendable` table of every
function an expression may call, each identified by a dense
**`FunctionID`** (an `Int32` row index). Its rows are filled in three
tiers that never interleave: tier 0 — the built-ins, enumerated and
numbered by the CL emitter from the engine's own namespace packages;
tier 1 — Swift functions a host registers through a `Builder`
before anything is parsed; tier 2 — `xsl:function` declarations,
collected by a pre-pass over the flattened include/import tree and
appended by the XSLT compiler. **Every function name in the IR is
resolved to an id when the expression is parsed** (or, for the
conformance corpus, when the CL-emitted IR is decoded): unknown name,
wrong arity and unbound prefix are `ParseDiagnostic`s with a span,
never runtime errors, and the evaluator indexes the space's columns
by id — no hashing, no arity scan, no name-keyed table on the hot
path. The id's metadata is a **property list**: one column per
property (name, arity, tier, implementation, argument policy,
signature, …), sparse where nothing is declared, open to more
columns without touching ids or IR. Dynamic paths
(`fn:function-lookup`, `fn:function-available`, `xsl:evaluate`)
resolve through the same space and get the same ids. The resolver is
an ordinary dictionary; its contract (`resolve → FunctionID?`, and
`arities(of:)` for diagnostics) is what a byte-trie replaces in phase
2 without changing anything else.

## 1. Scope

In scope (this arc, D builds it): `FunctionID`, `FunctionSpace`,
`FunctionSpace.Builder`; the tier-0 table emitted by CL; the IR
change; parse-time and decode-time resolution; the evaluator's
id-indexed dispatch; the `xsl:function` pre-pass with import
precedence and XTSE0740/XTSE0080/XTSE0770; the host `register` API
with optional signature-driven coercion; `as` on `xsl:function`
and its `xsl:param`s through the same coercion path; removal of the
runtime by-name paths (§8); `fn:function-lookup` and
`fn:function-available` (neither exists in the Swift engine today);
the QT3 decoder's resolution step.

Out of scope, named so nobody builds it by accident: the trie (§12);
`xsl:package` / `xsl:use-package` / `xsl:override` / `visibility`
(§6.4 says what happens to the attributes); XSLT 1.0
backwards-compatible behaviour (the engine has none — `grep -rn
backwardsCompat Sources/` is empty) and therefore the XTDE1425
fallback binding, for which §6.6 names the hook; `xsl:evaluate` as an
instruction (§6.7 states its contract so that the mechanism is
testable without it); the CL back-port (§13); `nameMatches` by
interned id (the brief's 1.5).

## 2. The engine as it exists — measured

Re-verified at `098a5b9` (commands in the brief's 3; all rows held). Facts
the brief did not carry, each of which shaped an answer below:

| # | fact | where | shapes |
|---|---|---|---|
| F1 | The arrow operator RE-ARITIES a call after it is parsed: `$x => f(y)` parses `f(y)` then rebuilds `functionCall` with `[a] + arguments` | `Parser.swift:450-456` | §4.4 |
| F2 | There are TWO front ends. The QT3 harness decodes CL-emitted IR (`"call"` head → `.functionCall(ns, local)` by name); the parser is never involved; a decode failure counts as *unsupported* | `Tests/XPathTests/QT3ConformanceTests.swift:25-80` | §4.5, §9 |
| F3 | `xsl:include`/`xsl:import` compile the sub-module recursively to a complete `Stylesheet` and merge; every expression in a module is parsed during that module's own compile; functions carry no import precedence; merge is `append(contentsOf:)` in document order; call is `first(where:)` | `Compiler.swift:142-190`, `Transformer.swift:1397` | §6.4 |
| F4 | `Stylesheet.Function` has no result type and `Parameter` no `as`; `Focus.item` is non-optional and a function body runs with `.atomic(.string(""))` as its "absent" context item | `Instruction.swift:383-390`, `Transformer.swift:1415` | §6.8 |
| F5 | `ArgConventions` is keyed by NAME (positions apply across arities) and lives in target `XDMGenerated`; `FunctionSignatures` is keyed by `name#arity` in target `XPath` | `XDMGenerated/ArgConventions.generated.swift:25`, `XPath/FunctionSignatures.generated.swift:41` | §5 |
| F6 | `map:`/`array:` are `switch (name, arity)` with no table; `math:` is a predeclared prefix with NO implementations (`math:pi()` is XPST0017 at eval today); `xs:` constructors are `switch localName`; `functionItem` lets ANY map:/array:/xs: name through at reference time | `MapArrayFunctions.swift:68`, `Constructors.swift:66,81`, `FunctionRegistry.swift:68-72` | §5.3 |
| F7 | Typed function tests answer by LOCAL NAME (`FunctionSignatures.signature(name.localName, …)`), so `my:abs#1` borrows `fn:abs`'s signature; `XDMFunction.parameterTypes/returnType` are never populated | `SequenceType.swift:201`, `XPathEvaluator.swift:232,306` | §4.6 |
| F8 | `XPathIR`, `Instruction`, `XPathEnvironment` are not `Sendable`; `FunctionImplementation` is `@Sendable` | `XPathIR.swift:17`, `Instruction.swift:137`, `FunctionRegistry.swift:11` | §3.3 |
| F9 | The compiler is static functions with no context object (`parse(_:on:)`); the evaluator is `static eval(ir, env)` — the space can reach it only through `XPathEnvironment` | `Compiler.swift:853`, `Pattern.swift:340`, `XPathEvaluator.swift:26` | §3.4 |
| F10 | XTSE0770 is in NEITHER spec-code table; XTSE0080 (reserved namespace) is the code for "a stylesheet may not redefine `fn:count`" | `../src/eval/spec-codes.lisp`, `XDM/SpecCodes.generated.swift` | docs/function-space-spec.md §6.6, docs/function-space-spec.md §10 |
| F11 | XSLT 3.0 §3.9.1 + §24.1: outside XSLT 1.0 behaviour an unavailable function call — foreign namespace included — is a STATIC error XPST0017 ("Note: When XSLT 1.0 behavior is not enabled, this is a static error"); under 1.0 behaviour it binds to a fallback error function raising XTDE1425 when evaluated. The CL engine (`eval.lisp:~2920`) applies the 1.0 rule unconditionally — a CL divergence, not ours to change here | w3.org/TR/xslt-30 (fetched 2026-08-19) | §6.6 |
| F12 | CL's universe of built-ins is the exported, fbound symbols of the namespace packages: `fn` 161, `math` 14, `map` 11, `array` 18; arity ranges come from lambda lists via `cl-function-accepts-arity-p`; `concat`'s `&rest` accepts 0 where XPath says ≥ 2 — `*fn-variadic-signatures*` carries the truth | image probe 2026-08-19 | §5.1 |
| F13 | No function-conversion machinery and no inline-function IR exist in Swift; `SequenceType.matches(_:)` exists and takes no environment | `SequenceType.swift:153` | §6.5 |

## 3. The model

### 3.1 `FunctionID`

```swift
// Target XDM (the kernel), so XDMFunction can carry one. No dependencies.
public struct FunctionID: Hashable, Sendable, Comparable {
    public let raw: Int32
}
```

An id is a row index into ONE space and is meaningful only against
that space or a space that extends it (§3.2). **Ids are not stable
across engine versions and nothing may persist them** — they are not
written to disk, not serialised into IR JSON (the QT3 bundle carries
names), and not compared across processes. The only coupling is
between generated files of one commit, and `check-drift` guards that.

### 3.2 `FunctionSpace` — one flattened table, three tiers

```swift
public final class FunctionSpace: Sendable {
    public static let builtins: FunctionSpace             // tier 0 only

    public enum Tier: Sendable { case builtin, host, stylesheet }
    public enum Arity: Sendable, Equatable { case fixed(Int); case variadic(minimum: Int) }

    public var count: Int { get }                         // rows
    public func tierRange(_ tier: Tier) -> Range<Int32>   // contiguous, in tier order
    public func extends(_ other: FunctionSpace) -> Bool   // other's rows are a prefix of mine

    // Resolution — the replaceable resolver (§12). Parse time, decode time, dynamic paths.
    public func resolve(namespace: String, localName: String, arity: Int) -> FunctionID?
    public func arities(namespace: String, localName: String) -> [Arity]   // [] = no such name
    // Convenience over resolve for the runtime callers that hold a QName.
    public func lookup(_ name: QName, arity: Int) -> FunctionID?

    // The property list — one accessor per column, all O(1) by id.raw.
    public func name(of id: FunctionID) -> QName
    public func arity(of id: FunctionID) -> Arity
    public func tier(of id: FunctionID) -> Tier
    public func implementation(of id: FunctionID) -> FunctionImplementation?   // nil = declared, not implemented here
    public func argumentPolicy(of id: FunctionID) -> ArgumentPolicy
    public func signature(of id: FunctionID, arity: Int) -> FunctionSignature?   // synthesised for variadic
}
```

- **Flattened, not chained.** A space built by extending another
  COPIES the parent's columns (tier 0 is ~250 rows; a copy is
  microseconds)

  > ▶ **CORRECTION (C, 2026-08-19): tier 0 is 333 rows, not ~250.**
  > Counted in the image: 204 fbound exported symbols across
  > `com.afluentlife.fn|math|map|array` expand to **289 rows** by
  > §5.1's own rule (161 fn: names → 240 rows, math 14 → 14, map 11 →
  > 14, array 18 → 21; 73 names carry `&optional`), plus **44** `xs:`
  > constructor rows (`AtomicTypes.all` is 46, minus `anyAtomicType`
  > and `NOTATION`). The argument is unaffected — a 333-row copy is
  > still microseconds — but D should size the arrays from the count,
  > not from the prose.

 so the hot path is `columns[id.raw]` with no parent
  pointer. `extends(_:)` answers the identity question by comparing
  the prefix (row count + a build token), which is what lets an
  expression parsed against the host's space evaluate in the
  stylesheet's space that extends it. Reason: spaces are built a
  handful of times per process and read billions of times.
- **Resolution shadows by tier, latest wins, except where §6.5 says
  otherwise.** `resolve` is a dictionary from `(namespace, local)` to
  the rows of that name; among rows accepting the arity, the one from
  the highest tier wins (tier 2 over tier 1 — the `xsl:function`
  beats the host's function unless `override-extension-function="no"`,
  §6.5). Tier 0 can never be shadowed because tiers 1 and 2 may not
  declare into its namespaces (§6.5, XTSE0080).
- **A row without an implementation is not in scope for this
  processor.** `resolve` returns nil for it; the diagnostic says so
  distinctly (§6.6). The row still exists — the table is the CL
  universe — so `check-drift` and the Swift coverage test see the
  gap by name. This is what makes `math:pi#0` XPST0017 at parse
  rather than at eval, which it is today (F6).
- **`lookup` is `resolve`.** The assessment sketched two methods; they
  are one function with two spellings of the name argument. Kept as
  an overload, not a second resolver, so the dynamic paths cannot
  drift from the static one.

The columns, with their sparseness rule:

| column | type | tier 0 | tier 1 | tier 2 | sparse means |
|---|---|---|---|---|---|
| `name` | `QName` | emitted | registered | declared | never sparse |
| `arity` | `Arity` | emitted (F12 rule) | registered | `count(xsl:param)` | never sparse |
| `tier` | `Tier` | — | — | — | never sparse |
| `implementation` | `FunctionImplementation?` | joined by name at static init from `FunctionEntry` / map / array / `Constructors` | the closure | the trampoline (§6.8) | not implemented by this engine |
| `argumentPolicy` | `ArgumentPolicy` | `.conventions(list)` for `fn:` rows with an entry, `.conventions([])` for `fn:` rows without (= all-atomic default, §5.2), `.raw` for map/array/xs | `.signature` if given else `.raw` | `.signature` if any `as`, else `.raw` | never sparse (default `.raw`) |
| `signature` | `FunctionSignature?` | emitted (92 rows + variadic rule) | as given | from `as` | no declared signature → typed function tests answer by arity alone |

`ArgumentPolicy` is the one new enum:

```swift
public enum ArgumentPolicy: Sendable {
    /// F&O conventions, by position; positions past the list atomize. Today's `coerceArguments`.
    case conventions([ArgConvention])
    /// Arguments arrive as evaluated — map:/array:/xs: rows, and any function that declared nothing.
    case raw
    /// XPath 3.1 §3.1.5.2 function conversion rules on each argument, and the result checked against
    /// the declared result type (§6.5). Hosts with a signature; xsl:function with `as`.
    case signature(FunctionSignature)
}
```

The list of columns is open (the assessment's point): a later
"context-dependent" or "deterministic" column is one more array and
one more accessor, no id or IR change.

### 3.3 Sendable story

`FunctionSpace` is `final class … : Sendable` because every column
is: `QName` is `Sendable`; `FunctionImplementation` is `@Sendable`;
`ArgConvention`, `FunctionSignature`, `SequenceType` are `Sendable`.
**Tier-2 bodies (`[Instruction]`, `XPathIR`) are not `Sendable` (F8)
and therefore do not live in the space.** The space holds for an
`xsl:function` only its row and a trampoline closure (§6.8); the
compiled body stays on `Stylesheet.functions`, indexed in id order.
`Builder` is a `struct`, not `Sendable`, used on one thread and
consumed by `build()`. `XPathEnvironment` gains a `let`-like field
holding the space; the environment is not `Sendable` today and this
does not change that.

### 3.4 How the space reaches the parser and the evaluator

```swift
// Parser
public init(_ source: String, namespaces: [String: String] = .predeclared,
            defaultElementNamespace: String = "",
            functions: FunctionSpace = .builtins) throws
public static func parse(_ source: String, namespaces: [String: String],
                         defaultElementNamespace: String = "",
                         functions: FunctionSpace = .builtins) throws -> XPathIR
public static func parse(_ source: String, functions: FunctionSpace = .builtins) throws -> XPathIR
public static func parseRecovering(_ source: String, functions: FunctionSpace = .builtins)
    -> (tree: XPathIR, diagnostics: [ParseDiagnostic])

// Environment
public struct XPathEnvironment {
    public var functions: FunctionSpace = .builtins          // the ONLY route to the evaluator (F9)
    public var stylesheetFunctions: ((FunctionID, [XDMSequence]) throws -> XDMSequence)?   // §6.8; replaces functionLookup
    …
}
```

**Invariant:** an IR parsed against space S is evaluated only in an
environment whose `functions.extends(S)`. Violation is a HOST bug,
not a user error: the evaluator `precondition`s `id.raw <
env.functions.count` (one compare, already paid by the bounds check)
and traps with a message naming the id. It does not invent an XPath
error code for a programming error.

The XSLT compiler takes the space as a parameter and returns the one
it built:

```swift
public static func compile(source: String, baseURI: String = "",
                           resolve: ModuleResolver? = nil,
                           functions: FunctionSpace = .builtins) throws -> Stylesheet
public struct Stylesheet { public let functionSpace: FunctionSpace; … }
```

and `Transformer` sets `env.functions = stylesheet.functionSpace` in
every environment it builds (`Focus.environment`,
`Transformer.swift:84-99`) and installs `env.stylesheetFunctions`
once per transform. Host and stylesheet compose by **layering**: the
host's space (tiers 0+1) is the parent the compiler extends with
tier 2; there is no merging of two independently built spaces, and
the Builder refuses to extend a space that already has tier-2 rows
(`FunctionSpaceError.alreadyHasStylesheetTier`) — one stylesheet,
one tier 2. Reason: the XSLT precedence rules (§6.4) are defined over
ONE package's declarations; two tier-2 layers would need an ordering
the spec does not give.

### 3.5 The IR

```swift
case functionCall(FunctionID, arguments: [XPathIR])
case namedFunctionRef(FunctionID, arity: Int)     // arity carried: it is what the ITEM has, and for a variadic id it is not derivable
```

No by-name case survives (brief §4.2). The `hostFunctionCall` split
the assessment first proposed is not built (the brief's 5.9). Partial
application stays `functionCall` with `.argumentPlaceholder`
arguments, exactly as today (`XPathEvaluator.swift:216-246`). The
`arguments.count` of a call to a variadic id IS its arity; nothing
else is stored.

`XPathIRVocabulary.generated.swift` / `IRCoverage.swift` list heads,
not payloads; the head `call` is unchanged and the coverage test
keeps passing.

## 4. Resolution

### 4.1 What is resolved, and when

| site | today | after |
|---|---|---|
| `f(args)` | name kept; `FunctionLibrary.call` hashes at eval | `resolve(ns, local, args.count)` when the call node is FINAL (§4.4); nil → XPST0017 `ParseDiagnostic` |
| `f#n` | name kept; `functionItem` raises at eval | `resolve(ns, local, n)` at parse; nil → XPST0017 |
| `$x => f(y)` | rebuilt at arity+1 | resolved at arity+1 (§4.4) |
| `f(?, 1)` | name kept | `functionCall(id, …)`; the item's arity is the hole count |
| CL IR `"call"` (QT3 decoder) | name kept | `FunctionSpace.builtins.resolve`; nil → the decoder THROWS `XDMError(.XPST0017)` so the harness counts it as raised, not unsupported (F2) |
| `fn:function-lookup(Q, n)` | not implemented | `env.functions.lookup(Q, n)` at eval; nil → `()` |
| `fn:function-available` | not implemented | `env.functions.arities(…)`; §6.7 |
| `xsl:evaluate` | not implemented | parse with `functions: env.functions` (§6.7) |

### 4.2 Name → (namespace, local)

Unchanged for bound prefixes (`Parser.swift:920-931`: static context
first, predeclared second; unprefixed → `fn:`; `Q{uri}local`).
**Changed for an unbound prefix**: it is XPST0081 at parse, span on
the prefix, as name tests already do (`Parser.swift:90-105`) and as
XPath 3.1 §2.4.1 requires ("a QName used in an expression contains a
namespace prefix that cannot be expanded"). Today the spelling is
kept so XPST0017 at eval can name it (`Parser.swift:912-916`); with
resolution at parse there is no later site to defer to, and the CL
engine makes the same distinction (`eval.lisp:2880-2916`). ▸ *C: check
the QT3 corpus's expectation for an unbound prefix in a function
call (K2-FunctionCallExpr family) — this is the one decision here
that can move conformance counts.*

### 4.3 Arity matching

A row matches arity `n` if `arity == .fixed(n)` or `arity ==
.variadic(min)` with `n >= min`. Among the rows of a name that match,
the highest tier wins (§3.2). A name with rows but none matching is
"wrong arity"; a name with no rows is "unknown"; a name whose only
matching rows have no implementation is "not implemented" — three
diagnostics, one code (§6.6).

### 4.4 Where in the parser (F1)

Resolution happens when the call node is final, which is NOT inside
`parseFunctionCall` for the arrow case. Rule: `parseFunctionCall`
returns an unresolved `(ns, local, args, span)`; the postfix/operator
loop resolves it, and the `arrow` case resolves at `args.count + 1`
with the left operand prepended. Both failure spans are the call as
written on the right of `=>`. The simplest implementation is a
private `pendingCall` value that `resolveCall(_:extraLeadingArgument:)`
turns into IR at both sites; D may choose another shape if B's span
laws pass.

### 4.5 The decoder (F2)

`QT3ConformanceTests.decode` resolves with `FunctionSpace.builtins`,
now including the `math` prefix (today unsupported). On nil it
throws `XDMError(.XPST0017, …)` — an `XDMError`, not `Unsupported`,
so the existing `catch let error as XDMError` arm judges it against
the case's expected codes. This is a test-file change D makes because
the IR payload changed; B's equivalence law (§7) runs over the
pass/fail/skip triple and expects XPST0017 cases to move from skip or
fail to pass, never the reverse.

### 4.6 Function items carry their id (F7)

`XDMFunction` gains `public let id: FunctionID?` (nil for inline,
map-as-function, array-as-function). Every item built from a name —
`namedFunctionRef`, partial application, `function-lookup` — sets
it, and sets `name` from `space.name(of:)`. Typed function tests
answer from `space.signature(of: id, arity:)`, never from the local
name: `SequenceType.matches(_:in: FunctionSpace)` is the overload the
evaluator's `instanceOf` / `treatAs` / coercion paths call; the
parameterless `matches(_:)` keeps arity-only for function items. The
dead `parameterTypes` / `returnType` fields are removed (§8).

## 5. Tier 0 — the emitted table

### 5.1 The universe and its numbering (brief §5.3, §5.1)

The CL emitter (`tools/emit-swift.lisp`) gains `emit-function-table`
writing `FunctionTable.generated.swift` into **`XDMGenerated`** (F5:
both `ArgConventions` and, via the XPath target, `FunctionSignatures`
must index it; `XDMGenerated` is the lowest target both can see).

- **Universe**: for each of the four function namespace packages
  `com.afluentlife.fn|math|map|array` — the exported fbound symbols
  (F12); plus `xs:` constructors

  > ▶ **CORRECTION (C, 2026-08-19): "exported fbound" silently drops
  > eight declared F&O functions, and draws the
  > declared-vs-implemented line in the wrong place.**
  > The four packages export 216 symbols of which 204 are fbound. The
  > 12 that are not: `xmlns` in each package (vocabulary machinery,
  > correctly excluded) and, in `fn:`, **`collation-key`,
  > `load-xquery-module`, `parse-ietf-date`, `parse-xml-fragment`,
  > `random-number-generator`, `transform`, `unparsed-text-lines`,
  > `uri-collection`** — every one a real F&O 3.1 / XSLT 3.0 function
  > that the CL vocabulary declares and the CL engine has not
  > implemented.
  >
  > Under the rule as written they get NO ROW, so `fn:collation-key('a')`
  > is "unknown function" with `expected: []`. But `math:pi#0` — which
  > differs only in that CL happens to have a `defun` — gets a row and
  > the distinct "declared, not implemented" diagnostic §3.2 and §6.6
  > invent. Two names in identical standing from the Swift engine's
  > point of view get different diagnostics for a reason no user can
  > see.
  >
  > The universe should be the DECLARED vocabulary (exported symbols
  > minus `xmlns`), with `fbound` recorded as a column — CL-side
  > implementedness — rather than used as the filter. This does not
  > change what Swift can call: none of the eight has a Swift
  > implementation either, so all eight resolve to nil and raise
  > XPST0017 at parse. It changes only which SENTENCE the user gets,
  > which is the whole point of §3.2's third bullet.
  > Verified in the image 2026-08-19 (`do-external-symbols` over the
  > four packages, partitioned by `fboundp`).

 — the atomic types of
  `AtomicTypes.all` minus `anyAtomicType` and `NOTATION` (XPath 3.1
  §3.1.5.3: a constructor exists for every atomic type but those
  two). `op:` and `sparql-fn:` are not XPath function namespaces and
  are excluded; `xsl:` instructions are not functions.
- **One row per (namespace, local, arity)** for fixed arities; **one
  row per variadic family** with `arity = .variadic(minimum:)`. The
  arity set of a name is the lambda-list range (`&optional` widens,
  required narrows) EXCEPT that a name in `*fn-variadic-signatures*`
  is one variadic row with that table's minimum (F12: `concat`).
  Reason for per-arity rows: it is the spelling `FunctionSignatures`
  and `namedFunctionRef` already use, it is what XSLT 3.0 §10.3 means by
  distinct functions (`my:f#2` ≠ `my:f#3`, each its own body and
  precedence), and it makes `signature(of:)` a direct index rather
  than a synthesis. The cost is that a range-arity built-in such as
  `substring` occupies two rows pointing at one closure — tens of
  duplicated references, paid once at static init.
- **Order**: rows sorted by `(namespaceURI, localName, arity)` with
  plain `string<` / `<`; variadic sorts as its minimum. Deterministic
  and source-free; that `xs:` (2001) sorts before `fn:` (2005) is
  noted and accepted — §3.1 says no one may care about the numbers.
- **Emitted shape**:

```swift
public enum FunctionTable {
    public struct Row: Sendable {
        public let namespaceURI: String, localName: String
        public let minArity: Int, maxArity: Int?      // nil = variadic
    }
    public static let rows: [Row]                         // index = tier-0 FunctionID.raw
    public static let conventions: [[ArgConvention]?]     // by id; nil = no conventions declared
}
```

`FunctionSignatures.generated.swift` is re-emitted id-indexed:
`public static let byID: [FunctionSignature?]` and `variadic:
[VariadicSignature?]`, same rows as today (92 + `concat`), keyed by
the same (name, arity) → id join the emitter performs centrally.
`ArgConventions.generated.swift` keeps the `ArgConvention` enum and
loses `byFunctionName`; its data is `FunctionTable.conventions`.

`check-drift` compares the new file like the others (it already
iterates `*files*`). **`XTSE0770` is added to CL's
`+spec-error-codes+`** so `SpecCodes.generated.swift` carries it (F10)
— a one-line CL change in D's emitter commit, with the gate green.

### 5.2 Swift-side join at static init

`FunctionSpace.builtins` is built once (a `static let`) by joining:

- `FunctionEntry` rows in `Functions.swift` / `RegexFunctions.swift`
  (the hand-written declarations stay as they are: name, min, max,
  closure) → every tier-0 row whose (name, arity) the entry accepts
  gets that closure as its implementation;
- `MapArrayLibrary` → each `map:`/`array:` row gets a closure that
  calls today's `callMap`/`callArray` with the row's local name
  (still a string switch inside — the measurement claim §6.10 does
  not cover map/array, and the switch bodies are the implementation);
- `Constructors.construct` → each `xs:` row, closure over the name;
- `FunctionTable.conventions[id]` → `.conventions(list)` for `fn:`
  rows that have one; `.raw` otherwise. **Behaviour-preserving
  note:** today an `fn:` row with no conventions entry atomizes every
  argument (`ArgConventions.byFunctionName[localName] ?? []` then
  `.none` → atomize, `FunctionRegistry.swift:137-150`), and map/array
  rows bypass coercion entirely. So the policy for an `fn:` row with
  no entry is `.conventions([])` (all-atomic default), NOT `.raw`;
  `.raw` is for map/array/xs. The table above says so; this note says
  why.

**Start-up guard (a law for B, §7):** every `FunctionEntry` must join
to at least one row, and every arity it accepts must be a row;
otherwise `builtins` construction traps naming the entry — a
hand-written function the CL side does not know is a drift the
emitter cannot see.

### 5.3 Which namespaces are tier 0 (brief §5.3, last sentence)

All of `fn:`, `math:`, `map:`, `array:`, `xs:` — one table, one
numbering. Reason: each is a finite emitted vocabulary, each is
callable by `name(args)` and `name#n`, and keeping any out would
leave a by-name path alive (F6 shows the cost: map/array/xs names are
unchecked at reference time today).

## 6. Answers to the brief's questions

### 6.1 Id granularity
One id per (namespace, local, arity); one id per variadic family,
`arity = .variadic(minimum:)`; a call to a variadic id has the arity
of its argument list; a named reference `concat#3` is an item of
arity 3 whose id is `concat`'s. Reasons in §5.1.

### 6.2 Space layout and lifecycle
Immutable `final class: Sendable`, built by a `struct Builder`
(`init(extending: FunctionSpace = .builtins)`; `register…`;
`build()`), flattened on build. Parser: `parse(…, functions:)`,
default `.builtins`. Evaluator: `XPathEnvironment.functions`.
Composition: layered, one tier-2 layer, by extension not merge. §3.

### 6.3 Tier-0 numbering contract
§5. Emitter assigns; order `(namespaceURI, localName, arity)`;
`FunctionEntry`/`byName`/`byFunctionName` become a static-init join
onto `FunctionTable.rows`; `check-drift` compares `FunctionTable`,
`FunctionSignatures` (now id-indexed), `ArgConventions` (enum only),
`SpecCodes` (+XTSE0770). map/array/math/xs are tier 0.

### 6.4 `xsl:function` pre-pass
The compiler becomes two-phase:

> ▶ **CORRECTION (C, 2026-08-19): phase 1 must eliminate
> `use-when="false"` BEFORE anything is resolved, and the spec never
> mentions it.**
>
> XSLT 3.0 §3.13: an element whose `use-when` is false "is treated as
> if it were not present" — it is removed before the stylesheet is
> compiled. Today that costs nothing here, because resolution happens
> at evaluation: a call inside an element that should have been
> deleted fails only if it is reached. **After this arc it is fatal at
> compile, and it takes the whole stylesheet with it** — the blast
> radius goes from one instruction that is never executed to a
> stylesheet that will not compile.
>
> The Swift engine implements no `use-when` at all
> (`grep -rn "use-when\|useWhen" Sources/` is empty). The CL engine
> has a dedicated pass that runs first —
> `src/xslt/static-exclusion.lisp` ("use-when is evaluated at COMPILE
> TIME, and an element whose use-when is false is removed from the
> stylesheet before anything") and `src/xslt/compiler.lisp:320`
> ("use-when FIRST of all: XSLT 3.0 §3.13 removes excluded elements").
> That is why the CL engine can defer XPST0017 to runtime and still
> pass these cases, and it is the prerequisite this spec inherits
> without naming.
>
> Measured in the W3C corpus (`Tests/XSLTTests/Resources/xslt30-cases.json`,
> 2026-08-19): 166 of 2,746 stylesheets carry a `use-when` attribute
> and 1,670 of 4,567 cases use one — but almost all are `$RUN` guards
> from the streaming sets. The ones that bite are **7 stylesheets, 8
> cases**, where a static guard sits directly beside a call this
> engine cannot resolve: `use-when/use-when-0111` and `-0112`
> (`not-saxon:line-number()`, `saxon:line-number()`),
> **`version/version-026`** (`burnish('x',5)` — UNPREFIXED, so an
> unknown `fn:` name, guarded by
> `use-when="function-available('burnish',2)"`, whose expected output
> is the fallback branch: `<out>fell back on burnish</out>`),
> `evaluate/evaluate-008`, `evaluate/evaluate-017`,
> `catalog/catalog-010`, `su-filter/su-filter-001` and `-002`.
>
> Those eight fail today too (the guarded call is compiled and then
> evaluated), so **conformance does not move** — but the reason
> changes, and a processor that cannot compile the stylesheet can
> never pass them, while one that merely fails the branch can. Phase 1
> should read: *load and flatten; **evaluate `use-when` and delete the
> excluded elements (XSLT 3.0 §3.13)**; then collect declarations*.
> If D is not to build static exclusion in this arc — a defensible
> scope call — the spec must say so explicitly and record these eight
> cases as knowingly unreachable, because after this change no amount
> of later work on the branch itself will reach them.

1. **Load and flatten.** Resolve the include/import tree to an ordered
   list of modules, each with an import precedence: the principal
   module 0; `xsl:import` → importer's precedence − 1 (the existing
   `shift`, `Compiler.swift:171`); `xsl:include` → same as the
   includer. A module that includes/imports itself, directly or
   indirectly, is XTSE0180 / XTSE0210 — detected in this phase by
   resolved-URI identity (whether today's compiler detects a cycle at
   all is NOT verified; the first draft of the resolver recursed until
   it segfaulted, `Compiler.swift:160-166`). Over that list, in document order, collect every
   `xsl:function`: expanded name (XTSE0740 if no namespace;
   XTSE0080 if the namespace is reserved — `xsl`, `fn`, `xs`, `xsi`,
   `math`, `map`, `array`, `err`, `xml`), arity = number of
   `xsl:param` children, precedence, the declaring element, its
   module's base URI and static namespaces, and `override-extension-
   function` / deprecated `override` (default `yes`).
2. **Declare.** Group by (name, arity). Two declarations at equal
   precedence → XTSE0770 **unless** a third at higher precedence
   exists (XSLT 3.0 §10.3.1). The winner is
   the highest precedence; only winners get tier-2 ids, in flattened
   document order of the winning declarations; `Stylesheet.functions`
   is in the same order (so `functions[i]` has id `tierRange(.stylesheet).lowerBound + i`).
   Losers are not callable, not visible to `function-available`, not
   to `function-lookup`.
3. **Compile** every module's bodies and expressions against the
   built space. Forward references, references into later includes,
   recursion — all resolve because the space is complete before any
   body is parsed. A call to an undeclared `my:f` is XPST0017 from the
   parser with the attribute's span, surfaced by the compiler as it
   surfaces any `ParseDiagnostic` (`errorCodeQName` maps
   `ParseDiagnostic.code` too, §6.6).

`visibility`: accepted and ignored — there is no package boundary in
which it means anything, and XTSE3070-style errors belong to
`xsl:package`, out of scope. `override-extension-function="no"`: the
host's tier-1 row of the same (name, arity) wins resolution over
this declaration (§6.5); `="yes"`: this declaration wins. `as` on
`xsl:function` and its `xsl:param`s: parsed by the XPath
sequence-type grammar (`XPathParser.parseSequenceType(_:namespaces:)`
made public) into a `FunctionSignature` (missing `as` = `item()*`)
and recorded as the row's signature and `.signature` policy (§6.5);
XTSE0760 (`xsl:param` of a function with `select`/content) is
reported because it is one guard in the same pass.

### 6.5 Host registration API

```swift
public struct FunctionSpace.Builder {
    public init(extending parent: FunctionSpace = .builtins)

    @discardableResult
    public mutating func register(namespace: String, localName: String, arity: Int,
                                  signature: FunctionSignature? = nil,
                                  _ body: @escaping FunctionImplementation) throws -> FunctionID

    /// One row per arity in the range; `signature` must be nil (a signature has one arity).
    @discardableResult
    public mutating func register(namespace: String, localName: String, arities: ClosedRange<Int>,
                                  _ body: @escaping FunctionImplementation) throws -> [FunctionID]

    public func build() -> FunctionSpace
}

public enum FunctionSpaceError: Error, Equatable {
    case reservedNamespace(String)                // fn, xs, xsi, math, map, array, xsl, err, xml — the XTSE0080 list
    case emptyNamespace                           // a host function must be in a namespace, as xsl:function must (XTSE0740)
    case duplicate(QName, arity: Int)             // same (name, arity) registered twice in one builder
    case signatureArityMismatch(QName, declared: Int, registered: Int)
    case alreadyHasStylesheetTier                 // extending a space that has tier-2 rows
}
```

- **Focus/context access**: the body receives `XPathEnvironment`,
  exactly as built-ins do (`FunctionImplementation`'s second
  argument). A host function may read `contextItem`, `position`,
  variables; it is then context-dependent, and a function item made
  from it by `function-lookup` or `my:f#1` captures the environment
  of the reference, as `functionItem` does today. Nothing is hidden;
  nothing is promised about what a body does with the environment.
- **Signature**: when given, `argumentPolicy = .signature(sig)` and
  the evaluator applies the XPath 3.1 §3.1.5.2 function conversion
  rules per parameter — atomize if the expected item type is atomic;
  `xs:untypedAtomic` cast to the expected atomic type; numeric
  promotion (integer → decimal/float/double, float → double);
  `xs:anyURI` → `xs:string`;

  > ▶ **CORRECTION (C, 2026-08-19): the promotion list is short by one
  > row, and function coercion is missing.** XPath 3.1 §B.1 promotes
  > **`xs:decimal` → `xs:float` or `xs:double`** in its own right; the
  > spec's list reaches that only if the reader takes "integer" to
  > stand for everything derived from `xs:decimal`, which is how the
  > rule is usually stated but not what the text says. A plain
  > `xs:decimal` argument to an `xs:double` parameter is the case that
  > will be missed. (`xs:integer` → `xs:decimal` is subtype
  > substitution, not promotion, and needs no conversion at all.)
  >
  > **Function coercion** (XPath 3.1 §3.1.5.2, "if the expected type is a
  > function type and the supplied value is a function item") is not
  > mentioned. A host that declares a parameter as
  > `function(xs:string) as xs:integer` and is passed `my:f#1` is the
  > case; the engine models function types (`SequenceType.FunctionTest`)
  > so the question is live rather than theoretical. Either specify it
  > or declare it out of scope in §1 — the review brief's 3.7 asks for
  > exactly this and silence is not a verdict. then `SequenceType.matches` or XPTY0004
  naming the function, the position and what arrived — and checks the
  result against the declared result type (XPTY0004). Implemented
  over the existing `atomized()`, `convert(_:to:)`-style casting and
  `SequenceType.matches(_:in:)` (F13: nothing else exists; this is the
  new code). The same policy serves `xsl:function` with `as`, so
  `my:f#2 instance of function(xs:string, xs:integer) as xs:double`
  answers from the declaration. Without a signature: `.raw`, and the
  body sees what the caller evaluated.
- **Collisions**: host vs host same (name, arity) → `duplicate`;
  host vs `xsl:function` same (name, arity) → the stylesheet's row
  wins unless `override-extension-function="no"` (XSLT 3.0 §10.3,
  the attribute exists for exactly this); host vs built-in → cannot
  happen (`reservedNamespace`). A host may register several arities
  of one name; they are distinct rows.
- **`fn:` and the other reserved namespaces**: refused at `register`
  with `reservedNamespace` — the Swift-side face of XTSE0080 (F10);
  there is no XPath code for a host API error and none is invented.

### 6.6 Errors, statically

| condition | code | when | span | `found` | `expected` |
|---|---|---|---|---|---|
| unknown function name | XPST0017 | parse / decode / compile | the name token (`fn:substrin`) | "`fn:substrin#1`" (prefix as written, arity from the call) | `[]` now; phase 2: trie completions |
| known name, no row at this arity | XPST0017 | parse | the whole call, `f(` through `)`, or `f#n` | "`fn:substring#5`" | the existing spellings: `["fn:substring#2", "fn:substring#3"]` from `arities(of:)` |
| known name, arity ok, not implemented by this engine | XPST0017 | parse | the name token | "`math:pi#0` (declared, not implemented)" | `[]` |
| unbound prefix in a function name | XPST0081 | parse | the prefix | "`foo:`" | `["a namespace prefix bound in the static context"]` (as name tests) |
| `xsl:function` name in no namespace | XTSE0740 | compile phase 1 | (XSLT has no spans today; the element) | — | — |
| `xsl:function` name in a reserved namespace | XTSE0080 | compile phase 1 | — | — | — |
| duplicate `xsl:function` (name, arity, precedence) without a higher-precedence one | XTSE0770 | compile phase 2 | — | — | — |
| `xsl:param` of `xsl:function` with `select` or content | XTSE0760 | compile phase 1 | — | — | — |

Message form is `ParseDiagnostic.message` as it is built today
(`unexpected <found>, expected <list>, in <frames>`); B asserts on
CODE and SPAN, not prose (brief §6.1). `frames` carry the open
constructs as for any grammar error. `ParseDiagnostic` itself is not
changed; `expected` is the room the trie fills later.

What moves from runtime to parse: XPST0017 (name), XPST0017 (arity),
XPST0017 (reference `f#n`, today at eval in `functionItem`), and
XPST0081 (function-name prefix). What stays at runtime: XPTY0004 from
argument coercion; XPDY0002 from a context-dependent function with no
context; everything a body raises. **Nothing in the evaluator raises
XPST0017 any more** — B has a law for it (§7).

`Transformer.errorCodeQName` (`Transformer.swift:1015`) maps
`ParseDiagnostic` by its `code`, so the W3C-suite harness reads
`err:XPST0017` from a compile-time failure rather than `XTDE0000`.

The XTDE1425 hook, named and not built: under XSLT 1.0 behaviour the
compiler would, instead of failing resolution for a foreign-namespace
name, register a tier-2 row whose implementation raises XTDE1425 and
resolve the call to it — a "fallback error function" is just another
row in the property list. There is no 1.0 mode in the engine, so no
such row is ever created in this arc.

### 6.7 Dynamic paths

- **`fn:function-lookup($name as xs:QName, $arity as xs:integer)`**
  (tier-0 row, to be implemented): `env.functions.lookup(name, arity)`
  → an `XDMFunction` with that id, `name`, `arity`, capturing `env`
  at the point of the lookup (the same construction `namedFunctionRef`
  performs — one function, two callers); nil → empty sequence. Sees
  tiers 0, 1, 2 (XSLT 3.0 §3.11.3 dynamic references "see the
  components declared in the package"). A context-dependent function
  looked up this way binds the context of the lookup, as F&O 3.1
  §16.2.4 says.
- **`fn:function-available($name [, $arity])`** (XSLT 3.0 §20.2,
  tier-0 row in `fn:`, to be implemented): `$name` is a lexical or
  `Q{}` QName resolved against `env.staticNamespaces` (unprefixed →
  `fn:`); not a QName or prefix unbound → XTDE1400;

  > ▶ **CORRECTION (C, 2026-08-19): say whether the PREDECLARED
  > prefixes are a fallback.** `XPathEnvironment.staticNamespaces`
  > defaults to `[:]` (`XPathEnvironment.swift:90`), while the parser
  > resolves a function name's prefix through the static context
  > FIRST and `Constructors.predeclaredNamespaces` SECOND
  > (`Parser.swift:928`). So as written, `function-available('fn:abs')`
  > evaluated in a plain `XPathEnvironment()` is XTDE1400 — a prefix
  > bound for every CALL in the same expression is unbound for the
  > function that asks about it. Either §6.7 adopts the parser's
  > two-step (and says so), or the transformer must be required to
  > populate `staticNamespaces` for every environment it builds, and
  > the difference is visible to any host that evaluates XPath without
  > XSLT. B's L6 laws assume the fallback; see the matching
  > ▶ CORRECTION in `DynamicPaths.swift`.

 one-argument form
  true iff `arities(…)` is non-empty (and at least one row is
  implemented); two-argument form iff `resolve(…, arity)` is non-nil.
  Sees the same three tiers.
- **`xsl:evaluate`** (not built): its contract is
  `XPathParser.parse(text, namespaces: <its static context>,
  functions: env.functions)` then `eval` in `env` — which is why the
  instruction is not needed to test the mechanism: B's law parses a
  string against `stylesheet.functionSpace` and evaluates it in an
  environment the transformer built, and that is what the instruction
  will do.
- **Named function references** `f#n` → `namedFunctionRef(id, n)`
  → item with `id`, resolved statically.
- **Partial application** `f(?, 1)` → `functionCall(id, [?, 1])` →
  item with `id`, `arity` = holes, applying `implementation(of: id)`
  under the row's `argumentPolicy` when invoked. `$f(?, 1)` on an
  item keeps the item's `id`.
- **`fn:function-name`** → `item.name` (set from `space.name(of:)`);
  **`fn:function-arity`** → `item.arity`. Both unchanged in shape.
- **Typed function tests** → `space.signature(of: id, arity:)` (§4.6).
- **`is` / `deep-equal`** on function items: unchanged (XPTY0004 /
  FOTY0015 as today); ids are not an identity the language can see.

### 6.8 `callStylesheetFunction` replacement
A tier-2 row's implementation is a trampoline built by the compiler:

```swift
{ arguments, env in
    guard let call = env.stylesheetFunctions else {
        throw XDMError(.XTDE0000, "stylesheet function \(name)#\(arity) called outside a transform")
    }
    return try call(id, arguments)
}
```

> ▶ **REVIEWED, WITH A GAP NAMED (C, 2026-08-19).** The review brief
> §3.6 asks whether an `XDMFunction` for a tier-2 id can escape the
> transform and be invoked after `env` is gone. It can: `my:f#1` is a
> value, a stylesheet may bind it to a variable, and a host holding
> the result can invoke it later. What it captures is
> `env.stylesheetFunctions`, which captures the transformer —
> **`Transformer` is a `struct`** (`Transformer.swift:110`), so
> `let engine = self` (`:1424`) captures a COPY, while `limits` inside
> it is a `final class` and stays shared. So a late call runs against
> a snapshot of the transformer's value state and a live recursion
> counter. This is not new — today's `focus.functionLookup` has the
> identical shape — and it is not this arc's to fix, but §6.8 asserts
> the trampoline's captures and should say which of them are a
> snapshot. Recorded rather than corrected.

`Transformer` installs `env.stylesheetFunctions = { id, args in try
engine.callStylesheetFunction(id, args) }` once per transform (where
`functionLookup` is installed today, `Transformer.swift:401`, and
inside the function focus, `:1425`); `callStylesheetFunction(_ id:,
_ arguments:)` is `stylesheet.functions[Int(id.raw) -
Int(tierRange(.stylesheet).lowerBound)]` — no search — then exactly
today's body (`Transformer.swift:1397-1440`) with these changes:

- captures, per function (on `Stylesheet.Function`, recorded in
  phase 1): the DECLARING module's base URI and static namespaces —
  today the top-level module's are used for every function
  (`:1417-1418`), wrong for an imported library;
- still from the transformer at call time: `globals`, `decimalFormats`,
  `executionDateTime`, the document cache, `limits.enter()`;
- **no context item** (XSLT 3.0 §10.3: "the focus is absent"): the
  body's focus must EXPRESS absence — `Focus.item` becomes `Item?`
  or carries an explicit absent state, so `.` in a function body is
  XPDY0002 rather than `""` (F4). B has a law for it;
- parameters: with `as`, coerced by `.signature` before binding;
  result: checked against the declared result type after
  `finishFragment()` (the document-node-not-string rule at `:1430`
  stays).

### 6.9 What is removed
- `XPathEnvironment.functionLookup` and `Transformer.functionLookup`
  (field `:77`, installs `:401`, `:1425`) → `stylesheetFunctions`.
- IR cases `functionCall(namespaceURI:localName:arguments:)`,
  `namedFunctionRef(namespaceURI:localName:arity:)` → id forms.
- `FunctionLibrary.byName`, `lookup(localName:arity:)`,
  `functionItem(namespaceURI:localName:arity:_:)`,
  `call(namespaceURI:localName:arguments:_:)`,
  `coerceArguments(_:for:)`, `implementedNames` → space accessors;
  `coerce(_:by:function:position:)` stays (it is the `.conventions`
  policy's body).
- `ArgConventions.byFunctionName` → `FunctionTable.conventions`;
  `FunctionSignatures.table` / `.variadic` / `.signature(_:arity:)`
  → `byID` / `variadic` by id / `FunctionSpace.signature(of:arity:)`.
- `MapArrayLibrary.call(namespaceURI:localName:…)` as an entry point
  (the `callMap`/`callArray` bodies remain as implementations).
- `Stylesheet.functions` linear search; `callStylesheetFunction(uri,
  local, args)` by name.
- `XDMFunction.parameterTypes` / `returnType` (never populated, F7).
- The `hostFunctionCall` IR case — never built; listed so it stays
  unbuilt.
- The QT3 decoder's `default: throw Unsupported.head("ns:" + prefix)`
  for `math` (now resolvable).

### 6.10 Measurement claim
The removed per-call cost is two `String` hashes (`byName`,
`byFunctionName`), a `first(where:)` over ≤3 entries, and — for
`xsl:function` — a scan of `stylesheet.functions` with two `String
==` per candidate. That is ~50–100 ns per built-in call and
O(declared functions) per stylesheet call, against per-call work
(argument evaluation, sequence allocation, atomization) of hundreds
of ns to tens of µs. The port's measured per-call taxes are
allocation and ARC before anything else (scaffold scan, 2026-08-16:
stopping one per-call `Array(...)` was 80 % of a 2.2× gain), and this arc touches
neither — the argument arrays and sequences a call builds are the
same before and after. So, on release builds, same machine, N ≥ 5,
median:

| workload (brief §6.3) | prediction |
|---|---|
| `MODE=benchmark` identity | **no change** (no function calls on the hot path) |
| `MODE=benchmark` value-of + predicate | within spread, ≤ 3 % |
| call-dense XPath (3 built-in calls × 10⁵) — evaluation time | **−5 % to −15 %**; this is THE number |
| call-dense — parse time | grows ≤ 2 % (one dictionary probe per call, where today parse does no lookup at all) |
| recursive `xsl:function` fold, 1 function declared | within spread (the scan is one compare) |
| recursive `xsl:function` fold, 40 functions declared (B: add this variant — the linear scan's penalty scales with declarations, and a one-function sheet cannot show it) | −5 % to −10 % of evaluation time |
| host function × 10⁵, no signature | within spread vs today's `functionLookup` closure path |
| host function × 10⁵, with signature | SLOWER than raw by the cost of coercion — report it, it is a feature |
| `MODE=real` (document 4 + outline-fix) | within spread |

If the call-dense evaluation number is inside the spread, per-call
hashing did not matter, the architectural reasons (static errors,
one id space, no by-name runtime paths, the property list) stand on
their own, and the trie phase's "parse side now matters" brief is
not written (the brief's 7.5). State that outcome plainly if it happens.

## 7. Laws — what B's suite must express (brief §6.1, restated against this spec)

B derives the suite from the spec alone. These are the floor, with
the spec section each law reads from; the API it touches is §9.

1. **Equivalence** (brief) — worktree at the pre-build commit vs
   HEAD over XPathTests, XSLTTests, QT3, `expressions`, `differential`;
   identical results, identical codes; QT3 pass/fail/skip may only
   improve (XPST0017 cases leaving skip).
2. **Static errors** (§6.6) — code AND span for each row of the
   table: unknown name; wrong arity (call and `f#n`); arrow at
   arity+1 (`'abc' => substrin(2)` names `substrin`, `'abc' =>
   substring(2,3,4)` spans the call); unbound prefix XPST0081;
   XTSE0740; XTSE0080 (`fn:count`, and `xsl:`); XTSE0770 with and
   without a higher-precedence third declaration; XTSE0760.
3. **Nothing at eval** (§6.6) — no evaluation of any IR that parsed
   raises XPST0017; `grep -rn XPST0017 Sources/XPath/XPathEvaluator.swift Sources/XPath/FunctionRegistry.swift` is a structural assertion B may write as a test.
4. **Resolution** (§6.4) — forward reference; reference into a later
   `xsl:include`; import precedence: importing module's `my:f#1`
   wins; `xsl:function` named `fn:count` → XTSE0080; recursion.
5. **Host functions** (§6.5) — callable by name, `my:f#n`,
   `function-lookup`, partial application; with a signature:
   `xs:integer` parameter refuses `xs:string` (XPTY0004), accepts
   `xs:untypedAtomic`, promotes `xs:integer` to `xs:double`; result
   type checked; without: raw; `register` errors for each
   `FunctionSpaceError` case; `arities:` form gives one id per arity;
   a host row shadowed by `xsl:function` unless
   `override-extension-function="no"`.
6. **Dynamic** (§6.7) — `function-lookup` returns the same id the
   static reference would (`function-name`/`function-arity` agree, and
   `instance of function(...)` agrees); `function-available` one- and
   two-argument forms over tiers 0/1/2, XTDE1400; the `xsl:evaluate`
   mechanism: parse against `stylesheet.functionSpace`, eval in a
   transformer-built environment, tiers 1 and 2 visible.
7. **Property-list discipline** (§3.2, §5.2) — a built-in with no
   declared signature still resolves and runs; its typed function
   test answers by arity alone; a built-in with no conventions entry
   atomizes (today's default); map/array rows do not; the start-up
   guard traps on a `FunctionEntry` the table does not know.
8. **Identity** (§4.6, §6.7) — `is` and `deep-equal` on function
   items behave as before; `function-name(my:f#1)` is the QName;
   `function-name(concat#3)`/`function-arity` are `fn:concat`/3;
   `my:abs#1 instance of function(numeric?) as numeric?` is **false**
   when `my:abs` declares no `as` (F7 — today it is true).
9. **Space invariants** (§3.2–3.4) — `builtins` is a prefix of every
   space; `extends` is reflexive and transitive across Builder
   extension; tier ranges are contiguous and ordered; `resolve` and
   `lookup` agree; an IR parsed against the host space evaluates in
   the stylesheet space; extending a space with tier 2 →
   `alreadyHasStylesheetTier`.
10. **Tier-0 table** (§5) — rows are sorted as stated; every
    `FunctionEntry` joins; `math:pi#0` resolves to nil with the
    "not implemented" diagnostic until someone implements it;
    `check-drift` is green after D's emitter commit.
11. **Function body focus** (§6.8) — `.` in an `xsl:function` body is
    XPDY0002; an imported library function resolves a relative URI
    against ITS module's base URI.
12. **Benchmark protocol** (§6.10) — `MODE=functions` with the eight
    workloads, baseline numbers recorded by B, the 40-function
    variant included, parse and evaluation times reported separately.

## 8. Sequencing suggestion for D (a suggestion, not a law)

1. Emitter: `emit-function-table`, id-indexed signatures, XTSE0770 in
   the code table, `check-drift` green.
2. `FunctionID`, `FunctionSpace`, `Builder`, `builtins` with the
   static-init join and the start-up guard; `XPathEnvironment.functions`.
3. IR + parser resolution (incl. arrow) + decoder; evaluator
   dispatch by id; delete the by-name paths. `swift test` green with
   the QT3 triple no worse.
4. Host `register` + `ArgumentPolicy.signature` coercion.
5. Two-phase XSLT compiler: pre-pass, precedence, codes, `as`,
   trampolines, absent focus, per-module base URI.
6. `function-lookup`, `function-available`.
7. Benchmark before/after per §6.10; update TRIE-INTERNING.md's
   "Recommended order".

## 9. API table — names, signatures, errors (what B tests against)

| API | target | kind | signature / shape | errors |
|---|---|---|---|---|
| `FunctionID` | XDM | struct | `Hashable, Sendable, Comparable; let raw: Int32` | — |
| `FunctionSpace` | XPath | final class, Sendable | `static let builtins`; `count`; `tierRange(_:)`; `extends(_:)`; `resolve(namespace:localName:arity:) -> FunctionID?`; `arities(namespace:localName:) -> [Arity]`; `lookup(_ name: QName, arity:) -> FunctionID?`; `name(of:)`, `arity(of:)`, `tier(of:)`, `implementation(of:) -> FunctionImplementation?`, `argumentPolicy(of:)`, `signature(of:arity:) -> FunctionSignature?` | — (total functions; a bad id is a precondition failure) |
| `FunctionSpace.Tier` | XPath | enum | `builtin, host, stylesheet` | — |
| `FunctionSpace.Arity` | XPath | enum | `fixed(Int)`, `variadic(minimum: Int)` | — |
| `ArgumentPolicy` | XPath | enum | `conventions([ArgConvention])`, `raw`, `signature(FunctionSignature)` | — |
| `FunctionSpace.Builder` | XPath | struct | `init(extending: FunctionSpace = .builtins)`; `register(namespace:localName:arity:signature:_:) throws -> FunctionID`; `register(namespace:localName:arities:_:) throws -> [FunctionID]`; `build() -> FunctionSpace` | `FunctionSpaceError` |
| `FunctionSpaceError` | XPath | enum, Error, Equatable | `reservedNamespace(String)`, `emptyNamespace`, `duplicate(QName, arity: Int)`, `signatureArityMismatch(QName, declared: Int, registered: Int)`, `alreadyHasStylesheetTier` | — |
| `FunctionImplementation` | XPath | typealias | unchanged: `@Sendable ([XDMSequence], XPathEnvironment) throws -> XDMSequence` | — |
| `FunctionTable` | XDMGenerated | generated enum | `Row {namespaceURI, localName, minArity, maxArity?}`; `rows: [Row]`; `conventions: [[ArgConvention]?]` | — |
| `FunctionSignatures` | XPath | generated enum | `byID: [FunctionSignature?]`; `variadic: [VariadicSignature?]` | — |
| `XPathIR.functionCall` | XPath | IR case | `functionCall(FunctionID, arguments: [XPathIR])` | — |
| `XPathIR.namedFunctionRef` | XPath | IR case | `namedFunctionRef(FunctionID, arity: Int)` | — |
| `XPathParser.init` / `parse` / `parseRecovering` | XPath | + parameter | `functions: FunctionSpace = .builtins` on each | `ParseDiagnostic` XPST0017 / XPST0081 (spans per §6.6) |
| `XPathParser.parseSequenceType` | XPath | new static | `(_ text: String, namespaces: [String: String]) throws -> SequenceType` | `ParseDiagnostic` |
| `XPathEnvironment.functions` | XPath | var | `FunctionSpace = .builtins` | — |
| `XPathEnvironment.stylesheetFunctions` | XPath | var | `((FunctionID, [XDMSequence]) throws -> XDMSequence)?` | — |
| `XPathEnvironment.functionLookup` | XPath | REMOVED | — | — |
| `XDMFunction.id` | XDM | let | `FunctionID?` | — |
| `XDMFunction.parameterTypes/returnType` | XDM | REMOVED | — | — |
| `SequenceType.matches(_:in:)` | XPath | overload | `(_ sequence: XDMSequence, in: FunctionSpace) -> Bool` | — |
| `StylesheetCompiler.compile(source:baseURI:resolve:functions:)` and `compile(document:…functions:)` | XSLT | + parameter | `functions: FunctionSpace = .builtins` | XSLTError / `ParseDiagnostic` with codes XTSE0740, XTSE0080, XTSE0770, XTSE0760, XPST0017, XPST0081 |
| `Stylesheet.functionSpace` | XSLT | let | `FunctionSpace` | — |
| `Stylesheet.Function` | XSLT | struct, + fields | `id: FunctionID`, `signature: FunctionSignature?`, `baseURI: String`, `staticNamespaces: [String: String]`, `importPrecedence: Int`, `overridesExtensionFunction: Bool` (+ today's `namespaceURI`, `localName`, `parameters`, `body`) | — |
| `Transformer.callStylesheetFunction` | XSLT | internal | `(_ id: FunctionID, _ arguments: [XDMSequence]) throws -> XDMSequence` | XPDY0002 for `.` in a body; XPTY0004 from `as` |
| `Transformer.errorCodeQName` | XSLT | change | maps `ParseDiagnostic.code` | — |
| `fn:function-lookup#2`, `fn:function-available#1/#2` | XPath (tier 0 rows) | new implementations | per §6.7 | XTDE1400 |
| `emit-function-table` | CL `tools/emit-swift.lisp` | new emitter; `+spec-error-codes+` + XTSE0770 | writes `FunctionTable.generated.swift`; `check-drift` covers it | — |
| QT3 decoder | Tests | change | resolves via `FunctionSpace.builtins`; throws `XDMError(.XPST0017)` on nil; accepts `math` | — |

## 10. Gate posture

> ▶ **CORRECTION (C, 2026-08-19): neither gate is green today, and D
> must not be handed the bill for either.**
>
> **`swift test` exits 1 at HEAD.** The brief's appendix, this spec's
> author ("an XCTest expected failure (hence '0
> unexpected')") and the review brief §2 and §5 all repeat the same
> reading. It is wrong: `Tests/XDMTests/LifetimeProbe.swift` contains
> no `XCTExpectFailure`, and
> `swift test --filter LifetimeProbe >/dev/null 2>&1; echo $?` → **1**.
> XCTest's "(0 unexpected)" counts failures from unexpected SOURCES,
> not failures that were declared. The operative gate is **533 pass /
> 1 fail, and the failure is
> `XDMTests.LifetimeProbe.testPieceDocumentIsFreedAfterUse`** — a
> `PieceDocument` outliving its last reference, unrelated to this arc.
> Phase B found this independently (B-4); C confirms it and records
> that it survived three readings before B measured it.
>
> **`check-drift` is already STALE at HEAD.** Run 2026-08-19 from a
> loaded image:
> `swift-emit: STALE generated output: SpecCodes.generated.swift, XPathIRVocabulary.generated.swift`.
> Two consequences for D's emitter commit, which §5.1 describes as
> adding one code:
>
> 1. `SpecCodes.generated.swift` is missing **six** codes the CL table
>    already has — `FOCA0002`, `XTSE0180`, `XTSE0210`, `XTSE0280`,
>    `XTTE0945`, `XTTE3180` — so regenerating for XTSE0770 lands
>    seven, not one. Two of the six are `XTSE0180`/`XTSE0210`, the
>    module-cycle codes §6.4 phase 1 names: they exist in CL already
>    and are unavailable to Swift only because the file is stale.
> 2. `XPathIRVocabulary.generated.swift` is missing the head
>    **`default-element-namespace`**, which appears nowhere in
>    `Sources/` or `Tests/`. `IRCoverageTests.testEveryEngineHeadIsClassified`
>    fails on any declared head that is not in `XPathIRCoverage.table`,
>    so `emit-all` turns that test RED until D classifies it
>    (`.implemented` or `.deferred(reason)`). One line, but a red test
>    in an arc whose rule is that the gate stays green, for work that
>    is not this arc's.
>
> D should regenerate and absorb both in a SEPARATE commit before the
> function-table work, so that the drift is fixed under its own name
> rather than smuggled inside a semantic change.

`swift test` stays green throughout: B's suite lives in
`Tests/FunctionSpaceTests/` and is `XCTSkip`ped with one reason
string until D lands (brief §6.2). D's emitter commit keeps
`check-drift` and `tools/verify-everything.lisp` (3 GB) green. The
pre-existing XTDE1425 description drift between CL's
`spec-codes.lisp` and Swift's `SpecCodes.generated.swift` (F10) is
NOT this arc's to fix and is flagged for C to record.

## 11. Departures from `docs/TRIE-INTERNING.md` — with reasons

| assessment said | spec says | why |
|---|---|---|
| `register` is a method on the `FunctionSpace` class | `Builder.register`, space immutable | a mutable class is not `Sendable` under StrictConcurrency; the assessment's own disqualifier #1 of TrieSwift |
| `resolve` (parse) and `lookup` (runtime) as two methods | one resolver, `lookup` an overload | two resolvers can disagree; the dynamic paths must see exactly what the static one sees |
| `implementations`, `conventions`, `signatures` as public arrays | accessors over private flattened columns; `ArgumentPolicy` replaces bare conventions | map/array/xs need "no coercion" and hosts need "by signature"; a bare `[[ArgConvention]]` cannot say either |
| `hostFunctionCall` IR case (first proposal, already withdrawn by the assessment) | never built | one id space; brief §4.2 |
| stylesheet functions "stay dynamic by name" (first proposal, withdrawn) | tier 2, static | brief §4.1 |
| tier-2 entry "closes over the compiled body" | trampoline through `env.stylesheetFunctions`; body on `Stylesheet` | F8: bodies are not `Sendable`, and running one needs the transformer (templates, globals, output), which exists per transform, not per compile |
| "a stylesheet may not redefine `fn:count`" as XPST0017 | XTSE0080 | F10: the spec's code for a reserved namespace |
| `FunctionSignature` on `register` makes typed tests answer | also `XDMFunction.id` so items answer by id, not local name | F7 |
| trie contract `(id, consumed-bytes)` | resolver contract `resolve → FunctionID?` + `arities(of:)`; the trie adds `consumed` and completions behind the same two calls | nothing in this arc reads bytes consumed; the `expected` field is where completions go |

## 12. The resolver is replaceable — what phase 2 slots in

`resolve(namespace:localName:arity:)` and `arities(namespace:localName:)`
are the only two entry points the parser, decoder and dynamic paths
use, and both are private dictionary probes inside the space. A
`NameTrie` (assessment §"Rolling our own") replaces the
`(namespace, local) → rows` dictionary behind them and adds
`completions(after:)` feeding `ParseDiagnostic.expected`. It needs
the emitter to write the tries from the SAME `FunctionTable` rows, so
the id the trie accepts is the row index — which is why the numbering
is centralised now. Not built in this arc; its brief is written only
if §6.10's parse-time number says the parse side matters.

## 13. The CL back-port, named
Intern `xsl:function` into its namespace package (the package exists
when the prefix is declared), hang `(arity . definition)`,
precedence and signature on the symbol's plist, and replace the
`"name/arity"` string keys at `src/xslt/compiler.lisp:691,1461`;
move XPST0017 for non-1.0 behaviour to compile time. Not done; not
this design; the engine's package↔namespace identity work is the
adjacent thread.

## 14. Vocabulary (coined ↔ established)

| coined here | established term |
|---|---|
| function space | XPath 3.1 §2.1.1 "function signatures" component of the static context, as a value |
| tier | XSLT 3.0 §3.5 import precedence + §24.1 extension functions + F&O built-ins — three origins, one table |
| property list / column | CL `symbol-plist`; columnar storage |
| argument policy | XPath 3.1 §3.1.5.2 function conversion rules vs the engine's "argument conventions" (the CL non-atomic manifest) |
| trampoline | the tier-2 implementation that defers to the transformer |
| flattened space | a child space that copied its parent's rows |
| winner / loser | XSLT 3.0 §10.3.1 highest-import-precedence declaration vs the ones it hides |
