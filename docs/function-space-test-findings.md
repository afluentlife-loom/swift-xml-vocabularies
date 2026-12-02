# Function space — findings from the test phase (B), for review (C)

**Phase B of `docs/function-space-brief.md`.** Written from phase
A's `docs/function-space-spec.md` and the code, with phase A's
working notes deliberately unread — the brief's §2 says why. These
are the places where writing a law against the spec ran into something
the spec does not settle, or where a measurement contradicts it.

Findings, not fixes: nothing here changed the spec. Each carries the
claim, how it was tested, what was found, and the change phase C
should consider. The suite encodes the reading that keeps the law
testable and marks the ambiguity in a comment naming the finding.

Numbers in B-10 to B-13 are measured; the commands are in
`docs/function-space-benchmark.md`.

---

## B-1 — the gate posture cannot cover the laws that need new types

**Claim** (brief §6.2, spec §10): behaviour not yet built goes in
`Tests/FunctionSpaceTests/` and is `XCTSkip`ped with one reason string
until D lands, so `swift test` stays green.

**Test**: write the laws.

**Found**: this works for every law expressible through API that
exists today — a test that parses `count(1,2,3)` and expects
XPST0017 compiles now and merely fails, so skipping it is honest. It
does NOT work for a law over `FunctionSpace`, `Builder.register`,
`FunctionID` or `FunctionTable`: Swift cannot compile a reference to a
type that does not exist, and no `XCTSkip` helps a file that will not
build. Laws L5 (host functions), L9 (space invariants), L10 (the
emitted table) and two others are therefore inside
`#if FUNCTION_SPACE`, invisible until phase D passes
`-Xswiftc -DFUNCTION_SPACE`.

**Consequence**: those laws are REVIEWED but not COMPILED. Phase C
must read them as prose against §9; phase D should expect mechanical
type errors in them. `ManifestTests` guards them from silent deletion
by text scan, and `testGuardedLawsNameOnlyAPITheSpecDeclares` checks
every API name they use against the spec's §9 table.

**Change to consider**: state the split in the spec's §10 so it is a
decision rather than an artefact, and put the `.define("FUNCTION_SPACE")`
line in `Package.swift` (it is there, commented, beside the target).

A second-order note: a suite whose most novel laws never compile is
worth less than one whose laws all run. If phase C wants that
closed, the cheapest route is for D to land §8's step 2 —
`FunctionID`, `FunctionSpace`, `Builder`, `builtins` — as its own
commit BEFORE the IR change, at which point the flag can be turned on
permanently and the remaining laws go red-to-green one at a time.

---

## B-2 — nothing can carry XTSE0740 out of the compiler

**Claim** (spec §6.6, §9): `StylesheetCompiler.compile` reports
XTSE0740, XTSE0080, XTSE0770 and XTSE0760, and B asserts "on the CODE
and the SPAN, not the message" (brief §6.1).

**Test**: write `assertCompileCode(_:_:)` — compile a stylesheet, read
the error's spec code.

**Found**: **there is nothing to read it from.** `XSLTError`
(`Sources/XSLT/Pattern.swift:407`) has eight cases and none carries an
`ErrorCode`; `Transformer.errorCodeQName` maps three of them by hand
and answers `err:XTDE0000` for everything else. `ParseDiagnostic` does
carry a code, but it is the XPath parser's type and the XSLT compiler
does not raise it for element-level errors. So the spec names four
codes with no channel that can carry them.

**Change to consider**: the spec should say which type carries a
static XSLT code — a new `XSLTError.staticError(ErrorCode, String)`
case is the smallest thing that works, and `errorCodeQName` then reads
it directly. Whatever is chosen, §9's row for `compile` should name it.

The suite is written against `Corpus.specCode(of:)`, which accepts
`ParseDiagnostic`, `XDMError` or an `XSLTError` case that has a code —
so the laws stay true whichever spelling D picks, and fail today
because no spelling exists.

---

## B-3 — the XPST0081 span contradicts the precedent it cites

**Claim** (spec §4.2, §6.6): an unbound prefix in a function name is
XPST0081 with the span "on the prefix, as name tests already do
(`Parser.swift:90-105`)".

**Test**: read what name tests actually pass.

**Found**: name tests span the WHOLE NAME TOKEN, not the prefix.
`Parser.swift:688`, `:692` and `:699` all pass `nameSpan` — the span of
`nope:f` — into `resolve(prefix:span:)`. So "the prefix" and "as name
tests already do" are two different spans, and the spec asks for both.

**Change to consider**: pick one and say which. Spanning the prefix is
better for an editor (it points at the fixable text); spanning the
whole name is consistent with every other name error in the parser.
Consistency is probably worth more, but that is C's call.

The law asserts only what both readings share — the span covers the
prefix and lies inside the name — and says so in a comment.

---

## B-4 — `swift test` is not green at HEAD, and the brief says it is

**Claim** (brief, Baseline appendix): 534 tests, one failure, "the one
failure is an expected failure — XCTest's '0 unexpected'".

**Test**: run it; then run the failing test alone and read the exit
code.

**Found**: the failure is
`XDMTests.LifetimeProbe.testPieceDocumentIsFreedAfterUse` —
"piece document outlived its last reference" — and
`Tests/XDMTests/LifetimeProbe.swift` contains no `XCTExpectFailure`.

```
swift test --filter LifetimeProbe > /dev/null 2>&1; echo $?   ->  1
```

`swift test` **exits 1**. XCTest's "(0 unexpected)" counts failures
from unexpected SOURCES (thrown errors, exceptions), not failures that
were declared; an `XCTAssertNil` failure is an ordinary red test.

**Change to consider**: the operative gate for phases C and D is
**533 pass / 1 fail, and the failure is that one**. Either the probe is
marked `XCTExpectFailure` with the reason (a `PieceDocument` retain
cycle, unrelated to this arc), or it is fixed, or every later session
must be told which failure is allowed. Leaving it as it is means
"`swift test` stays green" cannot be checked by running `swift test`.

---

## B-5 — the start-up guard is untestable as specified

**Claim** (spec §5.2): every `FunctionEntry` must join to a row of the
emitted table, "otherwise `builtins` construction traps naming the
entry".

**Test**: assert the trap.

**Found**: a trap cannot be asserted in process — it takes the test
runner with it. A law about the guard needs a subprocess, and a
subprocess per assertion is a cost this suite should not pay for one
invariant.

**Change to consider**: specify the guard in two pieces — a pure
`FunctionSpace.builtinsJoinProblems() -> [String]` that REPORTS the
join's problems, and a `precondition` in `builtins` that trips on a
non-empty result. The trap survives; the invariant becomes testable.
The suite is written against that shape (`PropertyList.swift`), so if
C declines it, that law must be deleted rather than adjusted.

The same argument applies to §3.4's `precondition(id.raw < count)`
(finding B-8): both are correct designs that a test cannot reach.

---

## B-6 — two `xsl:import`s in one module have no stated order

**Claim** (spec §6.4 phase 1): "`xsl:import` → importer's precedence
− 1".

**Test**: two libraries imported by one module, both declaring
`my:f#1`; the law has to say what happens.

**Found**: the rule as written gives both imports the SAME precedence,
which makes the pair XTSE0770. XSLT 3.0 §3.10.3 does not: import
precedences within a module are ordered by the position of the
`xsl:import` elements, so the LATER import has the higher precedence
and the pair is not a clash at all — `b` wins.

**Change to consider**: state the within-module ordering in §6.4, or
state deliberately that this engine collapses it and accept the
divergence. The suite encodes the spec-as-written reading (XTSE0770)
and marks it, because that reading at least makes the pre-pass detect
something; if C picks the XSLT rule, one law flips.

---

## B-7 — nobody knows whether module cycles are detected

**Claim** (spec §6.4 phase 1): a module that includes itself is
XTSE0180 / XTSE0210, "detected in this phase by resolved-URI
identity", with the parenthetical that whether today's compiler
detects a cycle at all is NOT verified.

**Test**: a stylesheet that includes a module which includes itself.

**Found**: unverifiable safely. If the compiler recurses, the test does
not fail — the process dies and takes the suite with it, which is what
the spec's own note about the first resolver draft describes.

**Change to consider**: phase D should establish the answer with a
throwaway run BEFORE the law is unskipped. The law as written asserts
only that the compile TERMINATES with an error, and names the code as
C's to pin.

---

## B-8 — a bad id is a `precondition`, and so is untestable

See B-5. §3.4's "the evaluator `precondition`s `id.raw <
env.functions.count`" is the right design — a host bug is not an XPath
error — and there is no law for it in this suite. Noted so that C does
not read its absence as an oversight.

---

## B-9 — the corpus cannot answer the question §4.2 flags

**Claim** (spec §4.2, marked "▸ C"): check the QT3 corpus's
expectation for an unbound prefix in a function call, the
K2-FunctionCallExpr family, because the XPST0017 → XPST0081 change can
move conformance counts.

**Test**: look for that family in `Tests/XPathTests/Resources/qt3-cases.json`.

**Found**: **zero cases.** The export in this checkout is a subset and
contains no `K2-FunctionCallExpr` case at all. The 3,386 exported cases
include 55 that raise XPST0017 today, and every one of them is a
wrong-arity negative (`K-ABSFunc-1`, `K-SeqCountFunc-2`, and so on) —
they move `eval → parse`, which is sanctioned, and none tests an
unbound prefix.

**Change to consider**: the question has to be answered against the
full W3C QT3 suite or against the CL engine, not here. Phase C should
either re-scope the note or hand it to D as a task with a source.

---

## B-10 — the 40-function benchmark variant cannot show the effect (measured)

**Claim** (spec §6.10): "recursive `xsl:function` fold, 40 functions
declared — −5 % to −10 % of evaluation time", added at B's request
because a one-function sheet cannot show the linear scan's penalty.

**Test**: measure it, at the baseline, before anything is built.

**Found**:

| declared | fold to 2,000 | vs 1 function |
|---|---|---|
| 1 | 5.863 ms (±2.3 %) | — |
| 40 | 5.779 ms (±0.2 %) | **−1.4 %, i.e. faster** |
| 400 | 6.848 ms (±0.4 %) | +16.8 % |
| 2,000 | 12.710 ms (±1.3 %) | +117 % |

Scanning 40 declarations costs about 50 ns against a 2.9 µs call —
1.7 %, inside the spread, and the measurement landed on the wrong side
of zero. **A −5…−10 % result is not merely unlikely there; it is
unobservable**, and phase D reporting "no change" for that row would
be reporting the truth about the workload, not about the change.

**Change to consider**: replace the 40-function row's prediction with
"inside the spread — the scan is ~50 ns against a 2.9 µs call" and move
the prediction to a 400-function variant, which phase B added
(`DECLARED=1,40,400`, default). At 400 the scan is ~492 ns per call and
removing it is worth ~14 % — an effect that can be seen.

---

## B-11 — the brief's real workload does not run on either engine (measured)

**Claim** (brief §6.3 workload 5): "the real workload (`MODE=real`,
document 4 + outline-fix) for the 'does any of it matter' number".

**Test**: run it.

**Found**:

```
this engine  REFUSED: XPST0017: no function fn:max with 1 argument(s)
pieces       REFUSED: XPST0017: no function fn:max with 1 argument(s)
saxon        REFUSED: transformFailed("Cannot compare xs:string to xs:integer")
```

No before number, therefore no after number.

**Change to consider**: phase B substituted document 1 with
its own outline-fix stylesheet, which runs (1,846 ms transform,
1.78 ms compile). C should either bless the substitution or name
another pairing. Worth noting in passing: after D this stylesheet fails
at COMPILE in 1.8 ms naming `fn:max#1`, instead of part way through a
1.8-second transform — the arc's argument demonstrated by the workload
that could not be measured.

---

## B-12 — the headline prediction is close to its noise floor (measured)

**Claim** (spec §6.10): call-dense evaluation −5…−15 %, "this is THE
number".

**Found**: the call-dense workload measures 206.2 ms with a ±3.0 %
spread at N = 5; subtracting the no-call control (16.9 ms) puts the
cost of a built-in call at **631 ns**. The 50–100 ns the spec expects
to remove is 8–16 % of the call — the prediction is sound — but at
N = 5 a real 6 % and a noisy 3 % are not distinguishable.

**Change to consider**: the protocol should require `RUNS=9` or more
for this workload specifically, and phase D should report the spread
alongside the median rather than the median alone. The comparison
script already refuses to call anything inside the spread a change.

---

## B-13 — the recursion-limit message names the wrong construct

**Found while** sizing the fold workload: a 10,000-deep `xsl:function`
recursion aborts with

```
template recursion exceeded 3000 levels — a stylesheet that does not
terminate, or one that needs a deeper stack
```

`RunLimits` (`Sources/XSLT/DeepStack.swift:132`) is one counter shared
by three consumers — applying a template (`Transformer.swift:429`),
`xsl:call-template` (`:914`) and `callStylesheetFunction` (`:1395`) —
and the message names only the first. No template recursed; the first
diagnosis went looking in the compiler.

**Change to consider**: out of this arc's scope, but §6.8 rewrites
`callStylesheetFunction`, so the one-line fix (name the construct that
overflowed) is nearly free while D is in there. C should decide whether
to allow it or keep the diff clean.

---

## B-14 — `parseRecovering` still cannot be given a static context

**Claim** (spec §9): `functions:` is added to `parse`, `parseRecovering`
and the initialiser.

**Found**: `parseRecovering` has no `namespaces:` parameter today
(`Parser.swift:138`) — only the throwing `parse(_:namespaces:)` does,
and it reports the FIRST diagnostic only. So a law asserting two
unknown-function diagnostics in one expression, or any diagnostic in a
host namespace, cannot be written through the recovering entry point.

**Change to consider**: adding `namespaces:` to `parseRecovering` is
outside this arc, but the spec's own §6.6 puts trie completions in
`ParseDiagnostic.expected`, and the consumer of those is an editor —
which uses `parseRecovering`, in a stylesheet, with prefixes bound. If
that is the intended future, the parameter belongs in this arc's §9
rather than the next one's.

---

## B-15 — `function-available` and unimplemented rows

**Claim** (spec §6.7): the one-argument form is "true iff `arities(…)`
is non-empty (and at least one row is implemented)".

**Found**: the parenthetical is the whole rule for `math:`, which has
14 declared rows and no implementations. As an aside it reads like a
refinement; it is actually the difference between
`function-available('math:pi')` answering true and then XPST0017-ing at
parse — a stylesheet's availability guard routed into the error it was
written to avoid.

**Change to consider**: promote it out of the parenthesis. The law
asserts false.

---

## B-16 — the QT3 decoder change can only preserve, never improve

**Claim** (spec §4.5): the decoder throws `XDMError(.XPST0017)` on an
unresolvable name "so the existing `catch` arm judges it against the
case's expected codes", and B's equivalence law "expects XPST0017 cases
to move from skip or fail to pass, never the reverse".

**Found**: measured at HEAD, QT3 is **3,386 exported, 3,382 attempted,
3,382 passed, 0 failed**, 4 unsupported IR — and the four unsupported
heads are `treat`×2, `lookup-op`×1, `path`×1. None is a function head.

There is nothing to gain: no failing case and no skipped case is
waiting on function resolution. The expected improvement is empty, and
the only movement available is downward.

**Change to consider**: rewrite that expectation as what it is — a
no-regression clause. It also sharpens the law: **any** QT3 failure
after D is a regression, with no pre-existing noise to argue about.

(The brief's "a conformance summary reports `failed: 332`" is the W3C
XSLT survey, not QT3: `W3CSuiteTests`, attempted 2,363 = passed 1,663 +
equivalent 62 + failed 332 + refused 306, over a 4,567-case corpus
capped at 30 per set.)

---

## Minor, listed without argument

* §3.2 mixes `count: Int` with `tierRange(_:) -> Range<Int32>`; every
  caller converts. One or the other.
* §6.5's `register(namespace:localName:arities:_:)` returns
  `[FunctionID]` but says nothing about their order; the suite assumes
  ascending by arity.
* §5.1 says rows sort with "plain `string<`"; Swift's `<` on `String`
  is Unicode-canonical ordering, not byte order. For ASCII function
  names the two agree, and every name in the table is ASCII — but the
  emitter is CL and its `string<` is codepoint order, so the two sides
  agree today by accident rather than by rule. `check-drift` would
  catch a divergence, which is probably enough.
* The spec's §7 numbering (L1…L12) is the suite's `Laws.all`
  catalogue, and `ManifestTests` checks each law still has a file that
  names it. Laws C adds should be added there too, or they will not be
  missed when they go.

---

## B-17 — a full `swift test` does not reliably carry the printed tallies

**Found while** building the two-build differential, whose first draft
grepped the QT3 and W3C summary blocks out of a full `swift test` run.

**Test**: two full runs, same redirection, same machine.

**Found**: the baseline run captured all three printed summary blocks;
the run twenty minutes later captured one of them, while the same tests
passed in both with the same durations (`testAgainstQT3Corpus` 1.57 s →
1.45 s; `testSurveyAgainstTheOracle` 539 s → 554 s). Under
`swift test --filter QT3ConformanceTests` the block arrives every time.

**Change to consider**: nothing in the spec — this is a note for
whoever reads a tally. `tools/equivalence.sh` now runs each suite with
`--filter`, which is both reliable and a minute instead of ten. Any
future tooling that reads those summaries should do the same, and
anyone comparing two full runs by eye should know that a missing block
is not a missing test.

---

## B-18 — one corpus case is unstable ACROSS processes, not within one

**Claim** (phase B's own design): the transcript runs every case
twice and marks disagreement `unstable`, so nondeterminism excludes
itself by measurement rather than by a hand-kept deny-list.

**Found**: that catches a clock or a random-number generator and
cannot catch Swift's **per-process Dictionary seeding**. `map:keys`
returns its keys in one order for a whole run and a different order in
the next process. Exactly one case of 3,560 does it
(`qt3/map-keys-012`), and it recorded a concrete value one time and
`unstable` the next — left alone it would have failed for phase D as
a phantom regression with a real-looking message.

**Change to consider**: none for the spec; the recorder now MERGES
with the existing baseline and demotes anything the two processes
disagree about, and `tools/equivalence.sh` records twice so the
demotion happens during recording rather than during D's first
comparison.

Worth carrying beyond this arc, though: **any golden master over this
engine has the same exposure wherever map or set iteration order
reaches the output**, and the engine has a `map:` library. One case in
3,560 is the measurement, not the bound.
