# swift-xml-vocabularies

XPath 3.1 and XSLT 3.0 for Swift, on an XDM 3.1 data model — with XQuery
(a reader and an evaluator), RELAX NG and Schematron — plus a read-only
reader that turns Common Lisp (and, through swift-syntax, Swift) source into
a queryable XML document. Foundation and two packages: swift-heddle (the
regular expressions XPath's fn:matches family runs on) and swift-syntax (for
`SwiftSyntaxDOM` alone). macOS and iOS.

**What it is for** (see `ADMISSION.md`): the Apple-native
library, on iOS and macOS hosts. A port carries only what a named host
scenario needs; everything else is a named refusal (`non-apple-host`,
`unclaimed-feature`).

## The design: a hand-written kernel, generated surfaces

This package is the Swift half of a **hybrid**. Its other half is
cl-xml-vocabularies, an XML / XPath / XSLT / XQuery engine in Common
Lisp, which is the single source of semantics and the differential
oracle everything here is checked against. The split follows cost:
semantics that took years to get right — the F&O function library and
its signatures, the casting matrix, argument conventions, error codes,
operator precedence, the IR vocabulary — are already **declared data**
on the Lisp side, so they are *emitted* into Swift. The parts that
want to be idiomatic in the host language — value representation,
protocols, error handling, memory behaviour, the evaluator — are cheap
to write and expensive to generate well, so they are written by hand.

**There is no build-time dependency on Lisp.** Generated Swift is
committed like any other source (the `*.generated.swift` files, most
of them in their own `XDMGenerated` target so the hand-written /
emitted boundary is compiler-enforced). The generator is a
development-time step, never an SPM build plugin: `swift build` works
for anyone with only a Swift toolchain. Each generated file carries a
banner naming the engine revision it came from.

## Targets

| product | what it gives you |
|---|---|
| `XDM` | the data model: atomic values (`xs:integer` … `xs:duration`, maps, arrays, function items), QNames, nodes, sequences, the error ABI (`XDMError` with W3C error codes), the XML loader, and a zero-copy "slice scaffold" document for big inputs |
| `XPath` | XPath 3.1: parser to an IR, evaluator, the `fn:` / `math:` / `map:` / `array:` libraries, and `XPathDocument`, a one-line façade |
| `XSLT` | XSLT 3.0: compiler, transformer, serialiser, and `xmlString` / `transformed(by:)` conveniences on nodes and documents |
| `XQueryParser` | XQuery 3.1 and 4.0 (and XPath in its modes) read by a parser generated from the Lisp engine's grammar JSON, into the engine's IR |
| `XQuery` | XQuery run over `XPath`'s evaluator: modules, the prolog, the FLWOR |
| `RelaxNG` | RELAX NG schemas, XML and compact syntax: compile (§4 simplification, §7 restrictions), validate by derivatives, the built-in and XSD datatype libraries, a typed first error |
| `Schematron` | ISO Schematron (2016, 2020, 2025 constructs): compile a schema with phase and parameters, validate, get the SVRL report and a typed list of findings — the Lisp engine's three stage stylesheets, run by this package's XSLT |
| `CodeDOM` | `.lisp` / `.asd` source read as the engine's *code DOM* — an XML document you query with XPath. Nothing is evaluated. `CodeEditor` edits it losslessly; `StructureEditor` is the editing surface every language shares |
| `SwiftSyntaxDOM` | Swift source as a code DOM, through [swift-syntax](https://github.com/swiftlang/swift-syntax): XPath over the lossless syntax tree, and `SwiftSyntaxEditor`, the same `StructureEditor` surface over `.swift` files |
| `xpd`, `swift-syntax-xml` | command-line tools (executables) over `XSLT` and `SwiftSyntaxDOM` |

## Installation

Swift Package Manager:

```swift
// Package.swift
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

Xcode: **File ▸ Add Package Dependencies…**, enter
`https://github.com/afluentlife-loom/swift-xml-vocabularies`, and add the
products you need to your target. To work on a local checkout instead, use
`.package(path: "../swift-xml-vocabularies")` (Xcode: **Add Local…**).

**Requirements**: Swift 5.9 or later (`swift-tools-version: 5.9`; the
toolchain it was last built and tested with is named under Conformance
below), macOS 13+, iOS 16+. Every target is compiled with strict
concurrency checking, as an upcoming-feature setting rather than unsafe
flags, so the package can be consumed as a dependency.

## Usage

The examples below share this input:

```swift
let xml = """
<library><book id="1" price="9"><title>Dune</title></book>\
<book id="2" price="12"><title>Emma</title></book></library>
"""
```

### XDM

```swift
import XDM

let root = try XMLLoader.load(string: xml)        // a TreeNode (the document node)
let library = root.children[0]
library.nodeName?.localName                       // "library"
library.children[0].stringValue                   // "Dune"
DateTimeLexer.parseDate("2026-10-14")             // an XSDDate
```

Node trees are classes, because XDM node identity is reference
identity — `is`, `<<` and `>>` are the data model's. So a parsed
document is not `Sendable`: build and query one on a single actor (or
hand another task the serialised text and let it reparse). The parser,
the IR and a compiled stylesheet are values and travel freely.

`xs:integer` is `Int64` and `xs:decimal` is Foundation's `Decimal`
(38 significant digits). Both are **declared limits**, recorded as
data in `NumericLimits`; the Lisp engine carries exact rationals.

### XPath

```swift
import XPath          // brings XDM with it

let doc = try XPathDocument(string: xml, preserveWhitespace: false)

try doc.query("//book/title/string()").map(\.string)   // ["Dune", "Emma"]
try doc.string("//book[1]/title")                      // "Dune"
try doc.first("count(//book)")?.double                 // 2
try doc.query("//book[@price > $limit]/title/string()",
              variables: ["limit": XPathValue(item: .atomic(.number(.double(10))))])
                                                       // ["Emma"]
```

`XPathDocument` — not `XMLDocument`, which Foundation already defines
and SwiftUI imports transitively. Each result is an `XPathValue`:
`.string` always works; `.double`, `.bool` and `.node` when the value
is one; `.item` underneath for the full XDM item. A node result can
seed another query:

```swift
let book = try doc.first("//book")!.node!
try XPathDocument(root: book).string("title")          // "Dune"
```

**For a tree view**, `XDMNode` gives `children`, `attributes`,
`stringValue` and `nodeName`, and two additions answer what a view
asks: `node.displayName` (`"book"`, `"xsl:template"`, `"#text"`,
`"#document"`) and `node.displayChildren` (children minus
whitespace-only text). Parse with `preserveWhitespace: false` for
display; leave it true when querying, since the data model counts
those text nodes.

**The layer underneath** is public too — a reused parse, a custom
environment, static typing of the IR:

```swift
let ir  = try XPathParser.parse("//book")
let env = XPathEnvironment(contextItem: .node(doc.root))
let seq = try XPathEvaluator.eval(ir, env)
```

**Keeping nodes a run returns.** A node's link to its parent is weak:
a tree is alive while something holds its root. A tree a run builds —
`parse-xml()`, `json-to-xml()`, an XQuery constructor — is held by the
run's `NodeArena`, and a run given none makes its own and drops it when
it ends, so a node it returned out of such a tree has lost its
ancestors (`parent` is `nil`) once the run is over. A host that keeps
returned nodes past the run passes its own arena and holds it as long as
it holds the nodes:

```swift
var env = XPathEnvironment()
let arena = NodeArena()          // the host's: hold it with the results
env.nodeArena = arena
let b = try XPathEvaluator.eval(try XPathParser.parse("parse-xml('<a><b/></a>')/a/b"), env)
// b's node keeps its parent `a` for as long as `arena` is held
```

The arena keeps every tree the run built until the arena itself is
dropped.

**Big documents**: `XPathDocument(scaffold:)` parses via the slice
scaffold — token offsets over the input buffer instead of allocated
nodes. Same tree, verified node by node against the ordinary loader;
on a 3.2 MB OOXML file it parses in 67 ms against 178, holds 4.5 MB
instead of 45, answers queries 1.5–3.6× faster, and preserves
attribute order, which the ordinary loader's parser cannot.

```swift
let doc = try XPathDocument(scaffold: xml)
try doc.query("//book/title/string()")   // everything works the same
```

### XSLT

```swift
import XSLT

let xsl = """
<xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:param name="currency" select="'AUD'"/>
  <xsl:template match="/">
    <prices><xsl:for-each select="//book">
      <p title="{title}"><xsl:value-of select="concat(@price, ' ', $currency)"/></p>
    </xsl:for-each></prices>
  </xsl:template>
</xsl:stylesheet>
"""
book.xmlString                       // "<book id=\"1\" price=\"9\"><title>Dune</title></book>"
try Transformer.transform(stylesheet: xsl, document: xml)   // straight to text
let result = try doc.transformed(by: xsl,                   // an XPathDocument — queryable
    parameters: ["currency": XPathValue(item: .atomic(.string("EUR")))])
try result.query("//p/string()").map(\.string)              // ["9 EUR", "12 EUR"]
```

`xmlString` omits the XML declaration and re-declares any namespace
prefixes the subtree uses, so a fragment shown on its own can be read
— or pasted — on its own. `transformed(by:)` stops at the result tree
rather than serialising it, which is what lets you query the output or
transform it again. A stylesheet's top-level `xsl:param`s are the seam
for a host application; `StylesheetCompiler.compile(source:)` gives a
reusable compiled stylesheet whose `parameterNames` lists them.

A transform that writes secondary documents hands them back rather
than writing to a filesystem — where they go is the app's business:

```swift
let compiled = try StylesheetCompiler.compile(source: xsl)
let output = try Transformer(compiled).resultDocuments(from: doc.root)
output.principal                    // the main tree
output.secondary                    // [(href, document, method)]
output["chapter-2.html"]            // by href
```

Modules need a resolver — the package does not decide whether your
stylesheets live in a bundle, a string table or over the network:

```swift
try doc.transformed(by: main, resolve: { href in
    try String(contentsOf: Bundle.main.url(forResource: href, withExtension: nil)!)
})
```

`fn:doc()` and `document()` take the same kind of closure, under
`documents:` — and a URI loaded twice in one transform yields the same
node, as the data model requires.

An unimplemented instruction is **refused, not ignored**: you get a
thrown `XSLTError` naming it, never a silently partial result. If a
transform returns, what it returned is what the stylesheet said.

### RelaxNG

```swift
import RelaxNG

let schema = try RelaxNGSchema(contentsOf: rngURL)          // XML syntax
let schema = try RelaxNGSchema(compactContentsOf: rncURL)   // compact syntax
let schema = try RelaxNGSchema(compact: """
    datatypes xsd = "http://www.w3.org/2001/XMLSchema-datatypes"
    start = element order { attribute id { xsd:NCName }, element item { xsd:positiveInteger }+ }
    """)

switch schema.validate(try XMLLoader.load(contentsOf: docURL)) {
case .valid: break
case .invalid(let e):
    print(e.location, e.step, e.section, e.message)
    // /order[1]/item[2]  text  6.2.8  text "0" is not allowed in item or is not a valid value
}
schema.isValid(document)                                      // the Bool
```

An incorrect schema throws `RelaxNGSchemaError`, naming the section of
the RELAX NG specification it violates (`3`, `4.1`–`4.21`, `7.1.1`–`7.4`;
`compact 2`… for the compact syntax). An invalid document gives the
FIRST point where no pattern can match any more — a start tag, an
attribute, a missing attribute, text, or an end tag — with a path to the
node and the §6 rule that failed.

`include` and `externalRef` are loaded through a `RelaxNGResolver`; the
default `FileResolver` reads URLs, a `.rnc` file as compact syntax.
Pass your own (for a bundle, a document store, an editor's unsaved
buffers), or `CompactTextResolver` over a closure returning text. The
datatype libraries are `RelaxNGDatatypeLibraries.standard` — the
built-in `string` / `token` and XSD's (every built-in type but
anySimpleType, and its ten facets as parameters); `.adding(_:)` puts
your own `RelaxNGDatatypeLibrary` beside them. XSD values are checked
by this package's XPath (`castable as`, `eq`), so there is one XSD
implementation in the package.

A compiled schema is immutable and `Sendable`: one schema validates on
many threads at once. Validation is linear in the document (a growth
cell in the tests: 270 KB in 32 ms on an Apple-silicon Mac, the document doubled in
2.0× the time).

### Schematron

```swift
import Schematron
import XDM          // for parameter values (Item, XDMSequence)

let schema = try Schematron.compile(contentsOf: schURL)                // defaultPhase, else #ALL
let strict = try Schematron.compile(contentsOf: schURL, phase: "strict")
let result = try schema.validate(contentsOf: docURL,
                                 parameters: ["tools-version": [.atomic(.string("25098"))]])

result.report.isValid                     // no failed assert and no successful report
for f in result.report.findings {
    print(f.kind, f.id ?? "", f.role ?? "", f.location, f.text)
    // failedAssert R1-children-key-path error /Q{}document[1]/Q{}objects[1]/Q{}treeController[1] …
}
result.svrl                               // the SVRL document (a TreeNode), for anything else
```

`Schematron.compile` runs the three stages — `include` (sch:include and
sch:extends/@href, with base-URI and language fixup), `expand` (abstract
patterns and rules), `compile` (the schema to an XSLT 3.0 stylesheet that
writes SVRL) — and compiles the generated stylesheet; `validate` runs it.
The stages are the Lisp engine's `src/schematron/*.xsl`, carried verbatim
as resources (`Sources/Schematron/Resources/PROVENANCE.md` names the
engine commit), so the two engines mean the same thing by a schema. Query
binding: XSLT 3.0 (`xslt3`, `xslt2`, `xslt`, or none).

Any refusal throws one `SchematronError` naming the stage that refused —
`.include`, `.expand`, `.compile` (a schema error the stylesheets detect:
a reference cycle, an unknown phase or diagnostic, a variable defined
twice), `.generated` (this package's XSLT rejected the generated
stylesheet: a malformed query, an undeclared variable, a constant of the
wrong `as` type), or `.run` (a dynamic error while validating, or a
document that does not load).

`sch:include`, `sch:extends/@href` and a pattern's `@documents` load
through a `Schematron.DocumentLoader` — `(String) throws -> String` by
absolute URI; the default reads `file:` URLs. Pass your own for a bundle
or unsaved buffers. A schema given as `Data` takes a `baseURI` for its
relative references.

`SchematronSchema` is immutable and `Sendable`: compile once, validate
many documents on any thread. `SchematronCache` keeps one compiled schema
per (URL, file content, phase). `SchematronReport` holds strings only and
is `Sendable`: `findings` (failed asserts and successful reports with
`test`, `location` — an `fn:path` — `id`, `role`, `flag`, `severity`,
`text`, `diagnostics`), `firedRules`, `activePatterns`. Values passed to
`validate` override the schema's `sch:param`s (2025).

### CodeDOM

```swift
import CodeDOM

let code = try CodeDocument.read(contentsOf: url)          // or read(lisp:path:)
try code.document.query("/file/*[@name][not(self::call)]/concat(local-name(), ' ', @name)")
// ["defpackage DEMO", "defun GREET", "defvar *COUNT*"]
try code.document.string("string(/file/defun[@name='GREET']/docstring/@value)")
// "Say hello to NAME."
code.xml                                                   // the XML itself
```

The document is the same XML the Lisp engine's code DOM builds, byte
for byte, as a scaffold you query with XPath. Nothing is evaluated —
`#.` stays a `read-eval` element and both branches of a `#+`/`#-`
stay — and package prefixes are kept as written (`@package`), since
neither side consults a package system. It is lossless: its text and
comment nodes, in order, are the file, and a comment that belongs to a
definition sits inside it. `CodeDocument.read` is the module's only
public door. Checked against the Lisp code DOM over every `.lisp` /
`.asd` file of the engine (615 files, identical); on an Apple-silicon Mac the
whole engine tree reads in 2.5 s, 1.45 ms per file at the median, the
largest file (2 MB) in 0.25 s. `tools/codedom-bench` re-measures it.

### SwiftSyntaxDOM

```swift
import SwiftSyntaxDOM

let code = try SwiftDocument.read(contentsOf: url)           // or read(swift:path:)
try code.document.query("//func/@name")                      // ["increment", "describe", "main"]
try code.document.query("//call[@callee='print']//string/@value")

let editor = try SwiftSyntaxEditor(contentsOf: url)
let main = try editor.first("//func[@name='main']")!
let batch = try editor.append("print(\"done\")", to: main)  // batch.splices: the one text change
try editor.undo()                                             // the text, byte for byte
```

The navigator is one more XDM backend: XPath walks swift-syntax's tree,
node for node (it is never flattened). A node is named by a friendly tag
for the kinds queries reach for (`func`, `call`, `struct`, `var`,
`param`, …) and by its raw `SyntaxKind` otherwise; every element carries
`@kind` (the raw name), `@start` / `@end` (Unicode scalar offsets,
trivia excluded) and its kind's attributes (`@name`, `@callee`,
`@label`, `@value`). Tokens are `token` elements; comments are
`comment` elements, hoisted out of the nodes they border — a doc
comment stands before its declaration, a trailing comment after its
statement. The string value of every element is the source over its
range. `SwiftDocument.xml` is the same tree as XML, and the
`swift-syntax-xml` executable prints it.

`SwiftSyntaxEditor` and Lisp's `CodeEditor` conform to one protocol,
`StructureEditor`: select by XPath, `setAtom`, `replace`,
`replaceText`, `insert(before:/after:)`, `append`, `delete`,
`setProperty` (a Swift call's labelled argument; a Lisp plist's key),
`transaction`, `undo` / `redo`, and a change feed of `ChangeBatch`es.
An edit is one splice of the text; untouched nodes keep their `NodeID`;
an edit that leaves the parse more damaged (new missing tokens or
unexpected nodes), or that moves code outside it, is refused with
nothing changed. Offsets are Unicode scalars; `TextOffsets` converts to
UTF-16 for AppKit. swift-syntax is pinned to the toolchain's minor
(603 for Swift 6.3), and only this target links it.

## Conformance

`swift test` prints these numbers on every run, and the table is not kept by
hand: `python3 -I tools/readme-sections.py conformance LOG SWIFT-VERSION`
writes it from a run's log (`swift test 2>&1 | tee LOG`). The other suites —
RELAX NG (James Clark's spec suite, 965 checks, and jing-trang's compact
syntax suite, 87), Schematron (David Maus's conformance suite, 48 of 50
cases, and the Lisp engine's 2025 cases, 31), the XPath parser's IR beside
the Lisp parser's and the code DOM beside the Lisp code DOM — each assert
their counts against the Lisp engine's recorded answers. The XSLT 3.0 W3C
suite runs only when its ~76 MB export is present
(`Tests/XSLTTests/W3CSuiteTests.swift`; skipped otherwise).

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
| Unit tests (XCTest) | 1,576 passed, 0 failed, 99 skipped |
<!-- /conformance -->

**XPath is the mature half**: queries, predicates, all axes,
sequences, maps and arrays, higher-order functions, the function
library, typed comparisons, error codes. A wrong answer is a bug, not
a gap.

**XSLT is usable and incomplete.** Implemented: templates and modes,
patterns (unions, multi-step), `xsl:copy` and the identity template,
`xsl:for-each` and `xsl:perform-sort` with sorting, local and top-level variables and
parameters, named templates, computed elements and attributes,
`xsl:sequence`, `xsl:message`, `xsl:for-each-group` (all four grouping
attributes), `xsl:analyze-string`, `xsl:next-match`,
`xsl:apply-imports`, `xsl:key`, `fn:format-number` with
`xsl:decimal-format`, `xsl:number`, `xsl:function`,
`xsl:attribute-set`, `xsl:strip-space` / `xsl:preserve-space`, tunnel
parameters, `xpath-default-namespace`, `xsl:include` / `xsl:import`,
`xsl:iterate`, `xsl:try` / `xsl:catch`, `xsl:accumulator`,
`xsl:result-document`, `xsl:character-map`, AVTs, serialisation.

<!-- refused -->
The compiler's declared table (`XSLTElements`, which `fn:element-available` reads) marks 6 XSLT 3.0 elements not implemented:

- refused by name, a static error naming the element: `xsl:use-package`, `xsl:expose`, `xsl:accept`, `xsl:override` (packages: this compiler runs one self-contained package);
- read past with a warning, XTSE1650 under strict conformance: `xsl:import-schema` (the processor is not schema-aware);
- not implemented: `xsl:global-context-item`.

Every other element the table names is compiled. A streamable mode runs, but over a built tree.
<!-- /refused -->

XQuery is in the `XQueryParser` and `XQuery`
products (the conformance row above).

`Benchmarks/` is a separate package that adds Saxon HE as a second
oracle (three answers per case turn a disagreement into a verdict) and
measures throughput, including a generated 3 MB OOXML workload; see
its README. It needs a local Saxon C HE and is never built by
`swift build` at the root.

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

## Build and test

```bash
swift build
swift test
```

### Platform headroom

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

### Zero warnings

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

`docs/` holds the design records; `docs/README.md` indexes them.

## Licence

MIT — see `LICENSE`. The same terms as cl-xml-vocabularies, from which
the `*.generated.swift` files and the CodeDOM test sample's reference
XML are produced. The sample's Lisp files are written for the fixture.

The package also carries third-party data, each item under its own licence
and listed in `NOTICE`: the Unicode Character Database tables the `XPath`
product ships as resources (`Sources/XPath/Resources/Unicode/ucd-*.bin`,
seven versions) and compiles in (`UnicodeTables_15_1_0.generated.swift`),
and CLDR's rule-based number formats (`CLDRRBNF.generated.swift`) and root
collation — Unicode License V3, `licenses/Unicode-3.0.txt`, which must
travel with any copy of those products; the HTML Standard's named character
references (WHATWG, BSD 3-Clause, notice in the file); the Schematron stage
stylesheets (`Sources/Schematron/Resources/PROVENANCE.md`).

`Tests/RelaxNGTests/Resources/spectest.xml` and `compacttest.xml` are
James Clark's RELAX NG test suites from jing-trang, under the BSD
licence in `COPYING.jing-trang` beside them. David Maus's Schematron
conformance suite is MIT-licensed (tests only).

Test data derived from the W3C test suites —
`Tests/XPathTests/Resources/qt3-cases.json` (cases exported from the
QT3 suite) and the case names in
`Tests/FunctionSpaceTests/Resources/equivalence-baseline.tsv` — remain
under W3C's licence for its test suites. Error-code descriptions in
`Sources/XDM/SpecCodes.generated.swift` and quotations in comments and
`docs/` are from W3C specifications, under the W3C Document License.
