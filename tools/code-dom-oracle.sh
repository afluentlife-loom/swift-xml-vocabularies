#!/bin/sh
# tools/code-dom-oracle.sh — regenerate the CL code-dom ORACLE the Swift
# CodeDOM reader is checked against. Development time only: never a build
# step, and the package never needs SBCL (README: "swift build must work
# for anyone with only a Swift toolchain").
#
#   tools/code-dom-oracle.sh census ENGINE-ROOT OUT-DIR
#       every .lisp/.asd under ENGINE-ROOT's src/ test/ tools/ and its root
#       .asd, as OUT-DIR/<path>.xml + OUT-DIR/census.tsv — then
#         CODEDOM_ENGINE_ROOT=ENGINE-ROOT CODEDOM_ORACLE=OUT-DIR \
#           swift test --filter CensusDifferentialTests
#   tools/code-dom-oracle.sh sample ENGINE-ROOT
#       the committed sample, Tests/CodeDOMTests/Resources/code-dom-sample:
#       writes the XML of every file under library/ and synthetic/ beside
#       it, and each tree's census.tsv. Both trees are written for the
#       purpose; ENGINE-ROOT only supplies the code-dom reader.
#
# SBCL is the command that starts a cold image able to load the engine
# from ENGINE-ROOT; the default assumes Quicklisp at ~/quicklisp. Set
# SBCL to use another image or launcher.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 2 ] || { sed -n '2,19p' "$0"; exit 2; }
mode=$1
engine=$(cd "$2" && pwd)
: "${SBCL:=sbcl --dynamic-space-size 3072 --non-interactive --load $HOME/quicklisp/setup.lisp}"

case "$mode" in
  census)
    [ $# -eq 3 ] || { echo "census needs OUT-DIR" >&2; exit 2; }
    mkdir -p "$3"; out=$(cd "$3" && pwd)
    run="(code-dom-oracle:run \"$out/\" :root \"$engine/\")" ;;
  sample)
    sample=$(cd "$here/../Tests/CodeDOMTests/Resources/code-dom-sample" && pwd)
    run="(progn (code-dom-oracle:run \"$sample/library/\" :root \"$sample/library/\")
                (code-dom-oracle:run \"$sample/synthetic/\" :root \"$sample/synthetic/\"))" ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac

cd "$engine"
CL_SOURCE_REGISTRY="$engine//:" $SBCL \
  --eval '(asdf:load-system "cl-xml-vocabularies/code-dom")' \
  --load "$here/code-dom-oracle.lisp" \
  --eval "$run"
