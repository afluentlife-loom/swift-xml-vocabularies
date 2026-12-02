#!/bin/sh
# tools/schematron-oracle.sh — regenerate the CL Schematron ORACLE the
# Swift Schematron target is checked against. Development time only: never
# a build step, and the package never needs SBCL.
#
#   tools/schematron-oracle.sh ENGINE-ROOT [--stages OUT-DIR]
#       runs the engine's own Schematron drivers (test/schematron/driver.lisp,
#       editions.lisp) over the conformance suite and cases-2025 through its
#       cl-xml-vocabularies/schematron, and writes, into
#       Tests/SchematronTests/Resources/:
#         conformance/, cases-2025/      (copied: the suites themselves;
#                                         README-conformance.md has the
#                                         conformance suite's MIT notice)
#         oracle/cases.tsv               one row per (suite, case, schema)
#         oracle/findings.tsv            one row per SVRL finding
#         oracle/editions.tsv            per edition transition, what moved
#       each oracle headed by the engine commit and the SBCL version, so the
#       answers are pinned to the image that produced them
#       (schematron-oracle.lisp says what each column is). With --stages,
#       nothing is copied or committed: the oracle and every stage's output
#       per schema go to OUT-DIR (the inventory's generated stylesheets).
#
# SBCL is the command that starts a cold image able to load the engine
# from ENGINE-ROOT; the default assumes Quicklisp at ~/quicklisp. In a
# cl-xml-vocabularies play worktree NAME, the pinned launcher is
#   SBCL="ENGINE/tools/play-worktree.sh sbcl NAME --dynamic-space-size 3072 --non-interactive"
set -eu
here=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { sed -n '2,29p' "$0"; exit 2; }
engine=$(cd "$1" && pwd)
res="$here/../Tests/SchematronTests/Resources"
out="$res/oracle"; stages=nil
if [ "${2:-}" = --stages ]; then
  [ $# -eq 3 ] || { echo "--stages needs OUT-DIR" >&2; exit 2; }
  mkdir -p "$3"; out=$(cd "$3" && pwd); stages=t
else
  rm -rf "$res/conformance" "$res/cases-2025"
  mkdir -p "$res"
  cp -R "$engine/test/schematron/conformance" "$engine/test/schematron/cases-2025" "$res/"
  cp "$engine/test/schematron/README.md" "$res/README-conformance.md"
fi
mkdir -p "$out"; out=$(cd "$out" && pwd)
: "${SBCL:=sbcl --dynamic-space-size 3072 --non-interactive --load $HOME/quicklisp/setup.lisp}"
commit=$(git -C "$engine" rev-parse --short=8 HEAD)
sources=$(git -C "$engine" log -1 --format=%h -- src/schematron test/schematron)
version=$(sbcl --version)

cd "$engine"
CL_SOURCE_REGISTRY="$engine//:" $SBCL \
  --eval '(asdf:load-system "cl-xml-vocabularies/schematron")' \
  --eval '(asdf:load-system "cl-xml-vocabularies/relaxng")' \
  --load "$engine/test/schematron/driver.lisp" \
  --load "$engine/test/schematron/editions.lisp" \
  --load "$here/schematron-oracle.lisp" \
  --eval "(schematron-oracle:run \"$out/\" :stages $stages)"

for f in cases findings editions; do
  { echo "# engine $commit (src/schematron, test/schematron at $sources), $version"; cat "$out/$f.tsv"; } \
    > "$out/$f.tmp"
  mv "$out/$f.tmp" "$out/$f.tsv"
done
