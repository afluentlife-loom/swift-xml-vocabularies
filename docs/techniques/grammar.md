# Reading XQuery

<a id="generated-grammar"></a>
## The grammar is the specification's

The XQuery reader is not written by hand, rule by rule. The Common Lisp engine
reads the grammar out of the W3C's document and writes it as JSON;
`xquery-grammar-gen` turns that into Swift tables, which are committed. One
interpreter runs them. What the grammar says in prose and not in rules, such as
which tokens may not touch, is a function in `Notes.swift` for each such note,
and what a production means is an action beside its name.

The specification's `|` has no order, so a choice takes the longest match, not
the first. Otherwise `2.5` would be read as `2`.

### Prior art

Parsing expression grammars: Bryan Ford, "Parsing Expression Grammars: A
Recognition-Based Syntactic Foundation", POPL 2004,
<https://doi.org/10.1145/964001.964011>. Ford's choice is ordered; this one is
the longest.

### Where it is

- `Sources/XQueryParser/GrammarGenerator.swift`: `GrammarGenerator`, `generateAll`
- `Sources/XQueryParser/Grammar31.generated.swift`
- `Sources/XQueryParser/PEG.swift`: `recognize`
- `Sources/XQueryParser/Notes.swift`: `productionIsLexical`

### Measured

Not compared with a hand-written reader for speed. XQuery 3.1 is 252
productions and XPath 3.1 is 126 (`Tests/XQueryParserTests/GrammarTests.swift`),
and the same test writes the tables again and fails if the committed ones
differ.

<a id="memoised-descent"></a>
## Each production is tried once at each place

A choice often tries two productions that begin alike, so the beginning would
be read twice, and within it twice again. The reader keeps each result under
the production and the place in the text. The second attempt is a lookup.

### Prior art

Packrat parsing: Bryan Ford, "Packrat Parsing: Simple, Powerful, Lazy, Linear
Time", ICFP 2002, <https://doi.org/10.1145/581478.581483>.

### Where it is

- `Sources/XQueryParser/PEG.swift`: `Peg`, `memo`, `flatMemo`

### Measured

Not compared with the same reader without the table.

<a id="two-readers"></a>
## Two readers check each other

The generated reader is compared with the engine's, expression by expression:
both read the same text and the trees must be the same, node for node. XPath
has a second, hand-written reader here, the one the `XPath` and `XSLT` products
use, and its trees are compared with the engine's too.

### Prior art

Running independent implementations on one input and comparing is differential
testing: Xuejun Yang, Yang Chen, Eric Eide and John Regehr, "Finding and
Understanding Bugs in C Compilers", PLDI 2011,
<https://doi.org/10.1145/1993498.1993532>.

### Where it is

- `Sources/XQueryParser/Parity.swift`: `Parity`, `Outcome`
- `Sources/XPath/Parser.swift`: `XPathParser`
- `Tests/XQueryParserTests/ParityTests.swift`

### Measured

At least 7,888 XQuery cases of the W3C's suite give the engine's tree exactly,
a floor `ParityTests` holds. The test is itself tested: with each case's
expected tree moved to its neighbour, more than nine in ten must differ.
