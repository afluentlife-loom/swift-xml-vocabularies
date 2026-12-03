# Template rules and keys

<a id="match-set"></a>
## A long pattern is answered once for a document

`match="para"` is a question about a node's own name, and is asked of the node.
A longer pattern such as `match="w:body/w:p[not(. = ../w:p[4646])]/w:r[1]"`
is, by its definition, a question about the whole document: is this node among
the ones that the expression selects from some ancestor? The expression is
evaluated once, from the root. The set of nodes it selects is kept for the run,
and every later question is a look into the set.

A pattern that reads a variable is not kept, since its answer can change. The
set belongs to the run, and not to the compiled stylesheet: one compiled
stylesheet can serve several transformations at a time, and a set that outlived
its document could answer for another one at the same address.

### Prior art

The definition of a pattern by what it selects is Philip Wadler, "A formal
semantics of patterns in XSLT", Markup Technologies 1999,
<https://homepages.inf.ed.ac.uk/wadler/papers/xsl-semantics/xsl-semantics.pdf>,
and XSLT 3.0 §5.5.3's (<https://www.w3.org/TR/xslt-30/#pattern-semantics>).
Keeping a function's results is memoisation: Donald Michie, "'Memo' Functions
and Machine Learning", Nature 218, 1968, <https://doi.org/10.1038/218019a0>.

### Where it is

- `Sources/XSLT/Pattern.swift`: `PatternMemo`, `MatchKey`, `dependsOnlyOnTheDocument`
- `Sources/XSLT/Transformer.swift`: `patternMemo`

### Measured

`Benchmarks/README.md`, five patterns of the benchmark's stylesheet over
its 3.1 MB document: the first test of a pattern took 40 to 560 ms, and each later one
0.0001 ms. Without the set, every test cost what the first did. Over the W3C's
suite, keeping the sets took the port's run from 74 s to 8 s.

<a id="key-index"></a>
## A key is a table made at its first use

`xsl:key` declares that nodes can be found by a value. The first call of
`key()` for a name and a document visits the document once and fills a
dictionary from each value to its nodes in document order. Later calls look the
value up. A document that is never asked for by key is never visited.

### Prior art

An index made when a query needs it is the build side of a hash join: David J.
DeWitt, Randy H. Katz, Frank Olken, Leonard D. Shapiro, Michael Stonebraker and
David Wood, "Implementation techniques for main memory database systems",
SIGMOD 1984, <https://doi.org/10.1145/602259.602261>.

### Where it is

- `Sources/XSLT/KeyIndex.swift`: `KeyIndex`, `lookup`, `built`

### Measured

Not compared with a search of the document for each call. One neighbour was:
the list of a document's nodes in order, which `xsl:number level="any"` reads
and which is kept in the same place. Rebuilt for each node, it took the port's
run of the W3C suite from 8 s to 72 s.
