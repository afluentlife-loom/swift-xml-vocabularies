#!/bin/sh
# Record the equivalence baseline from a WORKTREE, and run the full
# two-build differential docs/function-space-brief.md §6.1 asks for.
#
#   tools/equivalence.sh record [COMMIT]   # baseline <- COMMIT (default HEAD)
#   tools/equivalence.sh full   [COMMIT]   # + diff the conformance tallies
#
# Why a worktree rather than "run the tests twice": the baseline must
# be the engine BEFORE phase D's first change, and the only honest
# way to have that engine is to build it. The transcript itself is
# produced by Tests/FunctionSpaceTests (EquivalenceTests), so both
# sides run the same corpus through the same code — which is why that
# code may only use API docs/function-space-spec.md §9 keeps.
#
# The recorded file is checked in. Phase D must not re-record it from
# a working build; that is how a golden master stops being evidence.
set -eu

mode=${1:-record}
commit=${2:-HEAD}
root=$(cd "$(dirname "$0")/.." && pwd)
work=${TMPDIR:-/tmp}/function-space-baseline
baseline="$root/Tests/FunctionSpaceTests/Resources/equivalence-baseline.tsv"

echo "== baseline worktree at $commit -> $work"
git -C "$root" worktree remove --force "$work" 2>/dev/null || true
git -C "$root" worktree add --detach "$work" "$commit"

# The Saxon symlinks are NOT in git (`git ls-files Benchmarks/Frameworks`
# is empty), so a fresh worktree has none. Nothing this script runs
# needs Saxon — the transcript is produced by the main package's tests —
# but `swift test` at the root never reaches Benchmarks anyway, so the
# links are only recreated when they exist here, for a `full` run that
# wants to benchmark too.
for link in Sources/CSaxonCHE Sources/SaxonXSLT Frameworks/SaxonCHECore.xcframework; do
    if [ -L "$root/Benchmarks/$link" ]; then
        mkdir -p "$(dirname "$work/Benchmarks/$link")"
        ln -sfn "$(readlink "$root/Benchmarks/$link")" "$work/Benchmarks/$link"
    fi
done

# TWICE, in two processes. Swift seeds Dictionary hashing per process,
# so a case whose answer depends on map key order is perfectly stable
# within a run and different in the next one; the second pass demotes
# any such case to `unstable`, which both sides then skip. One case in
# 3,560 needs this, and without it that case fails for phase D as a
# regression that is really a hash seed.
echo "== recording the transcript in the worktree (twice, for cross-process stability)"
for pass in 1 2; do
    ( cd "$work" && FUNCTION_SPACE_RECORD=1 swift test \
        --filter 'EquivalenceTests/testTheTranscriptMatchesTheRecordedBaseline' ) \
        | grep -E "recorded|demoted" || true
done

worktree_baseline="$work/Tests/FunctionSpaceTests/Resources/equivalence-baseline.tsv"
if [ ! -s "$worktree_baseline" ]; then
    echo "!! the worktree produced no transcript — is FunctionSpaceTests in $commit?" >&2
    exit 1
fi
mkdir -p "$(dirname "$baseline")"
cp "$worktree_baseline" "$baseline"
echo "== baseline recorded: $(grep -vc '^#' "$baseline") cases -> $baseline"

if [ "$mode" = "record" ]; then
    echo "== now run: swift test --filter EquivalenceTests   (in $root)"
    exit 0
fi

# ---- full: the corpora too large to transcribe --------------------
#
# QT3 (3,386 cases through the CL-emitted IR, not through the parser)
# and the W3C XSLT survey (87 MB, not in git) print their tallies as
# part of the suite. Those tallies are the brief's "pass/fail/skip may
# only improve"; diffing them is the only way to see it.
#
# Each suite is run with --filter rather than grepped out of a full
# `swift test`: measured 2026-08-19, a full run does NOT reliably
# carry those printed blocks through a redirection — one run captured
# them, the next did not, while the same tests passed in both. Under
# --filter they arrive every time, and in a minute rather than ten.
echo "== full run: both sides' conformance tallies"
for side in "$work" "$root"; do
    out="${TMPDIR:-/tmp}/tally-$(basename "$side").txt"
    : > "$out"
    for suite in QT3ConformanceTests W3CSuiteTests; do
        ( cd "$side" && swift test --filter "$suite" 2>&1 ) | \
            sed -n '/QT3 (evaluator/,/^=====*$/p;/W3C XSLT 3.0 suite/,/^ *====*$/p' \
            >> "$out" || true
    done
    echo "---- $side"
    cat "$out"
done
echo "== tally difference (baseline -> here)"
diff "${TMPDIR:-/tmp}/tally-$(basename "$work").txt" \
     "${TMPDIR:-/tmp}/tally-$(basename "$root").txt" || true
echo "== read it as the brief does: passed may rise, failed may not."
