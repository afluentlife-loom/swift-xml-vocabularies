# Function space — REVIEW (phase C)

**Phase C of `docs/function-space-brief.md`**, against A's
`docs/function-space-review-brief.md`. Reviews `docs/function-space-spec.md`
(phase A), `Tests/FunctionSpaceTests/` and `MODE=functions`
(phase B), and both phases' working notes. Findings, not fixes: the corrections
are ▶ CORRECTION blocks **in** the spec (8) and **in** the suite (7),
dated and carrying their evidence. Nothing was implemented.

Every claim here was re-established in this session; where the answer
came from the conformance corpus or the image rather than from
reading, the command or the case name is given.

---

## 0. Gate, reproduced

| | at HEAD `11e1ec5` |
|---|---|
| `swift test` | **615 tests, 70 skipped, 1 failure**, 587.9 s — the failure is `XDMTests.LifetimeProbe.testPieceDocumentIsFreedAfterUse`, and it is **not** an expected failure: `swift test --filter LifetimeProbe >/dev/null 2>&1; echo $?` → **1**. Confirms B-4; the brief, A's notes and A's review brief §2/§5 all say otherwise. |
| after C's corrections | **622 tests, 77 skipped, 1 failure**, 574.3 s — the same `LifetimeProbe` one, no new red. `FunctionSpaceTests` alone: **88 tests, 77 skipped, 0 failures** (B left 81/70) |
| `check-drift` | **STALE at HEAD**, before D touches anything: `SpecCodes.generated.swift`, `XPathIRVocabulary.generated.swift` |
| guarded laws | all five files pass `swiftc -parse -DFUNCTION_SPACE` (`tools/parse-guarded-laws.sh`) |

The `check-drift` state is the review's most practical finding for D
and is written up as a ▶ CORRECTION in spec §10.

## 1. Verdict per brief §5 question

The brief asked the spec ten questions. "Answered with a reason" is
the bar; a decision without one is a finding.

| # | question | verdict |
|---|---|---|
| 1 | id granularity | **answered with a reason** (§5.1, §6.1). Per-(namespace, local, arity), one row per variadic family. Reasons: the spelling `FunctionSignatures` and `namedFunctionRef` already use; XSLT §10.3 making `my:f#2` ≠ `my:f#3`; `signature(of:)` as a direct index. C adds the evidence the spec lacked: of 204 fbound exported symbols, **exactly one** (`fn:concat`) has `&rest`, and it is the sole entry in `*fn-variadic-signatures*` — so the rule is total over the real universe. Marked "reviewed, stands" in §5.1. |
| 2 | space layout and lifecycle | **answered with a reason** (§3, §6.2). Immutable `final class: Sendable`, `struct Builder`, flattened on build, layered not merged, one tier-2 layer. The Sendable ground is F8 and is checked. |
| 3 | tier-0 numbering contract | **answered, with two corrections**. The universe rule drops eight declared F&O names (▶ §5.1); the row count is 333, not ~250 (▶ §3.2). The numbering, ordering and `check-drift` story stand. |
| 4 | `xsl:function` pre-pass | **answered, with the model wrong in one place and incomplete in another**. "Importer's precedence − 1" cannot order two imports in one module, and the corpus decides against it (▶ §6.4). Static exclusion (`use-when`) is missing entirely and becomes load-bearing under this arc (▶ §6.4). Forward references, XTSE0740/0080/0770/0760 and the phase split stand. |
| 5 | host registration API | **answered with a reason** (§6.5), with two gaps named: the §18 promotion list omits `xs:decimal` → float/double, and function coercion is unmentioned (▶ §6.5). |
| 6 | errors, statically | **answered**, with the XPST0081 span self-contradictory (B-3, confirmed) and no type able to carry the XTSE codes (B-2, confirmed). |
| 7 | dynamic paths | **answered**, with one hole: whether `function-available` sees the predeclared prefixes when `staticNamespaces` is empty (▶ §6.7). |
| 8 | `callStylesheetFunction` replacement | **answered with a reason** (§6.8). C names an unstated consequence: `Transformer` is a `struct`, so the trampoline captures a snapshot (▶ §6.8). Recorded, not corrected — the same shape exists today. |
| 9 | what is removed | **answered** (§6.9), and the suite did not check any of it — see §3, finding C-10. |
| 10 | measurement claim | **answered with a reason**, and B's measurement overturns one row of it (the 40-function variant) and voids another (the real workload). See §4. |

## 2. Verdict per review-brief §3 falsification target

| # | target | verdict |
|---|---|---|
| 1 | §5.1 per-arity ids | **stands.** No consumer found for which per-arity is wrong. The variadic special case does not leak: `concat#3` is an item of arity 3 over `concat`'s id, and B's L8 laws pin `function-name`/`function-arity` for exactly that. Cost measured: 333 rows against 204 names. |
| 2 | §3.2 unimplemented row → XPST0017 at parse | **stands, and costs nothing in QT3.** Checked every QT3 case's expression for the unimplemented names (`math:*`, `xs:dateTimeStamp`, and the eight in ▶ §5.1): **zero occurrences**. The cost is elsewhere — see target 4. |
| 3 | §4.2 unbound prefix → XPST0081 | **stands, undecidable here.** The K2-FunctionCallExpr family is not in this checkout's QT3 export (B-9, confirmed): 55 QT3 cases raise XPST0017 today and every one is a wrong-arity negative. The question needs the full W3C QT3 suite; recorded for D, not resolved. |
| 4 | §6.6 static XPST0017 for foreign-namespace calls | **stands as spec reading, and this is where the cost lives.** The interaction is with `use-when`, not with the deferral: XSLT 3.0 §3.13 deletes a `use-when="false"` element before compilation, the CL engine has a pass that does it first (`src/xslt/static-exclusion.lisp`), and the Swift engine has none. 7 stylesheets / 8 cases in the corpus put an unresolvable call under a static guard — `version/version-026` guards `burnish('x',5)` with `function-available('burnish',2)` and expects the fallback branch. They fail today too, so conformance does not move, but the failure changes from one instruction to the whole stylesheet. ▶ §6.4. |
| 5 | §6.4 precedence model | **incomplete; corrected.** Cases (a), (b), (d) were covered by B; (c) was not, and is now (`testPrecedenceIsTransitiveThroughAChainOfImports`). Case (a)'s expected answer was wrong in both spec and suite — the corpus says the later import wins. ▶ §6.4 and ▶ `Resolution.swift`. |
| 6 | §6.8 trampoline escape | **real, named, not this arc's.** ▶ §6.8. |
| 7 | §6.5 §18 conversion completeness | **incomplete.** `xs:decimal` → `xs:float`/`xs:double` missing; function coercion unmentioned. ▶ §6.5. |
| 8 | §6.10 can the benchmark decide it | **yes for the headline, no for one row.** B separates parse from evaluation, runs release, N ≥ 5, median with spread, and subtracts a no-call control — so the call-dense claim is decidable. The 40-function row is not: B measured the whole effect at 1.7 %, inside the spread, landing on the wrong side of zero. See §4. |
| 9 | §9 vs B's suite | **one real hole** (C-10, below) and three benign absences. |
| 10 | the pending laws, read as code | **three defects found in 81 laws.** Below. |

## 3. Findings on phase B's suite

Read as code, against the review brief's expectation of ~7 issues in
never-executed laws. Three real defects, one coverage hole, one
expected-result error:

| id | finding | disposition |
|---|---|---|
| C-6 | **`fn:upper-case` is not a function with no conventions entry.** `ArgConventions.generated.swift:131` gives it `[.atomicOf("xs-string")]`. Two laws used it as their example of the no-entry default — the behavioural one in `PropertyList` and the structural one in `TierZeroTable` — so both would have passed while testing something else, and §5.2's behaviour-preserving note would have stayed unchecked. 26 implemented names really have no entry (`sum`, `distinct-values`, `index-of`, `number`, `string-join`, `resolve-uri`, …). | **edited**: both laws now use `fn:sum`; the accidental `.atomicOf` test is kept as its own law rather than deleted |
| C-7 | **the `function-available` laws depend on an unstated fallback.** They evaluate in a bare `XPathEnvironment()`, whose `staticNamespaces` is `[:]`; §6.7 says the name resolves "against `env.staticNamespaces`". Read literally, `function-available('fn:abs')` is XTDE1400 in those laws. | **spec finding** (▶ §6.7) + a law added asserting the two contexts agree |
| C-10 | **nothing asserted that the IR carries an id.** Every law was behavioural, so an implementation that resolved at parse for the diagnostics and resolved again by name at evaluation would satisfy the entire suite — while §3.5 and §6.9's central claim ("no by-name IR case survives") went unchecked. | **law added** (`NothingAtEval.testTheIRNoLongerCarriesFunctionNames`) |
| C-11 | **precedence case (c) uncovered** — no law exercised an import chain deeper than one level, which is where a per-level decrement still passes everything else. | **two laws added** |
| C-12 | **`testTwoImportsAtEqualPrecedenceCollide` expected the wrong result** (XTSE0770 where the corpus says the later import wins). B flagged the doubt as B-6 and encoded the spec-as-written reading, which is the correct behaviour for a test author who may not change the spec. | **edited**, and §6.4 corrected to match |

What the suite got right and C could not fault: the equivalence
transcript's comparison RULE (values identical, codes identical,
phases only earlier) with eleven individually sanctioned exceptions;
running each case twice and demoting cross-process disagreement; the
`LAW-STATUS` discipline enforced by a text scan rather than by
promise; and asserting expected values as evaluated expressions rather
than as renderings of `Corpus.canonical`.

## 4. Verdict on B's eighteen findings

| finding | verdict |
|---|---|
| B-1 XCTSkip cannot skip a compile | **confirmed.** The mitigation works (all five guarded files parse). C endorses B's second-order note: landing §8 step 2 (the types, no IR change) as its own commit turns the flag on permanently and lets the rest go red-to-green one law at a time. |
| B-2 nothing carries XTSE0740 | **confirmed.** `XSLTError` has eight cases, none with an `ErrorCode`; `errorCodeQName` maps three by hand and answers `XTDE0000` otherwise. |
| B-3 XPST0081 span self-contradiction | **confirmed.** `Parser.swift:688/692/699` pass `nameSpan`, the whole QName token. C's verdict: span the whole name, for consistency with every other name error; B's law asserts only the shared invariant and stands either way. |
| B-4 `swift test` exits 1 | **confirmed** — and it survived the brief, A's notes and A's review brief. ▶ §10. |
| B-5 start-up guard untestable | **confirmed**; B's proposed shape (a pure `builtinsJoinProblems()` that the `precondition` consumes) is endorsed. |
| B-6 two imports have no stated order | **confirmed, and adjudicated against the spec** by `import/import-0202`. ▶ §6.4. |
| B-7 module cycles unverified | **confirmed**, and partly relieved: `XTSE0180`/`XTSE0210` are already in CL's table and reach Swift the moment the stale `SpecCodes` is regenerated (▶ §10). |
| B-8 bad id is a precondition | **confirmed**, no law expected. |
| B-9 the corpus cannot answer §4.2 | **confirmed.** Zero `K2-FunctionCallExpr` cases; the 55 QT3 XPST0017 cases are all wrong-arity negatives. |
| B-10 the 40-function variant cannot show the scan | **confirmed by re-reading the numbers**, and it is the finding that most changes what D reports. |
| B-11 the brief's real workload refuses | **confirmed**; the document-1 substitution is accepted. |
| B-12 headline prediction near the noise floor | **confirmed**; N ≥ 9 for that workload is endorsed. |
| B-13 recursion message names templates | **confirmed** (`RunLimits`, one counter, three consumers). Allowed as a one-line fix inside D's §6.8 rewrite, since D is already in that function. |
| B-14 `parseRecovering` has no `namespaces:` | **confirmed**; agreed it belongs in this arc's §9 if `expected` is to carry completions for a stylesheet editor. Not corrected — it is a scope question for D's commit, not a spec error. |
| B-15 `function-available` and unimplemented rows | **confirmed**; the parenthetical is the rule. |
| B-16 QT3 improvement is empty | **confirmed**: 3,386 exported, 3,382 attempted, 3,382 passed, 0 failed, 4 unsupported heads (`treat`×2, `lookup-op`, `path`) — none a function head. §4.5's clause is a no-regression clause. |
| B-17 full-run tallies not reliably captured | **confirmed**; the `--filter` fix is right. |
| B-18 per-process Dictionary seeding | **confirmed**; the merge-on-record design is right, and the general exposure is real. |

Eighteen findings, none overturned — which deserves a qualification
rather than a flourish. Nine were **re-derived here from the code, the
image or the corpus** without reference to B's reasoning: B-2
(`XSLTError`'s eight codeless cases), B-3 (`Parser.swift:688/692/699`
passing `nameSpan`), B-4 (the exit code), B-6 (adjudicated by
`import/import-0202`, and against the reading B chose), B-7
(`XTSE0180`/`XTSE0210` present in CL's table), B-9 (no
`K2-FunctionCallExpr` case; all 55 QT3 XPST0017 cases are wrong-arity
negatives), B-13 (`RunLimits`, one counter, three consumers), B-15 and
B-16 (the QT3 triple). Five are **analytic** and were checked by
reading rather than running (B-1, B-5, B-8, B-14, B-17). Four are
**B's own measurements from this same machine and session** (B-10,
B-11, B-12, B-18); C re-read the numbers and the method and did not
re-run them, so they carry B's evidence, not a second measurement.
Where an independent measurement would most change the arc — B-10's
claim that the 40-function variant cannot show the scan — D re-runs it
before and after anyway, which is the check that matters.

## 5. New findings this session

| id | finding | where |
|---|---|---|
| **C-1** | `use-when` static exclusion is missing from §6.4 and becomes load-bearing under this arc; 7 stylesheets / 8 cases sit on it; the CL engine has a pass, Swift has none | ▶ spec §6.4 |
| **C-2** | §5.1's "exported fbound" drops eight declared F&O functions and draws the declared/implemented line where no user can see it | ▶ spec §5.1 |
| **C-3** | `check-drift` is already stale: regenerating brings six extra spec codes and one new IR head (`default-element-namespace`) that turns `IRCoverageTests` red | ▶ spec §10 |
| **C-4** | tier 0 is 333 rows, not ~250 | ▶ spec §3.2 |
| **C-5** | two imports in one module are ordered, and the corpus says so | ▶ spec §6.4, ▶ `Resolution.swift` |
| **C-6** | the §18 promotion list omits `xs:decimal` → float/double; function coercion unmentioned | ▶ spec §6.5 |
| **C-7** | the tier-2 trampoline captures a `struct` copy of the transformer | ▶ spec §6.8 |
| **C-8** | `function-available` and the predeclared-prefix fallback | ▶ spec §6.7 |
| C-9…C-12 | the suite findings in §3 above | ▶ in the suite |

## 6. What D should do first

Not sequencing advice — §8 is A's and stays A's — but two things that
are now known and were not:

1. **Regenerate and absorb the pre-existing drift in its own commit**,
   before any function-table work, and classify
   `default-element-namespace` in `XPathIRCoverage.table`. Otherwise
   the emitter commit carries seven spec codes, a new IR head and a red
   test that have nothing to do with function space.
2. **Decide `use-when` explicitly.** Either phase 1 eliminates
   excluded elements before resolving (the CL engine's shape), or the
   spec records those eight cases as knowingly unreachable. Both are
   defensible; silence is not, because after this arc no later work on
   the guarded branch can reach them.
