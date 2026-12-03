# What was measured

Each number was measured at one commit, on one Apple silicon Mac, with a
release build, and written down then. The code has moved since. Nothing here
was measured again for this page.

## Against Saxon

`Benchmarks/` is a package of its own that runs SaxonC-HE 12.9 beside this one.
Its [README](../Benchmarks/README.md) has the method, the workload and every
figure. The workload is a generated office document of 3.1 MB and a stylesheet
with 29 templates over an identity copy.

| | SaxonC-HE | this package | ratio |
|---|---:|---:|---:|
| the workload at `e43de28`, run 1 | 0.56 s | 3.38 s | |
| the workload at `e43de28`, run 2 | 0.51 s | 3.40 s | 6.3 |

The trees were identical: 86,161 elements, attributes compared as sets. The
harness says of its synthetic cases only that this package takes 3 to 6 times
as long as Saxon.

## One document, two trees

The ordinary loader makes an object for each node. The slice form records
offsets ([the technique](techniques/document-tree.md#slice-scaffold)). On a 3.2
MB office document:

| | ordinary | slices |
|---|---:|---:|
| parse | 178 ms | 67 ms |
| memory held | 45 MB | 4.5 MB |

Queries over the slice form were 1.5 to 3.6 times faster.

## Compiled expressions

Evaluating an expression as closures takes about 10% less time than
interpreting it ([the technique](techniques/evaluation.md#closures);
[the figures](xpath-closure-compiler.md)). An expression that is evaluated once
is 6 to 8% slower that way.

## Validation and source code

- RELAX NG: a document of 270 KB in 32 ms, and one twice as long in 2.0 times
  that ([the technique](techniques/validation.md#derivatives)).
- The Lisp reader: the engine's whole source, 615 files, in 2.5 s; 1.45 ms for
  a file at the median, and 0.25 s for the largest, 2 MB.
