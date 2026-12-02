#!/bin/sh
# tools/swift-dom-oracle.sh — regenerate the CL swift-dom ORACLE the Swift
# SwiftSyntaxEditor is checked against: what the CL editor (the reference,
# cl-xml-vocabularies/swift-dom) does over the committed edit script.
# Development time only: never a build step, and the package never needs
# SBCL.
#
#   tools/swift-dom-oracle.sh ENGINE-ROOT
#       builds swift-syntax-xml (the CL side reads Swift through it), then
#       runs Tests/SwiftSyntaxDOMTests/Resources/swift-dom-sample/script.xml
#       and writes expected.xml beside it. Then
#         swift test --filter SwiftSyntaxDOMTests
#
# SBCL is the command that starts a cold image able to load the engine
# from ENGINE-ROOT; the default assumes Quicklisp at ~/quicklisp.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 1 ] || { sed -n '2,15p' "$0"; exit 2; }
engine=$(cd "$1" && pwd)
: "${SBCL:=sbcl --dynamic-space-size 3072 --non-interactive --load $HOME/quicklisp/setup.lisp}"
sample=$(cd "$here/../Tests/SwiftSyntaxDOMTests/Resources/swift-dom-sample" && pwd)

(cd "$here/.." && swift build --product swift-syntax-xml >&2)
SWIFT_SYNTAX_XML="$(cd "$here/.." && swift build --show-bin-path)/swift-syntax-xml"
export SWIFT_SYNTAX_XML

cd "$engine"
CL_SOURCE_REGISTRY="$engine//:" $SBCL \
  --eval '(asdf:load-system "cl-xml-vocabularies/swift-dom")' \
  --load "$here/swift-dom-oracle.lisp" \
  --eval "(swift-dom-oracle:run \"$sample/\")"
