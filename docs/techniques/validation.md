# Validating with RELAX NG

<a id="derivatives"></a>
## What is left of the pattern

A RELAX NG schema is a pattern. After an element's start tag, the document is
valid if the rest of it matches what is *left* of the pattern, which is its
derivative by that start tag. The validator carries one pattern, takes its
derivative by each start tag, attribute, text and end tag in turn, and never
goes back. An ambiguous schema needs no special treatment: the two
possibilities are a choice inside the one pattern.

When the derivative becomes the pattern that matches nothing, no later node can
help. So the first place where that happens is the first error, and the report
is that node, what was expected of it and the rule of the specification.

### Prior art

Janusz A. Brzozowski, "Derivatives of Regular Expressions", Journal of the ACM
11(4), 1964, <https://doi.org/10.1145/321239.321249>. For RELAX NG, James
Clark, "An algorithm for RELAX NG validation",
<https://relaxng.org/jclark/derivative.html>, which this follows function for
function.

### Where it is

- `Sources/RelaxNG/Derivatives.swift`: `startTagOpenDeriv`, `attDeriv`, `endTagDeriv`
- `Sources/RelaxNG/Validator.swift`: `Validator`
- `Tests/RelaxNGTests/GrowthTests.swift`

### Measured

A document of 270 KB was validated in 32 ms, and one twice as long took 2.0
times that, on an Apple silicon Mac. `GrowthTests` fails above 2.5. Not
compared with another validator for speed; its answers are James Clark's test
suite, 965 checks, beside the engine's recorded ones.

<a id="shared-patterns"></a>
## Equal patterns are one object

Derivatives make patterns, and make the same ones again and again. Every
pattern is made through a function that first looks for an equal one. So
whether two patterns are the same is one comparison of addresses, a choice
between a pattern and itself is that pattern, and the patterns
derived along a long document do not multiply.

### Prior art

Hash-consing: A. P. Ershov, "On programming of arithmetic operations",
Communications of the ACM 1(8), 1958, <https://doi.org/10.1145/368892.368907>;
Jean-Christophe Filliâtre and Sylvain Conchon, "Type-safe modular
hash-consing", ML Workshop 2006, <https://doi.org/10.1145/1159876.1159880>.

### Where it is

- `Sources/RelaxNG/Pattern.swift`: `PatternBuilder`, `intern`

### Measured

Not measured without it. The growth test above is what it has to keep true.
