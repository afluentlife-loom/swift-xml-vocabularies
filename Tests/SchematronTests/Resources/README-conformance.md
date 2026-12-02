# Schematron conformance suite

`conformance/` holds the testcase files (`src/main/resources/tests/{core,svrl}`,
50 files) of David Maus's Schematron conformance suite,
`https://github.com/schematron/schematron-conformance`, at commit
`1d73a16524814e934eb76a18ee5c47b2c1727d11` (2023-08-02), retrieved 2026-09-30.
The repository has no LICENSE file or copyright line; its `pom.xml` declares
the MIT License (`https://opensource.org/licenses/MIT`, distribution `repo`),
developer `dmaus` (David Maus). The MIT permission notice, with the author the
pom names:

> Copyright (c) David Maus
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in
> all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

`driver.lisp` runs it against `cl-xml-vocabularies/schematron`: the gate suite
`schematron-conformance`. Its `*contradictions*` and `*defects*` name the two
cases reported apart, and why.
