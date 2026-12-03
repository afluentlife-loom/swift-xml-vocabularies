# swift-xml-vocabularies

XPath 3.1, XQuery 3.1 and XSLT 3.0 in Swift for macOS and iOS, measured on the W3C's XPath and XQuery suite

The package parses XML, evaluates XPath and XQuery over it, transforms it with
XSLT stylesheets read at run time, and validates it with RELAX NG and
Schematron. It also reads Swift and Common Lisp source as XML, so that a path
can query it and an edit leaves the rest of the file alone. It is a port of a
Common Lisp engine,
[cl-xml-vocabularies](https://github.com/afluentlife-loom/cl-xml-vocabularies),
and is tested beside that engine. Use it in an app that needs these languages
on the device, with no JVM and no C library to add. To read XML into
your own types, Foundation's `XMLParser` is simpler. It is version 0.1.0.

XPath is the mature part, and XSLT the least complete: the elements it does
not have are [listed](#not-supported), and the W3C's XSLT suite has no number
here yet ([Conformance, measured](#conformance-measured)).

MIT licence ([`LICENSE`](LICENSE)); third-party data in the tree keeps its own
licence ([`NOTICE`](NOTICE)). To build it and try a query:

```sh
git clone https://github.com/afluentlife-loom/swift-xml-vocabularies
cd swift-xml-vocabularies
swift run xquery-run 'for $i in 1 to 3 return $i * 2'     # => 2, 4 and 6, on a line each
```

## Table of Contents

- [Background](#background)
- [Install](#install)
- [Usage](#usage)
- [Conformance, measured](#conformance-measured)
- [Performance, measured](#performance-measured)
- [How it is made](#how-it-is-made)
- [Not supported](#not-supported)
- [Documentation](#documentation)
- [Maintainers](#maintainers)
- [Contributing](#contributing)
- [License](#license)

## Background

The kernel is written by hand: the values, the trees, the evaluators, the
errors. The large tables that took years to get right are **generated** from
the Common Lisp engine, where they are declared data: the function signatures,
the casting rules, the error codes, the XQuery grammar. The generated files
(`*.generated.swift`) are committed, so building the package never needs Lisp.
Each names the engine's commit it came from.

There is a sibling port in Rust,
[rust-xml-vocabularies](https://github.com/afluentlife-loom/rust-xml-vocabularies).
A port carries what a named kind of host needs; [`ADMISSION.md`](ADMISSION.md)
says what this one carries, for whom, and what it refuses by name.

Code comments and some documents cite the project's process records
(`plan-0136`, or `cl plan-0136` for one kept with the engine). Those records
are not published: a citation names the record behind a change, not a page you
can open.

## Install

### Dependencies

- **Swift 5.9 or later** and macOS 13 or iOS 16 or later. The toolchain it was
  last tested with is in the table under
  [Conformance](#conformance-measured).
- **Two packages**, which SwiftPM fetches:
  [swift-heddle](https://github.com/afluentlife-loom/swift-heddle), the regular
  expressions that XPath's `matches` and `replace` run on, and
  [swift-syntax](https://github.com/swiftlang/swift-syntax), which only
  `SwiftSyntaxDOM` links.

### Steps

In `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/afluentlife-loom/swift-xml-vocabularies", from: "0.1.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "XPath", package: "swift-xml-vocabularies"),
        .product(name: "XSLT", package: "swift-xml-vocabularies"),
    ]),
]
```

In Xcode: **File ▸ Add Package Dependencies…**, enter the same address, and add
the products you need to your target. For a local checkout, use
`.package(path: "../swift-xml-vocabularies")` or **Add Local…**.

The products (`xquery-run`, used above, is a debugging aid and not one):

| product | what it gives you |
|---|---|
| `XDM` | the data model: atomic values (`xs:integer` … `xs:duration`, maps, arrays, function items), QNames, nodes, sequences, the error ABI (`XDMError` with W3C error codes), the XML loader, and a zero-copy "slice scaffold" document for big inputs |
| `XPath` | XPath 3.1: parser to an IR, evaluator, the `fn:` / `math:` / `map:` / `array:` libraries, and `XPathDocument`, a one-line façade |
| `XSLT` | XSLT 3.0: compiler, transformer, serialiser, and `xmlString` / `transformed(by:)` conveniences on nodes and documents |
| `XQueryParser` | XQuery 3.1 and 4.0 (and XPath in its modes) read by a parser generated from the Lisp engine's grammar JSON, into the engine's IR |
| `XQuery` | XQuery run over `XPath`'s evaluator: modules, the prolog, the FLWOR |
| `RelaxNG` | RELAX NG schemas, XML and compact syntax: compile (RELAX NG §4 simplification, §7 restrictions), validate by derivatives, the built-in and XSD datatype libraries, a typed first error |
| `Schematron` | ISO Schematron (2016, 2020, 2025 constructs): compile a schema with phase and parameters, validate, get the SVRL report and a typed list of findings — the Lisp engine's three stage stylesheets, run by this package's XSLT |
| `CodeDOM` | `.lisp` / `.asd` source read as the engine's *code DOM* — an XML document you query with XPath. Nothing is evaluated. `CodeEditor` edits it losslessly; `StructureEditor` is the editing surface every language shares |
| `SwiftSyntaxDOM` | Swift source as a code DOM, through [swift-syntax](https://github.com/swiftlang/swift-syntax): XPath over the lossless syntax tree, and `SwiftSyntaxEditor`, the same `StructureEditor` surface over `.swift` files |
| `xpd`, `swift-syntax-xml` | command-line tools (executables) over `XSLT` and `SwiftSyntaxDOM` |

## Usage

```swift
import XPath
import XSLT

let xml = """
<library><book id="1" price="9"><title>Dune</title></book>\
<book id="2" price="12"><title>Emma</title></book></library>
"""
let doc = try XPathDocument(string: xml, preserveWhitespace: false)
let titles = try doc.query("//book/title/string()").map(\.string)   // ["Dune", "Emma"]
let dear = try doc.string("//book[@price > 10]/title")              // "Emma"

let stylesheet = """
<xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:template match="/"><n><xsl:value-of select="count(//book)"/></n></xsl:template>
</xsl:stylesheet>
"""
let count = try doc.transformed(by: stylesheet).string("/n")        // "2"
```

`XPathDocument` is not called `XMLDocument`, which Foundation defines. A parsed
document is made of classes and is not `Sendable`: build and query one on a
single actor. A parsed expression, a compiled stylesheet and a compiled schema
can be shared.

Every error the specifications define is thrown as an `XDMError` with its W3C
code. An XSLT instruction that is not implemented is refused, with its name,
before the transformation starts ([the exceptions](#not-supported)). A transformation never writes a file or opens
a connection; documents and modules come from closures that you give it.

[`docs/usage.md`](docs/usage.md) has the rest, product by product: XPath over
large documents, XSLT parameters and secondary results, RELAX NG, Schematron,
and editing Lisp and Swift source.

## Conformance, measured

The cases are the W3C suites' cases that the Common Lisp engine passes; it
passes 31,505 of the 31,821 of QT3, the XPath and XQuery 3.1 suite. The judge of
an answer is the W3C's own expectation, not the engine's. *Attempted* leaves out
the cases the port declares it cannot be asked; the XQuery row counts them as
not passed. **There is no whole-suite figure for the port itself**; the engine's
[README](https://github.com/afluentlife-loom/cl-xml-vocabularies#conformance-measured)
has every suite for the engine.

`swift test` prints these numbers, and `tools/readme-sections.py` writes the
table from a run's log, so it is as old as the run it names:

<!-- conformance -->
Written by `tools/readme-sections.py` from a `swift test` run with Swift 6.4.2 against the Lisp engine's export at 6552562a (`Tests/export-manifest.json`):

| area | status |
|---|---|
| XPath 3.1, QT3 hand-picked subset vs the Lisp engine | **3,725 / 3,725** attempted |
| XPath 3.1, QT3 regex subset vs the Lisp engine | **1,344 / 1,344** attempted |
| XPath 3.1, QT3 universe (every case the Lisp engine passes on the XPath route) | **22,505 / 22,506** attempted (22,511 exported; 5 use IR the port defers) |
| XPath 4.0, qt4tests universe (every case the Lisp engine passes) | **30,639 / 32,530** attempted (32,699 exported; 156 use IR the port defers; 13 a collation it lacks) |
| XPath 4.0, qt4tests cases the Lisp engine fails or skips | **0 / 138** attempted |
| XQuery 3.1, QT3 cases vs the Lisp engine | **7,855 / 7,890** (7 fail, 28 unsupported) |
| XSLT 3.0, hand-written corpus vs the Lisp engine | **57 / 59** pass, 1 equivalent (serialization differs), 1 refused by both |
| Unit tests (XCTest) | 1,579 passed, 0 failed, 100 skipped |
<!-- /conformance -->

The row with no passes is the cases the engine itself gets wrong or cannot run:
a pass there would be a case where the port is right and the engine is not.

For XPath and XQuery a wrong answer is a defect. For XSLT the only number is
the small corpus above. The W3C's XSLT 3.0 suite needs an export that is too
large to keep here; `swift test` runs it when the file is present and
skips it when not. Try your own stylesheets.
[`docs/testing.md`](docs/testing.md) says what each check needs, and names the
other suites (RELAX NG, Schematron, the source readers).

## Performance, measured

On the one realistic workload, a stylesheet with 29 templates over a 3.1 MB
office document, this package took **about 6.3 times as long as SaxonC-HE
12.9**: 3.4 s against 0.5 s, two runs of each, release builds, on one Apple
silicon Mac (commit `e43de28`). The two results were the same tree. Much of
the time is one expression in the stylesheet that is quadratic for any engine.

The repository has the workload and the harness, but Saxon's library is not in
it, so you can time this side alone.
[`docs/performance.md`](docs/performance.md) has what else was measured, and
where each number was first written down.

## How it is made

One maintainer develops the port with AI coding agents. Three rules decide what
lands:

- **The engine is the oracle.** Its answers to the W3C suites' cases are
  exported to files, and the port is compared with them, result by result and
  error code by error code. Where the port is right and the engine is wrong,
  that is recorded, and the engine is repaired.
- **A test that has not failed proves nothing.** A repair gets tests that
  failed without it, and checks are themselves checked: a planted fault must be
  found. The records of this are not published; the tests are.
- **Nothing is skipped in silence.** A feature that is missing is refused by
  its name, and a test that cannot run says what it lacks.

**Saxon** is run as a black box, its results and times compared with the
port's. Whoever writes code here, person or agent, never opens, searches for or
copies Saxon's source. Whether an AI model met it in training is not something
this project can know.

The engine's
[How this is built](https://github.com/afluentlife-loom/cl-xml-vocabularies/blob/main/docs/how-this-is-built.md)
describes this way of working in full, what it has cost and where it has
failed.

## Not supported

<!-- refused -->
The compiler's declared table (`XSLTElements`, which `fn:element-available` reads) marks 6 XSLT 3.0 elements not implemented:

- refused by name, a static error naming the element: `xsl:use-package`, `xsl:expose`, `xsl:accept`, `xsl:override` (packages: this compiler runs one self-contained package);
- read past with a warning, XTSE1650 under strict conformance: `xsl:import-schema` (the processor is not schema-aware);
- not implemented: `xsl:global-context-item`.

Every other element the table names is compiled. A streamable mode runs, but over a built tree.
<!-- /refused -->

- **XML Schema.** Schema-aware evaluation is not implemented: no schema is
  read, and every source is untyped.
- **XPath 4.0 and XQuery 4.0**, as a whole. They are drafts and still change.
  Most of XPath 4.0 runs when an expression is parsed as version 4.0, and the
  table above has how much; XQuery 4.0 is read, and how much of it runs is not
  measured.
- **Hosts other than macOS and iOS.** The library builds on Linux, which is
  used as a check and not supported. `Android/` is a package of its own that is
  no longer kept up with the engine.
- **Untrusted input.** The depth of a stylesheet's recursion is bounded; its
  time and memory, and a query's, are not. What one may read is up to the
  closures you give it.
- **Numbers of any size.** `xs:decimal` is Foundation's `Decimal`, with 38
  digits. The limits are declared in `NumericLimits`.
- **A stable API.** The version is 0.1.0 and any of it may change.

## Documentation

- [`docs/usage.md`](docs/usage.md): how to use each product.
- [`docs/testing.md`](docs/testing.md): the checks, how to run them, what each
  needs, and how the generated files are made.
- [`docs/performance.md`](docs/performance.md): what was measured, when and how.
- [`docs/techniques/`](docs/techniques/README.md): the techniques the port rests
  on: the prior art, the code and the measurement for each.
- [`docs/README.md`](docs/README.md): every page in `docs/`, the design records
  among them.

## Maintainers

David Hart.

## Contributing

Whether this repository takes issues and pull requests from outside, and on
what terms, is not decided yet; until it is, please do not open pull requests
([`CONTRIBUTING.md`](CONTRIBUTING.md)). The rule about Saxon's source above
would apply to any contribution.

## License

MIT © 2026 David Hart — see [`LICENSE`](LICENSE). The products also carry
third-party data under its own terms: Unicode Character Database and CLDR
tables (Unicode License V3, `licenses/Unicode-3.0.txt`, which must travel with
any copy of the `XPath` product and those built on it), the HTML Standard's
character references (WHATWG, BSD 3-Clause), and text derived from W3C
specifications. The tests carry data from the W3C's, James Clark's and David
Maus's suites. [`NOTICE`](NOTICE) lists each with its licence.
