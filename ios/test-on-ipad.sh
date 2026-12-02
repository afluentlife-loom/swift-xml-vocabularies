#!/bin/zsh
# ios/test-on-ipad.sh [device|simulator|model|hosted|device-build] [XCODEBUILD-TEST-ARGS...]
# — the package's XCTest suite on iPadOS (cl plan-0238). ios/README.md says
# what to do once first. Arguments after the mode go to the test run, e.g.
# -only-testing:XSLTTests/SceneFrameTests.
#
#   device     a real iPad, connected and in Developer Mode, signed with
#              IPADOS_TEAM (or the DEVELOPMENT_TEAM in ios/local.env); the
#              test bundles HOSTED by ios/TestHost.xcodeproj's empty app,
#              since a device refuses the package scheme's tool-hosted
#              bundles (cl plan-0359)
#   simulator  an iPad simulator, created on first use as "swift-xml-vocabularies
#              iPad" on the newest installed iOS runtime that has iPads
#   model      the simulator run with the source tree out of reach: the bundle
#              is built from a copy of the package whose Tests/ and Sources/
#              are moved away before the run, so a test that reads the tree by
#              #filePath fails here as it would on a device (a simulator test
#              process can read the host's disk; a device cannot)
#   hosted     the simulator run through ios/TestHost.xcodeproj, as device
#              mode builds it: the same tests by name as simulator mode
#   device-build  device mode's build for any iPad, signing off: no device,
#              no team, nothing signed or installed (cl plan-0359)
#
# The result bundle and the log go to .build/ios/ (MODE.xcresult, MODE.log).
# The exit status is xcodebuild's. Nothing is downloaded: packages resolve
# from Package.resolved and SwiftPM's cache; a missing simulator runtime is
# reported, not fetched. Corpora that skip unless an environment variable
# names them are passed to the test process with xcodebuild's TEST_RUNNER_
# prefix, e.g. TEST_RUNNER_QT3_OUTCOMES=/tmp/{}.tsv (the simulator only: a
# device cannot write a host path).
#
# Every test has a time limit (cl plan-0387): IPAD_TEST_ALLOWANCE seconds
# (default 600; the longest test on the iPad took 114 s), or what the test
# sets as its own executionTimeAllowance, up to IPAD_TEST_MAXIMUM (default
# 3600). A test past its limit is ended and the run goes on with the next
# one in a new test process: a hung test held the iPad ~22 hours at
# decision 521. xcodebuild rounds each limit up to a whole minute.
set -u
cd "$(dirname "$0")/.."
ROOT=$PWD
MODE=${1:-device}
(( $# )) && shift
OUT=$ROOT/.build/ios
mkdir -p "$OUT"
SCHEME=swift-xml-vocabularies-Package
# the host app and the package's ten test targets, hosted by it (ios/README.md)
HOSTED=(-project "$ROOT/ios/TestHost.xcodeproj" -scheme TestHost)
RESOLVE=(-disableAutomaticPackageResolution -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile)
TIMEOUTS=(-test-timeouts-enabled YES
          -default-test-execution-time-allowance ${IPAD_TEST_ALLOWANCE:-600}
          -maximum-test-execution-time-allowance ${IPAD_TEST_MAXIMUM:-3600})

simulator_id() {
    local name="swift-xml-vocabularies iPad"
    local id=$(xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == name and d.get("isAvailable"): print(d["udid"]); sys.exit()' "$name")
    if [[ -z $id ]]; then
        # the newest iOS runtime that lists an iPad Pro among its device types
        local pick=($(xcrun simctl list runtimes -j | /usr/bin/python3 -I -c '
import json, sys
best = None
for r in json.load(sys.stdin)["runtimes"]:
    if r["platform"] != "iOS" or not r.get("isAvailable"): continue
    pads = [d["identifier"] for d in r.get("supportedDeviceTypes", []) if d["name"].startswith("iPad Pro")]
    if pads and (best is None or [int(x) for x in r["version"].split(".")] > best[0]):
        best = ([int(x) for x in r["version"].split(".")], r["identifier"], pads[0])
if best: print(best[1], best[2])'))
        if (( ${#pick} != 2 )); then
            print -u2 "no installed iOS simulator runtime has an iPad: install one in Xcode > Settings > Components"
            exit 2
        fi
        id=$(xcrun simctl create "$name" "${pick[2]}" "${pick[1]}") || exit 2
    fi
    print $id
}

case $MODE in
device)
    [[ -f $ROOT/ios/local.env ]] && source "$ROOT/ios/local.env"
    TEAM=${IPADOS_TEAM:-${DEVELOPMENT_TEAM:-}}
    if [[ -z $TEAM ]]; then
        print -u2 "no signing team: set IPADOS_TEAM, or DEVELOPMENT_TEAM in ios/local.env (ios/README.md, step 2)"
        exit 2
    fi
    # the first connected iPad, unless IPAD_ID names one
    ID=${IPAD_ID:-$(xcrun xctrace list devices 2>/dev/null | sed -n '/== Devices ==/,/== Devices Offline ==/p' \
                      | grep -i 'ipad' | grep -v Simulator | head -1 | sed -E 's/.*\(([0-9A-Fa-f-]+)\)$/\1/')}
    if [[ -z $ID ]]; then
        print -u2 "no iPad connected (xcrun xctrace list devices): connect it, unlock it, trust this Mac"
        exit 2
    fi
    DEST="platform=iOS,id=$ID"
    xcodebuild test $HOSTED -destination "$DEST" $RESOLVE $TIMEOUTS \
        -allowProvisioningUpdates DEVELOPMENT_TEAM=$TEAM CODE_SIGN_STYLE=Automatic \
        ${TEST_HOST_BUNDLE_PREFIX:+TEST_HOST_BUNDLE_PREFIX=$TEST_HOST_BUNDLE_PREFIX} \
        -derivedDataPath "$OUT/dd-device" -resultBundlePath "$OUT/device-$(date +%Y%m%d-%H%M%S).xcresult" "$@" \
        2>&1 | tee "$OUT/device.log"
    exit ${pipestatus[1]}
    ;;
simulator)
    ID=$(simulator_id) || exit 2
    rm -rf "$OUT/simulator.xcresult"
    START=$SECONDS
    xcodebuild build-for-testing -scheme $SCHEME -destination "platform=iOS Simulator,id=$ID" $RESOLVE \
        -derivedDataPath "$OUT/dd-simulator" > "$OUT/simulator-build.log" 2>&1 \
        || { tail -20 "$OUT/simulator-build.log"; exit 1; }
    print "simulator: built for testing in $((SECONDS - START)) s"
    START=$SECONDS
    xcodebuild test-without-building -xctestrun "$OUT"/dd-simulator/Build/Products/*.xctestrun \
        -destination "platform=iOS Simulator,id=$ID" -resultBundlePath "$OUT/simulator.xcresult" $TIMEOUTS "$@" \
        2>&1 | tee "$OUT/simulator.log"
    STATUS=${pipestatus[1]}
    print "simulator: tested in $((SECONDS - START)) s"
    exit $STATUS
    ;;
model)
    ID=$(simulator_id) || exit 2
    COPY=$OUT/model-package
    # cold every time: an incremental build can leave a test bundle's
    # embedded resource bundle stale when a resource is added
    rm -rf "$COPY" "$OUT/model.xcresult" "$OUT/model-moved" "$OUT/dd-model"
    mkdir -p "$COPY"
    # the package without its build directory; the copy is what #filePath names
    rsync -a --exclude .build --exclude .git --exclude .swiftpm "$ROOT/" "$COPY/"
    START=$SECONDS
    (cd "$COPY" && xcodebuild build-for-testing -scheme $SCHEME -destination "platform=iOS Simulator,id=$ID" \
        $RESOLVE -derivedDataPath "$OUT/dd-model") > "$OUT/model-build.log" 2>&1 \
        || { tail -20 "$OUT/model-build.log"; exit 1; }
    print "model: built for testing in $((SECONDS - START)) s"
    mkdir -p "$OUT/model-moved"
    mv "$COPY/Tests" "$COPY/Sources" "$COPY/tools" "$OUT/model-moved/"
    xcodebuild test-without-building -xctestrun "$OUT"/dd-model/Build/Products/*.xctestrun \
        -destination "platform=iOS Simulator,id=$ID" -resultBundlePath "$OUT/model.xcresult" $TIMEOUTS "$@" \
        2>&1 | tee "$OUT/model.log"
    exit ${pipestatus[1]}
    ;;
hosted)
    ID=$(simulator_id) || exit 2
    rm -rf "$OUT/hosted.xcresult"
    START=$SECONDS
    xcodebuild build-for-testing $HOSTED -destination "platform=iOS Simulator,id=$ID" $RESOLVE \
        -derivedDataPath "$OUT/dd-hosted" > "$OUT/hosted-build.log" 2>&1 \
        || { tail -20 "$OUT/hosted-build.log"; exit 1; }
    print "hosted: built for testing in $((SECONDS - START)) s"
    START=$SECONDS
    # without diagnostics: collecting them from the simulator after an app-hosted
    # run waited 600 s and timed out, twice in two runs (cl plan-0359)
    xcodebuild test-without-building -xctestrun "$OUT"/dd-hosted/Build/Products/*.xctestrun \
        -destination "platform=iOS Simulator,id=$ID" -resultBundlePath "$OUT/hosted.xcresult" \
        -collect-test-diagnostics never $TIMEOUTS "$@" \
        2>&1 | tee "$OUT/hosted.log"
    STATUS=${pipestatus[1]}
    print "hosted: tested in $((SECONDS - START)) s"
    exit $STATUS
    ;;
device-build)
    rm -rf "$OUT/dd-device-build"
    xcodebuild build-for-testing $HOSTED -destination generic/platform=iOS $RESOLVE CODE_SIGNING_ALLOWED=NO \
        -derivedDataPath "$OUT/dd-device-build" "$@" > "$OUT/device-build.log" 2>&1
    STATUS=$?
    grep -E '^\*\* .* \*\*$' "$OUT/device-build.log"
    exit $STATUS
    ;;
*)
    print -u2 "usage: ios/test-on-ipad.sh [device|simulator|model|hosted|device-build]"
    exit 2
    ;;
esac
