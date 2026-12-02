#!/bin/sh
# tools/xslt30-survey.sh — the W3C XSLT 3.0 survey, to a WHOLE record.
#
#   tools/xslt30-survey.sh OUTCOMES [STALL_SECONDS]
#
# Runs W3CSuiteTests.testSurveyAgainstTheOracle with DUMP_OUTCOMES=OUTCOMES
# and SURVEY_RESUME=1 until the record ends with its END line: a process
# that traps, overflows its stack or is killed inside a case leaves a BEGIN
# with no OUTCOME, and the next pass records that case as `aborted` and
# carries on from the one after it (OutcomeDump). A pass whose record has
# not grown for STALL_SECONDS (default 300) is a hang, and is killed.
# The survey asserts one row per case at the end (plan-0028 H1).
#
# The bundle is run by xctest directly, not by `swift test`: swift-package
# relays the test's stdout through a pipe, which lost three 8 KB windows of
# the 2026-10-17 dump. Build first (swift build --build-tests). The
# summary of each pass goes to OUTCOMES.log, its stderr to OUTCOMES.err.
#
# SURVEY_CONFIG=release runs the release bundle, about four times faster;
# build it with
#   swift build -c release --build-tests -Xswiftc -enable-testing
# (the survey imports the targets @testable).
set -eu
out=${1:?usage: xslt30-survey.sh OUTCOMES [STALL_SECONDS]}
stall=${2:-300}
cd "$(dirname "$0")/.."
# The bundle: XSLTTests.xctest where the toolchain builds one per test
# target, else the package's one bundle, PACKAGE-NAMEPackageTests.xctest,
# which Swift 6.2 builds (plan-0068 F2; plan-0071 S3). The filter below
# names the test by its module, so it is the same in either.
bin="$(swift build -c "${SURVEY_CONFIG:-debug}" --show-bin-path)"
package=$(sed -n 's/^ *name: "\([^"]*\)",$/\1/p' Package.swift | head -1)
bundle=""
for b in "$bin/XSLTTests.xctest" "$bin/${package}PackageTests.xctest"; do
  [ -d "$b" ] && { bundle=$b; break; }
done
[ -n "$bundle" ] || { echo "no XSLTTests.xctest or ${package}PackageTests.xctest in $bin: swift build --build-tests first" >&2; exit 2; }
echo "bundle $bundle"
passes=0
while ! tail -1 "$out" 2>/dev/null | grep -q '^END '; do
  passes=$((passes + 1))
  [ "$passes" -le 50 ] || { echo "50 passes and no END: giving up" >&2; exit 1; }
  DUMP_OUTCOMES="$out" SURVEY_RESUME=1 xcrun xctest \
    -XCTest XSLTTests.W3CSuiteTests/testSurveyAgainstTheOracle "$bundle" \
    >> "$out.log" 2>> "$out.err" &
  pid=$!
  last=""; quiet=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep 10
    now=$(wc -c < "$out" 2>/dev/null || echo 0)
    if [ "$now" = "$last" ]; then quiet=$((quiet + 10)); else quiet=0; last=$now; fi
    if [ "$quiet" -ge "$stall" ]; then
      echo "pass $passes: no progress for ${stall}s in $(tail -1 "$out") — killing" >&2
      kill -9 "$pid" 2>/dev/null || true
    fi
  done
  status=0; wait "$pid" || status=$?
  echo "pass $passes exited $status; $(grep -c '^OUTCOME ' "$out") rows"
done
# xctest writes its verdicts to stderr
grep -a -E "Test Case .*testSurveyAgainstTheOracle\]' (passed|failed)" "$out.err" | tail -1
grep -a -E 'error: .*W3CSuiteTests' "$out.err" | tail -5 || true
