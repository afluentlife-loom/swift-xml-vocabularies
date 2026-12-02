#!/bin/sh
# plan-0011: libXPathJNI.so and every library it needs that Android does
# not provide, stripped, into DEST (an app's jniLibs/arm64-v8a).
set -eu
. $HOME/play/swift-android/env.sh
DEST=$1
SO=${2:-$HOME/play/swift-android/swift/Android/.build/out/Products/Release-android-aarch64/libXPathJNI.so}
BIN=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin
SDKLIB=$HOME/Library/org.swift.swiftpm/swift-sdks/swift-6.4.1-RELEASE_android.artifactbundle/swift-android/swift-resources/usr/lib/swift-aarch64/android
NDKLIB=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/sysroot/usr/lib/aarch64-linux-android
rm -rf "$DEST"; mkdir -p "$DEST"
todo="$SO"; done_=""
while [ -n "$todo" ]; do
  set -- $todo; f=$1; shift; todo="$*"
  b=$(basename "$f")
  case " $done_ " in *" $b "*) continue;; esac
  done_="$done_ $b"
  "$BIN/llvm-strip" -o "$DEST/$b" "$f"
  for n in $("$BIN/llvm-readelf" -d "$f" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p'); do
    if [ -f "$SDKLIB/$n" ]; then todo="$todo $SDKLIB/$n"
    elif [ -f "$NDKLIB/$n" ]; then todo="$todo $NDKLIB/$n"
    fi   # else: a system library (libc, libm, libdl, liblog, libandroid)
  done
done
ls -l "$DEST" | awk 'NR>1 {s+=$5; printf "%10d %s\n", $5, $9} END {printf "%10d total\n", s}'
