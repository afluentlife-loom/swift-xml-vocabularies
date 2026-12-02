// swift-tools-version: 5.9
//
// The device surface of swift-xml-vocabularies (plan-0011): XPathDevice,
// the JSON-in / JSON-out engine a device host calls, in pure Swift and
// tested on macOS; XPathJNI, the JNI functions a Kotlin wrapper loads
// (Android only); xpath-device-run, the same engine over a file of cases,
// for the oracle comparison off the JNI path.
//
// A package of its own so that the root package's products stay what
// they were: no consumer of XPath sees a JNI library.

import PackageDescription

// A path dependency's identity is its directory's name, which is the
// clone's or the worktree's: read it rather than assume one.
let root = String(Context.packageDirectory.split(separator: "/").dropLast().last!)

let strictConcurrency: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")]

let package = Package(
    name: "swift-xml-vocabularies-android",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "XPathJNI", type: .dynamic, targets: ["XPathJNI"]),
        .executable(name: "xpath-device-run", targets: ["xpath-device-run"]),
    ],
    dependencies: [.package(path: "..")],
    targets: [
        .target(name: "XPathDevice",
                dependencies: [.product(name: "XPath", package: root),
                               .product(name: "XDM", package: root)],
                swiftSettings: strictConcurrency),
        // jni.h, from the NDK sysroot: empty off Android.
        .target(name: "CJNI"),
        // libz: the SDK's libFoundationXML.so calls zlib (its static
        // libxml2) without naming libz.so as NEEDED, so dlopen fails on
        // deflateInit2_ unless the library that loads it names libz
        // (plan-0011 S2; bionic resolves within the load's own group).
        .target(name: "XPathJNI", dependencies: ["XPathDevice", "CJNI"],
                swiftSettings: strictConcurrency,
                linkerSettings: [.linkedLibrary("z", .when(platforms: [.android]))]),
        .executableTarget(name: "xpath-device-run", dependencies: ["XPathDevice"],
                          swiftSettings: strictConcurrency),
        .testTarget(name: "XPathDeviceTests", dependencies: ["XPathDevice"]),
    ]
)
