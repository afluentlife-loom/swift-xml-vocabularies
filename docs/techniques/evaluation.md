# Evaluating an expression

<a id="expression-tree"></a>
## An expression is a tree of cases

The parser turns an XPath expression into a value of one recursive `enum`,
`XPathIR`, with a case for each construct of the language. By then the
namespace prefixes are resolved and the functions are found. Evaluating is one
`switch` over the cases. Everything an expression may read from outside (the
context item, the variables, the clock, the host's documents) is in an
environment passed as an argument, and nothing is in a global.

The cases are the Common Lisp engine's. Its parser's output for a test case can
be read into the same `enum`, so this evaluator has been run on expressions
that this parser did not read.

### Prior art

This is the definitional interpreter: John C. Reynolds, "Definitional
Interpreters for Higher-Order Programming Languages", ACM 1972,
<https://doi.org/10.1145/800194.805852>.

### Where it is

- `Sources/XPath/XPathIR.swift`: `XPathIR`
- `Sources/XPath/XPathEvaluator.swift`: `XPathEvaluator`, `eval`
- `Sources/XPath/XPathEnvironment.swift`: `XPathEnvironment`

### Measured

Not compared with another representation. The evaluator answers 22,505 of the
22,506 W3C XPath 3.1 cases it attempts (the README's table, from a recorded
run). The [closures below](#closures) are measured against it.

<a id="function-ids"></a>
## A function is found once, and is then a number

A call such as `concat($a, $b)` names a namespace, a local name and a number of
arguments. Looking that up while evaluating means hashing strings for each
call. `FunctionSpace` is a table with a row for every function that an
expression may call: the built-in ones, then the host's, then the stylesheet's.
The parser looks the name up once and puts the row's number, a `FunctionID`, in
the tree. A name with no row is then a static error, with its place in the
text, and not a failure in the middle of a run.

### Prior art

Interning: give each distinct name a number and work with numbers afterwards.
It is at least as old as A. P. Ershov, "On programming of arithmetic
operations", Communications of the ACM 1(8), 1958,
<https://doi.org/10.1145/368892.368907>, which keeps one copy of each
expression by hashing.

### Where it is

- `Sources/XDM/FunctionID.swift`: `FunctionID`
- `Sources/XPath/FunctionSpace.swift`: `FunctionSpace`, `resolve`

### Measured

`docs/function-space-benchmark.md`, before and after, release builds. Over
300,000 built-in calls, 592 ns a call after and 631 ns before: 6% less, on a
workload made of calls. On the stylesheets that resemble real work there was no
difference outside the measurement's spread. A stylesheet that declares few
functions calls them 8 to 10% slower than before, because the call goes through
one more closure. What was gained is the static error, and one table for the
built-in, the host's and the stylesheet's functions.

<a id="closures"></a>
## The tree is compiled to closures

`XPathCompiler` walks the tree once and returns a Swift closure made of smaller
closures, one for each node. What does not depend on the run is settled then:
which row a call runs, which of several ways a step is walked, the value of an
expression whose parts are all constants. The closure is kept and run as often
as the caller likes.

The meaning of an operator is one function that both evaluators call. Only the
order of evaluation is written twice. An expression the compiler has no case
for (function items, maps and arrays) becomes a closure that calls the
evaluator on that part, and the count of such parts is in the compiler's report.

### Prior art

Marc Feeley and Guy Lapalme, "Using closures for code generation", Computer
Languages 12(1), 1987, <https://doi.org/10.1016/0096-0551(87)90012-9>.

### Where it is

- `Sources/XPath/XPathCompiler.swift`: `XPathCompiler`, `compileCase`
- `Sources/XPath/PreparedXPath.swift`: `XPathStrategy`, `prepared`
- `Tests/XPathTests/ClosureCompilerDifferentialTests.swift`

### Measured

`docs/xpath-closure-compiler.md`: fourteen expressions, each evaluated many
times, three runs. The closures take about 10% less time than the evaluator,
leaving out one expression that is all constants and is folded away. Three of
the fourteen are inside the measurement's spread. Compiling and running an
expression only once costs about 6 to 8% more than evaluating it.

<a id="position-is-an-index"></a>
## A position is a place to stop

`w:p[4646]` means: take every `w:p`, then keep the one whose position is 4646.
When the number is written in the expression and the step goes through
children, the walk counts matches and stops at the 4,646th. Nothing after it is
visited, and no list is built to be thrown away.

### Prior art

Evaluating only what the answer needs is lazy evaluation; asking a step for its
next match instead of for all of them is the iterator of a database executor:
Goetz Graefe, "Query evaluation techniques for large databases", ACM Computing
Surveys 25(2), 1993, <https://doi.org/10.1145/152610.152611>.

### Where it is

- `Sources/XPath/XPathEvaluator+Path.swift`: `nthMatchingChild`
- `Sources/XDM/Tree.swift`: `nthMatchingChild`
- `Sources/XDM/Scaffold.swift`: `nthMatchingChild`

### Measured

`Benchmarks/README.md`, on a 3.3 MB office document whose stylesheet asks for
`../w:p[4646]` from each of 4,648 paragraphs. Three changes together took the
transformation from 38.5 s to 5.7 s, and were not measured apart: the position
as an index, the walk stopped there, and children read without going through
the protocol. The query is quadratic in any engine, and SaxonC took about
0.2 s for it where this one first took 7.85 s.
