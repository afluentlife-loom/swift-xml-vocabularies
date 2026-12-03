# The checks, and how to run them

## In a fresh clone

```sh
swift build
swift test
```

`swift test` runs every suite whose input is in the repository. One that needs
something else is skipped, and says what it lacks. The numbers it prints are
the ones in the README's table. To write that table from a run:

```sh
swift test 2>&1 | tee test.log
python3 -I tools/readme-sections.py conformance test.log SWIFT-VERSION
```

## What each suite is held to

The README's table has XPath, XQuery and XSLT. The others each assert their
counts against the engine's recorded answers:

- **RELAX NG**: James Clark's specification suite, 965 checks, and the compact
  syntax suite of jing-trang, 87.
- **Schematron**: David Maus's conformance suite, 48 of its 50 cases, and the
  engine's 31 cases for the 2025 edition.
- **The XPath parser**: its tree for each case beside the engine's.
- **The Lisp reader**: its XML beside the engine's, byte for byte.
- **The W3C's XSLT 3.0 suite**: `Tests/XSLTTests/W3CSuiteTests.swift`, when its
  export of about 76 MB is present; skipped when not.

## The documents

```sh
python3 -I tools/docs-check.py
```

It checks that the README has its sections in order, that every link and
heading named in the pages exists, that every page is in an index, and that the
files and identifiers that [techniques/](techniques/README.md) names are in the
code. `swift test` runs it too, where there is a `python3`.
`python3 -I tools/readme-sections.py check` holds the README's list of missing
XSLT elements to the compiler's own table.

## The citations

The comments say which section of which specification a piece of code answers.
`tools/citations.sh` asks whether those sections are there:

```text
CL_XML_VOCABULARIES=../cl-xml-vocabularies tools/citations.sh
```

It reads the port's sources as text and judges every `XSLT 3.0 §9.3` and every
`spec:` key with an anchor and a quoted heading, using the Common Lisp engine's
own judge and its copies of the specifications. It fails, with the file and
line, on a section or an anchor that the document does not have, on a heading
that is not there, on a 4.0 draft cited by a number, and on a number that names
no document; and when [citations.tsv](citations.tsv), its table of everything
cited, with a link to each, is not what the sources cite now.
`tools/citations.sh write` writes the table and refuses to add such a fault to
it.

What it cannot see is a number that exists and is the wrong one.

Like the generators, it is a development step. Nothing that builds or tests the
package needs it. It needs SBCL, Quicklisp and a git checkout of the engine
that has the commit [`tools/citations.tsv`](../tools/citations.tsv) names; that
commit is in the engine's development repository, not in its published one.
`swift test` runs it when `CL_XML_VOCABULARIES` names a checkout, and skips it,
saying so, when not.

## Platform headroom

The declared floor, `.macOS(.v13)` / `.iOS(.v16)`, is a choice, not a
measured need, and two guards keep it that way:

- **`tools/coupling-check.sh`** runs on every `swift test`
  (`XDMTests/CouplingCheckTests`). It fails, with the file and line, on a
  library import of Observation, Synchronization, RegexBuilder, SwiftUI,
  AppKit, UIKit or Combine, or on a Swift Regex literal, the `Regex` type
  or `@Observable`. The compiler cannot catch these: `import Observation`
  compiles at macOS 12. Its exceptions go in `tools/coupling-allowlist.tsv`,
  one row per file and rule, each with a reason.
- **`tools/headroom-build.sh`** builds every target below the floor, at
  the targets named in the script (macOS 12, iOS 15, the lowest the
  current SDKs accept). It uses an overlay package under `.build/headroom/`
  and never edits `Package.swift`. It is a nested build, so it is not a
  test: run it after `swift build` and before landing. The first run takes
  about 20 s and a rerun about 6 s. It prints any API newer than its
  target, by file and line.

A Linux build (`swift build` on WSL, Swift 6.4.1 with swift-corelibs-foundation)
is a third guard, of a different kind. It cannot import AppKit, UIKit,
SwiftUI, Combine or `os`, and it fails on Foundation API that exists only on
Darwin. So it catches platform coupling. It does NOT catch release coupling:
Linux has no availability, and Observation, Synchronization and Swift Regex
all ship there.

## Zero warnings

Every target, the tests included, builds with no compiler warning, strict
concurrency included (Swift 6.4). **`tools/warnings-check.sh`** keeps it so: it builds every target
and the tests cold, in a scratch directory of its own, and fails naming each
warning whose file is under `Sources/` or `Tests/`
(`tools/warnings-check.sh ios` does the same for the iOS simulator). Cold is
the point: an incremental build prints nothing for a file that is up to date.
Like `headroom-build.sh` it is a nested build, so it is not a test: run it
before landing; it takes about 30 s. Warnings-as-errors in `Package.swift`
would need `unsafeFlags`, which a package consumed as a dependency may not
use, or swift-tools-version 6.2, which changes the language mode.

## Regenerating the generated files

Development time only, from a checkout of cl-xml-vocabularies with
SBCL and Quicklisp. Run from the ENGINE's root, with this package
checked out as `swift-xml-vocabularies/` inside it — that is where the
emitter writes:

```bash
# the *.generated.swift files
sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' \
     --eval '(cl-xml-vocabularies/swift-emit:emit-all)'
# verify they match the engine (the drift guard)
sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' \
     --eval '(cl-xml-vocabularies/swift-emit:check-drift)'
```

The test corpora are exported by the engine's `tools/emit-qt3-cases.lisp`
(`Tests/XPathTests/Resources/qt3-cases.json`),
`tools/emit-xslt-cases.lisp` (`Tests/XSLTTests/Resources/xslt-cases.json`)
and `tools/emit-xslt30-corpus.lisp` (the uncommitted W3C XSLT export).
The RELAX NG oracle is `tools/relaxng-oracle.sh ENGINE-ROOT`: it
copies the two suites into `Tests/RelaxNGTests/Resources/` and writes the
engine's answer for every check beside them, headed by the engine commit.
The CodeDOM oracle has its own script in this package,
`tools/code-dom-oracle.sh`; its committed sample is a small made-up
library plus edge-case files, and `DifferentialTests` lists the reader
construct each one carries. The Swift editor's reference is the Lisp
engine's `swift-dom` editor: `tools/swift-dom-oracle.sh` runs an edit
script through it and records every splice, NodeID and refusal, which
`EditorDifferentialTests` replays. Never edit a `*.generated.swift` file by
hand: the next emit overwrites it, and the drift guard fails until it
does.
