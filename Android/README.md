# Android: the port's XPath on the device (plan-0011)

- `Sources/XPathDevice` — the device engine: models (XForms instances),
  compiled queries, evaluation; every argument and answer a JSON string,
  the shapes in its header. Pure Swift; `swift test` here runs on macOS.
- `Sources/XPathJNI` + `Sources/CJNI` — the JNI functions of
  `libXPathJNI.so`, by hand (the SDK ships no swift-java), Android only.
- `Sources/xpath-device-run` — the same engine over a file of cases.
- `kotlin/` — the Kotlin side as it runs in the app (a copy of plan-0008's
  Compose app): `XPathEngine`, the interface any engine can implement, and
  `SwiftXPath`, this one through JNI; `OnDevice.kt`, the panel and the
  oracle and bench runners.
- `tools/jnilibs.sh` — the library and every Swift/Foundation library it
  needs, stripped, into an app's `jniLibs/arm64-v8a`; `tools/build-app.sh`.

Build (Swift 6.4.1 toolchain and its Android SDK, NDK r30):

    TOOLCHAINS=org.swift.641202610071a swift build -c release \
        --swift-sdk aarch64-unknown-linux-android28 --product XPathJNI

Until swift-heddle's public repository is published, a development
checkout points SwiftPM at its source with a mirror, here as at the root
(`swift package config set-mirror …`).
