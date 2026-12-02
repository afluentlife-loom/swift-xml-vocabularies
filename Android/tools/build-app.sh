#!/bin/sh
# plan-0011: jniLibs from the release libXPathJNI.so, then the debug APK.
set -eu
D=$HOME/play/swift-android
$D/tools/jnilibs.sh $D/app/app/src/main/jniLibs/arm64-v8a ${1:-} | tail -1
cd $D/app
. $D/env.sh
export GRADLE_USER_HOME=$D/gradle/home
nice -n 10 $D/gradle/gradle-9.8.2/bin/gradle --no-daemon --offline --console=plain -Dorg.gradle.jvmargs=-Xmx2g assembleDebug > $D/logs/gradle.log 2>&1 || { tail -30 $D/logs/gradle.log; exit 1; }
grep -E '^e:|^w:|BUILD' $D/logs/gradle.log
ls -l app/build/outputs/apk/debug/app-debug.apk | awk '{print $5, $9}'
