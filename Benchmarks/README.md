# A second oracle

The W3C survey in the main package compares this engine against the CL
engine. That answers "do the two agree" and never "which one is
right" — the corpus's expected column IS the CL engine's answer, so a
disagreement has no verdict in it.

Saxon HE is the reference implementation. With three answers per case
the question becomes decidable:

| ours | CL | Saxon | reading |
|---|---|---|---|
| = | = | = | agreed |
| = | ≠ | = | the CL engine is the odd one out |
| ≠ | = | = | **our bug** — the only bucket worth working |
| = | = | ≠ | both reimplementations share an assumption |

The first run of this found three real bugs here, one of which had a
TEST asserting the wrong behaviour — written from the same misreading
as the implementation, and so incapable of catching it. That is the
argument for a second oracle in one sentence.

It also measures throughput, which is the other thing a second engine
in the same process is good for.

## Running it

This package needs Saxon C HE 12.9, which is a 93MB GraalVM native
image and cannot be a dependency of a package meant to build anywhere.
It is symlinked from a local SaxonXSLT checkout:

```bash
SAXON=../../SaxonXSLT          # wherever your SaxonXSLT lives
mkdir -p Sources Frameworks
ln -sfn $SAXON/Sources/CSaxonCHE   Sources/CSaxonCHE
ln -sfn $SAXON/Sources/SaxonXSLT   Sources/SaxonXSLT
ln -sfn $SAXON/Frameworks/SaxonCHECore.xcframework Frameworks/SaxonCHECore.xcframework
swift run -c release oracle
```

Symlinked rather than depended upon because SwiftPM resolves a
package's WHOLE manifest: if any target of SaxonXSLT names a sibling
package that is not on this machine, resolution fails even for the
three targets that do not.

Set `MODE=differential` for the three-way comparison (needs the
generated `xslt30-cases.json`), or `MODE=benchmark` for throughput.
Release matters for the benchmark: a debug build of this engine
measures 8–16× Saxon, a release build 3–6×.

## The real workload (MODE=real)

Synthetic shapes answer "how fast is this construct". A realistic
stylesheet over a realistic document answers whether any of that
matters. The pair lives in `workload/`, under this package's licence:

- `workload/make-workload.swift` WRITES the document — a flat-OPC
  WordprocessingML package (one XML file, the shape Word's "Save as
  XML" produces) shaped like a long regulatory manual: parts,
  divisions, numbered sections, lists, 48 tables, a run of schedules
  at the end. Deterministic: two runs write the same bytes.
- `workload/outline.xsl` is an "outline fix" over it — 29 templates
  over an identity copy, `xsl:for-each-group` (starting-with and
  adjacent), an `xsl:function` called from match patterns, tunnel
  parameters, `xsl:copy`/`xsl:copy-of`, positional predicates.

```bash
swift workload/make-workload.swift /tmp/workload.xml
SOURCE=/tmp/workload.xml SHEET=workload/outline.xsl \
MODE=real swift run -c release oracle
```

The document is sized to the private 3.3 MB manual this benchmark was
first measured on, so the numbers below stay comparable with the
history in this file and in `../docs/`:

| | first workload (private) | generated |
|---|---|---|
| bytes | 3,320,673 | 3,147,124 |
| elements | 88,563 | 91,239 |
| attributes | 107,704 | 111,856 |
| maximum depth | 14 | 14 |
| mean depth | 8.48 | 8.57 |
| `w:p` (all) | 5,873 | 5,771 |
| `w:p` directly under `w:body` | 4,648 | 4,648 |
| `w:r` / `w:t` | 8,551 / 8,109 | 8,680 / 8,338 |
| text in `w:t` | 300,884 chars | 302,047 chars |
| tables / cells | 48 / 1,139 | 48 / 1,123 |
| distinct `w:pStyle` values | 81 | 81 |
| distinct element names / namespaces | 348 / 21 | 76 / 6 |

The one real difference is vocabulary breadth: the private document
carries theme, font, settings and drawing parts the generator does not
write. Everything a transform walks — paragraph, run and table counts,
depth, text volume — matches within a few percent.

Both documents through their stylesheets, release build, an Apple-silicon Mac,
two runs each. The first workload was measured at `a0b1046` (see the
note below) and is private, so it has not been re-run; the generated
one at both:

| | first workload, `a0b1046` | generated, `a0b1046` | generated, `e43de28` |
|---|---|---|---|
| Saxon HE | 0.68 s | 0.52 s | 0.56 / 0.51 s |
| this engine | 4.6 s | 3.5 s | 3.38 / 3.40 s |
| ratio | 6.8× | 6.7× | 6.3× |
| output, ours vs Saxon | 3 bytes apart | 16 bytes apart | 16 bytes apart |

On the generated pair the 16 bytes were the XML declaration's
`standalone="yes"` (which `outline.xsl` asks for and this engine did
not write) less a newline after it; past that the outputs differ only
in attribute ORDER — the same residue as the first workload's three
bytes. Compared as trees (attributes as sets) the two results are
identical, all 86,161 elements; at `e43de28` their namespace
declarations are identical too.

Since the standalone fix (2026-10-16) the declaration carries `standalone="yes"`: one run
each (2026-10-16, release, capped, alone), `a483cd3` wrote 3,127,652
bytes against Saxon's 3,127,668 (16 short), and the fix writes
3,127,669 (1 over). The one byte is the newline this serializer writes
after the declaration and Saxon does not; without it the lengths are
equal and the bytes differ in attribute order only.

That newline is now an option, `SerializationParameters.newlineAfterXMLDeclaration`
(default true: every byte-compared result elsewhere keeps its bytes), and this harness
sets it false because it compares against Saxon. One run (2026-10-17, release, capped,
alone, play/swift-l3): 3,127,668 bytes from this engine, 3,127,668 from Saxon — the one
byte gone, both declarations `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>`
followed directly by the first PI, the first differing byte at offset 189 (attribute order).

and the stylesheet's constructs one at a time (`MODE=expressions`):

| | first workload | generated |
|---|---|---|
| `//w:body/w:p[4642]` | 2.1 ms | 2.2 ms |
| `except` over 4,647 paragraphs | 5.8 ms | 5.9 ms |
| `matches()` over every paragraph | 38.9 ms | 42.0 ms |
| the quadratic predicate (below) | 491 ms | 545 ms |
| …with the node bound once | 11.1 ms | 13.3 ms |

**From `f044ffc` to `978f305` both workloads refused** with XPST0017 on
the stylesheet function called inside a match pattern — the generated
one reproduces the private one's path down to that refusal. `a0b1046`,
the parent of `f044ffc` (function resolution moved to parse time), was
the last commit that ran them, which is why the first columns above
were measured there; `978f305` gave patterns the stylesheet's function
space and they run again.

`MODE=patterns` ran past 90 s over that span, and to 11 GB at
`a0b1046`. That was the benchmark, not the patterns: from `c0f228e`
it tested without a match memo, so each of its 1,000 repeat tests was
a full evaluation, and each evaluation that called `matches()` kept
~13 MB of autoreleased regex temporaries. Both are fixed (`ab403ba`);
per pattern, on the generated document at `e43de28`:

| pattern | first test | later test | no memo | peak MB, 40 tests with no memo |
|---|---|---|---|---|
| `w:body/w:p` | 40 ms | 0.0001 ms | 39 ms | 8.5 |
| `…/w:r[matches(…, '^Schedule 9')]` | 87 ms | 0.0001 ms | 84 ms | 9.4 (553 before `ab403ba`) |
| the quadratic predicate (below) | 560 ms | 0.0001 ms | 565 ms | 9.5 (298 before) |
| `w:p[matches(…, '^Schedule 8')]/(w:r[1] \| w:r[2])` | 73 ms | 0.0001 ms | 70 ms | 8.7 (345 before) |
| `(w:p[4642] \| …)/w:pPr/w:pStyle` | 102 ms | 0.0001 ms | 101 ms | 8.2 |

The "8 s" this README once gave was the quadratic pattern's first test
on the first workload at `ad964a4`, before the folds below; it was
never a figure for the generated document or for the whole mode.

**The time is one expression.** The stylesheet writes, inside a match
pattern:

```xpath
w:body/w:p[not(. = ../w:p[4646])]/w:r[1][matches(string(.), '^Schedule [4-7]')]
```

`../w:p[4646]` rebuilds a 4,648-node sibling list per paragraph —
about 21.6M node operations, and **inherently quadratic in any
engine**. When this was first measured Saxon did it in ~0.2 s (~9 ns a
step) and this engine in 7.85 s (~360 ns a step); three measured folds
(literal positional predicates as indexing — stopping the walk at the
nth match — and concrete child traversal) took the whole transform
from 38.5 s to 5.7 s without touching the architecture. What remains
is spread ARC/dispatch cost with no single owner — the `Item`/`Focus`
representation work.

`MODE=expressions` times that query directly, and `MODE=patterns`
times each of the stylesheet's match patterns; the match set is
memoised per run, so a pattern pays its cost on its first test.

**For a stylesheet author** the same query with the node bound once —

```xpath
let $last := //w:body/w:p[4646] return count(//w:body/w:p[not(. = $last)])
```

— is some 40× cheaper here, and helps in every engine. The quadratic
is in the stylesheet; the constant factor is ours.

**Correctness first.** On the first workload the trees were identical
(88,645 nodes, 301,773 characters of text on both sides) and, after
fixing namespace copying (XSLT 3.0 §11.9.2) and stopping `xmlns:xml` from being
declared, the serialisations three bytes apart. What remains is
attribute ORDER, which `XMLParser` discards before this package sees
it.

## The scaffold floor (MODE=scaffold)

An idea of David's, measured before designing: since a transform never
mutates its SOURCE, the parse could record token boundaries as offsets
into the original buffer instead of building nodes — names, text and
delimiters never copied at all (the VTD-XML family). On the first
3.3 MB workload document:

| | tree today | scaffold floor |
|---|---|---|
| parse | 177 ms | 17 ms |
| memory | 45.3 MB | 4.4 MB (1.36× the file) |
| every element named `w:p` | 28.9 ms | 0.3 ms |

Both count 5,873. Document order becomes offset order (a node IS its
token index), and an own scanner would also retire the two limitations
inherited from `XMLParser`: attribute order and encoding handling.
That design is now `Sources/XDM/Scaffold.swift`, whose header lists
its constraints (entities, namespaces, identity, source-side-only).
