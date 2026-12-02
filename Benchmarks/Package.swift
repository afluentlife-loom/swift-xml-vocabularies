// swift-tools-version: 6.0
import PackageDescription

/// A SEPARATE package, deliberately outside the main one.
///
/// It needs Saxon HE — a 93MB GraalVM native image that cannot be a
/// dependency of a package meant to build anywhere — so the main
/// package does not know this exists, and `swift build` at the root
/// never reaches it.
///
/// The three core Saxon targets are SYMLINKED rather than depended
/// upon: the SaxonXSLT package's other targets need a sibling package
/// that is not always present, and a broken manifest fails resolution
/// even for targets you did not ask for. See README.md here.
let package = Package(
    name: "oracle",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "..")],
    targets: [
        .binaryTarget(name: "SaxonCHECore", path: "Frameworks/SaxonCHECore.xcframework"),
        .target(name: "CSaxonCHE", dependencies: ["SaxonCHECore"],
                cSettings: [.headerSearchPath("include")]),
        .target(name: "SaxonXSLT", dependencies: ["CSaxonCHE"]),
        .executableTarget(name: "oracle", dependencies: [
            "SaxonXSLT",
            .product(name: "XSLT", package: "swift-xml-vocabularies"),
            .product(name: "XPath", package: "swift-xml-vocabularies"),
            .product(name: "XDM", package: "swift-xml-vocabularies"),
        ]),
    ]
)
