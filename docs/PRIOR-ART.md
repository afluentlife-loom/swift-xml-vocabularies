# Prior art: the July 2026 exploratory port

This package's IR and evaluator descend from `swift-port/`, an
exploratory Swift port written **2026-07-03** (commit `a64fd95` in the
Lisp repo, which preserves it in full along with its
`SYNERGY-ASSESSMENT.md`). That work is the evidence base for the
current strategy and deserves to be read, not just superseded.

## What it established, and what still stands

- The CL keyword-tagged-cons IR maps **1:1** onto a Swift `indirect
  enum`: `(:tag a b)` becomes `.tag(a, b)` with no structural
  reshaping. This is the load-bearing finding — it is why an emitter
  can generate the IR mechanically rather than having to encode a
  translation.
- The evaluator's shape ports too: CL's `CASE` over the IR head
  becomes a `switch`, with per-case helpers for the non-trivial
  dispatch.
- Swift's exhaustiveness checking is a genuine win over CL, which
  falls through silently on an unhandled head.
- Test expressions port verbatim; the expected values are identical.
- **It threaded the environment explicitly** rather than through
  dynamic variables. A month later the compilability assay identified
  implicit dynamic context as the main obstacle between the CL engine
  and any compiled target. The July port had already solved it, by
  accident of the language.

## What drifted, and why

It predates essentially the whole August crystallization: error-first
conversion rules (gaps 21–24), the leaky-boolean repair (gap 32),
casting-matrix-as-data (gap 31), the boundary DSL, the streaming and
Kleisli work, XSLT backward-compat as a compile-stamped layer, and
gaps 46c–46g (declared limits, QName-as-triple, canonical decimals).

Concretely, what was replaced rather than carried:

| July port | Why it did not carry |
|---|---|
| `.empty` **and** `.sequence([])` | Two spellings of the empty sequence — the shape gap 32 had to repair |
| `.sequence` as a case of the *item* enum | Permits nested sequences; flatness was kept by discipline at construction sites |
| `fromSequence` collapsing singletons | The wrap/unwrap convention gap 23 moved away from |
| Non-throwing EBV returning `false` for multi-item | Spec raises; its own comment called this "conservative" |
| `unboundVariable` / `typeMismatch` error cases | **No spec codes** — QT3 asserts on codes, so the corpus could never be attached |
| Everything promoted to `Double` before arithmetic | Loses integer and decimal exactness, which is the property the precision decision preserves |
| No QName type | Predates gap 46d (QName is a triple) |
| `Decimal` with limits undocumented | Its own text called this a cheat; limits are now declared in `NumericLimits` |

Its strategic recommendation is worth noting: of the three options it
offered, **C — "commission a codegen"** is the Hybrid now being
built. It identified the destination but could not take it, because
the surfaces to generate from (casting matrix, argument conventions,
law tables) had not yet been turned into declared data on the CL side.
They have been since.

## The lesson worth keeping

The drift was invisible from inside the Swift package: it compiled and
its nineteen tests passed on the day it was found, five weeks after
the engine had moved underneath it. Nothing connected the two. That is
the argument for the IR manifest and the generated-output drift guard
— not tidiness, but the only mechanism that would have said anything.
