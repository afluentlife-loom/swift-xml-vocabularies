#!/bin/sh
# tools/relaxng-oracle.sh — regenerate the CL RELAX NG ORACLE the Swift
# RelaxNG target is checked against. Development time only: never a build
# step, and the package never needs SBCL.
#
#   tools/relaxng-oracle.sh ENGINE-ROOT
#       runs ENGINE-ROOT's test/relaxng/spectest.xml and compacttest.xml
#       through its cl-xml-vocabularies/relaxng and writes, into
#       Tests/RelaxNGTests/Resources/:
#         spectest.xml, compacttest.xml   (copied: the suites themselves,
#                                          BSD, with COPYING.jing-trang)
#         spectest-oracle.tsv             one row per check (relaxng-oracle.lisp)
#         compacttest-oracle.tsv          one row per case
#       each oracle headed by the engine commit and the SBCL version, so the
#       verdicts are pinned to the image that produced them.
#
# SBCL is the command that starts a cold image able to load the engine from
# ENGINE-ROOT; the default assumes Quicklisp at ~/quicklisp.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 1 ] || { sed -n '2,17p' "$0"; exit 2; }
engine=$(cd "$1" && pwd)
res="$here/../Tests/RelaxNGTests/Resources"
mkdir -p "$res"; res=$(cd "$res" && pwd)
: "${SBCL:=sbcl --dynamic-space-size 3072 --non-interactive --load $HOME/quicklisp/setup.lisp}"

cp "$engine/test/relaxng/spectest.xml" "$engine/test/relaxng/compacttest.xml" \
   "$engine/test/relaxng/COPYING.jing-trang" "$res/"
commit=$(git -C "$engine" rev-parse --short=8 HEAD)
version=$(sbcl --version)

cd "$engine"
CL_SOURCE_REGISTRY="$engine//:" $SBCL \
  --eval '(asdf:load-system "cl-xml-vocabularies/relaxng")' \
  --load test/relaxng/driver.lisp \
  --load test/relaxng/compact-driver.lisp \
  --load "$here/relaxng-oracle.lisp" \
  --eval "(relaxng-oracle:spectest \"$res/spectest.xml\" \"$res/spectest-oracle.tmp\")" \
  --eval "(relaxng-oracle:compacttest \"$res/compacttest.xml\" \"$res/compacttest-oracle.tmp\")"

for f in spectest compacttest; do
  { echo "# engine $commit, $version"; cat "$res/$f-oracle.tmp"; } > "$res/$f-oracle.tsv"
  rm "$res/$f-oracle.tmp"
done
