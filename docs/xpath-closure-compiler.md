# The XPath closure compiler

Investigation record: `docs/investigations/plan-0004-xpath-closure-compiler.xml`.

`XPathEvaluator.eval(ir, env)` is a tree-walking interpreter. Each node of
the IR is a `switch` on every evaluation. The closure compiler walks the IR
**once** and returns a Swift closure built from smaller closures. The
closure bodies are ordinary Swift compiled into the package; the compiler
only composes them. The interpreter stays. It is the oracle, and the
compiler falls back to it for any IR case it does not compile.

## The closure type

```swift
typealias XPathClosure = (XPathEnvironment) throws -> XDMSequence
```

The closure takes the same environment the interpreter takes, and returns
the same sequence type. Three things follow from that:

- A fallback is one line, `{ env in try XPathEvaluator.eval(subtree, env) }`,
  with the same meaning as the compiled form.
- Every rule about the focus is unchanged: `contextItem`, `contextPosition`,
  `contextSize`, scoped copies for predicates and `!`, and bindings through
  `env.with(bindings:)`.
- A compiled tree and an interpreted subtree can be nested in either
  direction.

A narrower type, such as one with variable slots instead of the `variables`
dictionary, was considered and not taken. A fallback subtree reads `$x` by
name from `env.variables`, so a slot frame would have to be mirrored into
the dictionary at every binding. That is the next step once there are no
fallbacks (recommendation R1 in the record).

## Compile time and run time

Resolved **once, at compile time**:

| what | how |
|---|---|
| function by name and arity | Already done at parse: the IR holds a `FunctionID`. The compiler goes further and binds the row's implementation, argument policy and name from the static `FunctionSpace` (`FunctionLibrary.bind`), so a call costs no space lookup. This is sound because of the environment's invariant that an IR parsed against space S runs only in an environment whose `functions.extends(S)`. |
| namespace prefixes | Already done at parse: name tests hold URIs. |
| axis and node test of a step | Chosen per step at compile time: the descendant fold (`//name`), the named-child and named-attribute fast paths with their UTF-8 bytes, and literal positional predicates (`[3]`). The interpreter re-derives these on every evaluation, and re-encodes the name per origin node. |
| literals | Built once as a ready `XDMSequence`; for example, the `BigInt` of an integer literal is built at compile time. |
| constant subexpressions | Folded when every operand is a constant and folding succeeds: arithmetic, comparisons, `and`, `or`, `if`, `||`, sequences and unary signs. Function calls are **not** folded: many read the dynamic context (the implicit timezone, the default collation, the current dateTime). A fold that **raises** is not folded; the error is raised at evaluation, as the interpreter raises it (`1 div 0` is FOAR0001 when it runs, not when it compiles). |
| statically settled type checks | `requireKnownType` for `instance of`, `treat as`, `cast as` and `castable as`, and the collation of a `withDefaultCollation` stamp. These run once. If one fails, its error is stored and **raised at evaluation**, the same code at the same moment as the interpreter. |

Kept **dynamic**: the context item, position and size; every variable
(external values and `let`/`for`/`some`/`every` bindings are looked up by
name); dynamically typed values (atomization, promotion and the comparison
type matrix run per value, through the interpreter's own static helpers);
host callbacks (documents, keys, stylesheet functions); and
`currentDateTime` and the implicit timezone.

## Errors: codes and positions

The compiler throws the same `XDMError`, with the same code, that the
interpreter throws. The arithmetic, comparison, range, cast and set-operator
semantics are **shared functions**, split out of the interpreter and called
by both engines. They are not re-implemented. The only code written twice
is the order of evaluation in the compiled forms: which operand runs first,
and what short-circuits. The differential (S3) checks that order.

**Positions.** The IR holds no source spans, so neither engine can give a
dynamic error a text position today. A **static** error keeps its position:
it is the parser's `ParseDiagnostic`, with code and span, and the Studio
entry point (S5) returns it as it is. For a dynamic error, the compiler gives
each IR node a **node id**, its pre-order index in the IR. When profiling,
the compiled tree records the id of the innermost node that raised the error
(see Telemetry below). Turning node ids into text ranges needs the parser to
emit a span per node. That is recommendation R2; the parser is not changed
in this queue.

## The seam

There is one seam, `XPathStrategy`, and one door, `XPathIR.prepared(_:in:)`,
which returns a `PreparedXPath`:

```swift
public enum XPathStrategy { case interpret, compile }
let prepared = ir.prepared(.compile, in: space)   // or .interpret
try prepared.evaluate(env)
```

`.interpret` wraps `XPathEvaluator.eval`. `.compile` runs `XPathCompiler`.
The compiler's fallback goes through the same seam: an uncompiled subtree is
the `.interpret` closure for that subtree. Every fallback is counted per IR
case in `PreparedXPath.report`, both statically (which nodes, and how many
nodes lie under them) and dynamically (how many times a fallback ran when
the evaluation counters are on). Fallbacks are not hidden. Existing callers
(XSLT, `XPathDocument.query`) still call the interpreter directly; moving
them onto the seam is a later choice that changes one call site each.

## IR cases by group

Every case of `XPathIR`, each named once. **C** means compiled to a direct
closure, and **F** means the subtree falls back to the interpreter
(counted).

| group | cases | |
|---|---|---|
| primaries | `literal`, `number`, `integer`, `decimal`, `boolean`, `emptySequence`, `variable`, `contextItem` | C |
| static stamp | `withDefaultCollation` | C (collation resolved once) |
| recovery hole | `malformed` | C (raises XPST0003 at evaluation) |
| arithmetic (XPath 3.1 §3.5) | `add`, `subtract`, `multiply`, `divide`, `integerDivide`, `modulo`, `negate`, `positive` | C |
| value comparisons (XPath 3.1 §3.7.1) | `valueEqual` … `valueGreaterOrEqual` (6) | C |
| general comparisons (XPath 3.1 §3.7.2) | `generalEqual` … `generalGreaterOrEqual` (6) | C |
| logical (XPath 3.1 §3.8) | `and`, `or` | C |
| conditional (XPath 3.1 §3.12) | `if` | C |
| range and sequence (XPath 3.1 §3.4.1) | `range`, `sequence` | C |
| bindings (XPath 3.1 §3.9, §3.10, §3.13) | `for`, `let`, `some`, `every` | C |
| paths and filters (XPath 3.1 §3.3, §3.2.1) | `path`, `step`, `root`, `filter` | C |
| node comparisons (XPath 3.1 §3.7.3) | `nodeIs`, `nodePrecedes`, `nodeFollows` | C |
| set operators (XPath 3.1 §3.4.2) | `union`, `intersect`, `except` | C |
| function calls (XPath 3.1 §3.1.5) | `functionCall` with no `?` | C (implementation bound at compile time) |
| type operators (XPath 3.1 §3.14) | `instanceOf`, `treatAs`, `castAs`, `castableAs` | C (type checks settled at compile time) |
| string concatenation and simple map (XPath 3.1 §3.6, §3.15) | `stringConcat`, `simpleMap` | C |
| function items (XPath 3.1 §3.1.5.1, §3.1.6, §3.2.2) | `functionCall` **with** `?` (partial application), `argumentPlaceholder`, `namedFunctionRef`, `dynamicCall` | F |
| maps and arrays (XPath 3.1 §3.11) | `mapConstructor`, `squareArray`, `curlyArray`, `lookup` | F |

For now the fallback groups are what a Studio REPL is least likely to send.
They return function items, maps and arrays, which close over the
environment in ways the interpreter already handles. Compiling them gains
little until R1's slot frame exists.

## The entry point and telemetry (S5)

`XPathQuery.compile(text, in: XPathStaticContext, telemetry:, cache:)`
compiles an expression and returns a handle. If compiling fails it throws an
`XPathStaticError` with a code, a message, a UTF-16 offset and length, and a
1-based line and column. `query.evaluate(contextItem:variables:environment:telemetry:)`
then runs the handle as often as the data changes.

The static context holds:
- namespaces;
- the default element namespace;
- the declared variables. When these are set, an undeclared reference is
  XPST0008 at compile time, placed at the reference's `$` token. A declared
  variable with no value at evaluation time is XPDY0002 (XPath 3.1 §2.1.2).
- the function space;
- the strategy (the seam above).

The engine reports and the host carries the records. `XPathTelemetryObserver`
receives Codable value records on the evaluating thread, after the work they
describe:
- `compiled(_:)`, one per compile, including a failed compile;
- `evaluated(_:)`, one per evaluation, including a failed evaluation;
- `traced(_:)`, one batch of trace events.

The level is a parameter of each call, in three steps:

- **summary**: totals only.
- **profile**: evaluates a separately compiled, instrumented closure tree.
  The tree is built on the first profile request and kept on the handle.
  It counts calls, items and inclusive time per IR node, inputs and outputs
  per path step, and calls and time per function. It also records the
  innermost node that raised an error.
- **trace**: adds an ordered stream of enter, leave and raise events, capped
  at 10,000 and marked `truncated` past the cap.

The ordinary tree carries no instrumentation.

What selvedge-remote's consult note
(`swift-xc-work/telemetry-consult.md`) asked for, and what was built:

| asked | built |
|---|---|
| expression id, stable over text and static context | yes: FNV-1a over the text, namespaces, default element namespace, declared variables, strategy and size of the function space |
| compile time, wall and monotonic | yes: `startedAt` (Date) and `microseconds` (`DispatchTime` uptime) |
| compile outcome: code, position (offset, line:column), message | yes, as `XPathStaticError` |
| plan shape: steps, predicates, calls by name, folded or rewritten | steps, predicates, calls by name, `folded`, `constant`, fallbacks per IR case and nodes under them. **Not** reported: the descendant fold (`//x` run as one walk) |
| static warnings | **no**. The engine has no schema and no warnings channel. |
| cache hit or miss | yes, when the host passes an `XPathQueryCache` |
| evaluation id, request id | yes. The evaluation id is `<expression id>-<n>`, and the request id is the caller's own, carried as given. |
| evaluation time | yes, monotonic, in µs |
| result: count and kinds | yes: `element`, `attribute`, `xs:integer`, … Serialised size: **no** (nothing is serialised here). |
| nodes visited and matched | at profile level, per path step: `inputs` (nodes it started from) and `outputs` (nodes it selected). The nodes an axis walk touches are **not** counted: the fast paths never enumerate them. |
| per-step breakdown with a text range | per IR node id (pre-order), with label, calls, items and time. **No text range**: the IR has no spans (R2). |
| per-function breakdown | yes, at profile level: calls and inclusive time by name |
| allocations | **no**: Swift has no cheap per-evaluation count |
| dynamic error: code, step, item index | code and message always. The raising node's id and label at profile level. Item index: **no**. |
| data generation | yes: `dataVersion`, carried as given |
| summary, profile and trace levels, chosen per call | yes. Trace is capped at 10,000 events, then marked `truncated`. |
| zero cost with no observer, near zero at summary | **not met** (H5, refuted). See the record. |

## Benchmark (S4)

`swift run -c release xpath-closure-bench` (`Sources/xpath-closure-bench`).
It follows the style of `docs/function-space-benchmark.md`:

- one release build;
- 14 fixed expressions over a fixed, generated document of 300 books (tree
  backend);
- one discarded warm-up, then `RUNS` samples of about 20 ms each (9 by
  default);
- the median with the observed range, in microseconds per evaluation, and a
  `RESULT` line per row.

Parse time is excluded from every row: both engines start from the same IR.
"one-shot cost" is (compile + evaluate once) divided by (interpret once).
The `SET` lines are geometric means of the per-row ratios, taken per run
index, so each set figure has a range of its own.

Measured on the development Mac on 2026-10-26, run 3 of 3:

| group | expression | interpret µs | compiled µs | speed-up | vs spread | one-shot cost | fallback nodes |
|---|---|---|---|---|---|---|---|
| operators | arithmetic over variables | 1.324 | 1.229 | 1.08x | outside spread | 1.28x | 0 |
| operators | comparisons and logic | 1.300 | 1.187 | 1.10x | outside spread | 1.47x | 0 |
| operators | constant expression | 2.109 | 0.004 | 533.23x | outside spread | 1.53x | 0 |
| bindings | for/if over 1 to 100 | 71.382 | 54.469 | 1.31x | outside spread | 0.75x | 0 |
| bindings | quantifier over 1 to 200 | 109.068 | 79.934 | 1.36x | outside spread | 0.75x | 0 |
| bindings | let chain | 0.927 | 0.874 | 1.06x | outside spread | 1.47x | 0 |
| calls | string calls x50 | 57.734 | 50.196 | 1.15x | outside spread | 0.88x | 0 |
| calls | numeric calls x100 | 343.511 | 323.406 | 1.06x | outside spread | 0.97x | 0 |
| path | child path, literal position | 4.958 | 4.832 | 1.03x | outside spread | 1.07x | 0 |
| path | descendant with value predicate | 707.448 | 689.271 | 1.03x | inside spread | 0.94x | 0 |
| path | two predicates and a general comparison | 899.277 | 847.919 | 1.06x | outside spread | 0.97x | 0 |
| path | string call per node | 855.283 | 813.100 | 1.05x | inside spread | 0.96x | 0 |
| path | simple map and filter | 264.067 | 232.674 | 1.13x | outside spread | 0.86x | 0 |
| fallback | map and array (interpreted subtrees) | 0.816 | 0.801 | 1.02x | inside spread | 1.65x | 8 |

```
run 1  SET evaluate-many, constant row left out   1.112  1.091  1.121  9
run 2  SET evaluate-many, constant row left out   1.117  1.111  1.130  9
run 3  SET evaluate-many, constant row left out   1.105  1.086  1.127  9
run 1  SET evaluate-many, all rows                1.706  1.680  1.720  9
run 1  SET one-shot cost                           1.064  1.031  1.100  9
run 2  SET one-shot cost                           1.062  1.045  1.070  9
run 3  SET one-shot cost                           1.076  1.065  1.087  9
```

The constant row measures folding, not closures: compiling it does the
arithmetic once (about 2 µs, mostly the decimal `div`), and evaluating it
returns the stored value. In log terms that one row outweighs the other 13 rows
together about five times over, so the set is also reported without it.
