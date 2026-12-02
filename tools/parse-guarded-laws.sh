#!/bin/sh
# Syntax-check the laws that live behind `#if FUNCTION_SPACE`.
#
# Those files reference types phase D has not written yet, so the
# test target never compiles them and nothing notices if one stops
# being valid Swift (finding B-1). `swiftc -parse` type-checks nothing
# and therefore does not need the types to exist — it only answers
# "is this still a Swift file", which is the half of the question that
# can be answered before D builds.
#
# It is NOT a substitute for compiling them: phase D runs
#   swift test -Xswiftc -DFUNCTION_SPACE
# and should expect mechanical type errors that this cannot see.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
status=0
for file in "$root"/Tests/FunctionSpaceTests/*.swift; do
    # A real directive, not the string in a doc comment.
    grep -qE '^[[:space:]]*#if FUNCTION_SPACE' "$file" || continue
    printf '%-30s ' "$(basename "$file")"
    if swiftc -parse -DFUNCTION_SPACE "$file" 2>/tmp/parse-guarded.err; then
        echo "parses"
    else
        echo "PARSE ERRORS:"
        grep "error:" /tmp/parse-guarded.err | sed 's/^/    /'
        status=1
    fi
done
exit $status
