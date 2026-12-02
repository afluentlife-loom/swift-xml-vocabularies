#!/bin/sh
# tools/coupling-check.sh [ROOT] — the source-level half of the headroom guard
# (tools/headroom-build.sh is the compiler half): the imports and API names
# that would couple a LIBRARY target to one OS release or to a UI framework,
# which no deployment-target build can see. A framework import compiles at
# any target the framework exists for (Combine from 10.15, AppKit always);
# the coupling is to the platform, not the release.
#
# Scans ROOT/Sources (default: this package), every .swift file, EXCEPT
#   *.generated.swift and Sources/XDMGenerated/  emitter output: the
#                       generator (tools/emit-swift.lisp in cl-xml-vocabularies)
#                       is where a coupling would be written, and fixed
#   Tests/, Benchmarks/ not library targets
# Comment lines (first non-blank characters //) are skipped: the doc that
# says "no SwiftUI here" must not trip the check that keeps it true.
#
# Prints each hit as FILE:LINE: RULE: text, and exits 1 on any hit that the
# allowlist (tools/coupling-allowlist.tsv) does not name. POSIX sh and ERE
# only: XDMTests runs it, on Linux as on macOS.
set -e
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
ALLOW="$(cd "$(dirname "$0")" && pwd)/coupling-allowlist.tsv"

# THE RULES — name<TAB>ERE<TAB>why. One per coupling.
RULES='import-Observation	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?Observation([.[:space:]]|$)	Observation: macOS 14 / iOS 17
import-Synchronization	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?Synchronization([.[:space:]]|$)	Synchronization (Mutex, Atomic): macOS 15 / iOS 18
import-RegexBuilder	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?RegexBuilder([.[:space:]]|$)	RegexBuilder: macOS 13 / iOS 16
import-SwiftUI	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?SwiftUI([.[:space:]]|$)	a UI framework
import-AppKit	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?AppKit([.[:space:]]|$)	a UI framework, macOS only
import-UIKit	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?UIKit([.[:space:]]|$)	a UI framework, iOS only
import-Combine	^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+([a-z]+[[:space:]]+)?Combine([.[:space:]]|$)	Apple-only; absent from swift-corelibs (Linux)
regex-literal	#/	a Swift Regex literal: macOS 13 / iOS 16, and the Swift 5.7 parser
regex-type	(^|[^A-Za-z0-9_.])Regex[[:space:]]*[<(]	Swift Regex (the package matches through Heddle and NSRegularExpression)
observable	@Observable([^A-Za-z0-9_]|$)	the Observation macro: macOS 14 / iOS 17'

hits=$(mktemp)
trap 'rm -f "$hits"' EXIT

files=$(cd "$ROOT" && find Sources -name '*.swift' ! -name '*.generated.swift' \
          ! -path 'Sources/XDMGenerated/*' | LC_ALL=C sort)

printf '%s\n' "$RULES" | while IFS='	' read -r name ere why; do
  [ -n "$files" ] || break
  (cd "$ROOT" && printf '%s\n' "$files" | xargs grep -nHE -- "$ere" \
     | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' \
     | sed "s#^\([^:]*\):\([0-9]*\):#\1:\2: $name: #") >> "$hits" || true
done

# The allowlist: FILE<TAB>RULE<TAB>reason — a whole file for one rule.
fail=0
while IFS= read -r hit; do
  f=${hit%%:*}; rest=${hit#*: }; rule=${rest%%:*}
  if [ -f "$ALLOW" ] && grep -v '^#' "$ALLOW" | grep -qF "$f	$rule	"; then
    echo "allowed: $hit"
  else
    echo "$hit"; fail=1
  fi
done < "$hits"

count=$(printf '%s\n' "$files" | grep -c . || true)
if [ $fail -eq 0 ]; then
  echo "coupling-check: $count library files, clean"
else
  echo "coupling-check: FAILS — see the rules in tools/coupling-check.sh, or name the file in tools/coupling-allowlist.tsv with a reason"
fi
exit $fail
