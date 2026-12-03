# Documents

<a id="slice-scaffold"></a>
## A parsed document is offsets into its bytes

A transformation never changes its source. So the parser need not build an
object for each node: it can keep the bytes it was given and record where
things are. `ScaffoldDocument` does this. For each node it appends a few 32-bit
integers to parallel arrays: the kind, the parent, the next sibling, the first
child, and where the name and the content begin and how long they are. A node
is an index into those arrays.

Text that has to be decoded (an entity reference, a CDATA section, a carriage
return) is decoded once, while scanning, into a second buffer, and the node
points there instead. Every read is then a slice of one buffer or the other.
Each distinct name is stored once, and a node holds its number.

The order of the indexes is the order of the document, so comparing two nodes
is comparing two integers.

This form is for sources. A tree that a stylesheet builds is either a
`TreeNode` tree or a [piece document](#piece-result). To get the slice form,
ask for it: `XPathDocument(scaffold:)`.

### Prior art

Jimmy Zhang, "Non-Extractive Parsing for XML", XML.com 2004,
<https://www.xml.com/pub/a/2004/05/19/parsing.html>, and his VTD-XML,
<https://vtd-xml.sourceforge.io/>: keep the document as it came and represent a
token by its offset and length. VTD-XML packs a token into 64 bits; here each
field is an array of its own.

### Where it is

- `Sources/XDM/Scaffold.swift`: `ScaffoldDocument`, `nameIds`, `decoded`
- `Sources/XDM/ScaffoldScanner.swift`: `Scanner`, `scan`
- `Tests/XSLTTests/ScaffoldDifferentialTests.swift`

### Measured

On a 3.2 MB office document, against the ordinary loader's tree: parsed in
67 ms against 178 ms, 4.5 MB held against 45 MB, and queries answered 1.5 to
3.6 times faster. One Apple silicon Mac, release build. The first sketch of the
idea, which recorded less, parsed a 3.3 MB document in 17 ms against 177 ms
(`Benchmarks/README.md`, "The scaffold floor"); the difference is what a
complete document costs.

<a id="one-navigator"></a>
## One evaluator over every kind of tree

The evaluator asks a node for its kind, its name, its parent and its children
through one protocol, and never for what it is made of. A tree from the
platform's XML parser, a slice document, a result under construction, a Lisp
source file and swift-syntax's own syntax tree are then all things a path can
walk, and none is copied into another's shape first.

### Prior art

The data model is itself an abstract interface: the W3C's *XQuery and XPath
Data Model 3.1* defines a node by its accessors,
<https://www.w3.org/TR/xpath-datamodel-31/#accessors>. Doing the same in code is
Barbara Liskov and Stephen Zilles, "Programming with Abstract Data Types",
SIGPLAN Notices 9(4), 1974, <https://doi.org/10.1145/942572.807045>.

### Where it is

- `Sources/XDM/Node.swift`: `XDMNode`
- `Sources/XDM/Tree.swift`: `TreeNode`
- `Sources/SwiftSyntaxDOM/SyntaxDOM.swift`

### Measured

Not compared with an evaluator written for one tree. Each tree is held to
another node by node: the slice document to the ordinary loader's tree in
`Tests/XSLTTests/ScaffoldDifferentialTests.swift`. Paths that matter are taught
the concrete types: a step by a name over a `TreeNode` or a slice document is
read without going through the protocol.

<a id="piece-result"></a>
## A result refers to what it copied

Much of what a stylesheet writes, it copied from its source. `PieceDocument`
holds a result as records over slices of buffers. New text goes into a buffer
of its own. A subtree copied from a slice document is a run of records whose
slices point at the source's buffers, so `xsl:copy-of` copies no characters.
The same records serve as the next transformation's source without being
written out and read back.

### Prior art

This is a text editor's piece table: the original and the additions are never
changed, and the document is a sequence of references to parts of them. The
survey is Charles Crowley, "Data Structures for Text Sequences", 1998,
<https://www.cs.unm.edu/~crowley/papers/sds.pdf>.

### Where it is

- `Sources/XDM/PieceDocument.swift`: `PieceDocument`, `blit`
- `Sources/XDM/PieceDocument+Mutation.swift`
- `Tests/XSLTTests/MutationLawTests.swift`

### Measured

Not compared for time with building a `TreeNode` tree. Its behaviour under
editing is held by random scripts of edits, run on it and on an ordinary tree
and compared after each script (`MutationLawTests`).
