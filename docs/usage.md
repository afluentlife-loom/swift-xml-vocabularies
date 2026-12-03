# Using the package

One section for each product. [`README.md`](../README.md#install) says how to
add them to an app.

The examples below share this input:

```swift
let xml = """
<library><book id="1" price="9"><title>Dune</title></book>\
<book id="2" price="12"><title>Emma</title></book></library>
"""
```

## XDM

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

## XPath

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

## XSLT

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

Implemented: templates and modes,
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
What is missing is the README's [list](../README.md#not-supported).

## XQuery

[`Sources/xquery-run/main.swift`](../Sources/xquery-run/main.swift) is a whole
program that compiles a query, evaluates it and serializes the result: forty
lines over `XQueryModule.compile` and `evaluate`.

## RelaxNG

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
node and the RELAX NG §6 rule that failed.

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

## Schematron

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

## CodeDOM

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

## SwiftSyntaxDOM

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
