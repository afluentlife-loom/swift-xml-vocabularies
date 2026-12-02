# Unicode data: the pinned versions and how to change them

The engine answers every Unicode question that the specs leave
implementation-defined from ONE `UnicodeDatabase`. These are
fn:normalize-unicode (F&O 3.1 §5.4.6) and the regex general categories and
blocks (F&O 3.1 §5.6.1, over XSD 1.1 Part 2 Appendix G). The database is
`XPathEnvironment.unicode` (and `Transformer.unicode`), and its default is
`UnicodeDatabase.shipped`. That is the only line in the engine that names a
version.

| piece | where |
|---|---|
| the pins, one row per version | `tools/unicode-pins.tsv` |
| fetch + verify + generate | `tools/unicode-tables.sh` (`--check` compares only) |
| the generator | `tools/unicode-tables.py` |
| the default table set (compiled in) | `Sources/XPath/UnicodeTables_15_1_0.generated.swift` |
| the other versions (bundled, loaded on first use) | `Sources/XPath/Resources/Unicode/ucd-<v>.bin` |
| the seam | `Sources/XPath/UnicodeDatabase.swift` |
| selecting a version | `Sources/XPath/UnicodeVersions.swift` (`UnicodeDatabase.forVersion`) |
| the drift guard | `Tests/XPathTests/UnicodeTableDriftTests.swift` |
| tier 1 per version | `Tests/XPathTests/UnicodeVersionCellTests.swift` |
| the catalogues' declared versions | `tools/unicode-dependencies.tsv` (by `tools/unicode-dependencies.py`) |
| the test runner's per-case choice | `Tests/XSLTTests/UnicodeDependencies.swift` |

Each row pins three files under `https://www.unicode.org/Public/` by
SHA-256: `UnicodeData.txt`, `CompositionExclusions.txt` and `Blocks.txt`.
The files are fetched into
`${XDG_CACHE_HOME:-~/.cache}/cl-xml-vocabularies/sources` (the CL repo's
cache) and are not tracked. A file whose hash differs is refused.

## The versions shipped

| version | why | scope |
|---|---|---|
| 15.1.0 | the default: the version the CL engine pins (`tools/fn40-unicode-tables.sh`), so both sides answer alike (David, 2026-10-22) | `default` |
| 9.0.0 | the XSLT 3.0 suite's unicode-90 set | `bundled` |
| 7.0.0 | QT3/QT4 fn-upper-case-19, fn-lower-case-19 declare it | `bundled` |
| 6.2.0, 6.0.0, 5.2.0 | QT3/QT4 fn-normalize-unicode-11-6-2, -11-6-0, -11 declare them; XSLT 3.0 regex-classes compares against 5.2 or 6.0 | `bundled` |
| 4.1.0 | the suite's NormalizationTest.txt is 4.1.0's | `bundled` |
| 3.1.0 | XSLT 3.0 regex-classes compares against 3.1 (XSD 1.0's Unicode) | `bundled` |

A version is selected with `try UnicodeDatabase.forVersion("6.0")` (the
catalogues' `6.0` is 6.0.0) and set as `XPathEnvironment.unicode` or
`Transformer.unicode`. A version not shipped is refused with
`UnicodeVersionUnavailable`, which names the versions that are. It is never
answered from a near version. `UnicodeDatabase.availableVersions` lists
them, read from the bundle, so no Swift names the bundled versions.

**Which version a W3C case runs at.** The catalogues declare it:
QT3/QT4 with `<dependency type="unicode-version" value="…"/>` on five
cases, and XSLT 3.0/4.0 with `<unicode-version value="…"/>` on the
regex-classes (6.0) and unicode-90 (9.0) test-sets. The exports the tests
read drop dependencies, so `tools/unicode-dependencies.py` extracts every
declaration from the corpus cache into `tools/unicode-dependencies.tsv`
(checked in; `UnicodeDependencyTests` checks it against a regeneration).
The runner reads that table in one place (`Tests/XSLTTests/UnicodeDependencies.swift`):
a case row wins over its set's `*` row, an undeclared case runs at the
default, and a `satisfied="false"` row is refused rather than guessed at.
No set needed a hand-written table: the two that compare internally are
declared by their catalogue.

**Two formats, one set of facts.** The default is compiled in as Swift, so
a run that selects nothing needs no resource bundle. Every other version
is a compact binary resource (delta-coded LEB128 varints; the layout is in
the generator's `encode_data`), decoded the first time a run asks for it
and kept for the process. The drift guard checks that the default version,
written in the bundled format, decodes to exactly the compiled tables.

**Cost (measured 2026-10-22, swift-l12).** A Swift literal table set is
about 260 KB of source, 1.0 s of compile (`-Onone`, whole module) and a
370 KB object file. A bundled version is 31–42 KB, and the seven together
are 267 KB with no compile time. Before this change the package compiled
two literal sets (15.1.0 in the engine, 9.0.0 in the tests). It now
compiles one, so the build is about 1 s shorter, and shipping six more
versions as literals would have added about 6 s and 2.2 MB of objects.
Decoding a version takes about 2 ms.

## What the old files differ in

The generator reads every version with the same parser. What it had to
handle:

- **3.1.0 lives elsewhere.** It is under `Public/3.1-Update/`, not
  `Public/3.1.0/ucd/` (that path is a 404), and its files carry their own
  revision numbers: `UnicodeData-3.1.0.txt`, `CompositionExclusions-3.txt`
  and `Blocks-4.txt`. The pin row's `source` column names the three paths.
  From 4.1.0 on the layout is `<v>/ucd/<Name>.txt`.
- **3.1.0's Blocks file names a block more than once:** Private Use three
  times and Specials twice, as XSD 1.0 Appendix F does. So
  `UnicodeDatabase.block(named:)` returns all of a name's ranges, and
  `\p{IsSpecials}` at 3.1.0 is U+FEFF together with U+FFF0–U+FFFD.
- **3.1.0's block names are its own.** Greek (not Greek and Coptic) and
  Combining Marks for Symbols, read from its own file. (The XSD 1.0 names
  stay answerable at every version through `UnicodeClassRewrite.legacyBlocks`.)
- **3.1.0's CompositionExclusions** writes the ends of its commented-out
  (derivable) ranges as continuation lines (`#.. FA0D`), where later files
  write `# F900..FA0D`. Both are comments, and the same rule strips them.
- Nothing else differed: the `<…, First>`/`<…, Last>` ranges, the
  decomposition tags and the field count are the same in every version.

No file was synthesised. Every table is generated from that version's
pinned files.

## Tiers

David, 2026-10-22: "If testing were expensive for full support I'd only
want to run it occasionally."

**Tier 1 runs in every `swift test`.** The Unicode tests' summed time went from
17.6 s to 22.0 s (measured 2026-10-22), and the whole default run took
68 s, against 69 s before.

- **15.1.0 fully** (`UnicodeDefaultVersionTests`, about 2 s):
  - every code point's category, combining class, decomposition and block
    against UnicodeData-15.1.0.txt and Blocks-15.1.0.txt, read by the
    test's own parser;
  - every line of NormalizationTest-15.1.0.txt;
  - the existing pins (`UnicodeDatabaseTests`, `UnicodeNormalizationTests`,
    `UnicodeClassRewriteTests`, `UnicodeVersionTests`).
- **Every shipped version's cheap cells** (`UnicodeVersionCellTests`).
  - For each adjacent pair of versions: two code points first assigned in
    the later one, and one whose category changed between them.
  - Cells that no version changes.
  - The blocks each version added, and 3.1.0's doubly-named blocks.
  - A composite (U+1109A) that exists from 5.2.0 on.
  - The expectations were computed from the UCD files directly, not
    through the generator.
- **The drift guards:** `UnicodeTableDriftTests` and `UnicodeDependencyTests`.

**Tier 2 is occasional and opt-in.** It never runs in the default
`swift test`: each test skips unless `UNICODE_TIER2` is set.

    zsh tools/unicode-tables.sh            # UnicodeData, CompositionExclusions, Blocks
    zsh tools/unicode-tier2-fetch.sh       # each version's NormalizationTest.txt
    UNICODE_TIER2=1 XSLT30_CORPUS=<export> swift test --filter UnicodeTier2

- **`UnicodeTier2Tests`** (XPathTests):
  - Every code point of every shipped version against its files.
  - Each version's own NormalizationTest.txt at that version, including
    the sweep of every code point the file's Part 1 does not list. Each
    such code point must be left as it is by every form.
  - The W3C suite's NormalizationTest (4.1.0's) at 4.1.0.
- **`UnicodeTier2SurveyTests`** (XSLTTests): every W3C case whose catalogue
  declares a version, at that version, through the runner's selection.
  - QT3/QT4 fn-normalize-unicode-11, -11-6-0 and -11-6-2, read from the
    corpus cache.
  - QT3/QT4 fn-upper-case-19 and fn-lower-case-19.
  - The XSLT 3.0 regex-classes and unicode-90 cases of the export.
  - The answers the catalogues do not accept are booked by name, each
    with its measured reason (see `booked`).
  - unicode90-C-001..014 read a 53 MB source each, so they run only with
    `UNICODE_TIER2_HEAVY=1`.

**What tier 2 costs** (the development Mac, debug build, 2026-10-22): 335 s of wall time
and a 650 MB peak, broken down as follows.

| part | time |
|---|---|
| the normalize-unicode-11 cases, about 865,000 code points each, six runs | 114 s |
| the 46 XSLT cases, mostly regex-classes over every character | 142 s |
| every version's NormalizationTest with its sweep | 60 s |
| the suite's copy | 7 s |
| every code point of every version | 6.5 s |

**Case mapping is not behind the seam.** fn:upper-case and fn:lower-case
use Swift's `String.uppercased()` and `lowercased()`, at the toolchain's
Unicode. The two 7.0 cases are measured, not claimed. QT4's copies hold.
QT3's copies expect the pre-7.0 mappings of U+03F3 and U+037F, which QT4
corrected, and they are booked.

## Adding or updating a version

1. Add a row to `tools/unicode-pins.tsv`: the version, a scope, the three
   hashes and the source (`ucd` for 4.1.0 and later). Take the hashes from
   the files you fetch, and record the retrieval date in the header.
   - To add a version alongside, add a `bundled` row. Nothing in Swift
     changes: the bundle's file is the version.
   - To move the default, change which row is `default`. Then rename the
     table set named in `UnicodeDatabase.shipped`.
2. Run `zsh tools/unicode-tables.sh`. It fetches, verifies and writes the
   table set.
3. Run `swift test --filter Unicode`. The drift guard fails until the
   checked-in tables equal a regeneration from the pinned files, byte for
   byte, and two generator runs agree. `UnicodeVersionCellTests.versions`
   lists the shipped versions and fails until the new one is added there,
   with its cells.

Nothing outside the seam and the generated files may name a version. The
regex rewrite (`UnicodeClassRewrite`) and the normalizer
(`UnicodeNormalizer`) take a `UnicodeDatabase`.
