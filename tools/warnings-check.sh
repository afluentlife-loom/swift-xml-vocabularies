#!/bin/zsh
# tools/warnings-check.sh [macos|ios] — the package's Sources AND Tests at ZERO
# compiler warnings, strict concurrency included (cl plan-0243; the tests since
# cl plan-0301). Builds every target, the test targets too, COLD, into a
# scratch directory of its own that is removed afterwards, and fails naming
# each warning whose file is under Sources/ or Tests/. swift-syntax's and
# Heddle's own warnings are not counted.
#
#   macos  swift build --build-tests (the default)
#   ios    xcodebuild build-for-testing for the generic iOS simulator (no
#          device needed)
#
# COLD, deliberately: an incremental build compiles only what changed, so a
# warning in a file that is up to date is never printed and the count reads
# zero. Offline: packages resolve from Package.resolved and SwiftPM's cache.
#
# Why a script and not warnings-as-errors in Package.swift: unsafeFlags are
# refused when the package is a dependency (the reason strict concurrency is
# an upcoming feature there), and treatAllWarnings(as:) needs
# swift-tools-version 6.2, whose default language mode is Swift 6 — a change of
# language, not a check.
#
# Exit 0: no warning. 1: warnings, each printed as FILE:LINE:COL: warning: TEXT.
# 2: the build failed, so nothing was counted.
set -u
cd "$(dirname "$0")/.."
ROOT=$PWD
MODE=${1:-macos}
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/warnings-check.XXXXXX")
trap 'rm -rf "$SCRATCH"' EXIT
LOG=$SCRATCH/build.log

case $MODE in
macos)
    swift build --build-tests --disable-automatic-resolution --scratch-path "$SCRATCH/build" > "$LOG" 2>&1
    ;;
ios)
    xcodebuild build-for-testing -scheme swift-xml-vocabularies-Package -destination 'generic/platform=iOS Simulator' \
        -disableAutomaticPackageResolution -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile \
        -derivedDataPath "$SCRATCH/dd" > "$LOG" 2>&1
    ;;
*)
    print -u2 "usage: tools/warnings-check.sh [macos|ios]"
    exit 2
    ;;
esac
STATUS=$?
if (( STATUS != 0 )); then
    tail -20 "$LOG"
    print -u2 "warnings-check ($MODE): the build failed (exit $STATUS); nothing counted"
    exit 2
fi

# colour and the documentation link stripped; one line per distinct
# file:line:col and text (two architectures print a warning twice)
ESC=$(printf '\033')
WARNINGS=$(sed -e "s/${ESC}\\[[0-9;]*m//g" -e "s/${ESC}]8;;[^${ESC}]*${ESC}\\\\//g" "$LOG" \
    | grep -aE "^$ROOT/(Sources|Tests)/[^:]*:[0-9]*:[0-9]*: warning: " \
    | sed -e "s|^$ROOT/||" -e 's/ \[#[^]]*\]$//' \
    | sort -u)
if [[ -n $WARNINGS ]]; then
    print -r -- "$WARNINGS"
    print -u2 "warnings-check ($MODE): $(print -r -- "$WARNINGS" | wc -l | tr -d ' ') warning(s) in Sources/ and Tests/"
    exit 1
fi
print "warnings-check ($MODE): 0 warnings in Sources/ and Tests/"
