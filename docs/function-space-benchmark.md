# Function space — benchmark protocol and the BEFORE numbers

**Phase B of `docs/function-space-brief.md`** (brief §6.3, spec
§6.10). The protocol is `MODE=functions` in `Benchmarks/Sources/oracle/Functions.swift`;
the numbers below were measured by phase B at the pre-build commit
and are the "before" half of the before/after phase D must report.

Phase D re-runs the same command after building and compares with
`tools/functions-bench-compare.sh`, which applies the rule the brief
sets: **a difference smaller than the wider of the two spreads is no
change, and must be reported as no change.**

```bash
cd Benchmarks
swift workload/make-workload.swift /tmp/workload.xml
MODE=functions RUNS=5 \
  SOURCE=/tmp/workload.xml SHEET=workload/outline.xsl \
  swift run -c release oracle | tee after.txt
tools/functions-bench-compare.sh docs/before.txt after.txt
```

## Method

* Release build, one machine (Apple Silicon), nothing else running.
* N = 5 samples per workload after one discarded warm-up; **median**
  reported with the observed range beside it. The warm-up is not
  politeness: the lookup tables are lazy `static let`s and the first
  call to any function builds them, which is exactly the cost this
  must not attribute to calls.
* Parse/compile time and evaluation time measured **separately**,
  because the arc MOVES work from the second into the first. A single
  wall-clock number cannot show that, and cannot show it going wrong.
* Each workload prints a `RESULT` line (label, median, min, max, n) so
  the comparison is a diff of two files.

## The recorded baseline — 2026-08-19, HEAD `1789449`, release

```
RESULT	identity, 2000 books (transform only)	36.988	36.801	37.471	5
RESULT	value-of + predicate, 2000 books	7.027	7.020	7.048	5
RESULT	call-dense over atomics, 100000x3 calls (eval)	206.205	204.284	216.492	5
RESULT	the same loop with no calls at all (eval)	16.891	16.822	16.976	5
RESULT	call-dense over 2000 nodes (eval)	7.306	7.293	7.316	5
RESULT	parse the call-dense expression	0.009	0.009	0.009	5
RESULT	parse 200 calls in one expression	0.875	0.864	0.894	5
RESULT	recursive fold to 2000, 1 function(s) declared	5.863	5.714	5.980	5
RESULT	compile that 1-function stylesheet	0.041	0.041	0.044	5
RESULT	recursive fold to 2000, 40 function(s) declared	5.779	5.779	5.800	5
RESULT	compile that 40-function stylesheet	0.369	0.365	0.370	5
RESULT	recursive fold to 2000, 400 function(s) declared	6.848	6.820	6.872	5
RESULT	compile that 400-function stylesheet	3.329	3.300	3.362	5
RESULT	host function via functionLookup (today's route)	26.384	25.650	26.502	5
RESULT	the real workload (transform only)	1845.957	1832.506	1857.349	5
RESULT	the real workload (compile only)	1.782	1.762	1.812	5
```

All times are milliseconds, median first.

## What the baseline already decides

The point of measuring BEFORE is that some of the spec's predictions
can be checked against the ceiling they are bounded by, without
building anything.

### 1. The call-dense number is real, but close to its noise floor

| | ms |
|---|---|
| 100,000 items × 3 built-in calls | 206.205 (±3.0 %) |
| the same loop with no calls | 16.891 (±0.5 %) |
| **the calls** | **189.3 ms / 300,000 = 631 ns per call** |

The spec (§6.10) puts the removed per-call cost at ~50–100 ns: two
SipHashes and a short scan. Against 631 ns that is **8–16 % of the
call**, or **7–14 % of the workload** — which is the −5…−15 % the spec
predicts, arrived at from the other direction.

But the workload's own spread is ±3.0 %, so the LOW end of the
prediction is barely twice the noise. Phase D should run this
workload at `RUNS=9` or more; at N = 5 a genuine 6 % improvement and a
noisy 3 % are not distinguishable with confidence.

### 2. The 40-function variant cannot show what it was added to show

| declared functions | fold to 2,000 | vs 1 function |
|---|---|---|
| 1 | 5.863 ms (±2.3 %) | — |
| 40 | 5.779 ms (±0.2 %) | **−1.4 %** — i.e. *faster*, which is noise |
| 400 | 6.848 ms (±0.4 %) | +16.8 % |
| 2,000 (separate probe) | 12.710 ms (±1.3 %) | +117 % |

The spec asks for a 40-function variant predicting −5…−10 % of
evaluation time. **That prediction cannot be met, and not because the
implementation will fail** — the whole cost being removed is smaller
than the run-to-run spread. Scanning 40 declarations costs about
50 ns per call against a 2.9 µs call: 1.7 %, and the measured
difference came out on the wrong side of zero.

Phase B therefore added a **400-function variant**, where the scan
costs ~492 ns per call (1.2 ns per candidate compared) and removing it
is worth ~14 % of the workload — a difference an id lookup can
actually be seen to make. Finding B-10 asks phase C to correct the
spec's §6.10 row rather than let phase D report a failure to observe
an effect that was never observable.

### 3. The parse side has room it will not need

| | ms | per call site |
|---|---|---|
| parse 200 calls in one expression | 0.875 | 4.4 µs |
| compile a 1-function stylesheet | 0.041 | — |
| compile a 40-function stylesheet | 0.369 | 8.2 µs per declaration |
| compile a 400-function stylesheet | 3.329 | 8.2 µs per declaration |

Parsing already spends 4.4 µs per call site. The spec's budget of
"+≤2 %" is therefore ~88 ns per call site for one dictionary probe,
which is roughly four times what a probe costs. The parse side is not
where this arc will go wrong.

Compilation is linear in declarations at ~8.2 µs each, which is the
number phase D's two-phase compiler must not turn quadratic: a
pre-pass that re-walks the flattened tree per declaration would show
up here as the 400-function row growing faster than 10× the 40.

### 4. The real workload's compile time is invisible either way

| | ms |
|---|---|
| the real workload, transform | 1845.957 |
| the real workload, compile | 1.782 |

Compilation is **0.1 %** of the real pipeline. Even a compiler twice as
slow costs 1.8 ms against 1.85 s. So the "does the parse side eat the
saving" question is settled for real stylesheets before it is asked; it
matters only for a host that compiles many expressions and evaluates
each once, which is a shape worth naming and is not this one.

### 5. The brief's named real workload does not run

Brief §6.3 workload 5 is "`MODE=real`" over the real-workload pair (at the time, a private OOXML manual — call it document 4 — with its outline-fix stylesheet). That
pairing **refuses on both engines today**:

```
this engine  REFUSED: XPST0017: no function fn:max with 1 argument(s)
pieces       REFUSED: XPST0017: no function fn:max with 1 argument(s)
saxon        REFUSED: transformFailed("Cannot compare xs:string to xs:integer")
```

So it can produce no before number and no after number. Phase B
recorded a sibling private document (document 1) with its own
outline-fix stylesheet instead, which runs on both engines. The
numbers below that name "the real workload" are that pair; the
public pair in `Benchmarks/workload/` replaced it later. Finding B-11.

There is an irony worth noting rather than acting on: `fn:max#1` is
unimplemented, so this stylesheet fails *part way through a
1.8-second transform*. After phase D it fails at COMPILE instead,
in 1.8 ms, naming the function — which is the arc's argument in one
example, delivered by the workload that could not be measured.

## The workloads, and why each is here

| # | workload | what it isolates | spec's prediction |
|---|---|---|---|
| 1 | identity, 2000 books | no function calls at all | no change |
| 1 | value-of + predicate | a few calls among many node steps | ≤ 3 % |
| 2 | call-dense over atomics | three built-in calls per item, minimal else | **−5…−15 %** |
| 2 | the same loop with no calls | the loop itself, to subtract | (control) |
| 2 | call-dense over 2000 nodes | the same shape a stylesheet writes | small |
| 3 | parse the call-dense expression | parse of few call sites | +≤ 2 % |
| 3 | parse 200 calls | parse of many call sites | +≤ 2 % |
| 4 | recursive fold, 1 / 40 / 400 declared | `callStylesheetFunction`'s linear scan | see §2 above |
| 4 | compile those stylesheets | the `xsl:function` pre-pass | must stay linear |
| 5 | host function × 100,000 | tier 1, raw and with a signature | raw: no change; signature: slower by design |
| 6 | the real workload | does any of it matter | within spread |

The `no calls at all` control is not decoration. Without it, a change
in `for`, in range materialisation or in sequence allocation would be
read as a function-space win, and the arc would claim a result it did
not produce.

## Constraints the protocol met the hard way

* **Recursion depth is capped at 3,000** by `RunLimits`
  (`Sources/XSLT/DeepStack.swift:132`) — one counter shared by template
  application, `xsl:call-template` and `xsl:function` calls. A fold of
  depth 10,000 aborts the whole run. The fold is therefore 2,000 deep
  (`DEPTH=` to change it). The error says "template recursion exceeded
  3000 levels" even when no template recursed, which is what made the
  first diagnosis go the wrong way; finding B-13.
* **The host-function rows need phase D.** Today's only route for a
  host function is `XPathEnvironment.functionLookup`, which §6.9
  removes, so the baseline measures that route (264 ns per call) and
  the registered-`Builder` rows are behind `#if FUNCTION_SPACE`. The
  comparison for workload 5 is therefore *today's closure path* vs
  *tomorrow's registered path*, which is what the spec predicts against.

---

# AFTER — phase D, 2026-08-19, release, N = 9

Same machine, same command, `RUNS=9` as phase B's finding B-12 asked
for. Recorded after the build; compared with
`tools/functions-bench-compare.sh`.

```
RESULT	identity, 2000 books (transform only)	37.549472	37.268667	37.611181	9
RESULT	value-of + predicate, 2000 books	7.172111	7.090500	7.219903	9
RESULT	call-dense over atomics, 100000x3 calls (eval)	196.465958	194.220625	198.316250	9
RESULT	the same loop with no calls at all (eval)	18.745000	18.626792	20.120583	9
RESULT	call-dense over 2000 nodes (eval)	7.285617	7.008833	7.401875	9
RESULT	parse the call-dense expression	0.010163	0.010066	0.010223	9
RESULT	parse 200 calls in one expression	0.896862	0.886292	0.968656	9
RESULT	recursive fold to 2000, 1 function(s) declared	6.353667	6.190167	6.669167	9
RESULT	compile that 1-function stylesheet	0.079906	0.079462	0.082602	9
RESULT	recursive fold to 2000, 40 function(s) declared	6.340750	6.232250	6.582833	9
RESULT	compile that 40-function stylesheet	0.533673	0.528671	0.537646	9
RESULT	recursive fold to 2000, 400 function(s) declared	6.651500	6.615542	6.788750	9
RESULT	compile that 400-function stylesheet	4.875038	4.797533	5.287171	9
RESULT	host function, registered, no signature	25.319542	24.134792	25.620083	9
RESULT	host function, registered, WITH signature (§18 coercion)	59.613708	58.496958	60.082958	9
RESULT	the real workload (transform only)	1850.656792	1828.027375	1860.950750	9
RESULT	the real workload (compile only)	1.787319	1.733083	1.919236	9
```

## The honest reading

**The noise floor first, because it decides what may be claimed.** Two
consecutive after-runs on the same binary differ by 1–4 % on every
workload. But the NO-CALL CONTROL — a `for` loop over 100,000 items
with no function call in it, which this arc cannot have touched —
moved **+11 %** between phase B's baseline and phase D's runs, and
only +1.9 % between two runs an hour apart. So the machine was in a
different state when the baseline was taken (a full test suite and
several release builds have run since), and before/after differences
smaller than ~10 % are not safe to read raw.

Subtracting the control is what the control is for:

| | before | after |
|---|---|---|
| call-dense, 300,000 built-in calls | 206.205 ms | 196.466 ms |
| the same loop, no calls | 16.891 ms | 18.745 ms |
| **the calls alone** | **189.31 ms** | **177.72 ms** |
| **per call** | **631 ns** | **592 ns** |

**≈39 ns per built-in call, −6.1 % of the workload.** The spec (§6.10)
predicted removing 50–100 ns and −5…−15 %; the measurement lands just
under the bottom of both. Two SipHashes and a short scan were worth
about 39 ns, and the arc's other costs (an id-indexed switch on
`ArgumentPolicy`) took some of it back.

**So: per-call hashing mattered, barely.** −6 % of a workload
constructed to be as call-dense as the language allows, and nothing
measurable on any workload that resembles real work — `identity`,
`value-of + predicate`, call-dense over nodes, and the real
1.85-second transform are all inside the spread. Phase A's §6.10
said to state that outcome plainly if it happened; this is close to
it. The architectural results — static errors, one id space, no
by-name runtime path, the property list — are what this arc bought,
and they are not in these numbers.

## Two regressions, measured and not hidden

**Stylesheet functions got SLOWER at small declaration counts.**

| declared | before | after | |
|---|---|---|---|
| 1 | 5.863 ms | 6.354 ms | **+8.4 %** |
| 40 | 5.779 ms | 6.341 ms | **+9.7 %** |
| 400 | 6.848 ms | 6.652 ms | −2.9 % |

Consistent across both after-runs and well outside the 1–4 % floor.
The cause is the trampoline: a tier-2 call now goes through a closure
in the space, into `env.stylesheetFunctions`, and out to
`callStylesheetFunction` — one more indirection than the old direct
`focus.functionLookup`, which the removed linear scan does not pay for
until there are hundreds of declarations to scan. Phase A's §6.10
predicted "within spread" at 1 and −5…−10 % at 40; the truth is a
small loss that only turns into a win at 400, which is where session
B's added variant (finding B-10) was pointing.

**Compilation got slower**: 1 function 0.041 → 0.080 ms (+94 %), 40
functions 0.369 → 0.534 ms (+45 %), 400 functions 3.329 → 4.875 ms
(+46 %). The declaration pre-pass walks the module tree a second time
and re-parses each module's XML to do it. It stays LINEAR in
declarations, which was the thing to watch, and it is invisible where
it matters: the real workload's compile is 1.782 → 1.787 ms against a
1.85-second transform.

## The prediction, scored

| workload | predicted | measured |
|---|---|---|
| `identity` | no change | +1.5 %, inside cross-run drift ✓ |
| value-of + predicate | ≤ 3 % | +2.1 % ✓ |
| **call-dense (eval)** | **−5…−15 %** | **−4.7 % raw, −6.1 % control-subtracted** — just under ✓/~ |
| call-dense parse | +≤ 2 % | +2.5 % on the 200-call expression, inside spread ✓ |
| fold, 1 function | within spread | **+8.4 % — wrong, and worse than "no change"** ✗ |
| fold, 40 functions | −5…−10 % | **+9.7 % — wrong in sign** ✗ |
| fold, 400 functions (B's addition) | −5…−10 % | −2.9 % ~ |
| host, no signature | within spread vs functionLookup | 26.384 → 25.320 ms, −4 % ✓ |
| host, WITH signature | slower, by design | **59.6 ms vs 25.3 — 2.4×** ✓ |
| `MODE=real` | within spread | +0.3 % ✓ |

Six of ten as predicted, two wrong in sign, one just under, one
approximate. The two wrong are the same one: the trampoline costs more
than the scan it replaced until the scan gets long.
