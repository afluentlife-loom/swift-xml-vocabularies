# docs/ — what is here

## For a user

- [usage.md](usage.md) — how to use each product.
- [performance.md](performance.md) — what was measured, when and how.

## For someone reading or changing the code

- [techniques/](techniques/README.md) — the techniques the port rests on: the
  prior art, where the code is and what was measured.
- [testing.md](testing.md) — the checks, how to run them, what each needs, and
  how the generated files are made.
- [UNICODE.md](UNICODE.md) — the pinned versions of the Unicode data, and how to
  change them.
- [citations.tsv](citations.tsv) — every section and quotation the sources
  cite, with a link to it ([the check](testing.md#the-citations)).
- [`../ADMISSION.md`](../ADMISSION.md) — what the port carries, for which host,
  and what it refuses by name.

## Design records

They are dated and kept as written: the numbers in them were measured at the
commit they name, and later work may have moved them. `swift test` and
`Benchmarks/` give today's.

- [PRIOR-ART.md](PRIOR-ART.md) — what the July 2026 exploratory port
  established, and what still stands.
- [xpath-closure-compiler.md](xpath-closure-compiler.md) — how an expression is
  compiled to closures, and the benchmark.
- [TRIE-INTERNING.md](TRIE-INTERNING.md) — the assessment behind interned
  function identity; [trie-microbench.swift](trie-microbench.swift) is the
  micro-benchmark it quotes (`swiftc -O docs/trie-microbench.swift`).
- [function-space-spec.md](function-space-spec.md) — how `FunctionSpace` is
  meant to work. Around it: the [brief](function-space-brief.md), the
  [findings](function-space-test-findings.md) of writing its tests, the
  [benchmark](function-space-benchmark.md), and the
  [review](function-space-review.md) with its
  [brief](function-space-review-brief.md).
- [parity-leads-afl-pm.md](parity-leads-afl-pm.md) — disagreements with the
  engine over a serialised document form, and how each was settled.
- [selvedge-update-migration.md](selvedge-update-migration.md) — a note on
  moving one app's updating query onto this port.

## The four phases

The function space was designed in four phases, each by a different
author working only from what the earlier phases wrote down:

- **A** — the specification;
- **B** — the test suite (`Tests/FunctionSpaceTests/`) and the
  benchmark protocol, written from the specification alone, so that
  any place the spec does not say what its author meant shows up as a
  finding rather than being silently agreed;
- **C** — a review of both, as findings and dated ▶ CORRECTION marks
  in the spec and the suite rather than fixes;
- **D** — the implementation, against B's suite.

Test comments and the documents refer to the phases by letter, and to
findings by number (B-4, C-1, …) as listed in
`function-space-test-findings.md` and `function-space-review.md`. Laws
still waiting on phase D are `XCTSkip`ped with one shared reason, so
`swift test` reports them as skipped rather than failed.
