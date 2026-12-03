# Trie-based name recognition and symbol interning — assessment

Question (2026-08-19): should the Swift port recognise and intern the
names it meets — XPath keywords, operators and `fn:` functions, XSLT
elements and attributes, later XQuery keywords — through a trie, with
fast failure for unknown names and wrong arity? And is
[TrieSwift](https://github.com/morishin/trie-swift) that trie?

Short answer: **intern, yes — at parse/compile time, into integer
ids the IR carries; that is the win, and it does not depend on a
trie. A trie earns its place in two narrower roles (byte-level
recognition of the emitted vocabularies, and diagnostics that name
the nearest valid spelling), and for those we roll our own: TrieSwift
is not usable here.**

## TrieSwift, read

153 lines, MIT, six commits, Swift 5.1. `TrieTree<Key: Hashable,
Value>` is a `class` holding a **mutable cursor** (`currentNode`,
`currentKeys`); each node is a `Dictionary<Key, Node>`.

Three disqualifiers, any one sufficient:

1. **Not `Sendable`.** The cursor is instance state, so a shared trie
   cannot be a `static let` under the StrictConcurrency every target
   has built with since 2026-08-16. Every lookup table in this
   package (`FunctionLibrary.byName`, `FunctionSignatures.table`,
   `OperatorTable.binary`) is a static immutable; a trie that cannot
   be one is not a drop-in for any of them.
2. **Wrong acceptance semantics.** `nextState(key:)` accepts and
   resets on the *first* node that carries a value. Feed it `<<` and
   it accepts `<` after one character — the precise failure the lexer
   comment warns about ("`a << b` into a comparison against a
   negative"). Longest-match needs "remember the last accepting
   state, keep walking, back up on failure"; the library has no such
   mode and no lookup that returns the node without consuming.
3. **One SipHash per character.** `Dictionary` per node means a
   lookup of `substring` hashes nine single-Character keys. That is
   slower than hashing the whole string once, which is what the
   `[String: …]` tables already do. The measured byte-trie below is
   fast *because* its transitions are array indexes, not hashes.

It also imports Foundation for `NSOrderedSet` in a PlantUML printer.
Recommend reverting the `Package.swift` / `Package.resolved` change.

## What a trie buys, measured

A scratch benchmark (not committed; `docs/trie-microbench.swift` is
its portable core): 134 keys — the `fn:`
names the port implements plus operator and keyword spellings —
looked up 2 M times, `swiftc -O`, Apple Silicon.

| lookup            | hit (ns) | miss (ns) |
|-------------------|---------:|----------:|
| `Dictionary<String,Int32>` | 20.7 | 21.4 |
| `switch` on String (26 cases) | 18.5 | 44.3 |
| flat byte-trie (64-way nodes) | 8.4 | 8.0 |

Two things in that table matter:

- The trie's **miss is cheaper than its hit** — it stops at the first
  byte with no transition. A dictionary must hash the whole string
  before it can say no; a `switch` on String degrades to a chain of
  comparisons and its miss is 2× its hit. "Fast path to errors" is a
  real property of the structure, not a hope.
- The absolute numbers are all small. 21 ns is not what makes a
  function call expensive; two string hashes, an arity scan and an
  argument array per call (`FunctionLibrary.call` →
  `lookup(localName:arity:)` → `coerceArguments` →
  `ArgConventions.byFunctionName[localName]`) are paid **per
  evaluation**, and the fix for that is not a faster hash. It is not
  hashing at all at runtime.

The 64-way flat layout costs 196 KB for 134 keys (767 nodes × 64 ×
4 B). A real table is a sparse or double-array trie — ~10 KB for
this vocabulary — and is emitted, not built at startup.

## Where the interning win actually is

Today the IR carries names as strings:

```swift
case functionCall(namespaceURI: String, localName: String, arguments: [XPathIR])
case namedFunctionRef(namespaceURI: String, localName: String, arity: Int)
```

and `XPST0017` ("no function fn:x#n in scope") is raised by
`FunctionLibrary.call` at **evaluation**, for `functionCall`, though
`functionItem` already raises it at reference time. The spec makes it
a static error. (The CL engine raises it at eval too —
`eval-function-call`, src/eval/eval.lisp:2860 — so this is shared
heritage, not a port bug.)

Proposed: resolve once, at parse.

```swift
/// Index into the emitted function table; resolved by (namespace,
/// local, arity) when the call is parsed. Unknown name or arity is
/// XPST0017 *here*, with the span, and never reaches the evaluator.
public struct FunctionID: Hashable, Sendable { let raw: Int32 }

case functionCall(FunctionID, arguments: [XPathIR])
case hostFunctionCall(namespaceURI: String, localName: String, arguments: [XPathIR])
```

Consequences:

- The evaluator indexes `implementations[id]` and
  `conventions[id]`: no hashing, no arity scan, no `localName` string
  retained per call. The per-call cost becomes the arguments.
- `XPST0017` becomes a `ParseDiagnostic` with a span and frames, as
  the parser already does for grammar errors — an editor can
  underline `substrin(`.
- Host functions (stylesheet `xsl:function`, `env.functionLookup`)
  stay dynamic by name — they are bound after the expression is
  parsed — so they keep the string form. The split is explicit in the
  IR rather than a runtime `if namespaceURI != fnNamespace`.
- `map:`/`array:`/`xs:` constructors get ids from the same table.
  `Constructors.construct(localName, …)` is another string dispatch
  per call.

None of this needs a trie. The parse-time resolver can be the
existing dictionary. What it needs is for the emitter to assign the
ids, so the Swift table, the CL engine and the generated signatures
agree on numbering — see below.

## One function space: built-ins, `xsl:function`, and Swift

The split above — `functionCall(FunctionID)` for the library,
`hostFunctionCall(namespaceURI:localName:)` for everything else —
is unnecessary. `xsl:function` MUST be in a namespace of the
author's own (XTSE0740), and a stylesheet's declarations are all
known before any expression in it needs to be evaluated. So they
can be interned into the same id space, and so can functions
written in Swift by the host application. The namespace-as-package
thesis, applied to functions: the space is the package registry, a
`FunctionID` is the symbol, the implementation table is the
function cell — and a Swift closure registered under `my:` is a
`defun` in the user's package.

```swift
/// All functions an expression may call, by id. Built-ins occupy a
/// fixed prefix; a compilation or a host adds to it. Immutable once
/// parsing starts, so it is Sendable and shared by every evaluator.
public final class FunctionSpace: Sendable {
    public static let builtins: FunctionSpace          // emitted ids

    /// A Swift function in the host's own namespace — an extension
    /// function. The signature is optional but, when given, drives
    /// the function-conversion rules on arguments and result
    /// and makes `my:f#2 instance of function(xs:string, xs:integer)
    /// as xs:double` answer correctly.
    public func register(namespace: String, local: String,
                         arity: ClosedRange<Int>,
                         signature: FunctionSignature? = nil,
                         _ body: @escaping FunctionImplementation) -> FunctionID

    /// Resolution at parse time; nil is XPST0017 with a span.
    public func resolve(namespace: String, local: String, arity: Int) -> FunctionID?
    /// Runtime, for `fn:function-lookup` and `xsl:evaluate` only.
    public func lookup(_ name: QName, arity: Int) -> FunctionID?

    public let implementations: [FunctionImplementation]    // index = id
    public let conventions: [[ArgConvention]]
    public let signatures: [FunctionSignature?]
}
```

Three tiers, one numbering:

| tier | who | when ids are assigned | example |
|---|---|---|---|
| 0 | emitter | build time | `fn:substring#3`, `map:get#2`, `xs:integer#1` |
| 1 | host | before parsing, `FunctionSpace.register` | `app:lookup-price#1` in Swift |
| 2 | XSLT compiler | declaration pre-pass | `my:total#2` from `xsl:function` |

What changes in the compiler: `xsl:function` is currently compiled
body-and-all in the single top-level loop (Compiler.swift:264), so a
body that calls a function declared *later* in the stylesheet — or in
a later `xsl:include` — cannot be resolved at parse. A pre-pass over
the flattened include/import tree collects `(namespace, local,
arity, precedence, visibility)` and assigns ids; duplicate
`(name, arity)` at equal precedence is XTSE0770 **then**, and a call
to an undeclared `my:f` is XPST0017 at the call's span, not a
runtime nil. Bodies compile in the second pass against the completed
space; the entry's implementation closes over the compiled body and
does what `callStylesheetFunction` does now, minus the search.

What it removes at runtime: `callStylesheetFunction`
(Transformer.swift:1397) linear-scans `stylesheet.functions` with two
`String ==` per candidate on **every call** — the one place in the
engine where a recursive user function pays O(declared functions)
per recursion level. With ids it is `implementations[id]`.

What stays dynamic: `fn:function-lookup(name, arity)` and
`xsl:evaluate` resolve a QName at runtime through `lookup` — a
dictionary on the cold path, returning the same ids. The
`functionLookup` callback on `XPathEnvironment` goes away; a host
that wants to supply functions registers them in the space it hands
to the parser, which is also where it would have to be to get
parse-time arity errors.

Swift-compiled functions are not a new concept in the CL engine —
user packages there already carry `defxpath-function`-style
definitions — but the CL XSLT compiler keys `xsl:function` by
`"name/arity"` strings in hash tables (src/xslt/compiler.lisp:691,
:1461) rather than interning into the namespace package. The Swift
design above is the stricter form; if it proves out, it is the one
to back-port.

### The id's properties are a plist

A CL symbol is an identity with an open-ended property list hung off
it: `(get 'fn::substring 'signature)`, `(get 'fn::substring
'conventions)`, and anything a later subsystem wants to add, without
the symbol changing. The Swift `FunctionSpace` above has the same
shape, columnar: `implementations[id]`, `conventions[id]`,
`signatures[id]` *are* the plist, one array per property, the
`FunctionID` the indicator-free key. Two consequences:

- **The metadata is open, not a closed struct.** Deterministic /
  context-dependent / focus-dependent (what `fn:position` needs that
  `fn:abs` does not), XSLT-only, the spec section, an editor's
  one-line doc — each is one more `[T]` column the emitter fills,
  added without touching an id or an IR case. A `FunctionEntry`
  struct with twelve fields is what this is *not*.
- **A property may be sparse.** `signatures: [FunctionSignature?]`
  is nil for the functions `src/fn/signatures.lisp` has not declared
  — the same "absent means default" rule `ArgConventions` already
  follows. Sparse columns are how a plist says "no such property".

And it is the form the CL back-port should take: intern the
`xsl:function` name in its namespace package — the package exists
the moment the prefix is declared — and hang `(arity . definition)`
on the symbol's plist, rather than keying `"name/arity"` strings in a
compile-state hash table. Then `(get sym 'xslt:function)` is the
lookup, `symbol-package` names the namespace, and the same symbol
can carry the signature, the visibility and the import precedence
as further properties. The engine's own `fn:` functions already
live as symbols in `com.afluentlife.fn`; user functions would stop
being the exception.

## Where a trie is the right structure

**1. Emitted vocabularies, byte-level.** The CL side already
*declares* every vocabulary the port recognises: `fn:` signatures
(`src/fn/signatures.lisp` → `FunctionSignatures.generated.swift`),
the operator table, the 61-element `xsl:` vocabulary
(`src/vocab/xslt-elements.lisp`, which the CL compiler dispatches
through via `xsl-element-symbol`), the `xs:` atomic types. Each is a
finite set of ASCII names. The emitter can write each as a compact
DFA (`[Int32]` transitions + `[Int32]` accepts, `static let`,
`Sendable`, zero allocation) with the accepting id **being** the
row index in the matching metadata table. Then:

- the XPath parser recognises keywords and functions by walking the
  token's UTF-8 — no `String` hash, and the miss path is one byte;
- the XSLT compiler's `switch child.nodeName?.localName` (Compiler.swift:114, :546) becomes a table-driven
  dispatch that rejects unknown `xsl:` elements the way the CL side
  does (XTSE0010 / forwards-compatible skip), from the same data;
- the scaffold scanner *could* recognise `xsl:` names while it scans
  them, since it already walks bytes — but see the caveat below; it
  is not where the time goes.

**2. Diagnostics.** A failed walk leaves you at the deepest node the
input reached. Everything below that node is the candidate set:
`substrin` → `substring`, `substring-after`, `substring-before`;
`xsl:for-each-grop` → `for-each-group`. That is "did you mean" at
zero extra cost, and a `ParseDiagnostic.expected` that lists *valid
continuations* rather than a category name. The lexer's design
comment says it exists to sit under an editor; this is the structure
that serves that.

**3. The lexer's punctuation scan.** `Self.punctuation` is a 30-entry
array tried in order, each candidate compared Character by Character
(`Lexer.swift:312`). A first-byte dispatch (generated `switch` or a
two-level trie) is the textbook replacement. Small, but it is the
one place the current code is O(candidates × length) per token.

## Where a trie is NOT the answer

- **The scaffold interner** (`ScaffoldScanner.internName`). Run
  detection catches most records before any hash; the rest pay one
  FNV over prefix+local and an open-addressed probe. A trie would
  walk every byte of every name and cannot beat "same as the previous
  record". Leave it.
- **Document name tests.** `ScaffoldDocument.nameMatches`
  (Scaffold.swift:313) compares URI and local bytes per record, yet
  the document already holds `nameIds[record]`. Resolving the step's
  name to the document's id(s) once per step — one lookup against
  `qnames` — turns the per-record test into an `Int32` compare.
  Independent of this exploration, and worth doing; noting it here
  because it is the same idea (intern once, compare ids) applied to
  the hottest loop in the engine.
- **Generic XML.** An unknown document's names are not a known
  vocabulary; there is nothing to pre-build.

## Rolling our own

~150 lines, no dependency:

```swift
/// A static, Sendable byte-DFA over ASCII names. Built by the
/// emitter; never mutated. `accept[node]` is the row in the
/// vocabulary's metadata table, or -1.
public struct NameTrie: Sendable {
    let base: [Int32], check: [Int32], accept: [Int32]   // double-array
    public func lookup(_ utf8: UnsafeBufferPointer<UInt8>) -> (id: Int32, consumed: Int)
    public func completions(after prefix: Substring) -> [String]   // diagnostics
}
```

Double-array (Aoe) rather than 64-way nodes: same one-array-index
per byte, ~10× smaller, and trivially emitted as two integer arrays.
`lookup` returns how many bytes it consumed so the caller gets the
failure position and the longest accepted prefix for free. The same
type serves Strings (via `withUTF8`) and scaffold byte slices.

Emitter side: one `emit-vocabulary-trie` in `tools/emit-swift.lisp`
per declared vocabulary, beside `emit-fn-signatures`, with the drift
guard covering it like the rest. The id assignment (sorted name
order) becomes the contract between `FunctionSignatures`,
`ArgConventions`, the function table and the trie.

## XQuery

Not yet in the port. Its prolog has ~60 reserved-looking words that
are, as in XPath, only keywords by position — so the lexer rule holds
(recognise, don't decide) and the parser gets the same
keyword trie with one more vocabulary. `declare function` arity
checks fall out of the `FunctionID` table plus the
`declared-function-resolver` pattern the CL side uses
(src/xquery/eval.lisp:647).

## Recommended order

**Now a brief, and then built:** `docs/function-space-brief.md`
(2026-08-19) turned steps 1–2 into the spec / tests / review / build
protocol, and all four phases ran — `docs/function-space-spec.md`
(A), `Tests/FunctionSpaceTests/` + `MODE=functions` (B),
`docs/function-space-review.md` (C), and the implementation (D).

**What the numbers say, which is what steps 3–5 were waiting on:**
a built-in call went from **631 ns to 592 ns** — ≈39 ns removed, −6.1 %
of a deliberately call-dense workload, and nothing measurable on any
workload resembling real work. The assessment expected the id space to
be "the measurable win"; it is a win, and it is small. What the arc
actually bought is the part that was never in nanoseconds: unknown
names and wrong arities are static errors with spans, there is one id
space across built-ins / host / `xsl:function`, no by-name path
survives at runtime, and the metadata is a property list that takes a
new column without touching an id or the IR.

**Two things the assessment did not foresee**, both measured in
`docs/function-space-benchmark.md`:

- the tier-2 **trampoline costs more than the linear scan it replaces**
  until a stylesheet declares hundreds of functions (+8.4 % at one
  declaration, −2.9 % at four hundred);
- making an unimplemented row a static error — docs/function-space-spec.md §3.2's decision 5 —
  cost **142 W3C survey cases** and had to be reversed: a function the
  language defines and this processor has not got to yet is a processor
  gap, not a static error in the stylesheet.

**Step 3, the trie, is NOT indicated.** Its brief was to be written
"only if the numbers say the parse side now matters" (the brief's 7.5).
Parsing already spends ~4.4 µs per call site; resolution added ~2.5 %
to that, inside the spread. The parse side does not matter, and the
trie's remaining argument is diagnostics — "did you mean
`fn:substring`" — which is a different justification and needs its own
case.

**Still open, and named rather than implied:** `use-when` static
exclusion (phase C's finding C-1 — 79 stylesheets are refused at
compile that a conforming processor would first delete the guarded
element from), `fn:function-lookup` / `fn:function-available`, the
absent focus in a function body, and `as` on `xsl:function`.

1. Revert the TrieSwift dependency.
2. `FunctionSpace` + `FunctionID` in the IR; XPST0017 at parse;
   evaluator indexes. Built-ins first, then the `xsl:function`
   pre-pass and the host `register` API in the same change — one id
   space from the start, so the IR never grows a by-name case. This is
   the measurable win and needs no trie. Re-run the Saxon
   throughput benchmark before/after — it is the only number that
   settles whether the per-call hashing mattered.
3. Emitter: assign ids centrally; emit `NameTrie` tables for `fn:`,
   operators/keywords, `xsl:` elements, `xs:` types.
4. Parser + XSLT compiler consume the tries; diagnostics gain
   "expected one of" from trie completions.
5. Separately: `nameMatches` by interned id.
