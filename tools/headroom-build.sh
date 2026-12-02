#!/bin/zsh
# tools/headroom-build.sh [macos|ios|all] [VERSION] — the availability-headroom
# guard: build every target of the package against a deployment target BELOW
# the declared floor, and fail on any error, naming the offending API by file
# and line.
#
# WHY. The declared floor (.macOS(.v13) / .iOS(.v16) in Package.swift) was the
# first commit's choice, not a measured need; the compiler already enforces it
# from above (an API newer than the floor without #available is an error). It
# says nothing about how far BELOW the floor the code would still build, so a
# use of an API from exactly the floor's release (Swift Regex, Duration,
# URL(filePath:) — all macOS 13) goes in silently and the floor becomes a real
# coupling by accident. This guard keeps the headroom measured.
#
# HOW. Never by editing the real Package.swift. Each run writes an OVERLAY
# package under .build/headroom/<platform>-<version>/: a copy of the real
# manifest with only its platforms lowered, beside symlinks to the same
# Sources and Tests. Remote dependencies are pointed at the root build's
# checkouts (.build/checkouts, so the guard works offline and on the root's
# pins); a dependency whose own declared floor sits above the guard's target
# would be refused by SwiftPM before a line is compiled, so it is overlaid the
# same way (OVERLAID_DEPENDENCIES): the measurement is of SOURCE, never of a
# declaration. Run after a root `swift build` (it needs the checkouts). Each
# overlay keeps its own scratch directory, so a rerun is incremental.
#
# Usage:
#   tools/headroom-build.sh            both platforms at the guard's targets
#   tools/headroom-build.sh macos 11   one platform at another version (to
#                                      measure; exit status says if it builds)
# Exit 0 when every build is clean, 1 otherwise.
set -e
autoload -Uz is-at-least
cd "$(dirname "$0")/.."
ROOT=$PWD

# THE GUARD'S TARGETS — the one place they live. Measured 2026-10-22 (Swift
# 6.4, MacOSX27.0 / iPhoneOS27.1 SDKs) as the lowest each platform builds at
# today; what blocks the next one down is beside it. Lowering a value is the
# claim "and still builds"; raising one is a decision to spend headroom.
HEADROOM_MACOS=12       # next down (11): the SDK — its MinimumDeploymentTarget is 12.0
HEADROOM_IOS=15         # next down (14): the SDK — its MinimumDeploymentTarget is 15.0
# Under those, with an older Xcode: swift-syntax declares 10.15 / 13, so
# SwiftSyntaxDOM stops there whatever the sources say.

# Dependencies whose declared floor (13 / 16) is above the targets. Their
# sources are measured with ours; the declaration itself is a finding for the
# report, not something this guard can lower for a consumer.
OVERLAID_DEPENDENCIES=(swift-heddle)

# Build flags the overlay needs, each with its reason.
#   -DHEDDLE_PTHREAD_LOCK  heddle's Lock is OSAllocatedUnfairLock on Apple
#                          platforms (macOS 13 / iOS 16, Sources/Heddle/
#                          Lock.swift); this is heddle's own documented switch
#                          to its pthread Lock, the one Linux runs. Without it
#                          the headroom is ZERO, on that one type.
OVERLAY_FLAGS=(-Xswiftc -DHEDDLE_PTHREAD_LOCK)

JOBS=${HEADROOM_JOBS:-4}

# 10.15 -> v10_15, 13 -> v13
spelling() { print -r -- "v${1//./_}"; }

# overlay SRC DEST MACOS IOS [deps]: DEST becomes SRC with its platforms
# lowered; with "deps", its remote dependencies rewritten too (the root only).
overlay() {
  local src=$1 dest=$2 macos=$3 ios=$4 f
  mkdir -p $dest
  for f in $src/*(N); do
    [[ ${f:t} == Package.swift || ${f:t} == Package.resolved ]] && continue
    ln -sfn $f $dest/${f:t}
  done
  sed -E -e "s/\.macOS\(\.v[0-9_]+\)/.macOS(.$(spelling $macos))/" \
         -e "s/\.iOS\(\.v[0-9_]+\)/.iOS(.$(spelling $ios))/" \
         $src/Package.swift > $dest/Package.swift.new
  # Every remote dependency -> a path: an overlaid copy, or the root checkout.
  local dep checkout
  [[ $5 == deps ]] && for checkout in $ROOT/.build/checkouts/*(N/); do
    dep=${checkout:t}
    if (( ${OVERLAID_DEPENDENCIES[(Ie)$dep]} )); then
      overlay $checkout $dest/deps/$dep $macos $ios
      checkout=$dest/deps/$dep
    fi
    # .package(url: ".../DEP(.git)", REQUIREMENT), over lines, one nested ().
    DEP=$dep CHECKOUT=$checkout perl -0 -pi -e \
      's#\.package\(\s*url:\s*"[^"]*/\Q$ENV{DEP}\E(?:\.git)?"\s*,(?:[^()]|\([^()]*\))*\)#.package(path: "$ENV{CHECKOUT}")#g' \
      $dest/Package.swift.new
  done
  # Only rewrite on a change, so an unchanged overlay stays incremental.
  if cmp -s $dest/Package.swift.new $dest/Package.swift; then rm $dest/Package.swift.new
  else mv $dest/Package.swift.new $dest/Package.swift; fi
}

# build PLATFORM VERSION: 0 when clean; prints the errors by file and line.
build() {
  local platform=$1 version=$2 dir=$ROOT/.build/headroom/$1-$2 log
  local -a flags
  case $platform in
    macos) overlay $ROOT $dir $version $HEADROOM_IOS deps ;;
    ios)   overlay $ROOT $dir $HEADROOM_MACOS $version deps
           flags=(--triple arm64-apple-ios$version --sdk "$(xcrun --sdk iphoneos --show-sdk-path)") ;;
    *) echo "unknown platform: $platform (macos | ios)" >&2; return 2 ;;
  esac
  # Below the SDK's own minimum the build system CLAMPS to it without a
  # word (measured: "10.14" compiled every module at macos12.0 and reported
  # success), so a lower request would be a false green. Refused instead.
  local sdk=$(xcrun --sdk ${${platform:#ios}:+macosx}${${platform:#macos}:+iphoneos} --show-sdk-path)
  local key=${${platform:#ios}:+macosx}${${platform:#macos}:+iphoneos}
  local minimum=$(plutil -extract SupportedTargets.$key.MinimumDeploymentTarget raw $sdk/SDKSettings.json)
  if ! is-at-least $minimum $version; then
    echo "headroom $platform $version: REFUSED — below the SDK's minimum deployment target $minimum (${sdk:t}); the build would silently use $minimum"
    return 1
  fi
  log=$dir/build.log
  local st=0
  swift build -j $JOBS --package-path $dir --scratch-path $dir/.build \
      $OVERLAY_FLAGS $flags > $log 2>&1 || st=$?
  if (( st == 0 )); then
    echo "headroom $platform $version: builds"
    return 0
  fi
  echo "headroom $platform $version: FAILS (log: ${log#$ROOT/})"
  # The errors by file and line, deduplicated, with the overlay's paths read
  # back as the package's own and a dependency's as DEP:path. A failure with
  # no located error (a manifest or resolution refusal) shows its first lines.
  local located=$(sed -E $'s/\x1b\\[[0-9;]*m//g' $log \
      | sed -E -e "s#$dir/deps/([^/]+)/#\\1:#g" -e "s#$ROOT/\\.build/checkouts/([^/]+)/#\\1:#g" \
               -e "s#$dir/##g" -e "s#$ROOT/##g" \
      | grep -E '^[^ ]+:[0-9]+:[0-9]+: error:' | sort -u)
  if [[ -n $located ]]; then print -r -- "$located" | sed 's/^/  /'
  else grep -E 'error' $log | head -5 | cut -c1-240 | sed 's/^/  /'; fi
  return 1
}

if [[ ! -d $ROOT/.build/checkouts ]]; then
  echo "headroom: no .build/checkouts — run swift build in the package first" >&2
  exit 2
fi

fail=0
case ${1:-all} in
  all)   build macos $HEADROOM_MACOS || fail=1
         build ios $HEADROOM_IOS || fail=1 ;;
  macos) build macos ${2:-$HEADROOM_MACOS} || fail=1 ;;
  ios)   build ios ${2:-$HEADROOM_IOS} || fail=1 ;;
  *) echo "usage: tools/headroom-build.sh [macos|ios|all] [VERSION]" >&2; exit 2 ;;
esac
exit $fail
