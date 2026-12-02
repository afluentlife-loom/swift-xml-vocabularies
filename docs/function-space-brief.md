# Brief: Function Space — interned function identity for XPath / XSLT / (later) XQuery

**The brief for a design carried out in four phases, in sequence:
a SPECIFICATION (phase A), a TEST SUITE + BENCHMARK PROTOCOL (phase B,
independent of A), a REVIEW (phase C), and only then the
IMPLEMENTATION (phase D).** Written 2026-08-19 from the assessment in
`docs/TRIE-INTERNING.md`. Every factual claim carries the command that
re-establishes it; re-verify rather than trust. Kept as the record of
how the design was made — see `docs/README.md`.

---

## 0. Read first

- `docs/TRIE-INTERNING.md` — the assessment this brief turns into
  work. Its conclusion in one line: **intern function identity at
  parse time into ids the IR carries; one id space for built-ins,
  host Swift functions and `xsl:function`; the id-indexed tables are
  the symbol's property list; a trie is a later, narrower
  addition.** Read all of it; the "Where a trie is NOT the answer"
  section is as binding as the rest.
- The protocol follows an earlier design in cl-xml-vocabularies:
  brief → spec+suite → review with findings-not-fixes and
  ▶ CORRECTION marks → build against the suite. The one change this
  round: the tests are written by someone who did not write the spec
  (§2).

## 1. Ground rules (every phase)

1. **`swift test` must stay green. The CL engine's gate and its
   `check-drift` over the generated files must stay green.** See §6 —
   the instruction most easily violated.
2. **The scaffold stays.** `ScaffoldScanner.internName` and the
   document name table are not in scope to change (TRIE-INTERNING.md
   says why: run-detection already beats any structure). The only
   scaffold-adjacent item, `nameMatches` by interned id, is a
   SEPARATE change with its own measurement — the spec may reference
   it, must not include it.
3. Each phase keeps a dated working record of what it did, including
   false starts.

## 2. Roles — who does what, and what each may read

| role | when | reads | produces | must NOT |
|---|---|---|---|---|
| **A — spec** | fresh | this brief, TRIE-INTERNING.md, the code, CL sources | `docs/function-space-spec.md` answering §5, with a **§API table** (names, signatures, error codes) that B tests against; a review brief for C (as the precedent's spec phase did) | write tests; write implementation |
| **B — tests + benchmark** | fresh, **after A's spec is committed** | this brief, A's **spec only** (not A's working notes — independence is the point), the existing test and benchmark code | `Tests/FunctionSpaceTests/` + a benchmark mode in `Benchmarks/`; the laws in §6; the benchmark protocol in §6.3, **with the baseline numbers measured and recorded** | read A's notes; change the spec (file findings for C instead) |
| **C — review** | fresh, after A and B | A's review brief, spec, B's suite, both phases' notes | findings as claim / test / found / change, ▶ CORRECTION marks IN the spec and IN the suite, a verdict per open question | fix; implement |
| **D — build** | fresh, after C | everything | the implementation, against B's suite; the before/after benchmark per §6.3; the CL emitter change for tier-0 ids | change the laws to pass; skip the benchmark |

Why B is independent: the scaffold-mutation review found ~7 issues
across 9 pending laws written by the spec's author — laws that
encoded the author's reading of their own spec. A test author who has
only the spec finds the places the spec does not actually say what
its author thinks it says. That is the product; ambiguity B hits is
filed as a finding, not resolved by asking.

## 3. Verified facts, with re-verification

All measured 2026-08-19 on this checkout (HEAD `098a5b9`, branch
`concurrency/level-2-readers`, tree clean but for `Package.swift`
carrying an unused `trie-swift` dependency — revert it; see
TRIE-INTERNING.md §"TrieSwift, read").

| fact | re-verify |
|---|---|
| The IR carries function calls by name: `functionCall(namespaceURI: String, localName: String, arguments:)`, `namedFunctionRef(… arity:)` | `grep -n "functionCall\|namedFunctionRef" Sources/XPath/XPathIR.swift` |
| Every call does `byName[localName]` (SipHash) + linear arity scan + `ArgConventions.byFunctionName[localName]` (SipHash) | `Sources/XPath/FunctionRegistry.swift` lines 38–52, 107–121, 136–140 |
| XPST0017 for a call is raised at EVALUATION (`FunctionLibrary.call`); for `name#arity` at reference (`functionItem`) | same file, lines 63–72 vs 113–118 |
| Stylesheet functions are found by linear scan with two `String ==` per candidate, per call | `Sources/XSLT/Transformer.swift:1397` |
| `xsl:function` bodies compile in the same pass as the declaration — forward references cannot resolve at parse | `Sources/XSLT/Compiler.swift:244-264` |
| The CL engine also raises XPST0017 at eval, and keys `xsl:function` by `"name/arity"` strings | `src/eval/eval.lisp:2860`; `src/xslt/compiler.lisp:691,1461` (use `clgrep` on `XPST0017`) |
| 85 `FunctionEntry` in `Functions.swift` + 3 in `RegexFunctions.swift`; 92 rows in `FunctionSignatures.generated.swift` | `grep -c "FunctionEntry(localName" Sources/XPath/*.swift`; `grep -c '": FunctionSignature' Sources/XPath/FunctionSignatures.generated.swift` |
| Emitted tables: cast matrix, conventions, spec codes, IR heads, collation, atomic types, fn signatures, operator table; `check-drift` guards them | `grep -n "defun emit-" ../tools/emit-swift.lisp` |
| The CL `xsl:` vocabulary is 61 exported element names; the CL compiler dispatches through it | `../src/vocab/xslt-elements.lisp`; `xsl-element-symbol` in `../src/xslt/compiler.lisp:568` |
| Lookup micro-benchmark: Dictionary 21 ns hit/miss; switch 18/44; byte-trie 8/8 | `swiftc -O docs/trie-microbench.swift -o /tmp/tb && /tmp/tb` |
| StrictConcurrency on every target; all lookup tables are `static let` | `Package.swift`; `FunctionRegistry.swift:37` |
| Benchmarks package: `MODE=benchmark\|expressions\|real\|…`, Saxon HE 12.9 symlinked and present on this machine | `ls -la Benchmarks/Frameworks`; `Benchmarks/Sources/oracle/main.swift` |
| `swift test` baseline | see §3.1 — re-run; record count and wall time in your notes |

### 3.1 Baseline

Recorded by the brief's author at writing time (re-measure; do not
copy): see the line appended at the end of this file under
"Baseline appendix".

## 4. Design decisions already taken (TRIE-INTERNING.md) — the spec inherits these

1. **One `FunctionSpace`, three tiers, one `FunctionID` numbering**:
   tier 0 built-ins with ids assigned by the CL emitter; tier 1 host
   Swift functions registered before parsing; tier 2 `xsl:function`
   from a declaration pre-pass.
2. **Resolution at parse.** `functionCall(FunctionID, …)`. Unknown
   name or arity is XPST0017 as a `ParseDiagnostic` with span and
   frames. No by-name IR case survives.
3. **The id's metadata is a property list**: one array per property,
   indexed by id, sparse where the CL side declares nothing. Not a
   wide struct.
4. **Dynamic resolution stays available** on the cold path:
   `fn:function-lookup`, `xsl:evaluate`, `fn:function-available`
   resolve a QName at runtime through the space and get the same ids.
5. **The trie is phase 2.** This arc ships the space with an ordinary
   dictionary resolver at parse time. The spec must leave the
   resolver replaceable (the trie's contract: `(id, consumed-bytes)`
   so diagnostics can name the nearest valid spelling) and must not
   build it.
6. **The scaffold is untouched.** §1.5.
7. **Back-port to CL** (intern `xsl:function` into its namespace
   package, properties on the symbol plist) is named, not done.

## 5. What the SPEC must answer

1. **Id granularity.** One id per `(namespace, local, arity)` — the
   spelling `FunctionSignatures.table` already uses — or one per name
   with an arity range on the entry? `fn:concat` is unbounded;
   `xsl:function` overloads by arity; `my:f#2` is a distinct function
   from `my:f#3` per §10.3. State the rule and what a variadic id is.
2. **Space layout and lifecycle.** Is `FunctionSpace` an immutable
   value built by a builder, or a reference type that freezes? How
   does the parser receive it (`XPathParser.parse(…, functions:)`,
   default `.builtins`)? How do a host's space and a stylesheet's
   compose — layered, or one space the compiler extends? Sendable
   story under StrictConcurrency.
3. **Tier-0 numbering contract.** Who assigns (the emitter), in what
   order (sorted `name#arity`?), how `FunctionEntry` /
   `FunctionLibrary.byName` / `ArgConventions.byFunctionName` change
   from name-keyed to id-indexed, and what `check-drift` compares.
   `map:`/`array:`/`math:`/`xs:` constructors: in tier 0 or separate?
4. **`xsl:function` pre-pass.** Over the flattened include/import
   tree; import precedence and override (§3.10.3); XTSE0770 for a
   duplicate at equal precedence; `visibility`/`override` attributes
   for packages — implemented, or declared out of scope with the
   error that says so; forward references; functions declared in a
   module that is `xsl:include`d after its use.
5. **Host registration API.** Exact signature of `register`; optional
   `FunctionSignature` and whether it drives §18 coercion of
   arguments and result; focus/context access (a host function that
   needs the context item — allowed? `XPathEnvironment` is already
   passed to built-ins); collision rules between host and
   `xsl:function` in the same namespace (shadow, error, precedence?);
   whether a host may register into `fn:` (no — say so, and which
   error).
6. **Errors, statically.** The exact set of conditions that move from
   runtime to parse time (XPST0017 name, XPST0017 arity, XTSE0740
   unprefixed `xsl:function`, XTSE0770 duplicate), their spans, and
   the message form. What `ParseDiagnostic.expected` carries for an
   unknown function (leave room for trie completions).
7. **Dynamic paths.** `fn:function-lookup`, `fn:function-available`,
   `xsl:evaluate`, named function references, partial application
   (`f(?, 1)`), `fn:function-name` / `fn:function-arity` on a
   function item — each must be specified against the space.
8. **`callStylesheetFunction` replacement.** What the tier-2
   implementation closure captures (globals, decimal formats, base
   URI, static namespaces, document cache — see
   Transformer.swift:1406–1423), and that a function still has NO
   context item (§10.3).
9. **What is removed.** `XPathEnvironment.functionLookup`; the
   `hostFunctionCall` split the assessment first proposed; the
   `String`-keyed tables. List them so D knows and C can check.
10. **Measurement claim.** State the prediction: which benchmark
    workloads should move, by roughly how much, and which should not
    move at all. B designs the protocol to decide it; D reports it.

Every answer carries its reason. A decision without one is a finding
for C.

## 6. What the TESTS must do — and the gate

### 6.1 Laws (derive more; these are the floor)

- **Equivalence.** For every expression and stylesheet the existing
  suites run (`Tests/XPathTests`, `Tests/XSLTTests`, the QT3
  conformance cases, the Benchmarks `expressions` and `differential`
  corpora), the result under the new implementation ≡ the result
  under the baseline build. The baseline is a **git worktree at the
  pre-build commit**, built once; B writes the harness that runs both
  and diffs, as the Swift/CL/Saxon differential does.
- **Static errors.** Unknown `fn:` name → XPST0017 at parse, with a
  span covering the name; wrong arity → XPST0017 at parse, span on
  the call; undeclared `my:f` in a stylesheet → XPST0017 at compile;
  duplicate `xsl:function` same name+arity+precedence → XTSE0770;
  unprefixed `xsl:function` name → XTSE0740. Each asserted on the
  CODE and the SPAN, not the message.
- **Resolution.** Forward reference within one module; reference to
  a function in a later `xsl:include`; import precedence — the
  importing module's `my:f#1` wins over the imported one's; a
  stylesheet may not redefine `fn:count`.
- **Host functions.** A registered Swift function is callable by
  name, by `my:f#n` reference, by `function-lookup`, with partial
  application; with a declared signature its arguments and result
  are coerced per §18 (e.g. `xs:integer` parameter refuses a
  `xs:string`, accepts untypedAtomic); without, arguments arrive raw.
- **Dynamic.** `function-lookup(QName, arity)` returns the same
  function the static call would; `function-available`; `xsl:evaluate`
  sees tier 1 and 2.
- **Property-list discipline.** A function the CL side has not
  declared a signature for still resolves and still runs (sparse
  column); a typed function test on it answers by arity only, as
  today.
- **Identity.** `my:f#2 is`-equality / `deep-equal` on function items
  behave as before; `fn:function-name` gives back the QName.

### 6.2 Gate posture

`swift test` is green and stays green. Tests for behaviour not yet
built go under `Tests/FunctionSpaceTests/` and are **`XCTSkip`ped
with one reason string** until D lands — the XSLT30 driver's
pending/skip semantics are the precedent. Do not wire red tests into
a green suite and call it red-for-now. The CL side: any emitter
change D makes must keep `check-drift` and
`tools/verify-everything.lisp` green (`--dynamic-space-size 3072`).

### 6.3 Benchmark protocol — against OUR existing implementation

The question D must answer with numbers is whether per-call hashing
mattered. B writes the protocol; D runs it before and after on the
same machine, release build, and records both in its notes and
in the spec's §10 answer.

- **Baseline binary**: a worktree at the commit before D's first
  change, `swift build -c release` there; the new one here. Same
  Saxon for the external reference.
- **Workloads** (add to `Benchmarks/` as `MODE=functions`, beside the
  existing modes):
  1. `MODE=expressions` and `MODE=benchmark` as they stand — the
     prediction is that `identity` does NOT move and
     `value-of + predicate` moves little;
  2. a **call-dense XPath**: a `for` over 10⁵ items applying
     `substring(normalize-space(string(.)), 1, 3)` — three built-in
     calls per item;
  3. a **recursive `xsl:function`** (e.g. a fold summing a 10⁴-item
     sequence by recursion) — the workload the linear scan in
     `callStylesheetFunction` penalises per recursion level;
  4. a **host Swift function** called 10⁵ times, once registered with
     a signature and once without;
  5. the **real workload** (`MODE=real`, document 4 + its outline-fix sheet)
     for the "does any of it matter" number.
- **Method**: N ≥ 5 runs each, report median and spread; a change
  below the spread is "no change", say so. Parse/compile time and
  evaluation time reported separately — resolution moved from
  evaluation to parse, and the parse side must be shown not to have
  grown by more than it saved.

## 7. Definition of done (the whole design, not one phase)

1. `docs/function-space-spec.md` answering §5 with an API table.
2. `Tests/FunctionSpaceTests/` expressing §6.1, skipped-pending,
   `swift test` green; `MODE=functions` benchmark with baseline
   numbers recorded.
3. A review with findings and ▶ CORRECTION marks.
4. Implementation against the suite; all `XCTSkip`s removed; before/
   after benchmark recorded; emitter change committed with
   `check-drift` green; `Package.swift` free of `trie-swift`.
5. TRIE-INTERNING.md's "Recommended order" updated with what was
   built; the trie phase gets its own brief only if the numbers say
   the parse side now matters.

---

## Baseline appendix

Appended by the brief's author; re-measure, do not copy.

- 2026-08-19, HEAD `098a5b9`, debug build, Apple Silicon:
  `swift test` → **Executed 534 tests, with 1 failure (0 unexpected)
  in 562.9 s** (the one failure is an expected failure — XCTest's
  "0 unexpected"; confirm which before relying on it). A conformance
  summary printed by one of the suites reports `failed: 332` — that is
  a corpus tally inside a test, not a test failure; identify the
  suite and record its pass/fail/skip triple as part of B's baseline,
  because §6.1's equivalence law runs over it.
  Command: `swift test 2>&1 | grep -E "Executed [0-9]+ tests"`.
