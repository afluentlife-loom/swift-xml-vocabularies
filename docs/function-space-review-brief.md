# Review brief: Function Space specification

**For phase C (see `docs/function-space-brief.md` and
`docs/README.md`). Deliverable: a REVIEW of
`docs/function-space-spec.md` and of phase B's
`Tests/FunctionSpaceTests/` + `MODE=functions` benchmark — findings,
not fixes; ▶ CORRECTION marks IN the spec and IN the suite; a verdict
per open question. No implementation.** Written 2026-08-19 by phase A
(the spec's author), HEAD `098a5b9`. Every claim carries what
re-establishes it; re-verify rather than trust — the spec included,
and this brief.

---

## 0. Read first, in this order

1. `docs/function-space-brief.md` — what A and B were asked to do.
   §5 lists ten questions; the spec's §6 claims to answer them. Your
   first job is whether it does, with a reason each.
2. `docs/TRIE-INTERNING.md` — the assessment; the spec's §11 lists
   where it departs and why. Check the list is complete.
3. `docs/function-space-spec.md` — §0, §2 (the measured facts F1–F13),
   §3, §4, §6, §9 (the API table B tested against), §11.
4. Phase A's and phase B's working notes — B did NOT read A's; you
   read both. Where B's reading of the spec differs from A's intent
   is the product of the protocol; record each as a finding.
5. B's suite and benchmark code.

## 1. Ground rules

1. **The gate stays.** Do not implement; do not regenerate the Swift
   repo; `swift test` must remain green (B's suite is `XCTSkip`ped).
2. Findings in your record; corrections IN the spec and IN the
   suite as dated ▶ CORRECTION blocks with evidence — not silent
   rewrites. Editing a pending test that has never run is review.

## 2. Reproduce before reviewing

- `swift test 2>&1 | grep -E "Executed [0-9]+ tests"` → at `098a5b9`
  A measured **534 tests, 1 failure (0 unexpected), 564.4 s**; the
  failure is `XDMTests.LifetimeProbe.testPieceDocumentIsFreedAfterUse`,
  an XCTest *expected* failure. B's suite adds skipped tests; the
  counts must have moved only by B's additions.
- Re-verify at least these spec facts yourself (they carry the most):
  * F1 (`Parser.swift:450-456`, arrow re-arities after parse) —
    carries §4.4 and the span laws.
  * F2 (`Tests/XPathTests/QT3ConformanceTests.swift:25-80`, the
    decoder) — carries §4.5 and the claim that decode-time XPST0017
    must be an `XDMError`.
  * F8 (`grep -n Sendable Sources/XPath/XPathIR.swift Sources/XSLT/Instruction.swift` → nothing) —
    carries §3.3 / §6.8 (trampoline, not closure-over-body).
  * F11 (the XSLT 3.0 text on static XPST0017 vs XTDE1425) — carries
    §6.6. Fetch w3.org/TR/xslt-30 §3.9.1 / §24.1 and read the note
    yourself.
  * F12 (image: exported fbound symbols of `com.afluentlife.fn|math|map|array`
    = 161/14/11/18; `cl-function-accepts-arity-p` on `concat` accepts 0)
    — carries §5.1's universe and arity rule.
- If any of these does not reproduce, that is your first finding.

## 3. What to try to falsify — ranked by how much falls

1. **§5.1 per-arity ids.** The alternative (one id per NAME with an
   arity range) makes `ArgConventions` (keyed by name, F5) a direct
   column and halves the duplicated closure references. The spec
   chose per-arity because of `FunctionSignatures`' spelling, XSLT
   §10.3 and `signature(of:)` being a direct index. Is there a
   consumer the spec missed for which per-arity is WRONG — e.g. a
   host function whose arities share one closure and one identity
   for `function-lookup`? Does the variadic special case leak
   anywhere (partial application of `concat`, `concat#3 instance of
   function(*)`)?
2. **§3.2 "a row without an implementation is not in scope" →
   XPST0017 at parse.** The honest alternative is "in scope, fails at
   eval with a not-implemented error". The spec chose parse-time
   because no by-name runtime failure path may survive. Consequence
   to check: QT3 tallies — does any case that passes TODAY (because
   the unimplemented function is never evaluated, e.g. behind an
   `if` or in an unevaluated branch) start failing at decode? Run
   the QT3 suite's `raisedUnexpectedly` report and reason about it;
   it is the one place the decision can cost conformance.
3. **§4.2 unbound prefix → XPST0081 at parse.** Flagged by A as the
   decision most likely to move counts. Check the QT3 corpus's
   K2-FunctionCallExpr / K-FunctionCallExpr expectations and the
   XSLT30 suite's extension-function cases (an undeclared prefix in a
   call inside a stylesheet).
4. **§6.6 static XPST0017 for foreign-namespace calls in XSLT.** The
   spec rests it on F11. The CL engine defers to runtime citing §18.2
   (eval.lisp ~2920). One of the two is wrong for non-1.0 behaviour;
   the spec says CL is. Adjudicate from the text, and check whether
   the XSLT30 suite has cases that pass on CL only BECAUSE of the
   deferral (a `function-available` guard around a call to a
   function that does not exist). If such cases exist, the Swift
   engine will fail them statically under this spec — record it as
   a known cost, or overturn the decision.
5. **§6.4 two-phase compiler.** Is the precedence model complete?
   Cases to reason through: (a) `a imports b, a imports c, b and c
   both declare my:f#1` (equal precedence, different modules — XTSE0770
   unless a higher one exists); (b) `a includes b, b declares my:f#1,
   a declares my:f#1` (equal precedence → XTSE0770); (c) `a imports
   b, b imports c, c declares my:f#1, b declares my:f#1` (b wins);
   (d) same as (c) but a ALSO declares it (a wins, no error). Does
   B's suite cover all four? Does `function-available` see only
   winners in each?
6. **§6.8 trampoline through `env.stylesheetFunctions`.** The
   alternative is a per-transform space. The spec chose a
   compile-time space + one env hook. Is there a path where an
   `XDMFunction` for a tier-2 id escapes the transform (returned in a
   result, stored by a host) and is invoked after `env` is gone? The
   item captures `env` (with the hook) — is that enough, or does the
   hook capture `engine` by value in a way that breaks `limits`?
7. **§6.5 host signature → §18 coercion.** F13 says no machinery
   exists. Is the spec's list of conversions (atomize / untypedAtomic
   cast / numeric promotion / anyURI→string / `matches` else XPTY0004)
   the complete §3.1.5.2 list for the types the engine models? What
   about `xs:decimal` → `xs:float`, and function coercion (a function
   item argument against a typed function parameter)? Declare
   anything missing out of scope explicitly or mark a correction.
8. **§6.10 the prediction.** The author predicts the call-dense
   evaluation number at −5 % to −15 % and everything else within
   spread. Is the benchmark B built able to decide that — release
   build, N ≥ 5, parse and eval reported separately, the 40-function
   variant present? If the harness cannot separate parse from eval
   for the call-dense case, the claim is undecidable as written.
9. **§9 vs B's suite.** The API table IS the contract. Every name B
   uses must be in §9 with the same signature; every §9 row should
   have at least one law touching it. Diff them mechanically (grep
   the suite for `register(`, `resolve(`, `functionSpace`, …).
10. **The pending laws have NEVER EXECUTED.** Read them as code:
    wrong arities, expressions that will not parse against the
    spec's own rules (e.g. a test that calls `my:f()` before
    registering it expecting a runtime error), skip reasons that
    will not be removable because the law is untestable. The
    scaffold-mutation review found ~7 issues in 9 pending laws; assume
    the rate.

## 4. Known thin places the author is aware of (check, don't rediscover)

- `Focus.item` non-optional (F4): the spec REQUIRES absent focus in
  function bodies (§6.8) but does not design how — optional `item`
  or a sentinel; D's choice. A law exists (`.` → XPDY0002).
- XSLT compile errors have no spans today (§6.6 table says "—"); the
  static-error laws for XTSE codes assert code only.
- `parseSequenceType` made public for `as` — the spec assumes the
  parser's sequence-type grammar is complete enough for the `as`
  values the tests use; if not, the `as` laws may need the skip
  reason to say so.
- The `xs:`-sorts-before-`fn:` ordering is accepted, not liked.
- `fn:function-lookup` / `fn:function-available` do not exist today;
  the spec puts them IN scope for D. That is a scope addition the
  brief's §5.7 implies but does not state; agree or narrow.
- The pre-existing XTDE1425 description drift (F10) is not this
  arc's; record it.
- `math:` rows have no implementations (F6); `math:pi#0` will be
  XPST0017 "declared, not implemented" until someone implements
  `math:`. The spec does not ask D to implement `math:`.

## 5. The gate, honestly

At `098a5b9`: `swift test` 534 / 1 expected failure / 564 s (above).
CL side: `check-drift` state is whatever it is at the engine's HEAD —
A did not run the CL gate (no CL change was made); C should run
`(cl-xml-vocabularies/swift-emit:check-drift)` once and record it so
D's emitter commit has a before-number.

## 6. What the review must produce

1. A record (opened first) with each finding as claim /
   what you did / what you found / what it changes.
2. ▶ CORRECTION marks in the spec where it is wrong (dated, with
   evidence) or an explicit "reviewed, stands" per §3 item. Silence
   is not a verdict.
3. The same in B's suite: which pending laws wake as written, which
   are edited (edit them), which are wrong about the spec (file as a
   spec finding, do not bend the law to the spec or vice versa
   without saying which moved and why).
4. A verdict per brief-§5 question: answered with a reason /
   answered without a reason (a finding) / not answered.
5. `swift test` re-run and reported; `check-drift` reported.

Explicitly NOT the review's job: implementing any API name; choosing
D's sequencing (§8 is a suggestion); writing the trie brief;
regenerating the Swift repo; fixing the XTDE1425 drift.
