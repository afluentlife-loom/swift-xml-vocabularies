# The techniques the port rests on

Each page describes one technique: what it is, whose idea it was, where the
code does it, and the measurement that shows what it is worth, or a line saying
that there is none. They explain the code's reasons; the W3C specifications say
what the answers must be, and nothing here changes an answer.

| page | in one line |
|---|---|
| [document-tree.md](document-tree.md) | a parsed document is offsets into its own bytes, and one evaluator walks every kind of tree |
| [evaluation.md](evaluation.md) | an expression is a tree whose names are resolved, evaluated by a `switch` or compiled to closures |
| [template-rules.md](template-rules.md) | a long pattern is answered once for a document, and a key is a table made at its first use |
| [grammar.md](grammar.md) | the XQuery reader runs the specification's own grammar, and is compared with another reader |
| [validation.md](validation.md) | RELAX NG is validated by taking derivatives of the schema |
| [code-editing.md](code-editing.md) | a source file is edited through an XML view of it, one splice at a time |

## How to read a page

Every section has a stable id, written above its heading, so a comment or an
issue can name it: `docs/techniques/evaluation.md#closures`. An id is never
reused or renamed; a section that is replaced keeps its id and says what
replaced it. The code cites a section as it cites a specification, by a key,
the id and the heading: `spec:doc-swift-evaluation#closures` names this page's
section in any of the three sibling repositories, and
[the citations check](../testing.md#the-citations) holds both ends together.

- **Prior art** names the source by author, year and a permanent address.
  Listing it means the technique is of that kind, not that the authors' design
  was copied.
- **Where it is** names files and the identifiers in them.
  `tools/docs-check.py` fails when one no longer exists.
- **Measured** gives the number and where it was first written down. Most are
  in this repository's own design records, which are dated and kept as they
  were; the code has moved since, and nobody has measured them all again at
  one commit.

## What is not here

The port does not have everything its siblings have. In particular:

- **No index of template rules.** Every rule of the mode is tried for each
  node, in no better order than they were declared. The Rust port files rules
  by what they can match ([its page][rule-index]).
- **No joins.** A comparison inside a path is evaluated pair by pair. The Rust
  port and the engine build a table ([the Rust page][joins]).
- **No streaming.** A streamable stylesheet runs over a tree. The engine runs
  it as an automaton ([its page][streaming]).

[rule-index]: https://github.com/afluentlife-loom/rust-xml-vocabularies/blob/main/docs/techniques/template-rules.md#rule-index
[joins]: https://github.com/afluentlife-loom/rust-xml-vocabularies/blob/main/docs/techniques/joins.md
[streaming]: https://github.com/afluentlife-loom/cl-xml-vocabularies/blob/main/docs/techniques/streaming.md
