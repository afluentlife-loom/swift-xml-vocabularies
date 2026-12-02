# docs/

Design records for this package. They are dated and kept as written:
numbers in them were measured at the commit they name, and later work
may have moved them. `swift test` and `Benchmarks/` give today's.

| document | what it is |
|---|---|
| `PRIOR-ART.md` | what the July 2026 exploratory port established, and what still stands |
| `TRIE-INTERNING.md` | the assessment behind interned function identity: intern names into ids at parse time; where a trie helps and where it does not |
| `trie-microbench.swift` | the lookup micro-benchmark that assessment quotes (`swiftc -O docs/trie-microbench.swift`) |
| `function-space-brief.md` | the brief for the function-space design |
| `function-space-spec.md` | the specification (phase A) — the one to read for how `FunctionSpace` is meant to work |
| `function-space-test-findings.md` | where writing tests against the spec found it silent or wrong (phase B) |
| `function-space-benchmark.md` | the benchmark protocol and its before numbers (phase B) |
| `function-space-review-brief.md`, `function-space-review.md` | the review of spec and tests (phase C) |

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
