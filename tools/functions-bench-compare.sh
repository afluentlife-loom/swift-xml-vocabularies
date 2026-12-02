#!/bin/sh
# Compare two MODE=functions runs, applying the protocol's rule:
# a difference smaller than the wider of the two spreads is NO CHANGE.
#
#   cd Benchmarks && MODE=functions swift run -c release oracle | tee before.txt
#   ... phase D's change ...
#   cd Benchmarks && MODE=functions swift run -c release oracle | tee after.txt
#   tools/functions-bench-compare.sh before.txt after.txt
#
# Reads the RESULT lines: label, median ms, min ms, max ms, samples.
set -eu
before=${1:?usage: functions-bench-compare.sh BEFORE.txt AFTER.txt}
after=${2:?usage: functions-bench-compare.sh BEFORE.txt AFTER.txt}

awk -F'\t' '
FNR==NR {
    if ($1 == "RESULT") { bmed[$2] = $3; blo[$2] = $4; bhi[$2] = $5; bn[$2] = $6 }
    next
}
$1 == "RESULT" {
    label = $2
    if (!(label in bmed)) { printf "  %-46s   (new workload)\n", label; next }
    delta = $3 - bmed[label]
    pct = bmed[label] > 0 ? delta * 100 / bmed[label] : 0
    # The rule: the noise floor is the wider half-range of the two runs.
    bspread = (bhi[label] - blo[label]) / 2
    aspread = ($5 - $4) / 2
    floor = bspread > aspread ? bspread : aspread
    verdict = (delta < 0 ? -delta : delta) <= floor ? "no change (inside spread)" \
              : (delta < 0 ? "FASTER" : "SLOWER")
    printf "  %-46s %8.3f -> %8.3f ms  %+6.1f%%   %s\n", label, bmed[label], $3, pct, verdict
}
END { print "" }
' "$before" "$after"
